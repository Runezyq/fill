import SwiftUI
import TokenfieldCore
#if os(macOS)
import AppKit
#endif

struct RootView: View {
    @Environment(AppStore.self) private var store
    @Environment(NotificationService.self) private var notifications
    @Environment(CloudSyncService.self) private var cloud
    @Environment(FolderSyncService.self) private var folderSync
    @Environment(ExchangeRateStore.self) private var exchangeRates
    @Environment(BackupCenterStore.self) private var backupCenter
    @Environment(AppUpdateService.self) private var updateService
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(macOS)
    let macEnvironmentBundle: MacPageEnvironmentBundle
    @Environment(CodexMonitorStore.self) private var codexMonitor
    @Environment(AntigravityMonitorStore.self) private var antigravityMonitor
    @Environment(ClaudeCodeMonitorStore.self) private var claudeCodeMonitor
    @Environment(GeminiCLIMonitorStore.self) private var geminiCLIMonitor
    @Environment(CursorMonitorStore.self) private var cursorMonitor
    @Environment(AgentBridgeMonitorStore.self) private var agentBridge
    @Environment(CodexQuotaAlertStore.self) private var quotaAlerts
    @Environment(CodexQuotaResetReminderStore.self) private var quotaResetReminders
    @Environment(CodexQuotaHistoryStore.self) private var quotaHistory
    @Environment(MultiAccountStore.self) private var multiAccount
    var onOpenQuickSwitcher: () -> Void = {}
    @State private var codexSignals = CodexDashboardSignals()
    @State private var workspace = WorkspaceSelection()
    private var tab: Int {
        get { workspace.page }
        nonmutating set { workspace.select(newValue) }
    }
    #else
    @State private var tab = 0
    #endif
    #if os(iOS)
    @State private var showComparison = false
    #endif
    @State private var settingsEditing = SettingsEditSession()
    @State private var newAccount: Account?
    @AppStorage("experience.welcome.completed.v1") private var welcomeCompleted = false
    @AppStorage("experience.onboarding.mac.v1.completed") private var macOnboardingCompleted = false
    @AppStorage("experience.welcome.test.completed.v1") private var testWelcomeCompleted = false
    @AppStorage("features.billing-planning.enabled.v1") private var billingPlanningEnabled = true
    @AppStorage("features.pro-workspace.enabled.v1") private var proWorkspaceEnabled = true
    @AppStorage("features.automation-sentinel.enabled.v1") private var automationSentinelEnabled = true
    @State private var checkedWelcome = false
    @State private var showingWelcome = false
    @State private var addAfterWelcome = false
    #if os(iOS)
    @AppStorage("mobile-usage-reminders") private var mobileUsageReminders = false
    #endif

