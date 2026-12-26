import SwiftUI
import FillCore
#if os(macOS)
import AppKit
#endif

struct RootView: View {
    @Environment(AppStore.self) private var store
    @Environment(NotificationService.self) private var notifications
    @Environment(CloudSyncService.self) private var cloud
    @Environment(FolderSyncService.self) private var folderSync
    @Environment(ExchangeRateStore.self) private var exchangeRates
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
    @State private var workspace = WorkspaceSelection()
    private var tab: Int {
        get { workspace.page }
        nonmutating set { workspace.select(newValue) }
    }
    #else
    @State private var tab = 0
    #endif
    @State private var settingsEditing = SettingsEditSession()
    @State private var newAccount: Account?
    @AppStorage("experience.welcome.completed.v1") private var welcomeCompleted = false
    @AppStorage("experience.onboarding.mac.v1.completed") private var macOnboardingCompleted = false
    @AppStorage("experience.welcome.test.completed.v1") private var testWelcomeCompleted = false
    @AppStorage("features.billing-planning.enabled.v1") private var billingPlanningEnabled = true
    @AppStorage("features.pro-workspace.enabled.v1") private var proWorkspaceEnabled = true
    @State private var checkedWelcome = false
    @State private var showingWelcome = false
    @State private var showingModuleLibrary = false
    @State private var showingAgentHub = false
    @State private var addAfterWelcome = false
    #if os(iOS)
    @AppStorage("mobile-usage-reminders") private var mobileUsageReminders = false
    #endif

