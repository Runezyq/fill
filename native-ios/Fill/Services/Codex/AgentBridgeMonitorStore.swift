#if os(macOS)
import Foundation
import Observation
import FillCore

struct DiscoveredThirdPartyAgent: Codable, Equatable, Hashable, Identifiable, Sendable {
    let id: String
    var displayName: String
    var isBridgeFile: Bool
    var lastSeenAt: Date

    var source: DevTaskSource {
        .thirdParty(id: id, name: displayName)
    }
}

@MainActor @Observable
final class AgentBridgeMonitorStore {
    nonisolated static let defaultBridgeRelativePath = FillStorage.bridge
    private static let discoveredStorageKey = "agent.bridge.discovered.v1"

    private typealias LocalMonitor = LocalDirectoryMonitorEngine<LocalAgentLogReader.Snapshot, LocalAgentLogReader>
    private typealias BridgeMonitor = LocalDirectoryMonitorEngine<AgentBridgeReader.Snapshot, AgentBridgeReader>

    private let monitors: [LocalAgentKind: LocalMonitor]
    private let bridgeMonitor: BridgeMonitor
    @ObservationIgnored private let defaults: UserDefaults
    private var persistedBridgeAgents: [DiscoveredThirdPartyAgent] = []

    var reports: [AgentBridgeReport] {
        var byID: [String: AgentBridgeReport] = [:]
        var orderedIDs: [String] = []
        for report in bridgeMonitor.snapshot?.reports ?? [] {
            byID[report.id] = report
            orderedIDs.append(report.id)
        }
        for kind in LocalAgentKind.allCases {
            if let report = monitors[kind]?.snapshot?.report {
                if byID[report.id] == nil {
                    orderedIDs.append(report.id)
                    byID[report.id] = report
                } else if let existing = byID[report.id], report.updatedAt > existing.updatedAt {
                    byID[report.id] = report
                }
            }
        }
        return orderedIDs.compactMap { byID[$0] }
    }

    /// All connected or previously discovered third-party agents so Settings & GitHub Card
    /// can present dedicated native toggles just like the 5 built-in Agents.
    var discoveredAgents: [DiscoveredThirdPartyAgent] {
        var byID: [String: DiscoveredThirdPartyAgent] = [:]
        var orderedIDs: [String] = []

        func upsert(_ agent: DiscoveredThirdPartyAgent) {
            if byID[agent.id] == nil {
                orderedIDs.append(agent.id)
                byID[agent.id] = agent
            } else if let existing = byID[agent.id] {
                byID[agent.id] = DiscoveredThirdPartyAgent(
                    id: agent.id,
                    displayName: agent.displayName.isEmpty ? existing.displayName : agent.displayName,
                    isBridgeFile: existing.isBridgeFile || agent.isBridgeFile,
                    lastSeenAt: max(existing.lastSeenAt, agent.lastSeenAt)
                )
            }
        }

        for saved in persistedBridgeAgents {
            upsert(saved)
        }
        for report in bridgeMonitor.snapshot?.reports ?? [] {
            upsert(DiscoveredThirdPartyAgent(
                id: report.id,
                displayName: report.displayName,
                isBridgeFile: true,
                lastSeenAt: report.updatedAt
            ))
        }
        for kind in LocalAgentKind.allCases where monitors[kind]?.directory != nil {
            let report = monitors[kind]?.snapshot?.report
            upsert(DiscoveredThirdPartyAgent(
                id: kind.id,
                displayName: report?.displayName ?? kind.displayName,
                isBridgeFile: false,
                lastSeenAt: report?.updatedAt ?? Date.distantPast
            ))
        }
        return orderedIDs.compactMap { byID[$0] }
    }

    var bridgeDirectory: URL? { bridgeMonitor.directory }
    var bridgeIssue: String? { bridgeMonitor.issue }
    var isBridgeConnecting: Bool { bridgeMonitor.isConnecting }
    var rejectedBridgeAgentIDs: [String] { bridgeMonitor.snapshot?.rejectedAgentIDs ?? [] }

