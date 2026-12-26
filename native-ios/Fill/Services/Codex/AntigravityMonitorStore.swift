#if os(macOS)
import Foundation
import Observation
import CryptoKit
import os
import FillCore

/// Persistence is local and scoped to the chosen directory. The store writes
/// only after the directory engine has accepted that generation of a result.
private final class AntigravityQuotaMemory: Sendable {
    private struct Entry: Codable, Equatable, Sendable {
        let root: String
        let report: AntigravityQuotaReport
    }

    private static let key = "antigravity.quota-history.v1"
    private let value: OSAllocatedUnfairLock<Entry?>

    init(defaults: UserDefaults) {
        let prior = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Entry.self, from: $0) }
        value = OSAllocatedUnfairLock(initialState: prior)
    }

    private func scope(_ url: URL) -> String {
        Data(SHA256.hash(data: Data(url.standardizedFileURL.path.utf8))).base64EncodedString()
    }

    func previous(_ url: URL) -> AntigravityQuotaReport? {
        let key = scope(url)
        return value.withLock { entry in entry?.root == key ? entry?.report : nil }
    }

    @MainActor func keep(_ report: AntigravityQuotaReport, for url: URL, defaults: UserDefaults) {
        guard report.lastObserved != nil else { return }
        let fresh = Entry(root: scope(url), report: report)
        let changed = value.withLock { entry in
            guard entry != fresh else { return false }
            entry = fresh
            return true
        }
        if changed, let data = try? JSONEncoder().encode(fresh) {
            defaults.set(data, forKey: Self.key)
        }
    }

    @MainActor func clear(_ defaults: UserDefaults) {
        value.withLock { $0 = nil }
        defaults.removeObject(forKey: Self.key)
    }
}

@MainActor @Observable
final class AntigravityMonitorStore {
    private let engine: LocalDirectoryMonitorEngine<AntigravityMonitorSnapshot, AntigravityLogReader>

    var snapshot: AntigravityMonitorSnapshot? { engine.snapshot }
    var directory: URL? { engine.directory }
    var issue: String? { engine.issue }
    var isExplicitlyDisconnected: Bool { engine.isExplicitlyDisconnected }
    var hasHealthyLog: Bool { engine.hasHealthyLog }
    var isRefreshing: Bool { engine.isRefreshing }
    var isConnecting: Bool { engine.isConnecting }
    var automaticallyConnected: Bool { engine.automaticallyConnected }

    @ObservationIgnored var onStatusChange: (() -> Void)?
    @ObservationIgnored private let memory: AntigravityQuotaMemory
    @ObservationIgnored private let defaults: UserDefaults
    var accountChangedAt: Date?

    func report(at now: Date) -> AntigravityQuotaReport {
        if isExplicitlyDisconnected {
            return .init(account: nil, bridge: nil, issue: .disconnected, now: now)
        }
        let saved = directory.flatMap(memory.previous)
        let latest = snapshot?.quotaReport ?? saved
        let problem: AntigravityQuotaReport.Issue? = {
            if isConnecting { return .synchronising }
            if issue != nil { return .authorisation }
            return nil
        }()
        if let latest {
            return (problem.map { latest.unavailable($0) } ?? latest).at(now, since: accountChangedAt)
        }
        return .init(account: nil, bridge: nil, issue: problem ?? .missing, now: now)
    }

