#if os(macOS)
import Foundation
import Observation
import TokenfieldCore

/// Single-point telemetry aggregation hub introduced in 2.0 Alpha.
/// Computes `DevLiveProgressSnapshot` once per change and deduplicates by equality so
/// Sidebar, Overview, Dashboard, and Menu Bar all consume one shared lightweight projection.
@MainActor @Observable
final class TelemetryHub {
    private(set) var level: QuotaLevel?

    func showLevel(_ value: QuotaLevel?) {
        if level != value { level = value }
    }

    private(set) var progress: DevLiveProgressSnapshot
    private(set) var connectedSources: [DevTaskSource] = []
    private(set) var connectedSourcesLabel: String = ""
    private(set) var thirdPartyReports: [AgentBridgeReport] = []

    init() {
        self.progress = DevLiveProgressSnapshot.make(
            codexSnapshot: nil,
            codexConnected: false,
            antigravitySnapshot: nil,
            antigravityConnected: false,
            claudeCodeSnapshot: nil,
            claudeCodeConnected: false,
            now: Date()
        )
    }

    @discardableResult
    func update(
        codexSnapshot: CodexMonitorSnapshot?,
        codexConnected: Bool,
        antigravitySnapshot: AntigravityMonitorSnapshot?,
        antigravityConnected: Bool,
        claudeCodeSnapshot: ClaudeCodeMonitorSnapshot?,
        claudeCodeConnected: Bool,
        geminiCLISnapshot: ExternalAgentMonitorSnapshot? = nil,
        geminiCLIConnected: Bool = false,
        cursorSnapshot: ExternalAgentMonitorSnapshot? = nil,
        cursorConnected: Bool = false,
        thirdPartyReports: [AgentBridgeReport] = [],
        accountUsage: SharedUsageSummary,
        now: Date = Date()
    ) -> DevLiveProgressSnapshot {
        let next = DevLiveProgressSnapshot.make(
            codexSnapshot: codexSnapshot,
            codexConnected: codexConnected,
            antigravitySnapshot: antigravitySnapshot,
            antigravityConnected: antigravityConnected,
            claudeCodeSnapshot: claudeCodeSnapshot,
            claudeCodeConnected: claudeCodeConnected,
            geminiCLISnapshot: geminiCLISnapshot,
            geminiCLIConnected: geminiCLIConnected,
            cursorSnapshot: cursorSnapshot,
            cursorConnected: cursorConnected,
            thirdPartySessions: thirdPartyReports.flatMap(\.sessions),
            accountUsage: accountUsage,
            now: now
        )
        if next != progress || self.thirdPartyReports != thirdPartyReports {
            progress = next
        }
        if self.thirdPartyReports != thirdPartyReports {
            self.thirdPartyReports = thirdPartyReports
        }

        var sources: [DevTaskSource] = []
        if antigravityConnected { sources.append(.antigravity) }
        if codexConnected { sources.append(.codex) }
        if claudeCodeConnected { sources.append(.claudeCode) }
        if geminiCLIConnected { sources.append(.geminiCLI) }
        if cursorConnected { sources.append(.cursor) }
        sources.append(contentsOf: thirdPartyReports.map(\.source))
        if sources != connectedSources {
            connectedSources = sources
        }
        let label = sources.map(\.displayName).joined(separator: " · ")
        if label != connectedSourcesLabel { connectedSourcesLabel = label }
        return next
    }
}
#endif
