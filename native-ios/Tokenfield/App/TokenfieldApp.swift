import SwiftUI
import TokenfieldCore

/// One process only. Verify the installed app against local files without
/// changing any of the user's approvals or persistent sync preferences.
enum TokenfieldLaunch {
    static let localReview = ProcessInfo.processInfo.arguments.contains("--local-review")
}

#if os(macOS)
import AppKit
import QuartzCore

@MainActor
private final class BackgroundMaintenanceCoordinator {
    private var periodicTask: Task<Void, Never>?
    private var wakeTask: Task<Void, Never>?
    private var wakeObserver: NSObjectProtocol?
    private var isStarted = false
    private var inFlight = false
    private var cycleHandler: (@MainActor () async -> Void)?

    func configure(cycleHandler: @escaping @MainActor () async -> Void) {
        self.cycleHandler = cycleHandler
    }

    func start() {
        guard !isStarted else { return }
        isStarted = true

        // Listen on NSWorkspace.shared.notificationCenter (not NotificationCenter.default) for system wake events.
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.scheduleWakeCheck()
            }
        }

        periodicTask = Task { @MainActor [weak self] in
            // Allow initial monitor restore() to warm up before first GitHub card check.
            do { try await Task.sleep(for: .seconds(5)) } catch { return }
            while !Task.isCancelled {
                await self?.runCycle()
                do { try await Task.sleep(for: .seconds(60)) } catch { break }
            }
        }
    }

    func triggerSoon() {
        Task { @MainActor [weak self] in
            await self?.runCycle()
        }
    }

    private func scheduleWakeCheck() {
        wakeTask?.cancel()
        wakeTask = Task { @MainActor [weak self] in
            // Wait 15s after wake for Wi-Fi / proxy / git credentials to settle.
            do { try await Task.sleep(for: .seconds(15)) } catch { return }
            await self?.runCycle()
        }
    }

    private func runCycle() async {
        guard !inFlight, let handler = cycleHandler else { return }
        inFlight = true
        defer { inFlight = false }
        await handler()
    }

    func stop() {
        isStarted = false
        periodicTask?.cancel()
        periodicTask = nil
        wakeTask?.cancel()
        wakeTask = nil
        if let observer = wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(observer)
            wakeObserver = nil
        }
    }
}

@MainActor
private final class TokenfieldApplicationDelegate: NSObject, NSApplicationDelegate {
    private weak var connectedMonitor: CodexMonitorStore?
    private weak var connectedAntigravity: AntigravityMonitorStore?
    private weak var connectedClaudeCode: ClaudeCodeMonitorStore?
    private var liveCapsule: LiveIslandStatusItemController?
    private let quickSwitcher = QuickSwitcherPanelController()
    private let backgroundMaintenance = BackgroundMaintenanceCoordinator()
    #if TOKENFIELD_MAC_LIVE_ACTIVITY
    // The type itself is unavailable before 27.3; stored properties cannot be availability-gated.
    private var liveActivityStorage: AnyObject?
    @available(macOS 27.3, *)
    private var liveActivity: CodexLiveActivityController? {
        liveActivityStorage as? CodexLiveActivityController
    }
    private var finishingForTermination = false
    #endif

    static var pendingBootstrap: ((TokenfieldApplicationDelegate) -> Void)?

    private var onEnsureMainWindow: (() -> Void)?
    private var isBackgroundOnlyLaunch = false
    private var hasBootstrappedMonitors = false
    private var deferredBootstrap: (() -> Void)?

    func setMainWindowOpener(_ opener: @escaping () -> Void) {
        onEnsureMainWindow = opener
    }

    func registerBootstrap(_ action: @escaping () -> Void) {
        deferredBootstrap = action
        if !hasBootstrappedMonitors {
            action()
        }
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        isBackgroundOnlyLaunch = MacLaunchAndDockManager.isSilentBackgroundLaunch()
        MacLaunchAndDockManager.shared.startDynamicDockPolicyMonitoring()
        Self.pendingBootstrap?(self)
        if !hasBootstrappedMonitors {
            deferredBootstrap?()
        }
        if isBackgroundOnlyLaunch {
            hideInitialMainWindowsForBackgroundLaunch()
            DispatchQueue.main.async { [weak self] in
                self?.hideInitialMainWindowsForBackgroundLaunch()
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { [weak self] in
                guard let self, self.isBackgroundOnlyLaunch else { return }
                self.hideInitialMainWindowsForBackgroundLaunch()
            }
        }
    }

    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool {
        bringMainWindowToFront()
        return false
    }

    private func hideInitialMainWindowsForBackgroundLaunch() {
        for window in NSApp.windows where window.canBecomeMain && !window.isSheet && !(window is NSPanel) {
            window.orderOut(nil)
        }
    }

    private func bringMainWindowToFront() {
        isBackgroundOnlyLaunch = false
        MacLaunchAndDockManager.shared.ensureRegularPolicyForVisibleWindow()
        NSApp.activate(ignoringOtherApps: true)
        if let mainWin = NSApp.windows.first(where: { $0.canBecomeMain && !$0.isSheet && !($0 is NSPanel) }) {
            if mainWin.isMiniaturized { mainWin.deminiaturize(nil) }
            mainWin.makeKeyAndOrderFront(nil)
        } else {
            onEnsureMainWindow?()
            DispatchQueue.main.async {
                NSApp.activate(ignoringOtherApps: true)
                if let mainWin = NSApp.windows.first(where: { $0.canBecomeMain && !$0.isSheet && !($0 is NSPanel) }) {
                    mainWin.makeKeyAndOrderFront(nil)
                }
            }
        }
    }

    func connectLiveMonitors(
        store: AppStore,
        exchangeRates: ExchangeRateStore,
        githubCard: GitHubCardPublisherStore,
        quotaHistory: CodexQuotaHistoryStore,
        directAPIBalances: DirectAPIBalanceStore,
        codex monitor: CodexMonitorStore,
        antigravity: AntigravityMonitorStore,
        claudeCode: ClaudeCodeMonitorStore,
        geminiCLI: GeminiCLIMonitorStore,
        cursorMonitor: CursorMonitorStore,
        agentBridge: AgentBridgeMonitorStore,
        thirdPartyPricing: ThirdPartyAgentPricingStore,
        telemetryHub: TelemetryHub,
        wasteGuard: CodexQuotaWasteGuardStore,
        remoteSentinel: RemoteSentinelStore,
        automationHooks: TaskAutomationHookStore,
        agentVisibility: AgentVisibilityPreferences,
        folderSync: FolderSyncService,
        statusBar: CodexStatusBarController,
        navigation: CodexNotificationNavigation,
        islandPreferences: DynamicIslandPreferences,
        multiAccount: MultiAccountStore,
        quotaMonitorChanged: @escaping @MainActor () -> Void,
        publishCrossDeviceDigest: @escaping @MainActor () -> Void
    ) {
        guard connectedMonitor !== monitor || connectedAntigravity !== antigravity || connectedClaudeCode !== claudeCode else { return }
        hasBootstrappedMonitors = true
        connectedMonitor = monitor
        connectedAntigravity = antigravity
        connectedClaudeCode = claudeCode

        statusBar.onEnsureMainWindow = { [weak self] in
            self?.bringMainWindowToFront()
        }

        if liveCapsule == nil {
            let capsule = LiveIslandStatusItemController(
                onOpenDashboard: { [weak self] in
                    self?.bringMainWindowToFront()
                    navigation.openQuota()
                },
                onOpenSettings: { [weak self] in
                    self?.bringMainWindowToFront()
                    navigation.openSettings()
                },
                onRequestRefresh: { [weak monitor, weak antigravity, weak claudeCode, weak geminiCLI, weak cursorMonitor, weak agentBridge] in
                    let codexRef = monitor
                    let agyRef = antigravity
                    let claudeRef = claudeCode
                    let geminiRef = geminiCLI
                    let cursorRef = cursorMonitor
                    let bridgeRef = agentBridge
                    Task {
                        async let agy: Void = agyRef?.refresh() ?? ()
                        async let claude: Void = claudeRef?.refresh() ?? ()
                        async let gemini: Void = geminiRef?.refresh() ?? ()
                        async let cursor: Void = cursorRef?.refresh() ?? ()
                        async let bridge: Void = bridgeRef?.refresh() ?? ()
                        async let codexLogs: Void = codexRef?.refresh() ?? ()
                        await codexRef?.refreshAccountQuota(force: true)
                        _ = await (agy, claude, gemini, cursor, bridge, codexLogs)
                    }
                },
                onQuitApp: {
                    NSApp.terminate(nil)
                },
                onSwitchAccount: { [weak multiAccount] provider, targetID in
                    if ModuleLibrary.shared.accounts { multiAccount?.requestSwitch(provider: provider, to: targetID) }
                },
                publishStatus: { [weak islandPreferences] active, text in
                    guard let islandPreferences,
                          islandPreferences.mode == .menuBarCapsule || islandPreferences.mode == .menuBarOnTask else { return }
                    if islandPreferences.isNativeActive != active { islandPreferences.isNativeActive = active }
                    if !islandPreferences.areSystemActivitiesEnabled { islandPreferences.areSystemActivitiesEnabled = true }
                    if islandPreferences.statusText != text { islandPreferences.statusText = text }
                }
            )
            capsule.setMode(ModuleLibrary.shared.activity ? islandPreferences.mode : .disabled, autoHideWhenIdle: islandPreferences.autoHideWhenIdle)
            liveCapsule = capsule
        }

        #if TOKENFIELD_MAC_LIVE_ACTIVITY
        if #available(macOS 27.3, *), liveActivity == nil {
            let controller = CodexLiveActivityController(
                publishActive: { [weak statusBar] active in
                    statusBar?.setSystemActivityActive(active)
                },
                publishStatus: { [weak islandPreferences] active, enabled, text in
                    guard let islandPreferences, islandPreferences.mode == .systemLiveActivity else { return }
                    islandPreferences.isNativeActive = active
                    islandPreferences.areSystemActivitiesEnabled = enabled
                    islandPreferences.statusText = text
                }
            )
            controller.setMode(ModuleLibrary.shared.activity ? islandPreferences.mode : .disabled)
            liveActivityStorage = controller
        }
        #endif

        islandPreferences.onPreview = { [weak self, weak islandPreferences] in
            guard ModuleLibrary.shared.activity, let self, let mode = islandPreferences?.mode else { return }
            switch mode {
            case .menuBarCapsule, .menuBarOnTask:
                self.liveCapsule?.triggerPreview()
            case .systemLiveActivity:
                #if TOKENFIELD_MAC_LIVE_ACTIVITY
                if #available(macOS 27.3, *) {
                    self.liveActivity?.triggerPreview()
                }
                #endif
            case .disabled:
                islandPreferences?.isNativeActive = false
                islandPreferences?.statusText = "请先选择一个灵动胶囊或实时活动模式"
            }
        }