    var body: some View {
        navigation
        .task { prepareWelcome() }
        #if DEBUG && os(macOS)
        .onAppear {
            if Bundle.main.bundleIdentifier == "app.fill.quota.localrun",
               let raw = ProcessInfo.processInfo.environment["TOKENFIELD_PREVIEW_TAB"],
               let initialTab = Int(raw) {
                navigateTo(initialTab)
            }
        }
        #endif
        .task { await refreshExchangeRate() }
        #if os(macOS)
        .task {
            if codexMonitor.isExplicitlyDisconnected {
                quotaResetReminders.updateContext(quota: nil, directory: nil, healthy: false, disconnected: true)
            }
            async let codexRestore: Void = codexMonitor.restore()
            async let agyRestore: Void = antigravityMonitor.restore()
            async let claudeRestore: Void = claudeCodeMonitor.restore()
            async let geminiRestore: Void = geminiCLIMonitor.restore()
            async let cursorRestore: Void = cursorMonitor.restore()
            _ = await (codexRestore, agyRestore, claudeRestore, geminiRestore, cursorRestore)
            autoImportLocalAccountsIfDetected()
            await quotaResetReminders.refresh()
        }
        .onChange(of: codexMonitor.hasHealthyLog) { _, _ in autoImportLocalAccountsIfDetected() }
        .onChange(of: antigravityMonitor.hasHealthyLog) { _, _ in autoImportLocalAccountsIfDetected() }
        .onChange(of: claudeCodeMonitor.hasHealthyLog) { _, _ in autoImportLocalAccountsIfDetected() }
        .onChange(of: codexMonitor.accountUsage.codex?.observedAt) { _, _ in autoImportLocalAccountsIfDetected() }
        .task {
            if notifications.codexNavigation.hasPendingRequest { openCodexQuota() }
        }
        .onChange(of: notifications.codexNavigation.revision) { _, _ in openCodexQuota() }
        #endif
        #if os(iOS)
        #if DEBUG && targetEnvironment(simulator)
        .task {
            let arguments = ProcessInfo.processInfo.arguments
            guard arguments.contains("--ui-testing") else { return }
            if arguments.contains("--schedule-quota-test-notification") {
                await notifications.scheduleMobileQuotaTestNotification()
            }
            if arguments.contains("--quota-layout-fixture") { await connectQuotaLayoutFixture() }
        }
        #endif
        .onChange(of: notifications.mobileUsageNavigation, initial: true) { _, request in
            if request > 0 { tab = 4 }
        }
        .onChange(of: folderSync.sharedUsage) { _, usage in
            Task { await notifications.refreshMobileUsage(usage, enabled: mobileUsageReminders) }
        }
        .onChange(of: folderSync.folderName) { old, new in
            if old != new && new == nil {
                Task { await notifications.refreshMobileUsage(.init(), enabled: false) }
            }
        }
        #endif
        .sheet(isPresented: $showingWelcome, onDismiss: {
            rememberWelcomeDismissal()
            if addAfterWelcome {
                addAfterWelcome = false
                newAccount = .blank(catalog: store.catalog)
            }
        }) {
            WelcomeView(onAddAccount: { finishWelcome(addAccount: true) }, onDismiss: { finishWelcome(addAccount: false) })
        }
        .sheet(item: $newAccount) { AccountEditor(account: $0) }
        .task {
            guard !TokenfieldLaunch.localReview else { return }
            if CloudSyncService.signedForCloudKit && folderSync.folderName == nil { await cloud.start(store: store) }
            else { await folderSync.start(store: store) }
        }
        .task { await backupCenter.start(store: store) }
        .task(id: store.revision) { await notifications.refresh(backup: store.backup) }
        .onChange(of: store.revision) { _, _ in
            if !TokenfieldLaunch.localReview {
                Task { await cloud.localDataChanged(store: store) }
                Task { await folderSync.sync(store: store) }
            }
            Task { await backupCenter.observe(store: store) }
        }
        .onChange(of: backupCenter.lastRestoreRevision) { _, revision in
            if revision != nil { settingsEditing.acceptReplacement(store.settings) }
        }
        .onChange(of: scenePhase) { _, phase in
            #if os(macOS)
            codexMonitor.setForeground(phase == .active)
            antigravityMonitor.setForeground(phase == .active)
            claudeCodeMonitor.setForeground(phase == .active)
            geminiCLIMonitor.setForeground(phase == .active)
            cursorMonitor.setForeground(phase == .active)
            agentBridge.setForeground(phase == .active)
            #endif
            if phase == .active {
                prepareWelcome()
                Task { await refreshExchangeRate() }
                Task {
                    await notifications.refresh(backup: store.backup)
                    #if os(macOS)
                    await quotaAlerts.refresh()
                    await quotaResetReminders.refresh()
                    await quotaHistory.refresh()
                    #endif
                    if !TokenfieldLaunch.localReview {
                        await cloud.syncNow(store: store)
                        await folderSync.sync(store: store)
                    }
                    #if os(iOS)
                    if folderSync.folderName != nil {
                        await notifications.refreshMobileUsage(folderSync.sharedUsage, enabled: mobileUsageReminders)
                    }
                    #endif
                    await backupCenter.refresh()
                }
            }
        }
        #if os(macOS)
        .onChange(of: ModuleLibrary.shared.enabled) { _, _ in
            workspace.restrict(to: Set(allowedMacTabs))
            Task { await refreshExchangeRate() }
        }
        #endif
        .onChange(of: billingPlanningEnabled) { _, enabled in
            if !enabled && (tab == 1 || tab == 2) {
                tab = 0
            }
        }
        .onChange(of: proWorkspaceEnabled) { _, enabled in
            if !enabled && tab == 5 {
                tab = 0
            }
        }
        .alert("需要处理", isPresented: Binding(get: { store.errorMessage != nil }, set: { if !$0 { store.errorMessage = nil } })) {
            Button("知道了", role: .cancel) { store.errorMessage = nil }
        } message: { Text(store.errorMessage ?? "") }
    }

