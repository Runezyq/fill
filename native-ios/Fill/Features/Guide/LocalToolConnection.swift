#if os(macOS)
import SwiftUI
import FillCore

/// One adapter for the welcome sheet and the source inspector. Rendering either
/// one is read-only. An explicit click routes to the existing monitor.
@MainActor
struct LocalToolConnection: DynamicProperty {
    @Environment(CodexMonitorStore.self) var codex
    @Environment(AntigravityMonitorStore.self) var antigravity
    @Environment(ClaudeCodeMonitorStore.self) var claude
    @Environment(GeminiCLIMonitorStore.self) var gemini
    @Environment(CursorMonitorStore.self) var cursor
    @Environment(AgentBridgeMonitorStore.self) var bridge
    @Environment(AgentVisibilityPreferences.self) var visibility

    static let tools: [DevTaskSource] = [.codex, .antigravity, .claudeCode, LocalAgentKind.deepSeekHarness.source,
                                        .geminiCLI, .cursor, LocalAgentKind.qwenCode.source,
                                        LocalAgentKind.miniMaxCode.source, LocalAgentKind.workBuddy.source]

    static func defaultPath(_ tool: DevTaskSource) -> String {
        switch tool {
        case .codex: "~/.codex/sessions"
        case .antigravity: "~/.gemini/antigravity"
        case .claudeCode: "~/.claude/projects"
        case .geminiCLI: "~/.gemini/tmp"
        case .cursor: "~/Library/Application Support/Cursor/User/workspaceStorage"
        case .thirdParty(let id, _): LocalAgentKind(rawValue: id).map { "~/" + $0.defaultDirectory } ?? ""
        }
    }

    func evidence(_ source: DevTaskSource, at now: Date, attempted: Bool, working: Bool) -> ConnectionEvidence {
        func result(_ path: URL?, _ loading: Bool, _ issue: String?, _ count: Int,
                    _ date: Date?, _ checked: Date?, _ warning: Bool = false) -> ConnectionEvidence {
            .init(at: now, attempted: attempted, checking: loading || working, folder: path != nil,
                  failed: issue != nil, records: count, observedAt: date, checkedAt: checked, warning: warning)
        }
        switch source {
        case .codex:
            let s = codex.snapshot
            let latest = s?.usageSessions.compactMap(\.lastActivityAt).max()
            let stamp = codex.billing.route == nil ? s?.quota?.reportedAt : nil
            let count = max(s?.sessions.count ?? 0, s?.usageSessions.count ?? 0, stamp == nil ? 0 : 1)
            return result(codex.directory, codex.isConnecting, codex.defaultFolderMissing ? nil : codex.issue, count,
                          [stamp, latest].compactMap { $0 }.max(), s?.scannedAt,
                          (s?.warnings ?? 0) > 0 || s?.isUsageScanLimited == true)
        case .antigravity:
            let s = antigravity.snapshot
            let report = antigravity.report(at: now)
            let valid = report.pools.flatMap { [$0.fiveHour.current, $0.weekly.current].compactMap { $0 } }
            let latest = s?.sessions.compactMap(\.lastActivityAt).max()
            return result(antigravity.directory, antigravity.isConnecting, antigravity.issue,
                          max(s?.sessions.count ?? 0, s?.dailyTokenUsage.count ?? 0, valid.count),
                          [latest, valid.map(\.observedAt).max()].compactMap { $0 }.max(), s?.scannedAt,
                          (s?.warnings ?? 0) > 0 || !report.problems.isEmpty)
        case .claudeCode:
            let s = claude.snapshot
            return result(claude.directory, claude.isConnecting, claude.issue,
                          max(s?.sessions.count ?? 0, s?.dailyTokenUsage.count ?? 0),
                          s?.sessions.compactMap(\.lastActivityAt).max(), s?.scannedAt, (s?.warnings ?? 0) > 0)
        case .geminiCLI, .cursor:
            let isGemini = source == .geminiCLI
            let s = isGemini ? gemini.snapshot : cursor.snapshot
            return result(isGemini ? gemini.directory : cursor.directory,
                          isGemini ? gemini.isConnecting : cursor.isConnecting,
                          isGemini ? gemini.issue : cursor.issue,
                          max(s?.sessions.count ?? 0, s?.dailyTokenUsage.count ?? 0),
                          s?.sessions.compactMap(\.lastActivityAt).max(), s?.lastUpdatedAt)
        case .thirdParty(let id, _):
            let record = bridge.report(for: id)
            guard let kind = LocalAgentKind(rawValue: id) else {
                return result(bridge.bridgeDirectory, bridge.isBridgeConnecting, bridge.bridgeIssue,
                              record == nil ? 0 : 1, record?.updatedAt, nil)
            }
            return result(bridge.directory(for: kind), bridge.isConnecting(kind), bridge.issue(for: kind),
                          bridge.hasRecords(kind) ? 1 : 0, record?.updatedAt, nil, bridge.hasSkippedFiles(kind))
        }
    }

    func connect(_ source: DevTaskSource, prior: ConnectionEvidence.State) async {
        let modules = ModuleLibrary.shared
        // Save the opt-in before enabling a consumer so unchosen readers never briefly start.
        visibility.connect(source, startingEmpty: modules.startsWithOneTool)
        if !modules.needsAgents {
            modules.set("activity", enabled: true)
            guard modules.needsAgents else { return }
        }
        // A failed bookmark must survive. Only the user's directory picker may replace it.
        let discover = prior == .noFolder
        switch source {
        case .codex:
            if discover || codex.isExplicitlyDisconnected { await codex.connectAutomatically() }
            else if codex.directory == nil { await codex.restore() }
            else if prior == .empty { await codex.checkForFirstSession() }
            else { await codex.refresh() }
        case .antigravity:
            if discover || antigravity.isExplicitlyDisconnected { await antigravity.connectAutomatically() }
            else if antigravity.directory == nil { await antigravity.restore() }
            else { await antigravity.refresh() }
        case .claudeCode:
            if discover || claude.isExplicitlyDisconnected { await claude.connectAutomatically() }
            else if claude.directory == nil { await claude.restore() }
            else { await claude.refresh() }
        case .geminiCLI:
            if discover || gemini.isExplicitlyDisconnected { await gemini.connectAutomatically() }
            else if gemini.directory == nil { await gemini.restore() }
            else { await gemini.refresh() }
        case .cursor:
            if discover || cursor.isExplicitlyDisconnected { await cursor.connectAutomatically() }
            else if cursor.directory == nil { await cursor.restore() }
            else { await cursor.refresh() }
        case .thirdParty(let id, _):
            if let kind = LocalAgentKind(rawValue: id) {
                if prior == .idle { await bridge.restore() }
                else { await bridge.refresh(kind) }
            }
        }
    }

    func requestAccess(_ source: DevTaskSource) {
        switch source {
        case .codex: codex.chooseDirectory()
        case .antigravity: antigravity.chooseDirectory()
        case .claudeCode: claude.chooseDirectory()
        case .geminiCLI: gemini.chooseDirectory()
        case .cursor: cursor.chooseDirectory()
        case .thirdParty(let id, _):
            if let kind = LocalAgentKind(rawValue: id) { bridge.chooseDirectory(for: kind) }
        }
    }
}
#endif