        let syncAll: @MainActor () -> Void = { [weak self, weak statusBar, weak store, weak monitor, weak antigravity, weak claudeCode, weak geminiCLI, weak cursorMonitor, weak agentBridge, weak thirdPartyPricing, weak telemetryHub, weak wasteGuard, weak remoteSentinel, weak automationHooks, weak agentVisibility, weak folderSync, weak islandPreferences, weak multiAccount] in
            guard let monitor else { return }
            let now = Date()
            let showCodex = agentVisibility?.isEnabled(.codex) ?? true
            let showAgy = agentVisibility?.isEnabled(.antigravity) ?? true
            let showClaude = agentVisibility?.isEnabled(.claudeCode) ?? true
            let showGemini = agentVisibility?.isEnabled(.geminiCLI) ?? true
            let showCursor = agentVisibility?.isEnabled(.cursor) ?? true

            let codexSnap = showCodex ? monitor.snapshot : nil
            let codexHealthy = showCodex && monitor.hasHealthyLog
            let codexUsage = showCodex ? monitor.accountUsage : SharedUsageSummary()
            let agySnap = showAgy ? antigravity?.snapshot : nil
            let agyHealthy = showAgy && (antigravity?.hasHealthyLog == true)
            let boundary = multiAccount?.latestSwitch(.antigravity)
            if antigravity?.accountChangedAt != boundary { antigravity?.accountChangedAt = boundary }
            let report = showAgy ? antigravity?.report(at: now) : nil
            let poolQuota = agyHealthy ? report.map { AntigravityLiveQuota(report: $0, now: now) } : nil
            monitor.billing.updateContext(antigravity: poolQuota,
                scope: multiAccount?.activeAccount(for: .antigravity)?.id ?? "local",
                showCodex: showCodex, settings: store?.settings ?? .init(), now: now)
            folderSync?.setUsingCodexAPI(monitor.billing.route != nil)
            let apiSpend = showCodex ? monitor.billing.spend : nil
            let notices = monitor.billing.notices
            NotificationService.current?.updateUsageNotifications(notices)
            let claudeSnap = showClaude ? claudeCode?.snapshot : nil
            let claudeHealthy = showClaude && (claudeCode?.hasHealthyLog == true)
            let geminiSnap = showGemini ? geminiCLI?.snapshot : nil
            let geminiHealthy = showGemini && (geminiCLI?.hasHealthyLog == true)
            let cursorSnap = showCursor ? cursorMonitor?.snapshot : nil
            let cursorHealthy = showCursor && (cursorMonitor?.hasHealthyLog == true)
            let thirdPartyReports = (agentBridge?.reports ?? [])
                .filter { agentVisibility?.isEnabled($0.source) ?? true }
                .map { report -> AgentBridgeReport in
                    guard let customName = agentVisibility?.displayName(for: report.source) else { return report }
                    return report.withDisplayName(customName)
                }

            let activity = ModuleLibrary.shared.activity
            statusBar?.update(
                monitorsActivity: activity,
                snapshot: activity ? codexSnap : nil,
                connected: activity && codexHealthy,
                apiSpend: apiSpend, notices: notices,
                accountUsage: activity ? codexUsage : .init(),
                antigravitySnapshot: activity ? agySnap : nil,
                antigravityConnected: activity && agyHealthy,
                antigravityReport: activity ? report : nil,
                claudeCodeSnapshot: activity ? claudeSnap : nil,
                claudeCodeConnected: activity && claudeHealthy
            )
            let progress = telemetryHub?.update(
                codexSnapshot: codexSnap,
                codexConnected: codexHealthy,
                antigravitySnapshot: agySnap,
                antigravityConnected: agyHealthy,
                claudeCodeSnapshot: claudeSnap,
                claudeCodeConnected: claudeHealthy,
                geminiCLISnapshot: geminiSnap,
                geminiCLIConnected: geminiHealthy,
                cursorSnapshot: cursorSnap,
                cursorConnected: cursorHealthy,
                thirdPartyReports: thirdPartyReports,
                accountUsage: codexUsage,
                now: now
            ) ?? DevLiveProgressSnapshot.make(
                codexSnapshot: codexSnap,
                codexConnected: codexHealthy,
                antigravitySnapshot: agySnap,
                antigravityConnected: agyHealthy,
                claudeCodeSnapshot: claudeSnap,
                claudeCodeConnected: claudeHealthy,
                geminiCLISnapshot: geminiSnap,
                geminiCLIConnected: geminiHealthy,
                cursorSnapshot: cursorSnap,
                cursorConnected: cursorHealthy,
                thirdPartySessions: thirdPartyReports.flatMap(\.sessions),
                accountUsage: codexUsage,
                now: now
            )
            let level = QuotaLevel.select(summary: progress.statusSummary, usingAPI: monitor.billing.route != nil,
                                          report: report, active: progress.activeSources, now: now)
            telemetryHub?.showLevel(ModuleLibrary.shared.needsQuotas ? level : nil)
            if showCodex && ModuleLibrary.shared.activity {
                wasteGuard?.evaluate(summary: progress.statusSummary)
            }
            remoteSentinel?.evaluate(
                codexSnapshot: codexSnap,
                antigravitySnapshot: agySnap,
                claudeCodeSnapshot: claudeSnap,
                statusSummary: progress.statusSummary,
                activityEnabled: ModuleLibrary.shared.activity && !TokenfieldLaunch.localReview,
                now: now
            )
            automationHooks?.evaluate(
                codexSnapshot: codexSnap,
                antigravitySnapshot: agySnap,
                claudeCodeSnapshot: claudeSnap,
                statusSummary: progress.statusSummary,
                activityEnabled: ModuleLibrary.shared.activity && !TokenfieldLaunch.localReview,
                now: now
            )
            let connectedLabel = telemetryHub?.connectedSourcesLabel ?? ""

            let thirdPartyTodaySpendLabels: [String: String] = {
                guard let store, let thirdPartyPricing else { return [:] }
                var map: [String: String] = [:]
                for report in thirdPartyReports {
                    guard let today = report.usage(for: now),
                          let resolved = thirdPartyPricing.resolveDayCost(
                            usage: today,
                            report: report,
                            catalog: store.catalog,
                            settings: store.settings
                          ) else { continue }
                    map[report.id] = AgentBridgeUsageLabels.formattedCost(resolved, settings: store.settings)
                }
                return map
            }()

            let currentMode: DynamicIslandPreferences.Mode = ModuleLibrary.shared.activity ? (islandPreferences?.mode ?? .menuBarCapsule) : .disabled
            statusBar?.setLiveCapsuleActive(currentMode == .menuBarCapsule || currentMode == .menuBarOnTask)
            self?.liveCapsule?.setMode(currentMode, autoHideWhenIdle: islandPreferences?.autoHideWhenIdle ?? true)
            let multiAccountGroups: [LiveIslandStatusItemController.MultiAccountGroup] = {
                guard ModuleLibrary.shared.accounts, let multiAccount else { return [] }
                return ManagedAccountProvider.allCases.compactMap { provider in
                    let resolved = multiAccount.resolvedAccounts(for: provider, now: now)
                    guard resolved.count >= 2 else { return nil }
                    let canSwitch = multiAccount.preferences.helperEnabled && multiAccount.isHelperConnected && (
                        provider == .codex
                            ? multiAccount.preferences.allowCodexQuickSwitch
                            : multiAccount.preferences.allowAntigravityGuidedSwitch
                    )
                    return .init(
                        provider: provider,
                        accounts: resolved,
                        recommendation: multiAccount.recommendation(for: provider, now: now),
                        canQuickSwitch: canSwitch,
                        isSwitching: multiAccount.isSwitching
                    )
                }
            }()
            let urgentSwitchHint = ModuleLibrary.shared.accounts ? multiAccount?.urgentMenuBarHint(now: now) : nil

            self?.liveCapsule?.update(
                level: level,
                progress: progress,
                codexSnapshot: codexSnap,
                codexConnected: codexHealthy,
                antigravitySnapshot: agySnap,
                antigravityConnected: agyHealthy,
                antigravityReport: report,
                claudeCodeSnapshot: claudeSnap,
                claudeCodeConnected: claudeHealthy,
                geminiCLISnapshot: geminiSnap,
                geminiCLIConnected: geminiHealthy,
                cursorSnapshot: cursorSnap,
                cursorConnected: cursorHealthy,
                thirdPartyReports: thirdPartyReports,
                thirdPartyTodaySpendLabels: thirdPartyTodaySpendLabels,
                apiSpend: apiSpend, notices: notices,
                apiBudgetSummary: folderSync?.sharedUsage.budget,
                multiAccountGroups: multiAccountGroups,
                urgentSwitchHint: urgentSwitchHint,
                connectedSources: connectedLabel,
                enabledSources: agentVisibility?.enabledSources ?? DevTaskSource.allCases,
                shortTagResolver: { [weak agentVisibility] source in
                    agentVisibility?.shortTag(for: source) ?? AgentVisibilityPreferences.defaultShortTag(for: source)
                }
            )

            #if TOKENFIELD_MAC_LIVE_ACTIVITY
            if #available(macOS 27.3, *) {
                self?.liveActivity?.setMode(currentMode)
                self?.liveActivity?.update(progress: progress, connectedSources: connectedLabel)
            } else if currentMode == .systemLiveActivity {
                islandPreferences?.isNativeActive = false
                islandPreferences?.statusText = "当前 macOS 版本不支持系统原生实时活动（需要 macOS 27.3+）"
            }
            #else
            if currentMode == .systemLiveActivity {
                islandPreferences?.isNativeActive = false
                islandPreferences?.statusText = "当前构建未启用 macOS 27.3 系统实时活动"
            }
            #endif

