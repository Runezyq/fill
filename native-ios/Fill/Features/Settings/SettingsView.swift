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
    #if os(macOS)
    @Environment(DynamicIslandPreferences.self) private var island
    @Environment(CodexMenuBarPreferences.self) private var menuBarPreferences
    @Environment(AgentVisibilityPreferences.self) private var agentVisibility
    @Environment(AgentBridgeMonitorStore.self) private var agentBridge
    @Environment(ThirdPartyAgentPricingStore.self) private var thirdPartyPricing
    @Environment(DataTransparencyAuditStore.self) private var dataAudit
    @State private var selectingSyncFolder = false
    @State private var candidateSyncFolder: URL?
    @State private var confirmingSyncFolder = false
    @State private var syncPickerIssue: String?
    @State private var showingQuotaAlerts = false
    @State private var showingCustomCurrencySheet = false
    @State private var showingDataAudit = false
    @State private var editingAgentSource: DevTaskSource?
    @State private var editingAgentDisplayName = ""
    @State private var editingAgentShortTag = ""
    @State private var editingPricingAgent: DiscoveredThirdPartyAgent?
    @State private var launchAndDock = MacLaunchAndDockManager.shared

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
    @AppStorage("features.pro-workspace.enabled.v1") private var proWorkspaceEnabled = true
    @State private var statusText: String?
    @Binding var editing: SettingsEditSession
    var onOpenModeWizard: () -> Void = {}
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
        .task { launchAndDock.refreshLaunchStatus() }
        #else
        .localizedNavigationTitle("设置")
        .onAppear { editing.receive(store.settings) }
        .onChange(of: store.settings) { _, value in editing.receive(value) }
        #endif
        .onChange(of: appLanguage) { _, next in
            AppLocalization.applyLanguagePreference(next)
            let targetCurrency = SystemLocaleDefaults.defaultCurrency(forLanguagePreference: next)
            if store.settings.displayCurrency != targetCurrency {
                _ = store.setDisplayCurrency(targetCurrency)
                editing.receive(store.settings)
            }
        }
    }

    // MARK: - macOS Balanced Two-Column Studio Settings

    #if os(macOS)
    @State private var preferencePane = 0
    @State private var generalSectionCount = 0
    @State private var showAdvancedNotifications = false

    private var macStudioBody: some View {
        WorkspacePane(maxWidth: 856) {
            HStack(spacing: 12) {
                CohesiveSegmentedBar(items: [.init(0, "通用"), .init(1, "Agent"), .init(2, "用量与提醒"),
                                             .init(3, "菜单栏"), .init(4, "数据")],
                                     selection: $preferencePane, expandsHorizontally: true, label: "设置分类")
                    .frame(maxWidth: 516)
                    .accessibilityIdentifier("settings.pane")
                Spacer(minLength: 0)
                Button("保存更改") { saveSettings() }
                    .buttonStyle(ContinuumGlassButtonStyle(prominent: true))
                    .accessibilityIdentifier("settings.save")
                    .disabled(!settingsChanged)
                    .opacity(settingsChanged ? 1 : 0)
                    .accessibilityHidden(!settingsChanged)
                    .animation(FillMotion.selection(reduceMotion: reduceMotion), value: settingsChanged)
            }
        } content: { _ in
            WorkspaceDestination(preferencePane) { pane in
                VStack(alignment: .leading, spacing: 18) {
                    switch pane {
                    case 1:
                        if ModuleLibrary.shared.needsQuotas { macAgentVisibilityCard }
                        else { ModuleLibraryButton(introduction: true) }
                    case 2:
                        macUsageAndAlertsCard
                        if billingPlanningEnabled { macCatalogAndReportCard }
                    case 3:
                        if ModuleLibrary.shared.activity { macIslandAndMenuBarCard }
                        else { ModuleLibraryButton(introduction: true) }
                    case 4: macSyncAndBackupCard
                    default:
                        if FillLaunch.localReview {
                            Label("本次仅在本机核验，自动发布、远程推送与同步已暂停。正常重启后恢复原设置。", systemImage: "desktopcomputer")
                                .font(.callout).foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                        GeneralPreferenceSections(phase: $generalSectionCount) {
                            macAppearanceCard
                        } preferences: {
                            macLanguageAndCurrencyCard
                        } system: {
                            macStartupCard
                            macCompactAboutBar
                        }
                    }
                }
            }
        }
        .fileImporter(isPresented: $selectingSyncFolder, allowedContentTypes: [.folder], allowsMultipleSelection: false) { result in
            do {
                syncPickerIssue = nil
                candidateSyncFolder = try result.get().first
                confirmingSyncFolder = candidateSyncFolder != nil
            } catch { syncPickerIssue = "暂时无法选择同步文件夹。" }
        }
        .confirmationDialog("连接账本同步文件夹？", isPresented: $confirmingSyncFolder, titleVisibility: .visible) {
            Button("连接并合并账本") {
                guard let candidateSyncFolder else { return }
                Task { await folderSync.connect(candidateSyncFolder, store: store) }
                self.candidateSyncFolder = nil
            }
            Button("取消", role: .cancel) { candidateSyncFolder = nil }
        } message: {
            Text("Fill 会在「\(candidateSyncFolder?.lastPathComponent ?? "")」中合并账本与 Codex 额度摘要。请确认这是你自己的私有文件夹。")
        }
        .workspaceSheet(isPresented: $showingQuotaAlerts) {
            CodexQuotaAlertSettingsView()
        }
        .workspaceSheet(isPresented: $showingDataAudit) {
            DataTransparencyAuditSheet()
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

    /// A miniature of the current window, following the same system appearance and accent.
    private struct AppearanceSample: View {
        @Environment(\.colorSchemeContrast) private var contrast

        var body: some View {
            let shape = RoundedRectangle(cornerRadius: 8, style: .continuous)
            HStack(spacing: 0) {
                VStack(spacing: 4) {
                    ForEach(0..<3, id: \.self) { i in
                        Capsule().fill(i == 0 ? BrandPalette.control : BrandPalette.ink.opacity(0.21))
                            .frame(width: 10, height: 3)
                    }
                }
                .frame(width: 18, height: 42)
                .background(BrandPalette.mist.opacity(0.45))
                VStack(alignment: .leading, spacing: 5) {
                    Capsule().fill(BrandPalette.ink).frame(width: 16, height: 3)
                    HStack(alignment: .bottom, spacing: 2) {
                        ForEach([5, 9, 7, 14, 11], id: \.self) { height in
                            Capsule().fill(BrandPalette.tide).frame(width: 4, height: CGFloat(height))
                        }
                    }
                }.padding(.horizontal, 9)
            }
            .background(BrandPalette.sheet)
            .clipShape(shape)
            .overlay(shape.strokeBorder(BrandPalette.ink.opacity(contrast == .increased ? 0.50 : 0.16), lineWidth: 1))
            .accessibilityHidden(true)
            .allowsHitTesting(false)
        }
    }

    private var macAppearanceCard: some View {
        ContinuumCard(padding: 18, cornerRadius: 18, emphasized: true) {
            HStack(spacing: 12) {
                AppearanceSample()
                Text("外观").font(.headline).foregroundStyle(BrandPalette.ink)
                Spacer(minLength: 12)
                CohesiveSegmentedBar(items: [.init("system", "跟随系统", symbol: "circle.lefthalf.filled"),
                                             .init("light", "浅色", symbol: "sun.max"),
                                             .init("dark", "深色", symbol: "moon")],
                                     selection: $appearance, expandsHorizontally: true, label: "外观", compact: true)
                    .frame(width: 262)
                    .accessibilityIdentifier("settings.appearance")
            }
            Divider()
            CodexLogoPicker()
            CodexLogoPicker(menu: true)
        }
    }

    private var macLanguageAndCurrencyCard: some View {
        ContinuumCard(padding: 18, cornerRadius: 18) {
            HStack {
                Label { Text("主题强调色") } icon: { Image(systemName: "paintpalette").frame(width: 20).foregroundStyle(BrandPalette.tide) }
                Spacer()
                Picker("主题强调色", selection: Binding(
                    get: { BrandThemeStore.shared.tone },
                    set: { BrandThemeStore.shared.tone = $0 }
                )) {
                    ForEach(AppAccentTone.allCases) { tone in Text(LocalizedStringKey(tone.title)).tag(tone) }
                }.labelsHidden().pickerStyle(.menu).frame(width: 156)
                    .accessibilityIdentifier("settings.accent-tone")
            }
            if BrandThemeStore.shared.tone == .custom {
                HStack(spacing: 8) {
                    Text(BrandThemeStore.shared.customHex).font(.callout.monospaced()).foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    ForEach(AppAccentSwatch.curated) { swatch in
                        let isPicked = BrandThemeStore.shared.tone == .custom
                            && BrandThemeStore.shared.customHex.caseInsensitiveCompare(swatch.hex) == .orderedSame
                        Button {
                            withAnimation(FillMotion.selection(reduceMotion: reduceMotion)) {
                                BrandThemeStore.shared.customHex = swatch.hex
                                BrandThemeStore.shared.tone = .custom
                            }
                        } label: {
                            Circle()
                                .fill(AppAccentTone.color(fromHex: swatch.hex))
                                .frame(width: 18, height: 18)
                                .overlay {
                                    Circle()
                                        .strokeBorder(Color.white.opacity(0.65), lineWidth: isPicked ? 2 : 0.6)
                                }
                                .overlay {
                                    if isPicked {
                                        Circle()
                                            .strokeBorder(AppAccentTone.color(fromHex: swatch.hex), lineWidth: 1.5)
                                            .padding(-2.5)
                                    }
                                }
                        }
                        .buttonStyle(WorkspacePressStyle())
                        .help("\(swatch.name) (\(swatch.hex))")
                        .accessibilityLabel("自定义颜色：\(swatch.name)")
                    }
                    Divider().frame(height: 16)
                    ColorPicker(
                        "自选颜色",
                        selection: Binding(
                            get: { BrandThemeStore.shared.customColor },
                            set: { BrandThemeStore.shared.customColor = $0 }
                        ),
                        supportsOpacity: false
                    )
                    .labelsHidden()
                    .help("打开系统取色器，自由选择任意强调色")
                    .accessibilityIdentifier("settings.accent-custom-picker")
                    Text("自选")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }
                .padding(.top, 2)
            }
            Divider()
            HStack {
                Label { Text("应用语言") } icon: { Image(systemName: "globe").frame(width: 20).foregroundStyle(BrandPalette.tide) }
                Spacer()
                Picker("应用语言", selection: $appLanguage) {
                    Text("跟随系统").tag("system")
                    Text("简体中文").tag("zh-Hans")
                    Text(verbatim: "English").tag("en")
                }.labelsHidden().pickerStyle(.menu).frame(width: 156)
                    .accessibilityIdentifier("settings.language")
            }
            if AppLocalization.needsRestart(for: appLanguage) {
                HStack {
                    Text("切换语言将在重启应用后生效").font(.callout).foregroundStyle(.secondary)
                    Spacer()
                    Button("立即重启") { AppLocalization.relaunchApp() }
                }
            }
            Divider()
            HStack {
                VStack(alignment: .leading, spacing: 4) {
                    Label { Text("默认显示币种") } icon: { Image(systemName: "banknote").frame(width: 20).foregroundStyle(BrandPalette.tide) }
                    Text(exchangeRateCaption).font(.callout.monospacedDigit())
                        .padding(.leading, 28)
                        .foregroundStyle(store.settings.useCustomDisplayCurrency
                            && store.settings.customDisplayCurrency.map({ !Finance.hasRate(for: $0.code, settings: store.settings) }) == true
                            ? Color.orange : Color.secondary)
                }
                Spacer(minLength: 6)
                if selectedDisplayCurrencyTab == .custom {
                    Button("更改币种…") { showingCustomCurrencySheet = true }
                        .buttonStyle(.link)
                }
                Button {
                    Task { await exchangeRates.refreshAllRatesIfNeeded(force: true, apply: store.applyExchangeRateTable) }
                } label: { Image(systemName: "arrow.clockwise").frame(width: 24, height: 24) }
                    .buttonStyle(WorkspacePressStyle()).disabled(exchangeRates.isRefreshing)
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

    private var macStartupCard: some View {
        ContinuumCard(padding: 18, cornerRadius: 16) {
            ModuleLibraryButton()

            Divider()

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("隐藏程序坞图标").font(.subheadline.weight(.medium))
                    Text("从菜单栏打开主窗口")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 10)
                Toggle("", isOn: Binding(get: {
                    launchAndDock.hideDockIcon
                }, set: { hidden in
                    launchAndDock.hideDockIcon = hidden
                }))
                .labelsHidden()
                .toggleStyle(.switch)
                .accessibilityIdentifier("settings.hide-dock-icon")
            }

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("登录时启动").font(.subheadline.weight(.medium))
                    Text(AppLocalization.localize(launchAndDock.launchStatusSummary))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 10)
                Toggle("", isOn: Binding(get: {
                    launchAndDock.isLaunchAtLoginEnabled
                }, set: { enabled in
                    Task { await launchAndDock.setLaunchAtLogin(enabled) }
                }))
                .labelsHidden()
                .toggleStyle(.switch)
                .disabled(launchAndDock.isUpdatingLaunch)
                .accessibilityIdentifier("settings.launch-at-login")
            }

            if launchAndDock.requiresSystemApproval {
                HStack {
                    Text("需要在系统登录项中允许开启").font(.caption).foregroundStyle(.secondary)
                    Spacer()
                    Button("打开登录项设置") { launchAndDock.openSystemLoginItemsSettings() }
                        .buttonStyle(ContinuumGlassButtonStyle())
                }
            }
            if let launchIssue = launchAndDock.launchIssue {
                Label(launchIssue, systemImage: "exclamationmark.circle").font(.caption).foregroundStyle(.orange)
            }
        }
    }

    private var macAgentVisibilityCard: some View {
        let discovered = agentBridge.discoveredAgents
        return ContinuumCard(padding: 18, cornerRadius: 18) {
            SettingsCardHeader(title: "显示的 Agent", symbol: "slider.horizontal.3")
            Text(agentVisibility.usesExplicitMonitoring
                 ? "开启后会读取该工具的本机记录。关闭时暂停读取，保留已授权的目录。"
                 : "单独开关要在实时进度、菜单栏胶囊、算力日历与 GitHub 卡片中显示的 AI 工具。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            VStack(spacing: 10) {
                ForEach(DevTaskSource.allCases, id: \.rawValue) { source in
                    HStack(spacing: 10) {
                        ToolMark(id: source.rawValue, size: 26)
                        VStack(alignment: .leading, spacing: 1) {
                            HStack(spacing: 6) {
                                Text(agentVisibility.displayName(for: source))
                                    .font(.subheadline.weight(.medium))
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
                                .fixedSize(horizontal: false, vertical: true)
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
                            .accessibilityIdentifier("settings.agent-visibility.\(source.rawValue)")
                    }
                }

                if !discovered.isEmpty {
                    Divider()
                        .padding(.vertical, 2)
                    ForEach(discovered) { agent in
                        discoveredThirdPartyAgentRow(agent)
                    }
                }
            }
            Divider()
            agentBridgeSettings
            Divider()
            dataTransparencyRow
        }
    }

    private var dataTransparencyRow: some View {
        HStack(spacing: 10) {
            Image(systemName: dataAudit.hasIssues ? "exclamationmark.shield.fill" : "checkmark.shield.fill")
                .font(.caption.weight(.semibold))
                .foregroundStyle(dataAudit.hasIssues ? BrandPalette.warning : BrandPalette.signal)
                .frame(width: 24, height: 24)
                .background(
                    (dataAudit.hasIssues ? BrandPalette.warning : BrandPalette.signal).opacity(0.11),
                    in: RoundedRectangle(cornerRadius: 7, style: .continuous)
                )
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text("数据源体检与读取透明")
                        .font(.subheadline.weight(.medium))
                    if dataAudit.hasIssues {
                        Text("\(dataAudit.issueCount) 项异常")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(BrandPalette.warning)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(BrandPalette.warning.opacity(0.12), in: Capsule())
                    } else if let report = dataAudit.report {
                        Text("\(report.activeNormalCount) 源就绪")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(BrandPalette.signal)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(BrandPalette.signal.opacity(0.10), in: Capsule())
                    }
                }
                Text("核查每个数据源读取路径、字段白名单与 agent-bridge JSON 校验诊断")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Button("查看清单") {
                showingDataAudit = true
            }
            .buttonStyle(ContinuumGlassButtonStyle(prominent: dataAudit.hasIssues))
            .controlSize(.small)
            .accessibilityIdentifier("settings.data-transparency.open")
        }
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

    private var macIslandAndMenuBarCard: some View {
        @Bindable var islandBind = island
        @Bindable var menuBind = menuBarPreferences
        return ContinuumCard(padding: 18, cornerRadius: 18) {
            SettingsCardHeader(title: "菜单栏灵动胶囊", symbol: "sparkles.rectangle.stack")
            CodexLogoPicker(menu: true)
            Divider()

            HStack(spacing: 8) {
                ContinuumPulseDot(
                    color: island.isNativeActive ? BrandPalette.accent : Color.secondary.opacity(0.5),
                    active: island.isNativeActive,
                    dotSize: 6
                )
                Text(AppLocalization.localize(island.statusText))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(island.isNativeActive ? .primary : .secondary)
                    .fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                if !island.areSystemActivitiesEnabled {
                    Button("系统设置") { PlatformSettings.openNotifications(using: openURL) }
                        .buttonStyle(ContinuumGlassButtonStyle())
                }
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 7)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 10, style: .continuous))

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("启用菜单栏胶囊")
                        .font(.subheadline.weight(.medium))
                    Text("使用原生加宽菜单栏胶囊，支持最多 4 项并发任务分格展示，点击展开实时进度与额度面板。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 10)
                Toggle("启用菜单栏胶囊", isOn: $islandBind.isEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .accessibilityIdentifier("settings.dynamic-island.mode")
            }

            Divider()

            if island.isEnabled {
                Toggle(isOn: $islandBind.autoHideWhenIdle) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("空闲时自动隐藏")
                            .font(.subheadline.weight(.medium))
                        Text("已监测的 Agent 全部空闲 \(DynamicIslandPreferences.idleHideDelaySeconds) 秒后隐藏。有新任务、待审批或待回复时自动显示。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
                .toggleStyle(.switch)
                .accessibilityIdentifier("settings.dynamic-island.auto-hide")

                HStack {
                    Text("灵动胶囊实时预览").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    Spacer()
                    Button("预览灵动胶囊") {
                        island.previewIsland()
                    }
                    .buttonStyle(ContinuumGlassButtonStyle())
                }
            } else {
                HStack {
                    Text("经典状态栏下拉布局").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    Spacer()
                    CohesiveSegmentedBar(
                        items: CodexMenuBarPreferences.Mode.allCases.map { .init($0, title: $0.title) },
                        selection: $menuBind.mode
                    )
                    .accessibilityIdentifier("settings.menu-bar.mode")
                }

                if menuBarPreferences.mode == .custom {
                    VStack(spacing: 6) {
                        ForEach(CodexMenuBarPreferences.Field.allCases, id: \.self) { field in
                            Toggle(field.title, isOn: Binding(get: {
                                menuBarPreferences.customFields.contains(field)
                            }, set: {
                                menuBarPreferences.set(field, visible: $0)
                            }))
                            .toggleStyle(.switch)
                            .disabled(menuBarPreferences.customFields == [field])
                            .accessibilityIdentifier("settings.menu-bar.\(field.rawValue)")
                        }
                    }
                }
            }
        }
    }

    private var macUsageAndAlertsCard: some View {
        ContinuumCard(padding: 18, cornerRadius: 18) {
            SettingsCardHeader(title: "额度提醒与通知", symbol: "bell")
            VStack(spacing: 2) {
                if !ModuleLibrary.shared.activity && !ModuleLibrary.shared.spending {
                    ModuleLibraryButton(introduction: true)
                }
                UsageBudgetButton()
                if ModuleLibrary.shared.activity {
                    Button {
                        showingQuotaAlerts = true
                    } label: {
                        SettingsLinkRow(
                            title: "额度低位、重置提醒与自动续跑",
                            subtitle: "配置 5h / 7d 剩余 20% / 10% 低位预警、双窗可用重置提醒与自动续跑",
                            symbol: "gauge.with.dots.needle.33percent"
                        )
                    }.buttonStyle(WorkspacePressStyle()).accessibilityIdentifier("settings.quota-alerts")

                    NavigationLink(value: MacDetailRoute.codexApprovalReminders) {
                        SettingsLinkRow(title: "Codex 审批提醒", subtitle: "需要人工批准时发出 Mac 通知", symbol: "hand.raised")
                    }.buttonStyle(WorkspacePressStyle()).accessibilityIdentifier("settings.codex-approval-reminders")

                    DisclosureGroup("高级扩展（手机推送与自动化）",
                                    isExpanded: $showAdvancedNotifications.animation(FillMotion.page(reduceMotion: reduceMotion))) {
                        VStack(spacing: 2) {
                            NavigationLink(value: MacDetailRoute.remoteSentinel) {
                                SettingsLinkRow(
                                    title: "手机推送哨兵",
                                    subtitle: "卡在审批、长任务完成或额度恢复时推 Bark / 飞书 / 钉钉 / 企微",
                                    symbol: "antenna.radiowaves.left.and.right"
                                )
                            }.buttonStyle(WorkspacePressStyle()).accessibilityIdentifier("settings.pro-remote-sentinel")

                            NavigationLink(value: MacDetailRoute.automationPlugins) {
                                SettingsLinkRow(
                                    title: "自动化与快捷指令",
                                    subtitle: "Apple 快捷指令与提示音钩子",
                                    symbol: "bolt.badge.automatic"
                                )
                            }.buttonStyle(WorkspacePressStyle()).accessibilityIdentifier("settings.pro-automation-plugins")
                        }
                        .padding(.top, 4)
                    }
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                    .padding(.top, 6)
                }
            }

            Divider()

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Label("系统通知", systemImage: "bell.badge").font(.subheadline.weight(.medium))
                    Text(notifications.macAlertSummary).font(.callout).foregroundStyle(.secondary)
                }
                Spacer(minLength: 0)
                if notifications.authorization == .notDetermined {
                    Button("开启通知") { Task { await notifications.request(backup: store.backup) } }
                        .buttonStyle(ContinuumGlassButtonStyle(prominent: true))
                        .accessibilityIdentifier("settings.notifications")
                } else {
                    if notifications.isEnabled {
                        Button("发送测试") { Task { await notifications.sendMacQuotaResetTest() } }
                            .buttonStyle(ContinuumGlassButtonStyle())
                            .disabled(notifications.testing)
                            .accessibilityIdentifier("settings.notifications.test")
                    }
                    Button("系统设置") { PlatformSettings.openNotifications(using: openURL) }
                        .buttonStyle(ContinuumGlassButtonStyle())
                }
            }
            .task { await notifications.checkMacPermission() }
            if let status = notifications.testStatus {
                Text(status).font(.callout).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            if let issue = notifications.usageDeliveryIssue {
                Text(issue).font(.caption).foregroundStyle(.orange)
            }

            if billingPlanningEnabled {
                HStack {
                    Text("到期提前提醒（小时）").font(.subheadline)
                    Spacer()
                    TextField("24", value: $editing.draft.remindHours, format: .number)
                        .focused($editingSettings, equals: .reminder)
                        .textFieldStyle(.roundedBorder)
                        .multilineTextAlignment(.trailing)
                        .frame(width: 76)
                        .accessibilityLabel("提前提醒小时数")
                }
            }
            if let error = notifications.errorMessage { Text(error).font(.caption).foregroundStyle(.red) }
        }
    }

    private var macSyncAndBackupCard: some View {
        ContinuumCard(padding: 18, cornerRadius: 18) {
            SettingsCardHeader(title: "同步与备份", symbol: "externaldrive")
            if let folder = folderSync.folderName {
                LabeledContent("同步文件夹", value: folder).font(.subheadline)
            }
            Label(AppLocalization.localize(folderSync.detail), systemImage: "folder.badge.gearshape")
                .font(.caption)
                .foregroundStyle(.secondary)
                .accessibilityIdentifier("settings.folder-sync.status")
            if let syncPickerIssue { Text(syncPickerIssue).font(.caption).foregroundStyle(.red) }

            HStack(spacing: 8) {
                Button(folderSync.folderName == nil ? "选择同步文件夹…" : "更换文件夹…") { selectingSyncFolder = true }
                    .buttonStyle(ContinuumGlassButtonStyle())
                    .disabled(folderSync.isSyncing)
                    .accessibilityIdentifier("settings.folder-sync.select")
                if folderSync.folderName != nil {
                    Button("立即检查") { Task { await folderSync.sync(store: store) } }
                        .buttonStyle(ContinuumGlassButtonStyle())
                        .disabled(folderSync.isSyncing)
                    Button("断开") { folderSync.disconnect() }
                        .buttonStyle(ContinuumGlassButtonStyle())
                        .disabled(folderSync.isSyncing)
                }
            }

            Divider()

            NavigationLink(value: MacDetailRoute.backupCenter(openImport: false)) {
                SettingsLinkRow(title: "备份与恢复中心", subtitle: "自动快照、恢复预览与 JSON 迁移", symbol: "externaldrive.badge.timemachine")
            }
            .buttonStyle(WorkspacePressStyle())
            .accessibilityIdentifier("settings.backup-center")
        }
    }

    private var macCatalogAndReportCard: some View {
        ContinuumCard(padding: 18, cornerRadius: 18) {
            SettingsCardHeader(title: "目录与月报", symbol: "tag")

            NavigationLink(value: MacDetailRoute.pricingCatalog) {
                SettingsLinkRow(title: "价格目录", subtitle: "查看或刷新本机模型与套餐参考价", symbol: "tag")
            }
            .buttonStyle(WorkspacePressStyle())
            .accessibilityIdentifier("settings.pricing")

            Divider()

            HStack {
                Text("月报署名").font(.subheadline)
                Spacer()
                TextField("选填，如 @你的昵称", text: $editing.draft.handle)
                    .focused($editingSettings, equals: .handle)
                    .textFieldStyle(.roundedBorder)
                    .frame(maxWidth: 200)
            }

            if settingsChanged {
                Button("保存设置") { saveSettings() }
                    .buttonStyle(ContinuumGlassButtonStyle(prominent: true))
                    .accessibilityIdentifier("settings.save")
            }
        }
    }

    /// Clean aligned single-line footer (user-facing version omits internal Build number).
    private var macCompactAboutBar: some View {
        let version = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0.0"
        let build = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "17"
        let readiness = AppDistributionReadiness(
            version: version,
            build: build,
            isDeveloperIDSigned: false,
            sparkleFeedConfigured: false
        )
        return ContinuumCard(padding: 14, cornerRadius: 16) {
            HStack(alignment: .center, spacing: 12) {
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

                Spacer(minLength: 12)

                HStack(alignment: .center, spacing: 8) {
                    NavigationLink("使用指南", value: MacDetailRoute.gettingStartedGuide)
                        .buttonStyle(WorkspacePressStyle())
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("settings.guide")
                    Text("·").font(.caption).foregroundStyle(.tertiary)
                    NavigationLink("关于", value: MacDetailRoute.about)
                        .buttonStyle(WorkspacePressStyle())
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("settings.about")
                    Text("·").font(.caption).foregroundStyle(.tertiary)
                    NavigationLink("隐私", value: MacDetailRoute.privacy)
                        .buttonStyle(WorkspacePressStyle())
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("settings.privacy")
                    Text("·").font(.caption).foregroundStyle(.tertiary)
                    NavigationLink("免责声明", value: MacDetailRoute.disclaimer)
                        .buttonStyle(WorkspacePressStyle())
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityIdentifier("settings.disclaimer")
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }
    #endif

    // MARK: - iOS Grouped Form Settings

    #if !os(macOS)
    @AppStorage("features.api-budget.enabled.v1") private var mobileBudgets = true
    @AppStorage("features.team-studio.enabled.v1") private var mobileTeam = false

    @AppStorage(CodexLogo.appKey) private var mobileCodexLogo = CodexLogo.classic

    private var iosFormBody: some View {
        Form {
            Section {
                NavigationLink { BackupCenterView() } label: {
                    Label("备份与恢复", systemImage: "externaldrive.badge.timemachine")
                }.accessibilityIdentifier("settings.backup-center")
                NavigationLink { GettingStartedGuide() } label: { Label("使用指南", systemImage: "book.closed") }
                    .accessibilityIdentifier("settings.guide")
            }

            Section("外观与功能") {
                appearancePicker
                HStack(spacing: 10) {
                    ToolMark(id: "codex", size: 24)
                    Picker("Codex 图标", selection: $mobileCodexLogo) {
                        ForEach(CodexLogo.allCases, id: \.self) { logo in
                            Text(verbatim: logo.title).tag(logo)
                        }
                    }
                    .pickerStyle(.segmented)
                    .accessibilityIdentifier("settings.codex.logo.app")
                }
                Picker("主题强调色", selection: Binding(
                    get: { BrandThemeStore.shared.tone },
                    set: { BrandThemeStore.shared.tone = $0 }
                )) {
                    ForEach(AppAccentTone.allCases) { tone in
                        Text(tone.title).tag(tone)
                    }
                }
                .accessibilityIdentifier("settings.accent-tone")
                HStack(spacing: 10) {
                    ForEach(AppAccentSwatch.curated) { swatch in
                        let isPicked = BrandThemeStore.shared.tone == .custom
                            && BrandThemeStore.shared.customHex.caseInsensitiveCompare(swatch.hex) == .orderedSame
                        Button {
                            BrandThemeStore.shared.customHex = swatch.hex
                            BrandThemeStore.shared.tone = .custom
                        } label: {
                            Circle()
                                .fill(AppAccentTone.color(fromHex: swatch.hex))
                                .frame(width: 22, height: 22)
                                .overlay {
                                    if isPicked {
                                        Circle()
                                            .strokeBorder(Color.primary.opacity(0.65), lineWidth: 2)
                                            .padding(-2)
                                    }
                                }
                        }
                        .buttonStyle(.plain)
                    }
                    Spacer()
                    ColorPicker(
                        "自选颜色",
                        selection: Binding(
                            get: { BrandThemeStore.shared.customColor },
                            set: { BrandThemeStore.shared.customColor = $0 }
                        ),
                        supportsOpacity: false
                    )
                    .labelsHidden()
                    .accessibilityIdentifier("settings.accent-custom-picker")
                }
                Toggle(isOn: $billingPlanningEnabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("订阅账本与月报")
                        Text("关闭后隐藏账本和月报，已保存的数据会保留。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                }
                .accessibilityIdentifier("settings.billing-planning.enabled")
                Toggle("用量热力图", isOn: $proWorkspaceEnabled)
                Toggle("API 预算", isOn: $mobileBudgets)
                Toggle("团队用量摘要", isOn: $mobileTeam)
                if billingPlanningEnabled {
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
                    .accessibilityIdentifier("settings.display-currency")
                }
            }
            Section {
                if billingPlanningEnabled {
                    NavigationLink { AIServicesUsageView() } label: {
                        Label("AI 组织账单", systemImage: "chart.bar.xaxis")
                    }.accessibilityIdentifier("settings.ai-services-usage")
                }
                HStack {
                    Label("通知", systemImage: "bell.badge")
                    Spacer()
                    if notifications.isEnabled {
                        Text("已开启").foregroundStyle(BrandPalette.accent)
                    } else if notifications.authorization == .denied {
                        Button("前往系统设置") { PlatformSettings.openNotifications(using: openURL) }
                            .modifier(SecondaryActionStyle())
                    } else {
                        Button("开启") { Task { await notifications.request(backup: store.backup) } }
                            .modifier(SecondaryActionStyle())
                            .accessibilityIdentifier("settings.notifications")
                    }
                }
                LabeledContent("提前提醒（小时）") {
                    TextField("24", value: $editing.draft.remindHours, format: .number)
                        .focused($editingSettings, equals: .reminder)
                        .nativeDecimalInput().labelsHidden().multilineTextAlignment(.trailing).frame(maxWidth: 100)
                        .accessibilityLabel("提前提醒小时数")
                }
                if let error = notifications.errorMessage { Text(error).font(.caption).foregroundStyle(.red) }
            } header: {
                SettingsSectionHeader(title: "额度与提醒", symbol: "bell")
            }

            if CloudSyncService.signedForCloudKit && folderSync.folderName == nil {
                CloudSyncSettingsSection(service: cloud, store: store)
            } else {
                FolderSyncSettingsSection(service: folderSync, store: store)
            }

            if billingPlanningEnabled {
                Section {
                    NavigationLink { PricingCatalogSettingsView(service: store.pricing) } label: {
                        Label("价格目录", systemImage: "tag")
                    }
                    .accessibilityIdentifier("settings.pricing")
                    TextField("月报署名（选填）", text: $editing.draft.handle).nativeNoCapitalization().focused($editingSettings, equals: .handle)
                    if settingsChanged {
                        Button("保存设置") { saveSettings() }
                            .accessibilityIdentifier("settings.save")
                    }
                } header: {
                    SettingsSectionHeader(title: "目录与月报", symbol: "chart.pie")
                }
            }

            Section("关于") {
                NavigationLink { AboutView() } label: { Label("关于应用", systemImage: "info.circle") }
                    .accessibilityIdentifier("settings.about")
                NavigationLink { PrivacyView() } label: { Label("数据隐私", systemImage: "hand.raised") }
                    .accessibilityIdentifier("settings.privacy")
            }
        }
        .nativeGroupedForm()
        .scrollContentBackground(.hidden)
        .background { AppBackdrop() }
        .nativeEditingBar(isEditing: editingSettings != nil) {
            Button { editingSettings = nil } label: { Image(systemName: "keyboard.chevron.compact.down") }
                .modifier(SecondaryActionStyle()).accessibilityLabel("收起键盘")
            Spacer()
            Button("完成") { editingSettings = nil; if settingsChanged { saveSettings() } }
                .modifier(PrimaryActionStyle())
        }
    }

    private var appearancePicker: some View {
        Group {
            CohesiveSegmentedBar(items: [.init("system", "跟随系统"), .init("light", "浅色"), .init("dark", "深色")],
                                 selection: $appearance, expandsHorizontally: true, label: "显示模式")
                .accessibilityIdentifier("settings.appearance")
            CohesiveSegmentedBar(items: [.init("system", "跟随系统"), .init("zh-Hans", "简体中文"), .init("en", "English")],
                                 selection: $appLanguage, expandsHorizontally: true, label: "应用语言")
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

#if os(macOS)
/// Commit the toolbar first, then append the three control groups from
/// top to bottom. State lives above the category switch, so returning to
/// General never replays this first-open sequence.
private struct GeneralPreferenceSections<Appearance: View, Preferences: View, System: View>: View {
    @Binding var phase: Int
    @ViewBuilder var appearance: () -> Appearance
    @ViewBuilder var preferences: () -> Preferences
    @ViewBuilder var system: () -> System
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            if phase >= 1 { appearance().transition(.opacity) }
            if phase >= 2 { preferences().transition(.opacity) }
            if phase >= 3 { system().transition(.opacity) }
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .animation(reduceMotion ? nil : FillMotion.gentleFade, value: phase)
        .pageTask {
            // Leave a presentation opportunity between expensive native menu
            // layouts. This task is cancelled when the page goes inactive.
            while phase < 3 {
                do { try await Task.sleep(for: .seconds(1.0 / 60)) }
                catch { return }
                guard !Task.isCancelled else { return }
                phase += 1
            }
        }
    }
}
#endif