    var body: some View {
        navigation
        .task { prepareWelcome() }
        #if DEBUG && os(macOS)
        .onAppear {
            if Bundle.main.bundleIdentifier == "app.fill.quota.localrun" {
                if let raw = ProcessInfo.processInfo.environment["FILL_PREVIEW_TAB"],
                   let initialTab = Int(raw) {
                    navigateTo(initialTab)
                }
                if ProcessInfo.processInfo.environment["FILL_PREVIEW_SUBTAB"] == "agent-hub" {
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) {
                        showingAgentHub = true
                    }
                }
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
            if notifications.codexNavigation.hasPendingRequest { handleNavigationRequest() }
        }
        .onChange(of: notifications.codexNavigation.revision) { _, _ in handleNavigationRequest() }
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
        .workspaceSheet(isPresented: $showingWelcome, onDismiss: {
            rememberWelcomeDismissal()
            if addAfterWelcome {
                addAfterWelcome = false
                newAccount = .blank(catalog: store.catalog)
            }
        }) {
            WelcomeView(onAddAccount: { finishWelcome(addAccount: true) }, onDismiss: { finishWelcome(addAccount: false) })
        }
        .workspaceSheet(item: $newAccount) { AccountEditor(account: $0) }
        #if os(macOS)
        .onReceive(NotificationCenter.default.publisher(for: .fillOpenAgentHub)) { _ in
            showingAgentHub = true
        }
        .workspaceSheet(isPresented: $showingAgentHub) {
            AgentBridgeHubSheet()
        }
        #endif
        .task {
            guard !FillLaunch.localReview else { return }
            if CloudSyncService.signedForCloudKit && folderSync.folderName == nil { await cloud.start(store: store) }
            else { await folderSync.start(store: store) }
        }
        .task(id: store.revision) { await notifications.refresh(backup: store.backup) }
        .onChange(of: store.revision) { _, _ in
            if !FillLaunch.localReview {
                Task { await cloud.localDataChanged(store: store) }
                Task { await folderSync.sync(store: store) }
            }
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
                    if !FillLaunch.localReview {
                        await cloud.syncNow(store: store)
                        await folderSync.sync(store: store)
                    }
                    #if os(iOS)
                    if folderSync.folderName != nil {
                        await notifications.refreshMobileUsage(folderSync.sharedUsage, enabled: mobileUsageReminders)
                    }
                    #endif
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
        MacPageStack(
            selection: workspace,
            allowedPages: Set(allowedMacTabs),
            reduceMotion: reduceMotion,
            onJumpToTab: { target in navigateTo(target) },
            pageBuilder: { pageID in AnyView(macPage(pageID).modifier(MacPageEnvironment(env: macEnvironmentBundle, reopenWelcome: { showingWelcome = true }))) },
            detailBuilder: { route in AnyView(macDetailDestination(route).workspaceDetail().modifier(MacPageEnvironment(env: macEnvironmentBundle, reopenWelcome: { showingWelcome = true }))) }
        )
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .toolbar {
            if #available(macOS 26.0, *) {
                ToolbarItem(placement: .principal) {
                    WorkspaceToolbarRail(page: workspace.page, showLedger: billingPlanningEnabled, navigate: navigateTo)
                }
                .sharedBackgroundVisibility(.hidden)
                ToolbarItem(placement: .primaryAction) {
                    WorkspaceAttentionPill(page: workspace.page, navigate: navigateTo)
                }
                .sharedBackgroundVisibility(.hidden)
            } else {
                ToolbarItem(placement: .principal) {
                    WorkspaceToolbarRail(page: workspace.page, showLedger: billingPlanningEnabled, navigate: navigateTo)
                }
                ToolbarItem(placement: .primaryAction) {
                    WorkspaceAttentionPill(page: workspace.page, navigate: navigateTo)
                }
            }
        }
        .modifier(TransparentWindowToolbarModifier())
        .background { WorkspaceAtmosphereBackdrop(page: workspace.page) }
        .modifier(WorkspaceTitle(selection: workspace))
        .background { MainWindowConfiguration().frame(width: 0, height: 0).accessibilityHidden(true) }
        .overlay(alignment: .bottom) {
            WaterPageWash(trigger: workspace.page * 10 + workspace.path.routes.count)
        }
        .focusedSceneValue(\.navigateDestination, { navigateTo($0) })
        .focusedSceneValue(\.newAccountAction, billingPlanningEnabled ? { newAccount = .blank(catalog: store.catalog) } : nil)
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
        .focusedSceneValue(\.openWelcomeAction, {
            showingWelcome = true
        })
        .focusedSceneValue(\.openPrivacyDisclaimerAction, {
            navigateTo(3)
            workspace.path.routes = [.privacyAndDisclaimer]
        })
        .focusedSceneValue(\.openSyncFolderAction, {
            navigateTo(3)
            workspace.path.routes = [.syncFolder]
        })
        .focusedSceneValue(\.openPricingCatalogAction, {
            navigateTo(3)
            workspace.path.routes = [.pricingCatalog]
        })
        .focusedSceneValue(\.openModulesAction, {
            showingModuleLibrary = true
        })
        .workspaceSheet(isPresented: $showingModuleLibrary) { ModuleLibraryView() }
        .focusedSceneValue(\.checkUpdatesAction, {
            navigateTo(3)
            Task { await updateService.checkNow() }
        })
        #else
        TabView(selection: $tab) {
            NavigationStack {
                HomeView(onShowReport: { tab = 1 }, onShowCodex: { tab = 4 })
            }
                .tabItem { Label("概览", systemImage: "square.grid.2x2") }.tag(0)
            NavigationStack { MobileQuotaView(onShowSettings: { tab = 3 }) }
                .tabItem { Label("额度", systemImage: "gauge.with.dots.needle.50percent") }.tag(4)
            if billingPlanningEnabled {
                NavigationStack { ReportView() }
                    .tabItem { Label("月报", systemImage: "chart.bar.xaxis") }.tag(1)
            }
            NavigationStack { SettingsView(editing: $settingsEditing) }
                .tabItem { Label("设置", systemImage: "gearshape") }.tag(3)
        }
        .environment(\.fillJumpToTab, { target in
            if [0, 3, 4].contains(target) || (target == 1 && billingPlanningEnabled) { tab = target }
        })
        .overlay(alignment: .bottom) { WaterPageWash(trigger: tab) }
        .environment(\.reopenWelcome, {
            showingWelcome = true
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
        case 5, 7, 8, 9: migrated = 0 // 已移除的算力日历 / 旧团队与协作页 → 概览
        default: migrated = raw
        }
        return allowedMacTabs.contains(migrated) ? migrated : 0
    }

    private var allowedMacTabs: [Int] {
        let modules = ModuleLibrary.shared
        var allowed = [0]
        if modules.activity { allowed.append(4) }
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

        var body: some View {
            WorkspaceSidebar(page: selection.page, showLedger: showLedger, navigate: navigate)
        }
    }

    @ViewBuilder
    private func macPage(_ page: Int) -> some View {
        switch page {
        case 1:
            MacSubscriptionLedgerView()
        case 3:
            SettingsView(editing: $settingsEditing)
        case 4:
            CodexDashboard()
        case 10:
            GitHubCardSettingsView()
        case 11:
            MultiAccountWorkspaceView()
        default:
            HomeView(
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
        case .codexApprovalReminders:
            CodexApprovalReminderSettings()
        case .syncFolder:
            SyncFolderSettingsView()
        case .pricingCatalog:
            PricingCatalogSettingsView(service: store.pricing)
        case .about:
            AboutView()
        case .privacyAndDisclaimer:
            PrivacyDisclaimerSettingsView()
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

    private func handleNavigationRequest() {
        let navigation = notifications.codexNavigation
        guard navigation.hasPendingRequest else { return }
        if navigation.alertsSheetVisible && navigation.destination == .alerts {
            navigation.markHandled()
            return
        }
        // Keep the current draft intact and replay the request once its sheet closes.
        guard navigation.alertsSheetVisible || !NSApp.windows.contains(where: { $0.attachedSheet != nil }) else { return }
        switch navigation.destination {
        case .accounts: navigateTo(ModuleLibrary.shared.accounts ? 11 : 3)
        case .settings: navigateTo(3)
        case .quota: navigateTo(0)
        case .activity, .alerts, .trends:
            if ModuleLibrary.shared.activity {
                navigateTo(4)
                navigation.markHandled(presentInActivity: true)
                return
            }
            navigateTo(3)
        }
        navigation.markHandled()
    }
    #endif

    #if DEBUG && targetEnvironment(simulator)
    private func connectQuotaLayoutFixture() async {
        let arguments = ProcessInfo.processInfo.arguments
        let exhausted = arguments.contains("--quota-fixture-exhausted")
        let expired = arguments.contains("--quota-fixture-expired")
        let folder = URL.temporaryDirectory.appendingPathComponent("FillQuotaFixture", isDirectory: true)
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
        guard !FillLaunch.localReview, !ProcessInfo.processInfo.arguments.contains("--ui-testing") else { return }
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
struct MacSubscriptionLedgerView: View {
    @State private var segment = 0

    var body: some View {
        WorkspaceDestination(segment) { section in
            if section == 1 {
                ReportView(ledgerSegment: $segment)
            } else {
                HomeView(onShowReport: { segment = 1 }, ledgerSegment: $segment)
            }
        }
        #if DEBUG
        .onAppear {
            if Bundle.main.bundleIdentifier == "app.fill.quota.localrun",
               ProcessInfo.processInfo.environment["FILL_PREVIEW_SUBTAB"] == "report" {
                segment = 1
            }
        }
        #endif
    }
}
#endif

struct AppBackdrop: View {
    #if os(macOS)
    @Environment(\.workspaceProvidesMaterial) private var parentMaterial
    #endif

    var body: some View {
        #if os(macOS)
        if !parentMaterial { ContinuumCanvasBackdrop() }
        #else
        ContinuumCanvasBackdrop()
        #endif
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
    fileprivate(set) var fillJumpToTab: ((Int) -> Void)? {
        get { self[JumpToTabKey.self] }
        set { self[JumpToTabKey.self] = newValue }
    }
}
#endif