            if currentMode == .disabled {
                islandPreferences?.isNativeActive = false
                islandPreferences?.areSystemActivitiesEnabled = true
                islandPreferences?.statusText = "已关闭菜单栏灵动胶囊与系统实时活动"
            }
        }

        antigravity.onStatusChange = { quotaMonitorChanged(); syncAll() }
        claudeCode.onStatusChange = syncAll
        geminiCLI.onStatusChange = syncAll
        cursorMonitor.onStatusChange = syncAll
        agentBridge.onStatusChange = syncAll
        thirdPartyPricing.onChange = { syncAll() }
        islandPreferences.onChange = { syncAll() }
        agentVisibility.onChange = { syncAll() }
        let refreshBillingRoute: @MainActor () -> Void = { [weak multiAccount, weak monitor] in
            guard let monitor, let multiAccount else { return }
            guard ModuleLibrary.shared.accounts else {
                monitor.billing.setHelper(nil, subscription: false)
                return
            }
            let localRoot = CodexMonitorStore.userHomeDirectory()?.appendingPathComponent(".codex", isDirectory: true)
            let local = monitor.directory.map { url in
                let root = url.lastPathComponent == "sessions" ? url.deletingLastPathComponent() : url
                return root.standardizedFileURL.path == localRoot?.standardizedFileURL.path
            } ?? true
            let route = local ? multiAccount.activeCodexAPI?.billingRoute : nil
            monitor.billing.setHelper(route, subscription: local && multiAccount.codexSubscriptionConfirmed)
            multiAccount.showAPIUsage = monitor.billing.route != nil
        }
        multiAccount.onChange = { refreshBillingRoute(); syncAll() }
        monitor.onStatusChange = { refreshBillingRoute(); quotaMonitorChanged(); syncAll() }
        refreshBillingRoute()
        multiAccount.onSwitchCompleted = { [weak monitor, weak antigravity] provider in
            Task { @MainActor in
                switch provider {
                case .codex:
                    monitor?.invalidateAccountUsage()
                    await monitor?.refresh()
                    await monitor?.refreshAccountQuota(force: true)
                case .antigravity:
                    await antigravity?.refresh()
                }
            }
        }

        backgroundMaintenance.configure { [weak store, weak exchangeRates, weak githubCard, weak monitor, weak antigravity, weak claudeCode, weak geminiCLI, weak cursorMonitor, weak agentBridge, weak thirdPartyPricing, weak agentVisibility] in
            guard let store, let exchangeRates, let githubCard, let monitor, let antigravity,
                  let claudeCode, let geminiCLI, let cursorMonitor, let agentBridge,
                  let thirdPartyPricing, let agentVisibility else { return }
            if !ProcessInfo.processInfo.arguments.contains("--ui-testing") {
                if ModuleLibrary.shared.spending { monitor.billing.refreshBillIfNeeded() }
                if ModuleLibrary.shared.features.contains("ledger.exchange") {
                    await exchangeRates.refreshAllRatesIfNeeded(apply: store.applyExchangeRateTable)
                }
            }
            publishCrossDeviceDigest()
            guard ModuleLibrary.shared.features.contains("cards.schedule") else { return }
            let source = GitHubCardDataSource(
                store: store, publisher: githubCard, codexMonitor: monitor, antigravityMonitor: antigravity,
                claudeCodeMonitor: claudeCode, geminiCLIMonitor: geminiCLI, cursorMonitor: cursorMonitor,
                agentBridge: agentBridge, thirdPartyPricing: thirdPartyPricing, agentVisibility: agentVisibility
            )
            await githubCard.evaluateDailyAutoPublishIfNeeded(availableThirdPartyAgents: source.availableThirdPartyAgents) {
                source.currentInput
            }
        }
        if !TokenfieldLaunch.localReview && !ProcessInfo.processInfo.arguments.contains("--ui-testing") {
            backgroundMaintenance.start()
        }

        quickSwitcher.configure(
            entriesProvider: { [weak monitor, weak antigravity, weak claudeCode, weak geminiCLI, weak cursorMonitor, weak agentVisibility] in
                let now = Date()
                var items: [QuickSwitcherEntry] = []
                func isActive(_ phase: CodexTaskPhase) -> Bool {
                    [.running, .waitingForApproval, .waitingForInput].contains(phase)
                }
                if agentVisibility?.isEnabled(.antigravity) ?? true {
                    for s in antigravity?.snapshot?.sessions.prefix(6) ?? [] {
                        let p = s.phase(at: now)
                        items.append(.init(id: "agy-\(s.id)", source: .antigravity, title: s.title, phaseLabel: DashboardTaskLabels.phase(p), isActive: isActive(p), lastActivityAt: s.lastActivityAt))
                    }
                }
                if agentVisibility?.isEnabled(.codex) ?? true {
                    for s in monitor?.snapshot?.sessions.prefix(6) ?? [] {
                        let p = s.phase(at: now)
                        items.append(.init(id: "codex-\(s.id)", source: .codex, title: s.title, phaseLabel: DashboardTaskLabels.phase(p), isActive: isActive(p), lastActivityAt: s.lastActivityAt))
                    }
                }
                if agentVisibility?.isEnabled(.claudeCode) ?? true {
                    for s in claudeCode?.snapshot?.sessions.prefix(6) ?? [] {
                        let p = s.phase(at: now)
                        items.append(.init(id: "claude-\(s.id)", source: .claudeCode, title: s.title, phaseLabel: DashboardTaskLabels.phase(p), isActive: isActive(p), lastActivityAt: s.lastActivityAt))
                    }
                }
                if agentVisibility?.isEnabled(.geminiCLI) ?? true {
                    for s in geminiCLI?.snapshot?.sessions.prefix(4) ?? [] {
                        let p = s.phase(at: now)
                        items.append(.init(id: "gemini-\(s.id)", source: .geminiCLI, title: s.title, phaseLabel: DashboardTaskLabels.phase(p), isActive: isActive(p), lastActivityAt: s.lastActivityAt))
                    }
                }
                if agentVisibility?.isEnabled(.cursor) ?? true {
                    for s in cursorMonitor?.snapshot?.sessions.prefix(4) ?? [] {
                        let p = s.phase(at: now)
                        items.append(.init(id: "cursor-\(s.id)", source: .cursor, title: s.title, phaseLabel: DashboardTaskLabels.phase(p), isActive: isActive(p), lastActivityAt: s.lastActivityAt))
                    }
                }
                items.sort { lhs, rhs in
                    if lhs.isActive != rhs.isActive { return lhs.isActive }
                    return (lhs.lastActivityAt ?? .distantPast) > (rhs.lastActivityAt ?? .distantPast)
                }
                return items
            },
            isActivityEnabled: { ModuleLibrary.shared.activity },
            onOpenMainDashboard: {
                NSApp.activate(ignoringOtherApps: true)
                navigation.openQuota()
            }
        )
        syncAll()
    }

    func toggleQuickSwitcher() {
        quickSwitcher.toggle()
    }

    #if TOKENFIELD_MAC_LIVE_ACTIVITY
    func applicationDidBecomeActive(_ notification: Notification) {
        if #available(macOS 27.3, *) { liveActivity?.didBecomeActive() }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        backgroundMaintenance.stop()
        quickSwitcher.teardown()
        liveCapsule?.finish()
        guard #available(macOS 27.3, *), let liveActivity else { return .terminateNow }
        guard !finishingForTermination else { return .terminateLater }
        finishingForTermination = true
        Task {
            await liveActivity.finish()
            sender.reply(toApplicationShouldTerminate: true)
        }
        return .terminateLater
    }
    #else
    func applicationWillTerminate(_ notification: Notification) {
        backgroundMaintenance.stop()
        quickSwitcher.teardown()
        liveCapsule?.finish()
    }
    #endif

    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool {
        Bundle.main.bundleIdentifier == "app.fill.quota.localrun"
    }
}
#endif

