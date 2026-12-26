import SwiftUI
import UniformTypeIdentifiers
import UserNotifications
import FillCore

struct SettingsView: View {
    @Environment(AppStore.self) private var store
    @Environment(CloudSyncService.self) private var cloud
    @Environment(FolderSyncService.self) private var folderSync
    @Environment(NotificationService.self) private var notifications
    @Environment(ExchangeRateStore.self) private var exchangeRates
    @Environment(AppUpdateService.self) private var updateService
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.reopenWelcome) private var reopenWelcome
    #if os(macOS)
    @Environment(DynamicIslandPreferences.self) private var island
    @Environment(AgentVisibilityPreferences.self) private var agentVisibility
    @Environment(AgentBridgeMonitorStore.self) private var agentBridge
    @Environment(ThirdPartyAgentPricingStore.self) private var thirdPartyPricing
    @Environment(\.fillOpenDetail) private var openDetail
    @State private var showingQuotaAlerts = false
    @State private var showingCustomCurrencySheet = false
    @State private var editingAgentSource: DevTaskSource?
    @State private var editingAgentDisplayName = ""
    @State private var editingAgentShortTag = ""
    @State private var editingPricingAgent: DiscoveredThirdPartyAgent?
    @State private var agentBridgeFeedback: String?
    @State private var resetAutoSyncTarget: ResetAutoSyncTarget = QuotaResetAgentBridge.autoSyncTarget

    private enum DisplayCurrencyTab: Hashable {
        case cny, usd, custom
    }

    private var selectedDisplayCurrencyTab: DisplayCurrencyTab {
        if store.settings.useCustomDisplayCurrency {
            return .custom
        }
        return store.settings.displayCurrency == .usd ? .usd : .cny
    }

    private var exchangeRateCaption: String {
        let base = "1 USD ≈ ¥\(store.settings.usdRate.formatted(.number.precision(.fractionLength(2))))"
        guard store.settings.useCustomDisplayCurrency,
              let custom = store.settings.customDisplayCurrency,
              !custom.isPrimaryBuiltIn else {
            return base
        }
        if let rate = Finance.ratePerUSD(for: custom.code, settings: store.settings) {
            let formatted = rate.formatted(.number.precision(.fractionLength(custom.zeroFractionDigits ? 0...2 : 2...4)))
            return "\(base) · 1 USD ≈ \(custom.resolvedSymbol)\(formatted)"
        }
        return "\(base) · \(custom.code) 需手填汇率（当前回退 USD）"
    }
    #endif
    @AppStorage("appearance") private var appearance = "system"
    @AppStorage(AppLocalization.storageKey) private var appLanguage = "system"
    @AppStorage("features.billing-planning.enabled.v1") private var billingPlanningEnabled = true
    @State private var statusText: String?
    @Binding var editing: SettingsEditSession
    private var draft: AppSettings { editing.draft }
    private var settingsChanged: Bool { editing.hasChanges }
    private enum Field: Hashable { case reminder, handle }
    @FocusState private var editingSettings: Field?

    var body: some View {
        Group {
            #if os(macOS)
            macStudioBody
            #else
            iosFormBody
            #endif
        }
        #if os(macOS)
        .onActiveChange(of: store.settings, initial: true) { _, value in
            if let value { editing.receive(value) }
            else { editingSettings = nil }
        }
        #else
        .localizedNavigationTitle("设置")
        .onAppear { editing.receive(store.settings) }
        .onChange(of: store.settings) { _, value in editing.receive(value) }
        #endif
        .onChange(of: appLanguage) { _, next in
            AppLocalization.applyLanguagePreference(next)
            syncDefaultCurrency(for: next)
        }
    }

    private func syncDefaultCurrency(for preference: String) {
        guard !store.settings.useCustomDisplayCurrency else { return }
        let targetCurrency = SystemLocaleDefaults.defaultCurrency(forLanguagePreference: preference)
        if store.settings.displayCurrency != targetCurrency {
            _ = store.setDisplayCurrency(targetCurrency)
            editing.receive(store.settings)
        }
    }

    // MARK: - macOS

    #if os(macOS)
    private enum PreferencePane: Int { case general, agents, menu }
    private enum GroupID { case appearance, system }
    @State private var preferencePane = PreferencePane.general
    @State private var expanded: GroupID? = .appearance

    private var panes: [CohesiveSegmentedBar<PreferencePane>.Item] {
        var result: [CohesiveSegmentedBar<PreferencePane>.Item] = [.init(.general, "通用")]
        if ModuleLibrary.shared.needsQuotas { result.append(.init(.agents, "Agent")) }
        if ModuleLibrary.shared.activity { result.append(.init(.menu, "菜单栏")) }
        return result
    }

    private var macStudioBody: some View {
        FixedWorkspacePane {
            WorkspacePageMasthead(
                page: 3,
                title: "设置",
                subtitle: "外观、语言、数据源与菜单栏"
            ) {
                if settingsChanged {
                    Button("保存更改") { saveSettings() }
                        .buttonStyle(ContinuumGlassButtonStyle(prominent: true, size: .small))
                        .accessibilityIdentifier("settings.save")
                        .transition(.opacity)
                }
                if panes.count > 1 {
                    CohesiveSegmentedBar(items: panes, selection: $preferencePane,
                                         expandsHorizontally: false, label: "设置分类", compact: true)
                        .fixedSize(horizontal: true, vertical: false)
                        .accessibilityIdentifier("settings.pane")
                }
            }
            .animation(FillMotion.selection(reduceMotion: reduceMotion), value: settingsChanged)
        } content: { width, height in
            let deckWidth = min(1020, width)
            let gap: CGFloat = 12
            let leftW = (deckWidth - gap) * 0.58
            let rightW = (deckWidth - gap) - leftW
            WorkspaceDestination(preferencePane) { pane in
                Group {
                    switch pane {
                    case .general:
                        macGeneralSheet(width: width, height: height)
                    case .agents:
                        VStack(spacing: 0) {
                            HStack(alignment: .top, spacing: gap) {
                                macAgentVisibilityCard
                                    .frame(width: leftW, alignment: .topLeading)
                                VStack(alignment: .leading, spacing: 12) {
                                    Text("桥接与开放接口")
                                        .font(.callout.weight(.semibold))
                                        .foregroundStyle(BrandPalette.ink)
                                    Rectangle().fill(BrandPalette.hairline()).frame(height: 1)
                                    agentBridgeSettings
                                }
                                .padding(18)
                                .frame(width: rightW, alignment: .topLeading)
                                .background { ReadingSurface(radius: InstrumentMetrics.stageRadius, emphasized: false) }
                            }
                            .frame(width: deckWidth, alignment: .topLeading)
                            Spacer(minLength: 0)
                        }
                        .frame(width: width, height: height, alignment: .top)
                    case .menu:
                        macIslandAndMenuBarSheet(width: width, height: height)
                    }
                }
                .frame(width: width, height: height, alignment: .topLeading)
            }
        }
        #if DEBUG
        .onAppear {
            if Bundle.main.bundleIdentifier == "app.fill.quota.localrun" {
                switch ProcessInfo.processInfo.environment["FILL_PREVIEW_SUBTAB"] {
                case "agents": preferencePane = .agents
                case "menu": preferencePane = .menu
                default: break
                }
            }
        }
        #endif
        .onChange(of: panes.map(\.value)) { _, updated in
            if !updated.contains(preferencePane) { preferencePane = .general }
        }
        .workspaceSheet(isPresented: $showingQuotaAlerts) {
            CodexQuotaAlertSettingsView()
        }
        .workspaceSheet(isPresented: $showingCustomCurrencySheet) {
            CustomDisplayCurrencySheet(
                initialCurrency: store.settings.customDisplayCurrency ?? DisplayCurrency(code: "EUR", symbol: "€"),
                settings: store.settings
            ) { chosen, manualRate in
                _ = store.setCustomDisplayCurrency(chosen, manualRatePerUSD: manualRate)
                editing.receive(store.settings)
                if manualRate == nil && chosen.isFrankfurterSupported && !Finance.hasRate(for: chosen.code, settings: store.settings) {
                    Task { await exchangeRates.refreshAllRatesIfNeeded(force: true, apply: store.applyExchangeRateTable) }
                }
            }
        }
        .workspaceSheet(item: $editingPricingAgent) { agent in
            ThirdPartyAgentPricingSheet(
                agentID: agent.id,
                agentDisplayName: agentVisibility.displayName(for: agent.source),
                liveReport: agentBridge.report(for: agent.id)
            )
        }
        .workspaceSheet(isPresented: Binding(
            get: { editingAgentSource != nil },
            set: { if !$0 { editingAgentSource = nil } }
        )) {
            if let source = editingAgentSource {
                agentLabelEditorSheet(for: source)
            }
        }
    }

    /// Sparse-page Porcelain Sheet (方案 B · 居中静笺): centered up to 780pt so empty space rests on the canvas, never inside hollow boxes.
    private func macGeneralSheet(width: CGFloat, height: CGFloat) -> some View {
        let sheetWidth = min(InstrumentMetrics.sheetMaxWidth, width)
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"

        return VStack(alignment: .center, spacing: 0) {
            VStack(alignment: .leading, spacing: 14) {
                // Row 1: Appearance
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("显示外观").font(.callout.weight(.semibold)).foregroundStyle(BrandPalette.ink)
                        Text("浅色宣纸与深色石板自动随系统切换").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 10)
                    CohesiveSegmentedBar(items: [.init("system", "跟随系统"),
                                                 .init("light", "浅色"),
                                                 .init("dark", "深色")],
                                         selection: $appearance, expandsHorizontally: false, label: "外观", compact: true)
                        .fixedSize()
                        .accessibilityIdentifier("settings.appearance")
                }

                Rectangle().fill(BrandPalette.hairline()).frame(height: 1)

                // Row 2: Language & Default Currency
                HStack(spacing: 14) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("应用语言与默认币种").font(.callout.weight(.semibold)).foregroundStyle(BrandPalette.ink)
                        Text(exchangeRateCaption)
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 10)
                    Picker("应用语言", selection: AppLocalization.languageBinding(for: $appLanguage) { next in
                        syncDefaultCurrency(for: next)
                    }) {
                        Text("跟随系统").tag("system")
                        Text("简体中文").tag("zh-Hans")
                        Text(verbatim: "English").tag("en")
                    }.labelsHidden().pickerStyle(.menu).frame(width: 112)
                        .accessibilityIdentifier("settings.language")

                    if selectedDisplayCurrencyTab == .custom {
                        Button("更改…") { showingCustomCurrencySheet = true }
                            .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                    }
                    Picker("默认显示币种", selection: Binding(
                        get: { selectedDisplayCurrencyTab },
                        set: { tab in
                            switch tab {
                            case .cny: _ = store.setDisplayCurrency(.cny)
                            case .usd: _ = store.setDisplayCurrency(.usd)
                            case .custom:
                                if let existing = store.settings.customDisplayCurrency, !existing.isPrimaryBuiltIn {
                                    _ = store.setCustomDisplayCurrency(existing)
                                }
                                showingCustomCurrencySheet = true
                            }
                            editing.receive(store.settings)
                        }
                    )) {
                        Text("人民币 ¥").tag(DisplayCurrencyTab.cny)
                        Text("美元 $").tag(DisplayCurrencyTab.usd)
                        Text(store.settings.customDisplayCurrency.map { "自定义 · \($0.code)" } ?? "自定义")
                            .tag(DisplayCurrencyTab.custom)
                    }.labelsHidden().pickerStyle(.menu).frame(width: 118)
                        .accessibilityIdentifier("settings.display-currency")

                    Button {
                        Task { await exchangeRates.refreshAllRatesIfNeeded(force: true, apply: store.applyExchangeRateTable) }
                    } label: { Image(systemName: "arrow.clockwise").frame(width: 20, height: 20) }
                        .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                        .disabled(exchangeRates.isRefreshing)
                        .help("更新参考汇率")
                }

                Rectangle().fill(BrandPalette.hairline()).frame(height: 1)

                // Row 3: Quota & Reset Notifications
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("额度低位与重置提醒").font(.callout.weight(.semibold)).foregroundStyle(BrandPalette.ink)
                            Text(verbatim: AppLocalization.localize(notifications.macAlertSummary))
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 8)
                        if notifications.authorization == .notDetermined {
                            Button("开启通知") { Task { await notifications.request(backup: store.backup) } }
                                .buttonStyle(ContinuumGlassButtonStyle(prominent: true, size: .small))
                                .accessibilityIdentifier("settings.notifications")
                        } else if notifications.isEnabled {
                            Button("测试通知") { Task { await notifications.sendMacQuotaResetTest() } }
                                .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                                .disabled(notifications.testing)
                                .accessibilityIdentifier("settings.notifications.test")
                        }
                        if ModuleLibrary.shared.activity {
                            Button("阈值配置") { showingQuotaAlerts = true }
                                .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                                .accessibilityIdentifier("settings.quota-alerts")
                            Button("审批提醒") { openDetail?(.codexApprovalReminders) }
                                .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                                .accessibilityIdentifier("settings.codex-approval-reminders")
                        }
                    }
                    .task { await notifications.checkMacPermission() }

                    if billingPlanningEnabled {
                        HStack(spacing: 14) {
                            HStack(spacing: 6) {
                                Text("续费提前提醒（小时）").font(.caption).foregroundStyle(.secondary)
                                TextField("24", value: $editing.draft.remindHours, format: .number)
                                    .focused($editingSettings, equals: .reminder)
                                    .textFieldStyle(.roundedBorder)
                                    .multilineTextAlignment(.trailing)
                                    .frame(width: 58)
                                    .accessibilityLabel("提前提醒小时数")
                            }
                            Spacer(minLength: 8)
                            HStack(spacing: 6) {
                                Text("月报署名").font(.caption).foregroundStyle(.secondary)
                                TextField("选填", text: $editing.draft.handle)
                                    .focused($editingSettings, equals: .handle)
                                    .textFieldStyle(.roundedBorder)
                                    .frame(width: 136)
                            }
                        }
                    }
                }

                Rectangle().fill(BrandPalette.hairline()).frame(height: 1)

                // Row 4: Personal Agent Open Interface (Dots · Muse · Grok Bot · Things 3 · Shortcuts)
                VStack(alignment: .leading, spacing: 10) {
                    HStack(spacing: 8) {
                        Text("Personal Agent 开放接口（Dots · Muse · Grok Bot）")
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(BrandPalette.ink)
                        Spacer(minLength: 4)
                        Text(agentBridgeFeedback ?? "本机只读 · 零云端")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(agentBridgeFeedback != nil ? BrandPalette.ink : .secondary)
                    }

                    Text("自动原子输出 Codex、Antigravity、Claude Code 实时进度与精准重置时间，供本机 Agent、快捷指令与 Things 3 直连。")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    HStack(spacing: 10) {
                        Text("默认同步重置时间")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                        Spacer(minLength: 6)
                        CohesiveSegmentedBar(
                            items: ResetAutoSyncTarget.allCases.map { .init($0, $0.title) },
                            selection: Binding(
                                get: { resetAutoSyncTarget },
                                set: { next in
                                    resetAutoSyncTarget = next
                                    QuotaResetAgentBridge.autoSyncTarget = next
                                    agentBridgeFeedback = next == .off ? "已切为手动" : "默认同步：\(next.title)"
                                    Task { @MainActor in
                                        try? await Task.sleep(for: .seconds(2))
                                        agentBridgeFeedback = nil
                                    }
                                }
                            ),
                            expandsHorizontally: false,
                            label: "默认同步重置时间",
                            compact: true
                        )
                        .fixedSize(horizontal: true, vertical: false)
                    }

                    Text(verbatim: "~/.fill/status.json · ~/.fill/resets.md · 快捷指令「获取 AI 当前进度 / 额度重置时间」· things:///add")
                        .font(.system(size: 11, design: .monospaced))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.middle)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background { ReadingSurface(radius: 8, emphasized: false) }

                    HStack(spacing: 8) {
                        Button {
                            NotificationCenter.default.post(name: .fillOpenAgentHub, object: nil)
                        } label: {
                            Label("打开联动面板", systemImage: "sparkles.rectangle.stack")
                        }
                        .buttonStyle(ContinuumGlassButtonStyle(prominent: true, size: .small))

                        Button("复制实时进度") {
                            if QuotaResetAgentBridge.copyLiveProgressForPersonalAgent() {
                                agentBridgeFeedback = "已复制进度"
                                Task { @MainActor in
                                    try? await Task.sleep(for: .seconds(2))
                                    agentBridgeFeedback = nil
                                }
                            }
                        }
                        .buttonStyle(ContinuumGlassButtonStyle(size: .small))

                        Button("复制重置时间") {
                            let resets = QuotaResetAgentBridge.latestSnapshot()?.resets ?? []
                            if QuotaResetAgentBridge.copyAllForPersonalAgent(resets) {
                                agentBridgeFeedback = "已复制重置"
                                Task { @MainActor in
                                    try? await Task.sleep(for: .seconds(2))
                                    agentBridgeFeedback = nil
                                }
                            }
                        }
                        .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                        Spacer(minLength: 0)
                    }
                }
                .padding(14)
                .background { InspectorSurface(radius: 14) }

                Rectangle().fill(BrandPalette.hairline()).frame(height: 1)

                // Row 5: Compact Version & About Footer
                HStack(spacing: 10) {
                    FillMark(remaining: nil).frame(width: 16, height: 16).foregroundStyle(BrandPalette.ink)
                    Text("盏 · Fill \(version)").font(.caption.weight(.semibold)).foregroundStyle(BrandPalette.ink)
                    if FillLaunch.localReview {
                        Text("· 核验模式").font(.caption2).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 6)
                    Button {
                        if let release = updateService.availableRelease, let url = URL(string: release.downloadURL) {
                            openURL(url)
                        } else {
                            Task { await updateService.checkNow() }
                        }
                    } label: {
                        switch updateService.state {
                        case .checking: Text("检查中…")
                        case .upToDate: Text("已是最新")
                        case .updateAvailable(let release): Text("新版 \(release.version) ↗")
                        case .failed: Text("重试检查")
                        case .idle: Text("检查更新")
                        }
                    }
                    .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                    .accessibilityIdentifier("settings.check-updates")

                    Button("欢迎引导") { reopenWelcome?() }
                        .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                        .accessibilityIdentifier("settings.replay-welcome")

                    Button("关于") { openDetail?(.about) }
                        .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                        .accessibilityIdentifier("settings.about")
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
            .frame(width: sheetWidth, alignment: .topLeading)
            .background { ReadingSurface(radius: InstrumentMetrics.stageRadius, emphasized: true) }
            Spacer(minLength: 0)
        }
        .frame(width: width, height: height, alignment: .top)
    }

    private var macAboutBentoCard: some View {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "17"
        let readiness = AppDistributionReadiness(
            version: version,
            build: build,
            isDeveloperIDSigned: false,
            sparkleFeedConfigured: false
        )
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                FillMark(remaining: nil).frame(width: 18, height: 18).foregroundStyle(BrandPalette.ink)
                Text("盏 · Fill \(version)").font(.callout.weight(.semibold)).foregroundStyle(BrandPalette.ink)
                    .help(readiness.channelSummary)
                Spacer()
                if FillLaunch.localReview {
                    Text("仅本机核验")
                        .font(.caption2.weight(.medium))
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 7).padding(.vertical, 2)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                }
            }
            Rectangle().fill(BrandPalette.hairline()).frame(height: 1)

            Text(FillLaunch.localReview
                 ? "本机核验期间已暂停自动发布与远程同步，正常启动后恢复原设置。"
                 : "本地只读监测各 AI 额度与活动，不上传对话正文与私人凭据。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            Spacer(minLength: 0)

            HStack(spacing: 8) {
                Button {
                    if let release = updateService.availableRelease, let url = URL(string: release.downloadURL) {
                        openURL(url)
                    } else {
                        Task { await updateService.checkNow() }
                    }
                } label: {
                    switch updateService.state {
                    case .checking:
                        HStack(spacing: 4) { ProgressView().controlSize(.mini); Text("检查中…") }
                    case .upToDate:
                        Label("已是最新", systemImage: "checkmark.circle.fill")
                    case .updateAvailable(let release):
                        Label("有新版 \(release.version) ↗", systemImage: "arrow.down.circle.fill")
                    case .failed:
                        Label("重试检查", systemImage: "arrow.clockwise")
                    case .idle:
                        Label("检查更新", systemImage: "arrow.triangle.2.circlepath")
                    }
                }
                .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                .accessibilityIdentifier("settings.check-updates")

                Spacer(minLength: 4)

                Button("欢迎引导") { reopenWelcome?() }
                    .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                    .accessibilityIdentifier("settings.replay-welcome")

                Button("关于") { openDetail?(.about) }
                    .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                    .accessibilityIdentifier("settings.about")
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background { ReadingSurface(radius: WorkspaceMetrics.radius) }
    }

    private func preferenceLabel(name: LocalizedStringKey, symbol: String, open: Bool) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).font(.system(size: 17, weight: .medium)).frame(width: 24)
            Text(name).font(.body.weight(.medium))
            Spacer()
            Image(systemName: "chevron.right").font(.callout.weight(.medium))
                .foregroundStyle(.secondary).rotationEffect(.degrees(open ? 90 : 0))
        }
        .frame(minHeight: 24).contentShape(Rectangle())
    }

    private func preferenceGroup<Content: View>(
        _ id: GroupID, name: LocalizedStringKey, symbol: String, @ViewBuilder content: () -> Content
    ) -> some View {
        VStack(alignment: .leading, spacing: 16) {
            Button {
                withAnimation(FillMotion.page(reduceMotion: reduceMotion)) {
                    expanded = expanded == id ? nil : id
                }
            } label: {
                preferenceLabel(name: name, symbol: symbol, open: expanded == id)
            }
            .buttonStyle(WorkspacePressStyle())
            .accessibilityValue(expanded == id ? Text("已展开") : Text("已折叠"))
            if expanded == id {
                VStack(alignment: .leading, spacing: 14) { content() }
                    .padding(.leading, 36).padding(.bottom, 6)
                    .transition(.opacity)
            }
        }
    }

    private var macAppearance: some View {
        Group {
            HStack(spacing: 12) {
                Text("外观").font(.headline).foregroundStyle(BrandPalette.ink)
                Spacer(minLength: 12)
                CohesiveSegmentedBar(items: [.init("system", "跟随系统", symbol: "circle.lefthalf.filled"),
                                             .init("light", "浅色", symbol: "sun.max"),
                                             .init("dark", "深色", symbol: "moon")],
                                     selection: $appearance, expandsHorizontally: true, label: "外观", compact: true)
                    .frame(width: 262)
                    .accessibilityIdentifier("settings.appearance")
            }
        }
    }

    private var macLanguageAndCurrency: some View {
        Group {
            HStack {
                Label { Text("应用语言") } icon: { Image(systemName: "globe").frame(width: 20).foregroundStyle(.primary) }
                Spacer()
                Picker("应用语言", selection: AppLocalization.languageBinding(for: $appLanguage) { next in
                    syncDefaultCurrency(for: next)
                }) {
                    Text("跟随系统").tag("system")
                    Text("简体中文").tag("zh-Hans")
                    Text(verbatim: "English").tag("en")
                }.labelsHidden().pickerStyle(.menu).frame(width: 156)
                    .accessibilityIdentifier("settings.language")
            }
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Label { Text("默认显示币种") } icon: { Image(systemName: "banknote").frame(width: 20).foregroundStyle(.primary) }
                    Text(exchangeRateCaption).font(.callout.monospacedDigit())
                        .padding(.leading, 28)
                        .foregroundStyle(store.settings.useCustomDisplayCurrency
                            && store.settings.customDisplayCurrency.map({ !Finance.hasRate(for: $0.code, settings: store.settings) }) == true
                            ? Color.orange : Color.secondary)
                }
                Spacer(minLength: 6)
                if selectedDisplayCurrencyTab == .custom {
                    Button("更改币种…") { showingCustomCurrencySheet = true }
                        .workspaceAction()
                }
                Button {
                    Task { await exchangeRates.refreshAllRatesIfNeeded(force: true, apply: store.applyExchangeRateTable) }
                } label: { Image(systemName: "arrow.clockwise").frame(width: 24, height: 24) }
                    .workspaceAction().disabled(exchangeRates.isRefreshing)
                    .help("通过 Frankfurter (ECB) 更新参考汇率").accessibilityLabel("更新参考汇率")
                Picker("默认显示币种", selection: Binding(
                    get: { selectedDisplayCurrencyTab },
                    set: { tab in
                        switch tab {
                        case .cny: _ = store.setDisplayCurrency(.cny)
                        case .usd: _ = store.setDisplayCurrency(.usd)
                        case .custom:
                            if let existing = store.settings.customDisplayCurrency, !existing.isPrimaryBuiltIn {
                                _ = store.setCustomDisplayCurrency(existing)
                            }
                            showingCustomCurrencySheet = true
                        }
                        editing.receive(store.settings)
                    }
                )) {
                    Text("人民币 ¥").tag(DisplayCurrencyTab.cny)
                    Text("美元 $").tag(DisplayCurrencyTab.usd)
                    Text(store.settings.customDisplayCurrency.map { "自定义 · \($0.code)" } ?? "自定义")
                        .tag(DisplayCurrencyTab.custom)
                }.labelsHidden().pickerStyle(.menu).frame(width: 156)
                    .accessibilityIdentifier("settings.display-currency")
            }
        }
    }

    private var macAgentVisibilityCard: some View {
        let discovered = agentBridge.discoveredAgents
        let enabledCount = agentVisibility.enabledSources.count +
            discovered.filter { agentVisibility.isEnabled($0.source) }.count
        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("监测来源")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(BrandPalette.ink)
                Text("已开启 \(enabledCount) 个 Agent")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Text(agentVisibility.usesExplicitMonitoring ? "关闭后暂停读取" : "控制概览与菜单栏显示")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }
            Rectangle().fill(BrandPalette.hairline()).frame(height: 1)

            // ONLY ScrollView in Settings (AdaptiveListBox with .basedOnSize)
            AdaptiveListBox(minRow: 44, maxRow: 66, spacing: 6) {
                ForEach([DevTaskSource.codex, .antigravity, .claudeCode], id: \.rawValue) { source in
                    HStack(spacing: 10) {
                        ToolMark(id: source.rawValue, size: 24)
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 6) {
                                Text(agentVisibility.displayName(for: source))
                                    .font(.callout.weight(.medium))
                                    .lineLimit(1)
                                Text(agentVisibility.shortTag(for: source))
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(Color.primary.opacity(0.06), in: Capsule())
                            }
                            Text(LocalizedStringKey(AgentVisibilityPreferences.subtitle(for: source)))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .layoutPriority(1)
                        Spacer(minLength: 8)
                        Button {
                            beginEditingAgentLabels(for: source)
                        } label: {
                            Image(systemName: "pencil")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .buttonStyle(WorkspacePressStyle())
                        .help("修改名称与菜单栏简称")
                        .accessibilityIdentifier("settings.agent-label.\(source.rawValue)")

                        Toggle("", isOn: agentVisibility.binding(for: source))
                            .labelsHidden()
                            .toggleStyle(.switch)
                            .controlSize(.small)
                            .accessibilityIdentifier("settings.agent-visibility.\(source.rawValue)")
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                }

                ForEach(discovered) { agent in
                    discoveredThirdPartyAgentRow(agent)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                }
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background { ReadingSurface(radius: WorkspaceMetrics.radius) }
    }

    private func discoveredThirdPartyAgentRow(_ agent: DiscoveredThirdPartyAgent) -> some View {
        let liveReport = agentBridge.report(for: agent.id)
        let now = Date()
        let activeCount = liveReport?.activeSessions(at: now).count ?? 0
        let todayUsage = liveReport?.usage(for: now)
        let resolvedTodayCost: ResolvedAgentDayCost? = {
            guard let liveReport, let todayUsage else { return nil }
            return thirdPartyPricing.resolveDayCost(
                usage: todayUsage,
                report: liveReport,
                catalog: store.catalog,
                settings: store.settings
            )
        }()
        let pricingLabel = thirdPartyPricing.pricingSummaryLabel(
            for: agent.id,
            report: liveReport,
            catalog: store.catalog
        )
        let secondaryDetail: String = {
            var parts: [String] = []
            if activeCount > 0 {
                parts.append("运行中 \(activeCount) 项")
            }
            if let todayUsage {
                parts.append(AgentBridgeUsageLabels.compactTokensAndRequests(todayUsage))
            } else {
                parts.append("今日暂无用量")
            }
            parts.append(pricingLabel)
            return parts.joined(separator: " · ")
        }()

        return HStack(spacing: 10) {
            ToolMark(id: agent.source.rawValue, size: 26)
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    Text(agentVisibility.displayName(for: agent.source))
                        .font(.subheadline.weight(.medium))
                        .lineLimit(1)
                    Text(agentVisibility.shortTag(for: agent.source))
                        .font(.caption2.monospaced())
                        .foregroundStyle(.secondary)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                        .fixedSize()
                }
                if let resolvedTodayCost {
                    HStack(spacing: 6) {
                        Text("今日花费 \(AgentBridgeUsageLabels.formattedCost(resolvedTodayCost, settings: store.settings))")
                            .font(.caption.weight(.semibold).monospacedDigit())
                            .foregroundStyle(BrandPalette.accent)
                            .fixedSize()
                        if activeCount > 0 {
                            Text("· 运行中 \(activeCount)")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                        }
                    }
                } else if todayUsage != nil {
                    Button {
                        editingPricingAgent = agent
                    } label: {
                        Text("今日花费未定价 · 点此设置模型价格")
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.orange)
                    }
                    .buttonStyle(WorkspacePressStyle())
                }
                Text(secondaryDetail)
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .layoutPriority(1)
            Spacer(minLength: 8)
            Button {
                editingPricingAgent = agent
            } label: {
                Image(systemName: "tag")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(WorkspacePressStyle())
            .help("设置模型价格（内置常用 / 手动修改 / AI 自动写入）")
            .accessibilityIdentifier("settings.third-party-agent.pricing.\(agent.id)")

            Menu {
                Button("设置模型价格…") {
                    editingPricingAgent = agent
                }
                Button("修改名称与简称…") {
                    beginEditingAgentLabels(for: agent.source)
                }
                if let localKind = LocalAgentKind(rawValue: agent.id) {
                    Button("更换数据目录…") {
                        agentBridge.chooseDirectory(for: localKind)
                    }
                    if agentBridge.directory(for: localKind) != nil {
                        Button("断开目录连接") {
                            agentBridge.disconnect(localKind)
                        }
                    }
                }
                Button("刷新状态") {
                    Task { await agentBridge.refresh() }
                }
                Divider()
                Button("移除此 Agent", role: .destructive) {
                    agentBridge.forgetDiscoveredAgent(id: agent.id)
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityIdentifier("settings.third-party-agent.manage.\(agent.id)")

            Toggle("", isOn: agentVisibility.binding(for: agent.source))
                .labelsHidden()
                .toggleStyle(.switch)
                .accessibilityIdentifier("settings.agent-visibility.\(agent.source.rawValue)")
        }
    }

    private func beginEditingAgentLabels(for source: DevTaskSource) {
        editingAgentSource = source
        editingAgentDisplayName = agentVisibility.customDisplayName(for: source)
        editingAgentShortTag = agentVisibility.customShortTag(for: source)
    }

    private func agentLabelEditorSheet(for source: DevTaskSource) -> some View {
        let defaultName = source.displayName
        let defaultTag = AgentVisibilityPreferences.defaultShortTag(
            for: source,
            resolvedDisplayName: editingAgentDisplayName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                ? defaultName
                : editingAgentDisplayName
        )
        let previewTag = editingAgentShortTag.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            ? defaultTag
            : String(editingAgentShortTag.trimmingCharacters(in: .whitespacesAndNewlines).prefix(12))

        return VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                ToolMark(id: source.rawValue, size: 18)
                    .foregroundStyle(BrandPalette.accent)
                Text("自定义名称与菜单栏简称")
                    .font(.headline)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("显示名称（概览 / 实时进度 / GitHub 卡片）")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                TextField(defaultName, text: $editingAgentDisplayName)
                    .textFieldStyle(.roundedBorder)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("菜单栏简称（留空默认 \(defaultTag)）")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                TextField(defaultTag, text: $editingAgentShortTag)
                    .textFieldStyle(.roundedBorder)
                    .font(.system(.body, design: .monospaced))
            }

            HStack(spacing: 6) {
                Text("菜单栏预览：")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 4) {
                    MenuAgentMark(source: source)
                    Text("\(previewTag)·思考")
                        .font(.caption.weight(.semibold))
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(Color.primary.opacity(0.08), in: Capsule())
            }

            Divider()

            HStack {
                if agentVisibility.hasCustomLabels(for: source) || !editingAgentDisplayName.isEmpty || !editingAgentShortTag.isEmpty {
                    Button("恢复默认") {
                        agentVisibility.resetCustomLabels(for: source)
                        editingAgentSource = nil
                    }
                    .workspaceAction()
                }
                Spacer()
                Button("取消") {
                    editingAgentSource = nil
                }
                .keyboardShortcut(.cancelAction)
                Button("保存") {
                    agentVisibility.setCustomLabels(
                        for: source,
                        displayName: editingAgentDisplayName,
                        shortTag: editingAgentShortTag
                    )
                    editingAgentSource = nil
                }
                .workspaceAction(prominent: true)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 380)
    }

    private var agentBridgeSettings: some View {
        let known = Set(agentBridge.discoveredAgents.map(\.id))
        let available = LocalAgentKind.allCases.filter { !known.contains($0.id) }
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("接入其他 Agent").font(.subheadline.weight(.semibold))
                Spacer()
                if !available.isEmpty {
                    Menu {
                        ForEach(available) { kind in
                            Button(kind.displayName + "…") {
                                agentVisibility.setEnabled(kind.source, true)
                                agentBridge.chooseDirectory(for: kind)
                            }
                                .disabled(agentBridge.isConnecting(kind))
                                .accessibilityIdentifier("settings.local-agent.choose.\(kind.id)")
                        }
                    } label: {
                        Label("选择预设", systemImage: "plus")
                    }
                    .fixedSize()
                    .controlSize(.small)
                    .help("选择工具后，只授权它的数据目录。也可以把下方提示词交给 Agent。")
                    .accessibilityIdentifier("settings.local-agent.presets")
                }
            }
            ForEach(available) { kind in
                if agentBridge.isConnecting(kind) {
                    Text("正在读取 \(kind.displayName)…").font(.caption).foregroundStyle(.secondary)
                } else if let issue = agentBridge.issue(for: kind) {
                    Text("\(kind.displayName) · \(issue)").font(.caption).foregroundStyle(.orange)
                }
            }
            if agentVisibility.usesExplicitMonitoring {
                Toggle("读取 Agent 提交到本机的桥接报告", isOn: Binding(
                    get: { agentVisibility.monitorBridge },
                    set: { agentVisibility.setBridgeEnabled($0) }
                )).toggleStyle(.switch)
            }
            ThirdPartyAgentPromptView()
        }
    }

    private func menuBarOption(_ title: LocalizedStringKey, detail: LocalizedStringKey,
                               isOn: Binding<Bool>, id: String) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.body.weight(.medium))
                Text(detail).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .toggleStyle(.switch)
        .accessibilityIdentifier("settings.dynamic-island.\(id)")
    }

    private func macIslandAndMenuBarSheet(width: CGFloat, height: CGFloat) -> some View {
        @Bindable var islandBind = island
        @Bindable var sounds = VesselSoundService.shared
        let sheetWidth = min(InstrumentMetrics.sheetMaxWidth, width)

        return VStack(alignment: .center, spacing: 0) {
            VStack(alignment: .leading, spacing: 16) {
                HStack(spacing: 10) {
                    Image(systemName: "menubar.rectangle")
                        .font(.system(size: 16, weight: .medium))
                        .foregroundStyle(BrandPalette.ink)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(island.isEnabled ? "菜单栏胶囊" : "菜单栏图标").font(.callout.weight(.semibold)).foregroundStyle(BrandPalette.ink)
                        Text(AppLocalization.localize(island.isEnabled ? island.statusText : "仅显示静态图标，点按查看用量"))
                            .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 8)
                    if island.isEnabled {
                        Button("预览胶囊") { island.previewIsland() }
                            .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                            .help("查看实际大小")
                    }
                }

                Rectangle().fill(BrandPalette.hairline()).frame(height: 1)

                menuBarOption("启用菜单栏胶囊", detail: "同时显示最多 4 个任务，点按查看进度与额度。",
                              isOn: $islandBind.isEnabled, id: "mode")

                if island.isEnabled {
                    Rectangle().fill(BrandPalette.hairline()).frame(height: 1)
                    menuBarOption("只显示 Agent 活动", detail: "隐藏切号与额度提醒，点按仍可查看详情。",
                                  isOn: $islandBind.activityOnly, id: "activity-only")
                    Rectangle().fill(BrandPalette.hairline()).frame(height: 1)
                    HStack(spacing: 14) {
                        VStack(alignment: .leading, spacing: 2) {
                            Text("空闲时菜单栏形态").font(.callout.weight(.semibold)).foregroundStyle(BrandPalette.ink)
                            Text(verbatim: AppLocalization.isEnglish() ? island.idleBehavior.englishSummary : island.idleBehavior.summary)
                                .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                        }
                        Spacer(minLength: 10)
                        CohesiveSegmentedBar(
                            items: DynamicIslandPreferences.IdleBehavior.allCases.map {
                                .init($0, title: AppLocalization.isEnglish() ? $0.englishTitle : $0.title)
                            },
                            selection: $islandBind.idleBehavior,
                            expandsHorizontally: false,
                            label: "空闲时菜单栏形态",
                            compact: true
                        )
                        .fixedSize()
                        .accessibilityIdentifier("settings.dynamic-island.idle-behavior")
                    }
                }

                Rectangle().fill(BrandPalette.hairline()).frame(height: 1)

                menuBarOption("启用水声反馈", detail: "任务完成、等待审批或额度重置回满时播放，息屏与免打扰时静音。",
                              isOn: $sounds.isEnabled, id: "vessel-sounds")

                HStack(spacing: 10) {
                    Text("试听提示音").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    ForEach(VesselSoundService.Cue.allCases) { cue in
                        Button(AppLocalization.isEnglish() ? cue.englishTitle : cue.title) {
                            sounds.play(cue, preview: true)
                        }
                        .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                        .accessibilityIdentifier("settings.preview." + cue.id)
                    }
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 20)
            .frame(width: sheetWidth, alignment: .topLeading)
            .background { ReadingSurface(radius: InstrumentMetrics.stageRadius, emphasized: true) }
            Spacer(minLength: 0)
        }
        .frame(width: width, height: height, alignment: .top)
        .animation(FillMotion.selection(reduceMotion: reduceMotion), value: island.isEnabled)
    }

    private var macUsageAndAlertsCard: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                Image(systemName: notifications.isEnabled ? "bell.badge" : "bell.slash")
                    .font(.system(size: 20, weight: .light))
                    .frame(width: 38, height: 38)
                    .background(.primary.opacity(0.05), in: Circle())
                    .contentTransition(.symbolEffect(.replace)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 2) {
                    Text("用量与提醒").font(.callout.weight(.semibold)).foregroundStyle(BrandPalette.ink)
                    Text(verbatim: AppLocalization.localize(notifications.macAlertSummary))
                        .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer(minLength: 4)
                if notifications.authorization == .notDetermined {
                    Button("开启通知") { Task { await notifications.request(backup: store.backup) } }
                        .buttonStyle(ContinuumGlassButtonStyle(prominent: true, size: .small))
                        .accessibilityIdentifier("settings.notifications")
                } else {
                    if notifications.isEnabled {
                        Button("测试") { Task { await notifications.sendMacQuotaResetTest() } }
                            .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                            .disabled(notifications.testing)
                            .accessibilityIdentifier("settings.notifications.test")
                    }
                    Button("系统设置") { PlatformSettings.openNotifications(using: openURL) }
                        .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                }
            }
            .task { await notifications.checkMacPermission() }
            if let status = notifications.testStatus {
                Text(status).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            if let issue = notifications.usageDeliveryIssue {
                Text(issue).font(.caption).foregroundStyle(.orange).lineLimit(1)
            }
            if let error = notifications.errorMessage { Text(error).font(.caption).foregroundStyle(.red).lineLimit(1) }
            Rectangle().fill(BrandPalette.hairline()).frame(height: 1)
            VStack(spacing: 4) {
                UsageBudgetButton()
                if ModuleLibrary.shared.activity {
                    Button {
                        showingQuotaAlerts = true
                    } label: {
                        SettingsLinkRow(
                            title: "额度与重置提醒",
                            subtitle: "余量不足或恢复时提醒",
                            symbol: "gauge.with.dots.needle.33percent"
                        )
                    }.buttonStyle(WorkspacePressStyle()).accessibilityIdentifier("settings.quota-alerts")

                    Button {
                        openDetail?(.codexApprovalReminders)
                    } label: {
                        SettingsLinkRow(title: "Codex 审批提醒", subtitle: "需要人工批准时发出 Mac 通知", symbol: "hand.raised")
                    }.buttonStyle(WorkspacePressStyle()).accessibilityIdentifier("settings.codex-approval-reminders")
                }
            }
            if billingPlanningEnabled {
                Divider()
                HStack {
                    Text("订阅到期提前提醒（小时）").font(.callout)
                    Spacer()
                    TextField("24", value: $editing.draft.remindHours, format: .number)
                        .focused($editingSettings, equals: .reminder)
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 72)
                        .accessibilityLabel("提前提醒小时数")
                }
            }
            Spacer(minLength: 0)
        }
        .padding(16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background { ReadingSurface(radius: WorkspaceMetrics.radius) }
    }

    /// Clean aligned single-line footer (44pt bar, user-facing version omits internal Build number).
    private var macCompactAboutBar: some View {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "17"
        let readiness = AppDistributionReadiness(
            version: version,
            build: build,
            isDeveloperIDSigned: false,
            sparkleFeedConfigured: false
        )
        return HStack(alignment: .center, spacing: 12) {
            Text("盏 · Fill \(version)")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
                .help(readiness.channelSummary)

            Button {
                if let release = updateService.availableRelease, let url = URL(string: release.downloadURL) {
                    openURL(url)
                } else {
                    Task { await updateService.checkNow() }
                }
            } label: {
                switch updateService.state {
                case .checking:
                    HStack(spacing: 4) {
                        ProgressView().controlSize(.mini)
                        Text("检查中…")
                    }
                case .upToDate:
                    Label("已是最新", systemImage: "checkmark.circle.fill")
                        .foregroundStyle(BrandPalette.signal)
                case .updateAvailable(let release):
                    Label("有新版 \(release.version) ↗", systemImage: "arrow.down.circle.fill")
                        .foregroundStyle(BrandPalette.accent)
                case .failed:
                    Label("重试检查", systemImage: "arrow.clockwise")
                        .foregroundStyle(.secondary)
                case .idle:
                    Label("检查更新", systemImage: "arrow.triangle.2.circlepath")
                        .foregroundStyle(BrandPalette.accent)
                }
            }
            .buttonStyle(WorkspacePressStyle())
            .font(.caption.weight(.medium))
            .accessibilityIdentifier("settings.check-updates")

            if FillLaunch.localReview {
                Text("· 仅本机核验（已暂停同步与发布）")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
                    .lineLimit(1)
            }

            Spacer(minLength: 12)

            HStack(alignment: .center, spacing: 8) {
                Button("欢迎引导") {
                    reopenWelcome?()
                }
                .buttonStyle(WorkspacePressStyle())
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("settings.replay-welcome")
                Text("·").font(.caption).foregroundStyle(.tertiary)
                Button("关于") { openDetail?(.about) }
                    .buttonStyle(WorkspacePressStyle())
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("settings.about")
            }
        }
        .padding(.horizontal, 16)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background { ReadingSurface(radius: 14) }
    }
    #endif

    // MARK: - iOS Grouped Form Settings

    #if !os(macOS)

    private var iosFormBody: some View {
        EditorScroll(maxWidth: 660) {
            EditorCard {
                Button {
                    reopenWelcome?()
                } label: {
                    HStack(spacing: 12) {
                        Image(systemName: "hand.wave").frame(width: 22)
                        Text("欢迎引导").font(.callout.weight(.medium))
                        Spacer()
                        Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .foregroundStyle(.primary)
                .accessibilityIdentifier("settings.replay-welcome")
            }

            EditorCard(title: "外观与功能") {
                appearancePicker
                Divider()
                Toggle(isOn: $billingPlanningEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("订阅账本与月报")
                        Text("关闭后隐藏账本和月报，已保存的数据会保留。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.switch)
                .accessibilityIdentifier("settings.billing-planning.enabled")
                if billingPlanningEnabled {
                    Divider()
                    EditorRow(title: "统一显示币种") {
                        Picker("统一显示币种", selection: Binding(
                            get: { store.settings.effectiveDisplayCurrency.code == "USD" ? Currency.usd : Currency.cny },
                            set: { currency in
                                _ = store.setDisplayCurrency(currency)
                                editing.receive(store.settings)
                            }
                        )) {
                            Text(Currency.cny.shortLabel).tag(Currency.cny)
                            Text(Currency.usd.shortLabel).tag(Currency.usd)
                        }
                        .labelsHidden()
                        .accessibilityIdentifier("settings.display-currency")
                    }
                }
            }
            EditorCard(title: "额度与提醒") {
                HStack {
                    Label("通知", systemImage: "bell.badge")
                    Spacer()
                    if notifications.isEnabled {
                        Text("已开启").foregroundStyle(BrandPalette.accent)
                    } else if notifications.authorization == .denied {
                        Button("前往系统设置") { PlatformSettings.openNotifications(using: openURL) }
                            .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                    } else {
                        Button("开启") { Task { await notifications.request(backup: store.backup) } }
                            .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                            .accessibilityIdentifier("settings.notifications")
                    }
                }
                Divider()
                EditorRow(title: "提前提醒（小时）") {
                    TextField("24", value: $editing.draft.remindHours, format: .number)
                        .textFieldStyle(.roundedBorder)
                        .focused($editingSettings, equals: .reminder)
                        .nativeDecimalInput().labelsHidden().multilineTextAlignment(.trailing).frame(width: 100)
                        .accessibilityLabel("提前提醒小时数")
                }
                if let error = notifications.errorMessage { Text(error).font(.caption).foregroundStyle(.red) }
            }

            if CloudSyncService.signedForCloudKit && folderSync.folderName == nil {
                CloudSyncSettingsSection(service: cloud, store: store)
            } else {
                FolderSyncSettingsSection(service: folderSync, store: store)
            }

            if billingPlanningEnabled {
                EditorCard(title: "目录与月报") {
                    TextField("月报署名（选填）", text: $editing.draft.handle).textFieldStyle(.roundedBorder)
                        .nativeNoCapitalization().focused($editingSettings, equals: .handle)
                    if settingsChanged {
                        Button("保存设置") { saveSettings() }
                            .buttonStyle(ContinuumGlassButtonStyle(prominent: true, size: .small))
                            .accessibilityIdentifier("settings.save")
                    }
                }
            }

            EditorCard(title: "关于") {
                NavigationLink { AboutView() } label: {
                    aboutRow("关于应用", symbol: "info.circle")
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("settings.about")
                Divider()
                NavigationLink { PrivacyDisclaimerSettingsView() } label: {
                    aboutRow("隐私与免责声明", symbol: "hand.raised")
                }
                .buttonStyle(.plain)
                .accessibilityIdentifier("settings.privacyDisclaimer")
            }
        }
        .nativeScrollDismissesKeyboard()
        .nativeEditingBar(isEditing: editingSettings != nil) {
            Button { editingSettings = nil } label: { Image(systemName: "keyboard.chevron.compact.down") }
                .modifier(SecondaryActionStyle()).accessibilityLabel("收起键盘")
            Spacer()
            Button("完成") { editingSettings = nil; if settingsChanged { saveSettings() } }
                .modifier(PrimaryActionStyle())
        }
    }

    private func aboutRow(_ title: String, symbol: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: symbol).frame(width: 22)
            Text(LocalizedStringKey(title)).font(.callout.weight(.medium))
            Spacer()
            Image(systemName: "chevron.right").font(.caption).foregroundStyle(.tertiary)
        }
        .foregroundStyle(.primary)
        .contentShape(Rectangle())
    }

    private var appearancePicker: some View {
        Group {
            CohesiveSegmentedBar(items: [.init("system", "跟随系统"), .init("light", "浅色"), .init("dark", "深色")],
                                 selection: $appearance, expandsHorizontally: true, label: "显示模式")
                .accessibilityIdentifier("settings.appearance")
            CohesiveSegmentedBar(items: [.init("system", "跟随系统"), .init("zh-Hans", "简体中文"), .init("en", "English")],
                                 selection: AppLocalization.languageBinding(for: $appLanguage) { next in
                                     syncDefaultCurrency(for: next)
                                 },
                                 expandsHorizontally: true, label: "应用语言")
                .accessibilityIdentifier("settings.language")
        }
    }
    #endif

    private func saveSettings() {
        var value = draft
        if exchangeRates.isAutomatic {
            value.usdRate = store.settings.usdRate
            value.jpyRate = store.settings.jpyRate
            value.exchangeRatesPerUSD = store.settings.exchangeRatesPerUSD
        }
        value.displayCurrency = store.settings.displayCurrency
        value.useCustomDisplayCurrency = store.settings.useCustomDisplayCurrency
        value.customDisplayCurrency = store.settings.customDisplayCurrency
        value.customCurrencyRatesPerUSD = store.settings.customCurrencyRatesPerUSD
        guard value.usdRate.isFinite, value.usdRate > 0, value.remindHours.isFinite, value.remindHours >= 0 else {
            store.errorMessage = "提前提醒小时数不能为负数。"; return
        }
        if store.updateSettings(value) { editing.acceptReplacement(store.settings); statusText = "设置已保存" }
    }
}