    @ViewBuilder private var navigation: some View {
        #if os(macOS)
        NavigationSplitView {
            Sidebar(selection: workspace, showLedger: billingPlanningEnabled,
                    navigate: navigateTo, search: onOpenQuickSwitcher)
                .navigationSplitViewColumnWidth(min: 172, ideal: 184, max: 222)
        } detail: {
            MacPageStack(
                selection: workspace,
                allowedPages: Set(allowedMacTabs),
                reduceMotion: reduceMotion,
                onJumpToTab: { target in navigateTo(target) },
                pageBuilder: { pageID in AnyView(macPage(pageID).modifier(MacPageEnvironment(env: macEnvironmentBundle))) },
                detailBuilder: { route in AnyView(macDetailDestination(route).modifier(MacPageEnvironment(env: macEnvironmentBundle))) }
            )
            .background { ContinuumCanvasBackdrop(usesMaterial: false) }
            .modifier(TransparentWindowToolbarModifier())
            .tint(BrandPalette.accent)
        }
        .modifier(WorkspaceTitle(selection: workspace))
        .navigationSplitViewStyle(.balanced)
        .background { MainWindowConfiguration().frame(width: 0, height: 0).accessibilityHidden(true) }
        .focusedSceneValue(\.navigateDestination, { navigateTo($0) })
        .focusedSceneValue(\.newAccountAction, billingPlanningEnabled ? { newAccount = .blank(catalog: store.catalog) } : nil)
        .focusedSceneValue(\.openQuickSwitcherAction, onOpenQuickSwitcher)
        .focusedSceneValue(\.refreshAllAgentsAction, {
            Task {
                async let c: Void = codexMonitor.refresh()
                async let a: Void = antigravityMonitor.refresh()
                async let cl: Void = claudeCodeMonitor.refresh()
                async let g: Void = geminiCLIMonitor.refresh()
                async let cu: Void = cursorMonitor.refresh()
                async let ab: Void = agentBridge.refresh()
                await codexMonitor.refreshAccountQuota(force: true)
                _ = await (c, a, cl, g, cu, ab)
            }
        })
        .focusedSceneValue(\.openAboutAction, {
            navigateTo(3)
            workspace.path.routes = [.about]
        })
        .focusedSceneValue(\.openGuideAction, {
            navigateTo(3)
            workspace.path.routes = [.gettingStartedGuide]
        })
        .focusedSceneValue(\.checkUpdatesAction, {
            navigateTo(3)
            Task { await updateService.checkNow() }
        })
        #else
        TabView(selection: $tab) {
            NavigationStack {
                HomeView(onShowReport: { showComparison = false; tab = 1 }, onShowCompare: { showComparison = true; tab = 1 }, onShowSettings: { tab = 3 }, onShowCodex: { tab = 4 })
            }
                .tabItem { Label("概览", systemImage: "square.grid.2x2") }.tag(0)
            NavigationStack { MobileQuotaView(onShowSettings: { tab = 3 }) }
                .tabItem { Label("额度", systemImage: "gauge.with.dots.needle.50percent") }.tag(4)
            if billingPlanningEnabled {
                NavigationStack {
                    Group {
                        if showComparison { CompareView() } else { ReportView() }
                    }
                    .switchingPane(showComparison)
                    .toolbar {
                        ToolbarItem(placement: .principal) {
                            CohesiveSegmentedBar(items: [.init(false, "月报"), .init(true, "比价")],
                                                 selection: $showComparison, expandsHorizontally: true, label: "费用分析", compact: true)
                                .frame(width: 178)
                        }
                    }
                }
                .tabItem { Label("分析", systemImage: "chart.bar.xaxis") }.tag(1)
            }
            NavigationStack { SettingsView(editing: $settingsEditing, onOpenModeWizard: { showingWelcome = true }) }
                .tabItem { Label("设置", systemImage: "gearshape") }.tag(3)
        }
        .environment(\.tokenfieldJumpToTab, { target in
            if [0, 3, 4].contains(target) || (target == 1 && billingPlanningEnabled) { tab = target }
        })
        #endif
    }