@main
struct TokenfieldApp: App {
    @State private var store: AppStore
    @State private var notifications: NotificationService
    @State private var backupCenter: BackupCenterStore
    @State private var cloud = CloudSyncService()
    @State private var folderSync = FolderSyncService()
    @State private var exchangeRates = ExchangeRateStore()
    @State private var agentVisibility = AgentVisibilityPreferences()
    @State private var updateService = AppUpdateService()
    @State private var directAPIBalances = DirectAPIBalanceStore()
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage(AppLocalization.storageKey) private var appLanguage = "system"
    #if os(macOS)
    @Environment(\.openWindow) private var openWindow
    @NSApplicationDelegateAdaptor(TokenfieldApplicationDelegate.self) private var applicationDelegate
    @State private var codexMonitor: CodexMonitorStore
    @State private var antigravityMonitor: AntigravityMonitorStore
    @State private var claudeCodeMonitor: ClaudeCodeMonitorStore
    @State private var geminiCLIMonitor = GeminiCLIMonitorStore()
    @State private var cursorMonitor = CursorMonitorStore()
    @State private var agentBridge = AgentBridgeMonitorStore()
    @State private var thirdPartyPricing = ThirdPartyAgentPricingStore()
    @State private var telemetryHub = TelemetryHub()
    @State private var quotaAlerts: CodexQuotaAlertStore
    @State private var quotaResetReminders: CodexQuotaResetReminderStore
    @State private var quotaAutoResume: QuotaAutoResumeStore
    @State private var quotaMonitorChanged: @MainActor () -> Void = {}
    @State private var quotaWasteGuard: CodexQuotaWasteGuardStore
    @State private var remoteSentinel = RemoteSentinelStore()
    @State private var automationHooks = TaskAutomationHookStore()
    @State private var customPlugins = CustomAgentPluginStore()
    @State private var approvalReminders: CodexApprovalReminderStore
    @State private var quotaHistory: CodexQuotaHistoryStore
    @State private var heatmapCache = ActivityHeatmapCache()
    @State private var codexStatusBar: CodexStatusBarController
    @State private var islandPreferences = DynamicIslandPreferences()
    @State private var githubCard = GitHubCardPublisherStore()
    @State private var dataAudit = DataTransparencyAuditStore()
    @State private var multiAccount: MultiAccountStore
    #endif