    var onStatusChange: (() -> Void)?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.discoveredStorageKey),
           let decoded = try? JSONDecoder().decode([DiscoveredThirdPartyAgent].self, from: data) {
            self.persistedBridgeAgents = decoded
        }

        let localMonitors = Dictionary(uniqueKeysWithValues: LocalAgentKind.allCases.map { kind in
            let config = LocalMonitor.Configuration(
                bookmarkKey: "agent.local-logs.\(kind.id).folder.v1",
                automaticDisabledKey: "agent.local-logs.\(kind.id).disabled.v1",
                panelTitle: kind.displayName,
                panelMessage: kind == .deepSeekHarness
                    ? AppLocalization.tr("选择 DeepSeek Harness 数据目录（通常为 iCloud 云盘/DeepSeek Harness）。仅读取会话状态缓存与每日用量，不读取对话正文或凭据，也不上传。")
                    : AppLocalization.tr("选择此 Agent 原有的本机数据目录。"),
                defaultRelativePath: kind.defaultDirectory,
                staleBookmarkMessage: AppLocalization.tr("数据目录授权已失效，请重新选择。"),
                automaticFailureMessage: nil,
                manualFailurePrefix: AppLocalization.tr("无法打开数据目录"),
                replacementFailurePrefix: AppLocalization.tr("新目录无法连接。当前连接仍可用。"),
                refreshIssuePrefix: AppLocalization.tr("无法读取本机记录。"),
                idleHeartbeatSeconds: 20,
                makeReader: { LocalAgentLogReader(root: $0, kind: kind) },
                refreshReader: { try await $0.refresh() },
                watchTargets: { await $0.watchTargets() },
                hasActiveSession: { snapshot, now in
                    snapshot.report?.activeSessions(at: now).isEmpty == false
                }
            )
            return (kind, LocalMonitor(config: config, defaults: defaults, discovery: {
                guard let home = CodexMonitorStore.userHomeDirectory() else { return nil }
                let candidate = home.appendingPathComponent(kind.defaultDirectory, isDirectory: true)
                var isDir: ObjCBool = false
                guard FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDir),
                      isDir.boolValue,
                      FileManager.default.isReadableFile(atPath: candidate.path) else {
                    return nil
                }
                return candidate
            }))
        })
        self.monitors = localMonitors

        let bridgeConfig = BridgeMonitor.Configuration(
            bookmarkKey: "agent.bridge.folder.v1",
            automaticDisabledKey: "agent.bridge.disabled.v1",
            panelTitle: AppLocalization.tr("选择第三方 Agent 接入目录"),
            panelMessage: AppLocalization.tr("选择存放第三方 Agent JSON 桥接文件的目录（默认 ~/.fill/agent-bridge）。")
                .replacingOccurrences(of: "~/.fill/agent-bridge", with: "~/\(Self.defaultBridgeRelativePath)"),
            defaultRelativePath: Self.defaultBridgeRelativePath,
            staleBookmarkMessage: AppLocalization.tr("第三方 Agent 桥接目录授权已失效，请重新选择。"),
            automaticFailureMessage: nil,
            manualFailurePrefix: AppLocalization.tr("无法打开桥接目录"),
            replacementFailurePrefix: AppLocalization.tr("新目录无法连接。当前连接仍可用。"),
            refreshIssuePrefix: AppLocalization.tr("无法读取第三方 Agent 桥接文件。"),
            idleHeartbeatSeconds: 15,
            makeReader: { AgentBridgeReader(rootURL: $0) },
            refreshReader: { try await $0.refresh() },
            watchTargets: { [$0.rootURL] },
            hasActiveSession: { snapshot, now in
                snapshot.reports.contains { !$0.activeSessions(at: now).isEmpty }
            }
        )
        self.bridgeMonitor = BridgeMonitor(
            config: bridgeConfig,
            defaults: defaults,
            discovery: {
                guard let home = CodexMonitorStore.userHomeDirectory() else { return nil }
                let candidate = home.appendingPathComponent(Self.defaultBridgeRelativePath, isDirectory: true)
                var isDir: ObjCBool = false
                guard FileManager.default.fileExists(atPath: candidate.path, isDirectory: &isDir),
                      isDir.boolValue else {
                    return nil
                }
                return candidate
            }
        )

        let notify: @MainActor () -> Void = { [weak self] in
            self?.syncPersistedBridgeAgents()
            self?.onStatusChange?()
        }
        for monitor in self.monitors.values {
            monitor.onStatusChange = notify
        }
        self.bridgeMonitor.onStatusChange = notify
    }

    func report(for agentID: String) -> AgentBridgeReport? {
        reports.first { $0.id == agentID }
    }

    func directory(for kind: LocalAgentKind) -> URL? { monitors[kind]?.directory }
    func issue(for kind: LocalAgentKind) -> String? { monitors[kind]?.issue }
    func isConnecting(_ kind: LocalAgentKind) -> Bool { monitors[kind]?.isConnecting == true }
    func hasRecords(_ kind: LocalAgentKind) -> Bool { monitors[kind]?.snapshot?.report != nil }
    func hasSkippedFiles(_ kind: LocalAgentKind) -> Bool { (monitors[kind]?.snapshot?.skippedFiles ?? 0) > 0 }
    func chooseDirectory(for kind: LocalAgentKind) { monitors[kind]?.chooseDirectory() }
    func disconnect(_ kind: LocalAgentKind) { monitors[kind]?.disconnect() }

    func chooseBridgeDirectory() { bridgeMonitor.chooseDirectory() }
    func disconnectBridgeDirectory() { bridgeMonitor.disconnect() }

    func forgetDiscoveredAgent(id: String) {
        if let kind = LocalAgentKind(rawValue: id) {
            monitors[kind]?.disconnect()
        }
        let filtered = persistedBridgeAgents.filter { $0.id != id }
        if filtered != persistedBridgeAgents {
            persistedBridgeAgents = filtered
            persistDiscoveredAgents()
        }
        onStatusChange?()
    }

    func setModuleActive(_ enabled: Bool, selection: AgentVisibilityPreferences? = nil) {
        for (kind, monitor) in monitors {
            monitor.setModuleActive(enabled && (selection?.shouldMonitor(kind.source) ?? true))
        }
        bridgeMonitor.setModuleActive(enabled && (selection?.monitorBridge ?? true))
    }

    func refresh(_ kind: LocalAgentKind) async {
        guard let monitor = monitors[kind] else { return }
        if monitor.directory == nil && monitor.issue == nil {
            await monitor.connectAutomatically()
        } else {
            await monitor.refresh()
        }
    }

    func setForeground(_ active: Bool) {
        for monitor in monitors.values {
            monitor.setForeground(active)
        }
        bridgeMonitor.setForeground(active)
        if active {
            if bridgeMonitor.directory == nil, !bridgeMonitor.isExplicitlyDisconnected {
                Task { [weak self] in
                    await self?.bridgeMonitor.connectAutomatically()
                }
            }
            for monitor in monitors.values where monitor.directory == nil && !monitor.isExplicitlyDisconnected {
                Task {
                    await monitor.connectAutomatically()
                }
            }
        }
    }

    func restore() async {
        await withTaskGroup(of: Void.self) { group in
            for monitor in monitors.values { group.addTask { await monitor.restore() } }
            group.addTask { await self.bridgeMonitor.restore() }
        }
        syncPersistedBridgeAgents()
    }

    func refresh() async {
        if bridgeMonitor.directory == nil, !bridgeMonitor.isExplicitlyDisconnected {
            await bridgeMonitor.connectAutomatically()
        }
        for monitor in monitors.values where monitor.directory == nil && !monitor.isExplicitlyDisconnected {
            await monitor.connectAutomatically()
        }
        await withTaskGroup(of: Void.self) { group in
            for monitor in monitors.values { group.addTask { await monitor.refresh() } }
            group.addTask { await self.bridgeMonitor.refresh() }
        }
        syncPersistedBridgeAgents()
    }

    private func syncPersistedBridgeAgents() {
        let liveReports = bridgeMonitor.snapshot?.reports ?? []
        guard !liveReports.isEmpty else { return }
        var updated = persistedBridgeAgents
        var changed = false
        for report in liveReports {
            if let idx = updated.firstIndex(where: { $0.id == report.id }) {
                if updated[idx].displayName != report.displayName || report.updatedAt > updated[idx].lastSeenAt {
                    updated[idx].displayName = report.displayName
                    updated[idx].lastSeenAt = max(updated[idx].lastSeenAt, report.updatedAt)
                    changed = true
                }
            } else {
                updated.append(DiscoveredThirdPartyAgent(
                    id: report.id,
                    displayName: report.displayName,
                    isBridgeFile: true,
                    lastSeenAt: report.updatedAt
                ))
                changed = true
            }
        }
        if changed {
            persistedBridgeAgents = updated
            persistDiscoveredAgents()
        }
    }

    private func persistDiscoveredAgents() {
        if let data = try? JSONEncoder().encode(persistedBridgeAgents) {
            defaults.set(data, forKey: Self.discoveredStorageKey)
        }
    }
}
#endif