    #if os(macOS)
    private func normalizedMacTab(_ raw: Int) -> Int {
        // Gracefully migrate legacy tab IDs from older builds & shortcuts.
        let migrated: Int
        switch raw {
        case 6: migrated = 10   // 效率与体检 → GitHub 卡片
        case 2: migrated = 1    // 月度账单 → 合并后的订阅账本
        case 7, 8, 9: migrated = 0 // 已移除的 API 预算 / 协同专注 / 团队成本 → 概览
        default: migrated = raw
        }
        return allowedMacTabs.contains(migrated) ? migrated : 0
    }

    private var allowedMacTabs: [Int] {
        let modules = ModuleLibrary.shared
        var allowed = [0]
        if modules.activity { allowed.append(4) }
        if modules.features.contains("calendar") { allowed.append(5) }
        if modules.accounts { allowed.append(11) }
        if modules.sharing { allowed.append(10) }
        if billingPlanningEnabled { allowed.append(1) }
        allowed.append(3)
        return allowed
    }

    // Keep window commands and the split view independent of live tab changes.
    private struct WorkspaceTitle: ViewModifier {
        let selection: WorkspaceSelection

        func body(content: Content) -> some View {
            content.localizedNavigationTitle(macPageTitle)
        }

        private var macPageTitle: String {
            switch selection.page {
            case 1: "账本"
            case 3: "设置"
            case 4: "活动"
            case 5: "算力日历"
            case 10: "分享"
            case 11: "账号"
            default: "概览"
            }
        }
    }

    private struct Sidebar: View {
        let selection: WorkspaceSelection
        let showLedger: Bool
        let navigate: (Int) -> Void
        let search: () -> Void

        var body: some View {
            WorkspaceSidebar(page: selection.page, showLedger: showLedger, navigate: navigate, search: search)
        }
    }

    @ViewBuilder
    private func macPage(_ page: Int) -> some View {
        switch page {
        case 1:
            MacSubscriptionLedgerView()
        case 3:
            SettingsView(editing: $settingsEditing, onOpenModeWizard: {})
        case 4:
            CodexDashboardHost(signals: codexSignals)
        case 5:
            AvailabilityTimelineView()
        case 10:
            GitHubCardSettingsView()
        case 11:
            MultiAccountWorkspaceView()
        default:
            HomeView(
                onShowReport: { navigateTo(1) },
                onShowCompare: { navigateTo(1) },
                onShowSettings: { navigateTo(3) },
                onShowCodex: { navigateTo(ModuleLibrary.shared.activity ? 4 : 3) },
                onShowTrends: { notifications.codexNavigation.openTrends() }
            )
        }
    }

    private func navigateTo(_ target: Int) {
        let destination = normalizedMacTab(target)
        // The sidebar and content host each animate their own presentation.
        // Avoid animating every descendant of the split view during navigation.
        tab = destination
    }

    @ViewBuilder
    private func macDetailDestination(_ route: MacDetailRoute) -> some View {
        switch route {
        case .remoteSentinel:
            RemoteSentinelSettingsView()
        case .automationPlugins:
            AutomationAndPluginsView()
        case .codexApprovalReminders:
            CodexApprovalReminderSettings()
        case .aiServicesUsage:
            AIServicesUsageView()
        case .backupCenter(let openImport):
            BackupCenterView(openImportOnAppear: openImport)
        case .pricingCatalog:
            PricingCatalogSettingsView(service: store.pricing)
        case .pricingSources:
            PricingSourcesView(catalog: store.catalog)
        case .gettingStartedGuide:
            GettingStartedGuide()
        case .about:
            AboutView()
        case .privacy:
            PrivacyView()
        case .disclaimer:
            DisclaimerView(catalog: store.catalog)
        }
    }