    init() {
        let notifications = NotificationService()
        _notifications = State(initialValue: notifications)
        let arguments = ProcessInfo.processInfo.arguments
        let testing = arguments.contains("--ui-testing")
        let directory = URL.applicationSupportDirectory.appendingPathComponent("Tokenfield", isDirectory: true)
        #if os(macOS)
        let alerts = CodexQuotaAlertStore(transport: notifications.quotaTransport())
        let resets = CodexQuotaResetReminderStore(transport: notifications.quotaTransport())
        let resume = QuotaAutoResumeStore(directory: testing ? directory.appendingPathComponent("UI-Test-AutoResume") : directory,
                                        isDisplayAwake: NotificationService.isAnyDisplayAwake,
                                        onManualPrompt: { [weak notifications] job in notifications?.offerManualResume(job) })
        _quotaAutoResume = State(initialValue: resume)
        let multiAccountStore = MultiAccountStore(directory: testing ? directory.appendingPathComponent("UI-Test-MultiAccount") : directory)
        _multiAccount = State(initialValue: multiAccountStore)
        _quotaWasteGuard = State(initialValue: CodexQuotaWasteGuardStore(transport: notifications.quotaTransport()))
        _approvalReminders = State(initialValue: CodexApprovalReminderStore(transport: notifications.quotaTransport()))
        let history = CodexQuotaHistoryStore(transport: notifications.quotaTransport())
        alerts.onSourceReconfirmed = { [weak history, weak resets, weak resume] in
            resume?.setSource(nil, for: .codex)
            await resets?.reconfirmSource()
            if let history, history.currentScope != nil { _ = await history.reconfirmSource() }
        }
        let isolatedQA = ProcessInfo.processInfo.environment["TOKENFIELD_ISOLATED_QA"] == "1"
        let monitor: CodexMonitorStore
        if isolatedQA {
            monitor = CodexMonitorStore()
        } else {
            monitor = CodexMonitorStore(accountUsageReader: { try await DispatchReader().codexUsage() })
        }
        let antigravity = AntigravityMonitorStore()
        let claudeCode = ClaudeCodeMonitorStore()
        let statusBar = CodexStatusBarController(navigation: notifications.codexNavigation)
        statusBar.logoProvider = {
            LiveIslandStatusItemController.menuBarMark(.codex, logo: CodexLogo.menu())
        }
        monitor.onQuotaContextChange = { [weak alerts, weak history] quota, directory, healthy in
            alerts?.updateContext(quota: quota, directory: directory, healthy: healthy)
            history?.updateContext(quota: quota, directory: directory, healthy: healthy)
        }
        statusBar.onRequestRefresh = { [weak monitor] force in
            Task { await monitor?.refreshAccountQuota(force: force) }
        }
        _codexStatusBar = State(initialValue: statusBar)
        _quotaAlerts = State(initialValue: alerts)
        _quotaResetReminders = State(initialValue: resets)
        _quotaHistory = State(initialValue: history)
        _codexMonitor = State(initialValue: monitor)
        _antigravityMonitor = State(initialValue: antigravity)
        _claudeCodeMonitor = State(initialValue: claudeCode)
        #endif
        #if DEBUG && targetEnvironment(simulator)
        if testing, arguments.contains("--quota-layout-fixture"),
           let defaults = UserDefaults(suiteName: "tokenfield-quota-ui-fixture") {
            _folderSync = State(initialValue: FolderSyncService(defaults: defaults))
        }
        #endif
        #if os(macOS)
        let modules = ModuleLibrary.shared
        #endif
        let file = directory.appendingPathComponent(testing ? "ui-tests.json" : "data.json")
        if testing && arguments.contains("--reset-ui-data") { try? FileManager.default.removeItem(at: file) }
        _store = State(initialValue: AppStore(fileURL: file))
        let archives = directory.appendingPathComponent(testing ? "ui-tests.Backups-v1" : "Backups-v1", isDirectory: true)
        _backupCenter = State(initialValue: BackupCenterStore(repository: BackupArchiveRepository(directory: archives)))
        #if os(macOS)
        let gemini = _geminiCLIMonitor.wrappedValue
        let cursor = _cursorMonitor.wrappedValue
        let bridge = _agentBridge.wrappedValue
        let pricingStore = _thirdPartyPricing.wrappedValue
        let hub = _telemetryHub.wrappedValue
        let wasteGuard = _quotaWasteGuard.wrappedValue
        let sentinel = _remoteSentinel.wrappedValue
        let hooks = _automationHooks.wrappedValue
        let visibility = _agentVisibility.wrappedValue
        let sync = _folderSync.wrappedValue
        let rates = _exchangeRates.wrappedValue
        let cardPublisher = _githubCard.wrappedValue
        let directBalances = _directAPIBalances.wrappedValue
        let island = _islandPreferences.wrappedValue
        let approval = _approvalReminders.wrappedValue
        let appStore = _store.wrappedValue
        let publishDigest: @MainActor () -> Void = { [weak appStore, weak monitor, weak history, weak directBalances, weak sync] in
            guard let appStore, let monitor, let history, let directBalances, let sync else { return }
            Self.publishCrossDeviceDigest(
                store: appStore,
                codexMonitor: monitor,
                quotaHistory: history,
                directAPIBalances: directBalances,
                folderSync: sync
            )
        }
        let quotaMonitorChanged: @MainActor () -> Void = { [weak monitor, weak antigravity, weak resume, weak resets, weak notifications, weak appStore, weak multiAccountStore] in
            guard let monitor, let antigravity, let resets, let notifications, let appStore, !testing else { return }
            let now = Date()
            let codexDirectory = monitor.directory
            let defaultCodex = CodexMonitorStore.userHomeDirectory()?.appendingPathComponent(".codex", isDirectory: true)
            let codexUsesLocalAccount = codexDirectory.map { url in
                let root = url.lastPathComponent == "sessions" ? url.deletingLastPathComponent() : url
                return root.standardizedFileURL.path == defaultCodex?.standardizedFileURL.path
            } ?? true
            let codexLog = monitor.hasHealthyLog ? monitor.snapshot?.quota : nil
            let account = codexUsesLocalAccount && !monitor.isExplicitlyDisconnected ? monitor.accountUsage : .init()
            let codex = CodexWorkspaceQuota(report: codexLog, accountUsage: account, now: now)
            if modules.accounts, codexUsesLocalAccount, monitor.billing.route == nil { multiAccountStore?.observeCodexQuota(codex, now: now) }
            resets.updateContext(quota: codexLog, directory: codexDirectory, healthy: monitor.hasHealthyLog,
                                 disconnected: monitor.isExplicitlyDisconnected || monitor.billing.route != nil, accountUsage: account)
            let snapshot = antigravity.hasHealthyLog ? antigravity.snapshot : nil
            let agy = AntigravityLiveQuota(report: antigravity.report(at: now), now: now,
                                          observedSince: multiAccountStore?.latestSwitch(.antigravity))
            if modules.accounts { multiAccountStore?.observeAntigravityQuota(agy, now: now) }
            notifications.updateLiveQuotaSchedules(codex: QuotaUsabilityResolver.resolve(codex.usabilityReadings(at: now), at: now),
                                                    codexReminderOwnsSchedule: resets.ownsLiveResetSchedule,
                                                    antigravity: agy, backup: appStore.backup, now: now)
            if modules.activity, !monitor.isConnecting {
                let directory = monitor.isExplicitlyDisconnected || monitor.billing.route != nil ? nil : (codexDirectory ?? defaultCodex)
                let scope = directory.map { "codex/" + CodexQuotaAlertStore.sourceID(for: $0) }
                resume?.setSource(scope, for: .codex)
                if let scope {
                    let session = monitor.hasHealthyLog ? monitor.snapshot?.sessions.max(by: {
                        ($0.lastActivityAt ?? .distantPast) < ($1.lastActivityAt ?? .distantPast)
                    }) : nil
                    resume?.observe(.codex, scope: scope, readings: codex.usabilityReadings(at: now),
                                    target: .init(sessionID: session?.id, workingDirectory: session?.project))
                }
            }
            if modules.activity, !antigravity.isConnecting {
                let group = antigravity.directory.map { "antigravity/" + CodexQuotaAlertStore.sourceID(for: $0) }
                resume?.setSource(group, for: .antigravity)
                if let group {
                    let armed = resume?.armedScope(for: .antigravity)
                    let pool: AntigravityLiveQuota.Pool?
                    if let armed {
                        pool = agy.pools.first { armed == group + "/" + $0.id }
                    } else {
                        pool = agy.pools.first { $0.id == agy.activePoolID }
                    }
                    let bridgeSession = pool.flatMap { $0.id == agy.activePoolID ? snapshot?.quotaBridge?.currentSession?.conversationId : nil }
                    let session = bridgeSession.flatMap { id in snapshot?.sessions.first { $0.id == id } }
                    let cwd = session?.workspaceName.flatMap { $0.hasPrefix("/") ? $0 : nil }
                    let allPoolsAvailable = agy.pools.count == AntigravityQuotaReport.Family.allCases.count && agy.pools.allSatisfy {
                        QuotaUsabilityResolver.resolve($0.readings.fresh(at: now), at: now).isTrulyUsable
                    }
                    resume?.observe(.antigravity, scope: group + "/" + (pool?.id ?? "pending"),
                                    readings: pool?.readings ?? .init(),
                                    target: .init(sessionID: bridgeSession ?? session?.id, workingDirectory: cwd),
                                    canResume: resume?.hasPinnedSession(for: .antigravity) == true || allPoolsAvailable)
                }
            }
        }
        multiAccountStore.pinnedSnapshot = { [weak monitor] id in
            guard let monitor, monitor.hasHealthyLog, monitor.billing.route == nil,
                  !monitor.isExplicitlyDisconnected, !monitor.isConnecting,
                  let home = CodexMonitorStore.userHomeDirectory(),
                  let directory = monitor.directory else { return nil }
            let root = directory.lastPathComponent == "sessions" ? directory.deletingLastPathComponent() : directory
            guard root.standardizedFileURL.path == home.appendingPathComponent(".codex").standardizedFileURL.path else { return nil }
            return monitor.snapshot?.sessions.first { $0.id == id }
        }
        multiAccountStore.otherCodexWork = { [weak monitor] pinnedID in
            guard let sessions = monitor?.snapshot?.sessions else { return true }
            let now = Date()
            return sessions.contains { session in
                guard session.id != pinnedID else { return false }
                switch session.phase(at: now) {
                case .running, .waitingForInput, .waitingForApproval: return true
                default: return false
                }
            }
        }
        multiAccountStore.canQueueHandoff = { [weak resume] in
            modules.accounts && modules.activity && resume?.canQueueHandoff == true
        }
        multiAccountStore.holdRecovery = { [weak resume] on in resume?.holdCodexRecovery(on) }
        multiAccountStore.queueHandoff = { [weak resume] plan, receipt, account in
            resume?.enqueueHandoff(plan, receipt: receipt, account: account) == true
        }
        _quotaMonitorChanged = State(initialValue: quotaMonitorChanged)
        resets.onCoverageChange = { Task { @MainActor in quotaMonitorChanged() } }
        TokenfieldApplicationDelegate.pendingBootstrap = { delegate in
            delegate.connectLiveMonitors(
                store: appStore,
                exchangeRates: rates,
                githubCard: cardPublisher,
                quotaHistory: history,
                directAPIBalances: directBalances,
                codex: monitor,
                antigravity: antigravity,
                claudeCode: claudeCode,
                geminiCLI: gemini,
                cursorMonitor: cursor,
                agentBridge: bridge,
                thirdPartyPricing: pricingStore,
                telemetryHub: hub,
                wasteGuard: wasteGuard,
                remoteSentinel: sentinel,
                automationHooks: hooks,
                agentVisibility: visibility,
                folderSync: sync,
                statusBar: statusBar,
                navigation: notifications.codexNavigation,
                islandPreferences: island,
                multiAccount: multiAccountStore,
                quotaMonitorChanged: quotaMonitorChanged,
                publishCrossDeviceDigest: publishDigest
            )
            statusBar.startAfterWindow()
            // Local diagnostic for signed installs. Same path as Settings.
            // No permission request, sound, task data, or retained logs.
            if !testing && arguments.contains("--test-notification") {
                Task { @MainActor in
                    await notifications.sendMacQuotaResetTest(silent: true)
                    let result = "Fill · \(notifications.macAlertSummary) · \(notifications.testStatus ?? "未收到回执")\n"
                    try? FileHandle.standardOutput.write(contentsOf: Data(result.utf8))
                }
            }
            if modules.activity { approval.start() }
            if !testing { quotaMonitorChanged() }
        }
        // Start restoring monitors right away so silent background/login launches populate the menu bar capsule
        // even before the main SwiftUI window ever opens.
        if !testing {
            multiAccountStore.onHelperAccessChanged = { [weak modules] allowed in
                modules?.updateHelpers(in: directory, accountAccess: allowed)
            }
        }
        let applyRuntime: @MainActor () -> Void = { [weak modules] in
            guard let modules else { return }
            monitor.billing.setMeterEnabled(modules.spending)
            monitor.setModuleActive(modules.needsQuotas)
            antigravity.setModuleActive(modules.needsQuotas)
            claudeCode.setModuleActive(modules.needsAgents)
            gemini.setModuleActive(modules.needsAgents)
            cursor.setModuleActive(modules.needsAgents)
            bridge.setModuleActive(modules.needsAgents)
            if modules.activity { approval.start() } else { approval.stop() }
            if !testing {
                modules.updateHelpers(in: directory, accountAccess: multiAccountStore.preferences.helperEnabled)
                if modules.accounts { multiAccountStore.start() }
                else { multiAccountStore.stop(); monitor.billing.setHelper(nil, subscription: false) }
                if modules.activity { resume.start() }
                else { multiAccountStore.stopHandoff(); resume.stop() }
                quotaMonitorChanged()
            }
            monitor.onStatusChange?()
            Task { @MainActor in
                async let c: Void = monitor.restore()
                async let a: Void = antigravity.restore()
                async let cl: Void = claudeCode.restore()
                async let g: Void = gemini.restore()
                async let cu: Void = cursor.restore()
                async let b: Void = bridge.restore()
                _ = await (c, a, cl, g, cu, b)
                if TokenfieldLaunch.localReview, ProcessInfo.processInfo.arguments.contains("--verify-antigravity") {
                    Self.writeQuotaCheck(antigravity.report(at: Date()))
                }
                if TokenfieldLaunch.localReview, arguments.contains("--verify-github-cards") {
                    let source = GitHubCardDataSource(
                        store: appStore, publisher: cardPublisher, codexMonitor: monitor, antigravityMonitor: antigravity,
                        claudeCodeMonitor: claudeCode, geminiCLIMonitor: gemini, cursorMonitor: cursor,
                        agentBridge: bridge, thirdPartyPricing: pricingStore, agentVisibility: visibility
                    )
                    await source.verifyLocalRendering()
                }
                await notifications.refresh(backup: appStore.backup)
            }
        }
        modules.runtimeChanged = applyRuntime
        applyRuntime()
        #endif
    }

