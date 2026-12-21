#if os(macOS)
import AppKit
import Observation
import SwiftUI
import FillCore

/// Signal bus for cross-tab jump requests into CodexDashboard without recreating its hosting controller.
@MainActor
@Observable
final class CodexDashboardSignals {
    var focusRequest = 0
    var alertsRequest = 0
    var trendsRequest = 0
}

/// Stable reference bundle of app-wide @Observable stores injected once into each isolated page host.
@MainActor
struct MacPageEnvironmentBundle {
    let store: AppStore
    let notifications: NotificationService
    let cloud: CloudSyncService
    let folderSync: FolderSyncService
    let exchangeRates: ExchangeRateStore
    let backupCenter: BackupCenterStore
    let updateService: AppUpdateService
    let codexMonitor: CodexMonitorStore
    let antigravityMonitor: AntigravityMonitorStore
    let claudeCodeMonitor: ClaudeCodeMonitorStore
    let geminiCLIMonitor: GeminiCLIMonitorStore
    let cursorMonitor: CursorMonitorStore
    let agentBridge: AgentBridgeMonitorStore
    let thirdPartyPricing: ThirdPartyAgentPricingStore
    let customPlugins: CustomAgentPluginStore
    let telemetryHub: TelemetryHub
    let quotaAlerts: CodexQuotaAlertStore
    let quotaResetReminders: CodexQuotaResetReminderStore
    let quotaAutoResume: QuotaAutoResumeStore
    let quotaHistory: CodexQuotaHistoryStore
    let quotaWasteGuard: CodexQuotaWasteGuardStore
    let remoteSentinel: RemoteSentinelStore
    let automationHooks: TaskAutomationHookStore
    let approvalReminders: CodexApprovalReminderStore
    let directAPIBalances: DirectAPIBalanceStore
    let agentVisibility: AgentVisibilityPreferences
    let menuBarPreferences: CodexMenuBarPreferences
    let islandPreferences: DynamicIslandPreferences
    let githubCard: GitHubCardPublisherStore
    let heatmapCache: ActivityHeatmapCache
    let dataAudit: DataTransparencyAuditStore
    let multiAccount: MultiAccountStore
}

/// Shared dependencies for the AppKit page roots and native detail pages.
struct MacPageEnvironment: ViewModifier {
    let env: MacPageEnvironmentBundle
    @AppStorage("appearance") private var appearance = "system"

    func body(content: Content) -> some View {
        content
            .background(Color.clear)
            // A blanket tint turns every neutral glass button blue in a key window.
            // Apply the accent only to primary actions, status and links.
            .tint(nil as Color?)
            .preferredColorScheme(appearance == "light" ? .light : appearance == "dark" ? .dark : nil)
            .environment(env.store)
            .environment(env.notifications)
            .environment(env.cloud)
            .environment(env.folderSync)
            .environment(env.exchangeRates)
            .environment(env.backupCenter)
            .environment(env.updateService)
            .environment(env.codexMonitor)
            .environment(env.antigravityMonitor)
            .environment(env.claudeCodeMonitor)
            .environment(env.geminiCLIMonitor)
            .environment(env.cursorMonitor)
            .environment(env.agentBridge)
            .environment(env.thirdPartyPricing)
            .environment(env.customPlugins)
            .environment(env.telemetryHub)
            .environment(env.quotaAlerts)
            .environment(env.quotaResetReminders)
            .environment(env.quotaAutoResume)
            .environment(env.quotaHistory)
            .environment(env.quotaWasteGuard)
            .environment(env.remoteSentinel)
            .environment(env.automationHooks)
            .environment(env.approvalReminders)
            .environment(env.directAPIBalances)
            .environment(env.agentVisibility)
            .environment(env.menuBarPreferences)
            .environment(env.islandPreferences)
            .environment(env.githubCard)
            .environment(env.heatmapCache)
            .environment(env.dataAudit)
            .environment(env.multiAccount)
    }
}
#endif