    private func autoImportLocalAccountsIfDetected() {
        guard billingPlanningEnabled else { return }
        let codexDetected = codexMonitor.hasHealthyLog
            || (codexMonitor.snapshot?.sessions.isEmpty == false)
            || codexMonitor.accountUsage.codex != nil
            || codexMonitor.accountUsage.codexWeekly != nil
        let agyDetected = antigravityMonitor.hasHealthyLog
            || (antigravityMonitor.snapshot?.sessions.isEmpty == false)
        let claudeDetected = claudeCodeMonitor.hasHealthyLog
            || (claudeCodeMonitor.snapshot?.sessions.isEmpty == false)
        store.autoImportDetectedLocalAccounts(
            codexDetected: codexDetected && codexMonitor.billing.route == nil,
            antigravityDetected: agyDetected,
            claudeCodeDetected: claudeDetected
        )
    }

    private func openCodexQuota() {
        let navigation = notifications.codexNavigation
        guard navigation.hasPendingRequest else { return }
        guard ModuleLibrary.shared.activity else {
            navigateTo(3)
            navigation.markHandled()
            return
        }
        if navigation.alertsSheetVisible && navigation.destination == .alerts {
            navigation.markHandled()
            return
        }
        // Preserve drafts owned by the current screen. Replay after the user ends the sheet.
        guard navigation.alertsSheetVisible || !NSApp.windows.contains(where: { $0.attachedSheet != nil }) else { return }
        if navigation.destination == .settings || navigation.destination == .dispatch {
            navigateTo(3)
            navigation.markHandled()
            return
        }
        navigateTo(4)
        if navigation.destination == .alerts { codexSignals.alertsRequest &+= 1 }
        else if navigation.destination == .trends { codexSignals.trendsRequest &+= 1 }
        else { codexSignals.focusRequest &+= 1 }
        navigation.markHandled(prepareAlerts: navigation.destination == .alerts, prepareTrends: navigation.destination == .trends,
                               prepareQuota: navigation.destination == .quota)
    }
    #endif

    #if DEBUG && targetEnvironment(simulator)
    private func connectQuotaLayoutFixture() async {
        let arguments = ProcessInfo.processInfo.arguments
        let exhausted = arguments.contains("--quota-fixture-exhausted")
        let expired = arguments.contains("--quota-fixture-expired")
        let folder = URL.temporaryDirectory.appendingPathComponent("TokenfieldQuotaFixture", isDirectory: true)
            .appendingPathComponent(exhausted ? "full" : (expired ? "expired" : "normal"), isDirectory: true)
        let writer = UUID(uuidString: "b6db9df3-6041-4088-917c-97637659e461")!
        let now = Date()
        let month = now.formatted(.iso8601.year().month().dateSeparator(.dash))
        let gateway = SharedUsageSummary.Gateway(month: month, deepSeek: 1.25, claude: 12.75, limit: 100, observedAt: now, accounts: [
            "deepseek": .init(wallet: true, balance: 20.50, remaining: nil, today: 0.35),
            "claude": .init(wallet: false, balance: nil, remaining: 8.75, today: 1.40, resets: [
                "5h": now.addingTimeInterval(7200)
            ])
        ], daily: [
            .init(date: month + "-01", deepSeek: 0.35, claude: 1.40),
            .init(date: month + "-02", deepSeek: 0.90, claude: 11.35),
        ])
        let usage = SharedUsageSummary(gateway: gateway,
            codex: .init(remaining: 1, resetsAt: now.addingTimeInterval(expired ? -1 : 3600),
                         observedAt: expired ? now.addingTimeInterval(-600) : now),
            codexWeekly: .init(remaining: exhausted ? 0 : 76.5, resetsAt: now.addingTimeInterval(3 * 86_400), observedAt: now))
        do {
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            try FolderSyncExchange(folder: folder, writer: writer).publish([], usage: usage)
            await folderSync.connect(folder, store: store)
        } catch {
            assertionFailure("Quota UI fixture failed: \(error)")
        }
    }
    #endif