    var body: some Scene {
        #if os(macOS)
        Window("盏 · Fill", id: "tokenfield-main") {
            #if DEBUG
            if Bundle.main.bundleIdentifier == "app.fill.quota.localrun",
               ProcessInfo.processInfo.environment["TOKENFIELD_PREVIEW_SCREEN"] == "quota-trend" {
                CodexQuotaTrendPreviewHost()
            } else {
                mainWindow
            }
            #else
            mainWindow
            #endif
        }
        .defaultSize(width: 1100, height: 780)
        .commands { DesktopCommands() }
        #else
        WindowGroup(id: "tokenfield-main") {
            mainWindow
        }
        #endif
    }

    private var rootContent: RootView {
        #if os(macOS)
        RootView(
            macEnvironmentBundle: MacPageEnvironmentBundle(
                store: store,
                notifications: notifications,
                cloud: cloud,
                folderSync: folderSync,
                exchangeRates: exchangeRates,
                backupCenter: backupCenter,
                updateService: updateService,
                codexMonitor: codexMonitor,
                antigravityMonitor: antigravityMonitor,
                claudeCodeMonitor: claudeCodeMonitor,
                geminiCLIMonitor: geminiCLIMonitor,
                cursorMonitor: cursorMonitor,
                agentBridge: agentBridge,
                thirdPartyPricing: thirdPartyPricing,
                customPlugins: customPlugins,
                telemetryHub: telemetryHub,
                quotaAlerts: quotaAlerts,
                quotaResetReminders: quotaResetReminders,
                quotaAutoResume: quotaAutoResume,
                quotaHistory: quotaHistory,
                quotaWasteGuard: quotaWasteGuard,
                remoteSentinel: remoteSentinel,
                automationHooks: automationHooks,
                approvalReminders: approvalReminders,
                directAPIBalances: directAPIBalances,
                agentVisibility: agentVisibility,
                menuBarPreferences: codexStatusBar.preferences,
                islandPreferences: islandPreferences,
                githubCard: githubCard,
                heatmapCache: heatmapCache,
                dataAudit: dataAudit,
                multiAccount: multiAccount
            ),
            onOpenQuickSwitcher: { applicationDelegate.toggleQuickSwitcher() }
        )
        #else
        RootView()
        #endif
    }

