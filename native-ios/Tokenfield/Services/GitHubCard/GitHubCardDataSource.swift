#if os(macOS)
import AppKit
import TokenfieldCore

/// Foreground previews and background publishing share the same snapshot inputs.
/// This layer never opens a session file or starts a monitor.
@MainActor
struct GitHubCardDataSource {
    let store: AppStore
    let publisher: GitHubCardPublisherStore
    let codexMonitor: CodexMonitorStore
    let antigravityMonitor: AntigravityMonitorStore
    let claudeCodeMonitor: ClaudeCodeMonitorStore
    let geminiCLIMonitor: GeminiCLIMonitorStore
    let cursorMonitor: CursorMonitorStore
    let agentBridge: AgentBridgeMonitorStore
    let thirdPartyPricing: ThirdPartyAgentPricingStore
    let agentVisibility: AgentVisibilityPreferences

    var enabledThirdPartyReports: [AgentBridgeReport] {
        agentBridge.reports
            .filter { agentVisibility.isEnabled($0.source) }
            .map { $0.withDisplayName(agentVisibility.displayName(for: $0.source)) }
    }

    var availableThirdPartyAgents: [GitHubCardThirdPartyAgent] {
        let enabledDiscovered = agentBridge.discoveredAgents
            .filter { agentVisibility.isEnabled($0.source) }
            .map { agent -> DiscoveredThirdPartyAgent in
                var copy = agent
                copy.displayName = agentVisibility.displayName(for: agent.source)
                return copy
            }
        return publisher.availableThirdPartyAgents(from: enabledThirdPartyReports, discovered: enabledDiscovered)
    }

    var currentInput: GitHubCardAggregationInput {
        GitHubCardAggregationInput(
            codexSnapshot: codexMonitor.snapshot,
            antigravitySnapshot: antigravityMonitor.snapshot,
            claudeCodeSnapshot: claudeCodeMonitor.snapshot,
            geminiCLISnapshot: geminiCLIMonitor.snapshot,
            cursorSnapshot: cursorMonitor.snapshot,
            thirdPartyReports: enabledThirdPartyReports,
            thirdPartyPricing: thirdPartyPricing.configs,
            accounts: store.accounts,
            usages: store.usage,
            catalog: store.catalog,
            settings: store.settings
        )
    }

    /// Signed-install check, deliberately limited to memory and stdout.
    /// Do not resolve the folder, import files, write history or contact Git.
    func verifyLocalRendering() async {
        guard publisher.localOnly else { return }
        let input = currentInput
        let options = publisher.config.renderOptions(availableThirdPartyAgents: availableThirdPartyAgents, settings: input.settings)
        let local = publisher.cachedDeviceLedger
        let peers = publisher.cachedOtherLedgers
        let bundle = await Task.detached(priority: .utility) {
            GitHubCardAggregator.buildBundle(existingDeviceRecords: local, otherDeviceLedgers: peers, input: input,
                                              options: options, includePublicJSONL: false)
        }.value
        let count = bundle.profileFiles.filter { file in
            guard let image = NSImage(data: Data(file.contents.utf8)) else { return false }
            return image.isValid && image.size.width > 0 && image.size.height > 0
        }.count
        let distinct = bundle.statsLightSVG != bundle.statsDarkSVG && bundle.dailyLightSVG != bundle.dailyDarkSVG
        let line = "Fill · 主页卡片 · 本机渲染 \(count)/4 · 深浅独立 \(distinct ? "是" : "否") · "
            + "本次未连接 Git · \(publisher.scheduleNeedsReview ? "旧计划待确认" : "定时发布暂停")\n"
        try? FileHandle.standardOutput.write(contentsOf: Data(line.utf8))
    }
}
#endif