    private func prepareWelcome() {
        guard !checkedWelcome else { return }
        let arguments = ProcessInfo.processInfo.arguments
        let testing = arguments.contains("--ui-testing")
        if testing && arguments.contains("--reset-onboarding") { testWelcomeCompleted = false }
        guard !(testing && arguments.contains("--skip-onboarding")) else {
            checkedWelcome = true
            return
        }
        #if os(macOS)
        // Never pop a modal onboarding sheet while launching silently into the menu bar (--background).
        if MacLaunchAndDockManager.isSilentBackgroundLaunch() && !NSApp.isActive {
            return
        }
        checkedWelcome = true
        if testing {
            showingWelcome = WelcomePolicy.shouldPresent(
                backup: store.backup,
                completed: testWelcomeCompleted,
                hasLoadError: store.errorMessage != nil
            )
            if !showingWelcome && store.errorMessage == nil && !testWelcomeCompleted {
                rememberWelcomeDismissal()
            }
        } else {
            showingWelcome = !macOnboardingCompleted && store.errorMessage == nil
        }
        #else
        checkedWelcome = true
        showingWelcome = WelcomePolicy.shouldPresent(backup: store.backup,
            completed: testing ? testWelcomeCompleted : welcomeCompleted, hasLoadError: store.errorMessage != nil)
        if !showingWelcome && store.errorMessage == nil && !(testing ? testWelcomeCompleted : welcomeCompleted) {
            rememberWelcomeDismissal()
        }
        #endif
    }

    private func refreshExchangeRate() async {
        #if os(macOS)
        guard ModuleLibrary.shared.features.contains("ledger.exchange") else { return }
        #endif
        guard !TokenfieldLaunch.localReview, !ProcessInfo.processInfo.arguments.contains("--ui-testing") else { return }
        await exchangeRates.refreshAllRatesIfNeeded(apply: store.applyExchangeRateTable)
    }

    private func finishWelcome(addAccount: Bool) {
        rememberWelcomeDismissal()
        showingWelcome = false
        #if os(macOS)
        if addAccount { newAccount = .blank(catalog: store.catalog) }
        #else
        addAfterWelcome = addAccount
        #endif
    }

    private func rememberWelcomeDismissal() {
        if ProcessInfo.processInfo.arguments.contains("--ui-testing") {
            testWelcomeCompleted = true
        } else {
            welcomeCompleted = true
            #if os(macOS)
            macOnboardingCompleted = true
            #endif
        }
    }
}

#if os(macOS)
private struct CodexDashboardHost: View {
    let signals: CodexDashboardSignals

    var body: some View {
        CodexDashboard(
            focusRequest: signals.focusRequest,
            alertsRequest: signals.alertsRequest,
            trendsRequest: signals.trendsRequest
        )
    }
}

struct MacSubscriptionLedgerView: View {
    @State private var segment = 0

    var body: some View {
        VStack(spacing: 0) {
            CohesiveSegmentedBar(items: [.init(0, "我的订阅"), .init(1, "月度账单"), .init(2, "费用对比")],
                                 selection: $segment, expandsHorizontally: true, label: "账本")
                .frame(maxWidth: 338)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.horizontal, 28).padding(.top, 12).padding(.bottom, 6)
            WorkspaceDestination(segment) { section in
                switch section {
                case 1: ReportView()
                case 2: CompareView()
                default: HomeView(onShowReport: { segment = 1 }, onShowCompare: { segment = 2 })
                }
            }
        }
    }
}
#endif

struct AppBackdrop: View {
    var body: some View {
        ContinuumCanvasBackdrop()
    }
}

#if os(macOS)
private struct TransparentWindowToolbarModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(macOS 15.0, *) {
            content.toolbarBackgroundVisibility(.hidden, for: .windowToolbar)
        } else {
            content
        }
    }
}

#else
// On iPhone the root TabView is the sole navigation host.
private struct JumpToTabKey: EnvironmentKey {
    static let defaultValue: ((Int) -> Void)? = nil
}

extension EnvironmentValues {
    fileprivate(set) var tokenfieldJumpToTab: ((Int) -> Void)? {
        get { self[JumpToTabKey.self] }
        set { self[JumpToTabKey.self] = newValue }
    }
}
#endif