    private var mainWindow: some View {
            rootContent
                .environment(store)
                .environment(notifications)
                .environment(cloud)
                .environment(folderSync)
                .environment(exchangeRates)
                .environment(backupCenter)
                .environment(agentVisibility)
                .environment(updateService)
                .environment(directAPIBalances)
                #if os(macOS)
                .environment(codexMonitor)
                .environment(antigravityMonitor)
                .environment(claudeCodeMonitor)
                .environment(geminiCLIMonitor)
                .environment(cursorMonitor)
                .environment(agentBridge)
                .environment(thirdPartyPricing)
                .environment(telemetryHub)
                .environment(quotaAlerts)
                .environment(quotaResetReminders)
                .environment(quotaAutoResume)
                .environment(quotaWasteGuard)
                .environment(remoteSentinel)
                .environment(automationHooks)
                .environment(customPlugins)
                .environment(approvalReminders)
                .environment(quotaHistory)
                .environment(heatmapCache)
                .environment(codexStatusBar.preferences)
                .environment(islandPreferences)
                .environment(githubCard)
                .environment(dataAudit)
                .environment(multiAccount)
                .multiAccountSwitchAlert(store: multiAccount)
                .task {
                    applicationDelegate.setMainWindowOpener {
                        openWindow(id: "tokenfield-main")
                    }
                    applicationDelegate.registerBootstrap {
                        applicationDelegate.connectLiveMonitors(
                            store: store,
                            exchangeRates: exchangeRates,
                            githubCard: githubCard,
                            quotaHistory: quotaHistory,
                            directAPIBalances: directAPIBalances,
                            codex: codexMonitor,
                            antigravity: antigravityMonitor,
                            claudeCode: claudeCodeMonitor,
                            geminiCLI: geminiCLIMonitor,
                            cursorMonitor: cursorMonitor,
                            agentBridge: agentBridge,
                            thirdPartyPricing: thirdPartyPricing,
                            telemetryHub: telemetryHub,
                            wasteGuard: quotaWasteGuard,
                            remoteSentinel: remoteSentinel,
                            automationHooks: automationHooks,
                            agentVisibility: agentVisibility,
                            folderSync: folderSync,
                            statusBar: codexStatusBar,
                            navigation: notifications.codexNavigation,
                            islandPreferences: islandPreferences,
                            multiAccount: multiAccount,
                            quotaMonitorChanged: quotaMonitorChanged,
                            publishCrossDeviceDigest: { publishCrossDeviceDigest() }
                        )
                        codexStatusBar.startAfterWindow()
                    }
                }
                .task { if ModuleLibrary.shared.activity { approvalReminders.start() } }
                .task {
                    try? await Task.sleep(for: .seconds(2.5))
                    await dataAudit.runInitialAuditIfNeeded(
                        codex: codexMonitor,
                        antigravity: antigravityMonitor,
                        claudeCode: claudeCodeMonitor,
                        geminiCLI: geminiCLIMonitor,
                        cursor: cursorMonitor,
                        agentBridge: agentBridge,
                        visibility: agentVisibility,
                        helperContext: multiAccount.preferences.auditContext
                    )
                }
                .onChange(of: store.revision) { _, _ in quotaMonitorChanged() }
                .onChange(of: codexMonitor.accountUsage) { _, _ in
                    publishCrossDeviceDigest()
                }
                #endif
                .tint(BrandPalette.control)
                .preferredColorScheme(appearance == "light" ? .light : appearance == "dark" ? .dark : nil)
                .animation(.easeInOut(duration: 0.26), value: BrandThemeStore.shared.tone)
                .animation(.easeInOut(duration: 0.22), value: BrandThemeStore.shared.customHex)
                #if os(macOS)
                .onChange(of: appearance) { _, _ in
                    Self.animateWindowAppearanceCrossfade()
                }
                #endif
    }

    #if os(macOS)
    /// An explicit diagnostic prints only quota values. No raw payload, account
    /// information, project names, or session data is written to the console.
    private static func writeQuotaCheck(_ report: AntigravityQuotaReport) {
        var lines = ["Fill · 本机核验 · 已暂停自动发布、推送外发与同步"]
        for pool in report.pools {
            for kind in AntigravityQuotaReport.Window.allCases {
                let cell = pool[kind]
                let window = kind == .fiveHour ? "5 小时" : "7 天"
                let percent = cell.sample.map { AntigravityQuotaReport.percent($0.remaining) } ?? "未上报"
                let status = cell.issue?.message ?? "有效"
                let read = cell.sample?.observedAt.ISO8601Format() ?? "无"
                let reset = cell.sample?.resetsAt?.ISO8601Format() ?? "未提供"
                lines.append("Fill · \(pool.title) · \(window) · \(status) · 剩余 \(percent) · 读取 \(read) · 重置 \(reset)")
            }
        }
        try? FileHandle.standardOutput.write(contentsOf: Data((lines.joined(separator: "\n") + "\n").utf8))
    }