    init(
        defaults: UserDefaults = .standard,
        resolver: (@Sendable (Data) async throws -> URL)? = nil,
        discovery: (@Sendable () async throws -> URL?)? = nil,
        bookmarkCreator: (@Sendable (URL) throws -> Data)? = nil
    ) {
        let memory = AntigravityQuotaMemory(defaults: defaults)
        self.defaults = defaults
        self.memory = memory
        let config = LocalDirectoryMonitorEngine<AntigravityMonitorSnapshot, AntigravityLogReader>.Configuration(
            bookmarkKey: "antigravity.monitor.readonly-folder.v1",
            automaticDisabledKey: "antigravity.monitor.automatic-disabled.v1",
            panelTitle: "连接本机 Antigravity",
            panelMessage: "选择 Antigravity 数据目录（通常为 ~/.gemini/antigravity）。仅提取任务阶段和活动类型，不读取对话正文。可按 ⌘⇧G 输入路径。",
            defaultRelativePath: ".gemini/antigravity",
            staleBookmarkMessage: "Antigravity 目录授权已失效，请重新选择 ~/.gemini/antigravity。",
            automaticFailureMessage: "暂时读不到 Antigravity 任务状态，可点「选择目录」授权。",
            manualFailurePrefix: "无法连接 Antigravity 目录：",
            replacementFailurePrefix: "新目录连接失败，仍使用原来的 Antigravity 目录。",
            refreshIssuePrefix: "Antigravity 读取暂停，请检查目录授权或重新连接。",
            idleHeartbeatSeconds: 15.0,
            makeReader: {
                AntigravityLogReader(
                    rootURL: $0,
                    additionalRoots: Self.companionRoots(for: $0),
                    extraQuotaDirectories: Self.directQuotaDirectories(),
                    previousQuota: memory.previous($0)
                )
            },
            refreshReader: { try await $0.refresh() },
            watchTargets: { await $0.watchTargets() },
            hasActiveSession: { snapshot, now in
                snapshot.sessions.contains { [.running, .waitingForApproval, .waitingForInput].contains($0.phase(at: now)) }
            }
        )
        let discover = discovery ?? {
            await Task.detached(priority: .utility) {
                if let custom = ProcessInfo.processInfo.environment["FILL_ANTIGRAVITY_DIR"], !custom.isEmpty {
                    let url = URL(fileURLWithPath: custom, isDirectory: true)
                    return FileManager.default.fileExists(atPath: url.path) ? url : nil
                }
                guard let home = CodexMonitorStore.userHomeDirectory() else { return nil }
                let geminiDir = home.appendingPathComponent(".gemini", isDirectory: true)
                let candidates = [
                    geminiDir.appendingPathComponent("antigravity", isDirectory: true),
                    geminiDir.appendingPathComponent("antigravity-cli", isDirectory: true)
                ]
                let fm = FileManager.default
                for root in candidates {
                    let db = root.appendingPathComponent("conversation_summaries.db")
                    let brain = root.appendingPathComponent("brain", isDirectory: true)
                    let plugin = root.appendingPathComponent("plugin_data/" + FillStorage.quotaPlugin, isDirectory: true)
                    if fm.fileExists(atPath: db.path) || fm.fileExists(atPath: brain.path)
                        || fm.fileExists(atPath: plugin.path) || memory.previous(root) != nil {
                        return root
                    }
                }
                return nil
            }.value
        }
        engine = LocalDirectoryMonitorEngine(
            config: config,
            defaults: defaults,
            resolver: resolver,
            discovery: discover,
            bookmarkCreator: bookmarkCreator
        )
        engine.onStatusChange = { [weak self] in
            guard let self else { return }
            if !isConnecting, let directory, let snapshot {
                memory.keep(snapshot.quotaReport, for: directory, defaults: defaults)
            }
            onStatusChange?()
        }
    }

    func connectAutomatically() async { await engine.connectAutomatically() }
    func setModuleActive(_ enabled: Bool) { engine.setModuleActive(enabled) }
    func restore() async { await engine.restore() }
    func chooseDirectory() { engine.chooseDirectory() }
    func connectSelectedDirectory(_ url: URL) async { await engine.connectSelectedDirectory(url) }
    func refresh() async { await engine.refresh() }
    func setForeground(_ value: Bool) { engine.setForeground(value) }
    func disconnect() {
        engine.disconnect()
        memory.clear(defaults)
    }

    nonisolated private static func directQuotaDirectories() -> [URL] {
        var dirs: [URL] = []
        if let custom = ProcessInfo.processInfo.environment["FILL_ANTIGRAVITY_QUOTA_DIR"], !custom.isEmpty {
            dirs.append(URL(fileURLWithPath: custom, isDirectory: true))
        }
        // Always check the app's own sandboxed Application Support container first so
        // sandboxed macOS builds read helper-mirrored Antigravity quota with zero EPERM failures.
        dirs.append(FillStorage.current.directory)
        if let home = CodexMonitorStore.userHomeDirectory() {
            dirs.append(home.appendingPathComponent(".fill/agent-bridge", isDirectory: true))
        }
        return dirs
    }

    nonisolated private static func companionRoots(for url: URL) -> [URL] {
        let name = url.lastPathComponent
        let parent = url.deletingLastPathComponent()
        guard parent.lastPathComponent == ".gemini" else { return [] }
        if name == "antigravity" {
            return [parent.appendingPathComponent("antigravity-cli", isDirectory: true)]
        }
        if name == "antigravity-cli" {
            return [parent.appendingPathComponent("antigravity", isDirectory: true)]
        }
        return []
    }
}
#endif