    private func publishCrossDeviceDigest() {
        Self.publishCrossDeviceDigest(
            store: store,
            codexMonitor: codexMonitor,
            quotaHistory: quotaHistory,
            directAPIBalances: directAPIBalances,
            folderSync: folderSync
        )
    }

    private static func publishCrossDeviceDigest(
        store: AppStore,
        codexMonitor: CodexMonitorStore,
        quotaHistory: CodexQuotaHistoryStore,
        directAPIBalances: DirectAPIBalanceStore,
        folderSync: FolderSyncService
    ) {
        guard !TokenfieldLaunch.localReview else { return }
        let now = Date()
        let defaults = UserDefaults.standard
        let limit = defaults.object(forKey: "api-budget.monthly-limit-cny.v1") as? Double ?? 300
        let entriesJSON = defaults.string(forKey: "api-budget.manual-entries.v1") ?? "[]"
        let manualEntries: [APIBudgetManualEntry] = {
            guard let data = entriesJSON.data(using: .utf8),
                  let decoded = try? JSONDecoder().decode([APIBudgetManualEntry].self, from: data) else { return [] }
            return decoded
        }()

        let snapshot = APIBudgetEngine.analyze(
            accounts: store.accounts,
            manualEntries: manualEntries,
            directBalances: directAPIBalances.allReadingsSorted,
            monthlyLimitCNY: limit,
            settings: store.settings,
            now: now
        )
        let budgetSummary = SharedUsageSummary.BudgetSummary(
            monthlyLimitCNY: snapshot.monthlyLimitCNY,
            monthSpendCNY: snapshot.monthSpendCNY,
            todaySpendCNY: snapshot.todaySpendCNY,
            dailyBurnRateCNY: snapshot.dailyBurnRateCNY,
            projectedMonthEndCNY: snapshot.projectedMonthEndCNY,
            directBalanceTotalCNY: snapshot.totalDirectBalanceCNY,
            providers: snapshot.providers.map {
                .init(name: $0.name, monthSpendCNY: $0.monthSpendCNY, remainingBalanceCNY: $0.remainingBalanceCNY)
            },
            observedAt: now
        )

        let heatmap = QuotaHeatmapEngine.build(
            observations: quotaHistory.observations,
            usages: store.usage,
            weeks: 12,
            now: now
        )
        let heatmapSnapshot = SharedUsageSummary.HeatmapSnapshot(
            weeks: heatmap.weeks,
            activeDaysCount: heatmap.activeDaysCount,
            currentStreakDays: heatmap.currentStreakDays,
            totalCapHits: heatmap.totalCapHits,
            peakHourLabel: heatmap.peakHourLabel,
            levels: heatmap.cells.map(\.level),
            observedAt: now
        )

        let codexSummary = CodexStatusSummary.make(
            snapshot: codexMonitor.snapshot,
            connected: codexMonitor.snapshot != nil || codexMonitor.accountUsage.codex != nil || codexMonitor.accountUsage.codexWeekly != nil,
            accountUsage: codexMonitor.accountUsage,
            now: now
        )
        let codexFive = codexMonitor.billing.route != nil ? nil : codexSummary.fiveHour?.observation ?? folderSync.sharedUsage.codex
        let codexWeek = codexMonitor.billing.route != nil ? nil : codexSummary.weekly?.observation ?? folderSync.sharedUsage.codexWeekly

        let teamDigest: SharedUsageSummary.TeamSummary? = {
            guard defaults.bool(forKey: "features.team-studio.enabled.v1"),
                  let data = try? Data(contentsOf: TeamStudioDashboardView.storageURL),
                  let seats = try? JSONDecoder().decode([TeamMemberSeat].self, from: data),
                  !seats.isEmpty else { return nil }
            let threshold = defaults.object(forKey: "team-studio.idle-threshold-days.v1") as? Int ?? 21
            let teamBudget = defaults.object(forKey: "team-studio.monthly-budget-cny.v1") as? Double ?? 2000
            let report = TeamCostLedgerEngine.analyze(seats: seats, settings: store.settings, idleThresholdDays: threshold, now: now)
            return SharedUsageSummary.TeamSummary(
                memberCount: report.memberCount,
                seatCount: report.seatCount,
                totalMonthlyCNY: report.totalMonthlyCNY,
                monthlyBudgetCNY: teamBudget,
                idleSeatCount: report.idleSeats.count,
                potentialYearlySavingCNY: report.potentialYearlySavingCNY,
                topProjectName: report.projectAllocations.first?.projectName,
                observedAt: now
            )
        }()

        folderSync.publishInsights(budget: budgetSummary, heatmap: heatmapSnapshot, team: teamDigest)
        WidgetSnapshotBridge.write(
            codex: codexFive,
            codexWeekly: codexWeek,
            clearCodex: codexMonitor.billing.route != nil,
            budget: budgetSummary,
            heatmap: heatmapSnapshot
        )
    }

    private static func animateWindowAppearanceCrossfade() {
        guard !NSWorkspace.shared.accessibilityDisplayShouldReduceMotion else { return }
        for window in NSApp.windows where window.isVisible {
            guard let rootView = window.contentView?.superview ?? window.contentView else { continue }
            rootView.wantsLayer = true
            let transition = CATransition()
            transition.type = .fade
            transition.duration = 0.28
            transition.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
            rootView.layer?.add(transition, forKey: "tokenfield.appearanceCrossfade")
        }
    }
    #endif
}

#if DEBUG && os(macOS)
private struct CodexQuotaTrendPreviewHost: View {
    @State private var range = CodexQuotaTrendRange.today
    private var start: Date { Calendar.current.startOfDay(for: Date()) }
    private func at(_ hour: Double) -> Date { start.addingTimeInterval(hour * 3600) }
    private var points: [CodexQuotaObservation] {
        let rows: [(Double, Double, Double)] = [
            (7.65, 100, 12.65), (7.71, 97, 12.651), (7.78, 93, 12.65), (7.99, 85, 12.651),
            (8.06, 78, 12.65), (8.13, 71, 12.65), (8.2, 63, 12.651), (8.37, 52, 12.65),
            (8.44, 48, 12.65), (8.51, 36, 12.65), (8.58, 20, 12.651), (8.65, 2, 12.65),
            (15.2, 100, 20.2), (15.27, 90, 20.201), (15.34, 79, 20.2), (15.41, 74, 20.2),
            (15.48, 58, 20.201), (15.55, 37, 20.2), (15.62, 34, 20.201), (15.69, 26, 20.2),
            (17.5, 98, 22.5), (17.55, 84, 22.501), (17.60, 69, 22.5), (17.68, 41, 22.5)
        ]
        return rows.map { hour, left, reset in
            .init(scopeID: "preview", kind: .primary, reportedAt: at(hour), remainingPercent: left,
                  durationMinutes: 300, resetsAt: at(reset))
        }
    }
    var body: some View {
        ScrollView {
            NativeCard {
                VStack(alignment: .leading, spacing: 16) {
                    SectionHeading(title: "额度周期", subtitle: "查看每段的首末额度，点开可看详细走势。")
                    CohesiveSegmentedBar(items: CodexQuotaTrendRange.allCases.map { .init($0, $0.rawValue) },
                                         selection: $range, expandsHorizontally: true, label: "查看时段")
                        .frame(maxWidth: 230)
                    CodexQuotaTrendChart(observations: points, revision: 1, scopeID: "preview",
                                         kind: .primary, range: range, now: at(18))
                }
            }.padding(24)
        }.frame(minWidth: 480, minHeight: 570).localizedNavigationTitle("额度趋势 · 验收")
    }
}
#endif
