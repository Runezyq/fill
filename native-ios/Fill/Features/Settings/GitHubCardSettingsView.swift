#if os(macOS)
import AppKit
import SwiftUI
import FillCore
import UniformTypeIdentifiers

/// Preserve the editor's unsaved title and period across switches. Only the
/// visible pane contributes to the scroll height or responds to input.
private struct SharePane: ViewModifier {
    let visible: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .fixedSize(horizontal: false, vertical: true)
            .frame(height: visible ? nil : 0, alignment: .top)
            .animation(nil, value: visible)
            // Resolve layout once per pane instead of animating its individual controls.
            .geometryGroup()
            .opacity(visible ? 1 : 0)
            .offset(y: visible || reduceMotion ? 0 : 4)
            .animation(visible ? FillMotion.page(reduceMotion: reduceMotion) : nil, value: visible)
            .allowsHitTesting(visible)
            .accessibilityHidden(!visible)
            .disabled(!visible)
    }
}

/// Shares the exact same SVG layout used by the publisher.
struct GitHubCardRenderedPair {
    typealias Layout = GitHubCardReadmeSnippet.Layout
    let stats: NSImage
    let daily: NSImage

    init?(statsSVG: String, dailySVG: String) {
        guard let stats = NSImage(data: Data(statsSVG.utf8)), let daily = NSImage(data: Data(dailySVG.utf8)) else { return nil }
        self.stats = stats
        self.daily = daily
    }
    /// Use the same scale and SVG source as the preview for all three PNG layouts.
    @MainActor
    func png(layout: Layout, background: Color) -> Data? {
        let combined = layout == .pair
        let view = HStack(alignment: .top, spacing: 16) {
            if layout != .daily {
                Image(nsImage: stats).resizable().frame(width: stats.size.width, height: stats.size.height)
            }
            if layout != .totals {
                Image(nsImage: daily).resizable().frame(width: daily.size.width, height: daily.size.height)
            }
        }.padding(combined ? 16 : 0).background(combined ? background : Color.clear)
        let renderer = ImageRenderer(content: view)
        renderer.scale = 2
        guard let rendered = renderer.cgImage else { return nil }
        return NSBitmapImageRep(cgImage: rendered).representation(using: .png, properties: [:])
    }

}

@MainActor
@Observable
private final class GitHubCardPreviewModel {
    private(set) var options: GitHubCardRenderOptions?
    private(set) var bundle: GitHubCardRenderBundle?
    var summary: GitHubCardSummary? { bundle?.summary }
    private(set) var light: GitHubCardRenderedPair?
    private(set) var dark: GitHubCardRenderedPair?
    private(set) var failed = false
    @ObservationIgnored private var pendingTask: Task<Void, Never>?
    @ObservationIgnored private var completedKey: Int?
    @ObservationIgnored private var requestedKey: Int?

    func suspend() {
        pendingTask?.cancel()
        pendingTask = nil
        requestedKey = nil
    }

    func scheduleRefresh(
        key: Int,
        input: GitHubCardAggregationInput,
        publisher: GitHubCardPublisherStore,
        options: GitHubCardRenderOptions
    ) {
        guard requestedKey != key else { return }
        suspend()
        guard completedKey != key || failed || options != self.options else { return }
        requestedKey = key
        let revision = publisher.ledgerRevision
        let includeJSONL = publisher.config.publishScope.includesJSONL
        let device = publisher.cachedDeviceLedger
        let peers = publisher.cachedOtherLedgers
        let now = Date()
        let calendar = Calendar.current
        pendingTask = Task { [weak self, weak publisher] in
            // Coalesce rapid changes before launching SVG and JSON work.
            do { try await Task.sleep(for: .milliseconds(50)) } catch { return }
            let (bundle, update) = await Task.detached(priority: .utility) {
                let result = GitHubCardAggregator.buildBundle(
                    existingDeviceRecords: device, otherDeviceLedgers: peers, input: input,
                    options: options, includePublicJSONL: includeJSONL, now: now, calendar: calendar
                )
                let update = GitHubCardPublisherStore.LocalHistoryUpdate(
                    existing: device, fresh: GitHubCardLedger.parseJSONL(result.deviceJSONL), revision: revision)
                return (result, update)
            }.value
            guard let self, let publisher, !Task.isCancelled, self.requestedKey == key else { return }
            self.requestedKey = nil
            guard publisher.ledgerRevision == revision else { return }
            if self.light == nil || self.bundle?.statsLightSVG != bundle.statsLightSVG || self.bundle?.dailyLightSVG != bundle.dailyLightSVG {
                self.light = GitHubCardRenderedPair(statsSVG: bundle.statsLightSVG, dailySVG: bundle.dailyLightSVG)
            }
            if self.dark == nil || self.bundle?.statsDarkSVG != bundle.statsDarkSVG || self.bundle?.dailyDarkSVG != bundle.dailyDarkSVG {
                self.dark = GitHubCardRenderedPair(statsSVG: bundle.statsDarkSVG, dailySVG: bundle.dailyDarkSVG)
            }
            self.options = options
            self.bundle = bundle
            self.failed = self.light == nil || self.dark == nil
            self.completedKey = key
            publisher.commitLocalHistory(update)
        }
    }
}

/// Clear stale images immediately when disclosure settings change, but avoid a spinner
/// flashing for a single frame during ordinary theme edits.
private struct CardPreviewProgress: View {
    @State private var waiting = false

    var body: some View {
        ZStack {
            if waiting { ProgressView("正在生成预览") }
        }
        .task {
            do { try await Task.sleep(for: .milliseconds(220)) } catch { return }
            waiting = true
        }
    }
}

/// macOS Settings view for "GitHub 主页卡片" — local SVG generation + git push to profile repository.
struct GitHubCardSettingsView: View {
    @Environment(AppStore.self) private var store
    @Environment(GitHubCardPublisherStore.self) private var publisher
    @Environment(CodexMonitorStore.self) private var codexMonitor
    @Environment(AntigravityMonitorStore.self) private var antigravityMonitor
    @Environment(ClaudeCodeMonitorStore.self) private var claudeCodeMonitor
    @Environment(GeminiCLIMonitorStore.self) private var geminiCLIMonitor
    @Environment(CursorMonitorStore.self) private var cursorMonitor
    @Environment(AgentBridgeMonitorStore.self) private var agentBridge
    @Environment(ThirdPartyAgentPricingStore.self) private var thirdPartyPricing
    @Environment(AgentVisibilityPreferences.self) private var agentVisibility
    @PageIsActive private var isPageActive: Bool

    @State private var previewModel = GitHubCardPreviewModel()
    @State private var copiedReadme = false
    @State private var selectingRepoFolder = false
    @State private var showingCardCustomCurrencySheet = false
    private typealias CardLayout = GitHubCardRenderedPair.Layout
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @State private var cardLayout = CardLayout.pair
    @State private var showSnippet = false
    @State private var pendingFolderReview: Bool?
    @State private var copyTask: Task<Void, Never>?
    @State private var activated = false
    @State private var editingContent = false
    @State private var editingPublication = false
    @State private var previewTheme: GitHubCardTheme = .light
    @State private var publicationReview: GitHubCardReview?
    @State private var shareMode: ShareStudioTab = .githubCard
    @State private var openedReport = false

    private enum ShareStudioTab: String, Hashable {
        case githubCard
        case warReport
    }

    private enum CardCurrencyTab: Hashable {
        case followApp, cny, usd, custom
    }

    private var selectedCardCurrencyTab: CardCurrencyTab {
        switch publisher.config.cardCurrencyChoice {
        case .followApp: return .followApp
        case .fixed(let dc):
            if dc.code == "CNY" { return .cny }
            if dc.code == "USD" { return .usd }
            return .custom
        }
    }

    private var activeCustomCardCurrency: DisplayCurrency? {
        if case .fixed(let dc) = publisher.config.cardCurrencyChoice, !dc.isPrimaryBuiltIn {
            return dc
        }
        return nil
    }

    private var source: GitHubCardDataSource {
        GitHubCardDataSource(store: store, publisher: publisher, codexMonitor: codexMonitor,
                             antigravityMonitor: antigravityMonitor, claudeCodeMonitor: claudeCodeMonitor,
                             geminiCLIMonitor: geminiCLIMonitor, cursorMonitor: cursorMonitor, agentBridge: agentBridge,
                             thirdPartyPricing: thirdPartyPricing, agentVisibility: agentVisibility)
    }

    private var currentInput: GitHubCardAggregationInput { source.currentInput }
    private var availableThirdPartyAgents: [GitHubCardThirdPartyAgent] { source.availableThirdPartyAgents }

    private var previewRefreshKey: Int {
        var hasher = Hasher()
        hasher.combine(Calendar.current.startOfDay(for: Date()))
        hasher.combine(TimeZone.current.identifier)
        hasher.combine(store.revision)
        hasher.combine(publisher.config.visibleSources)
        hasher.combine(publisher.config.hiddenThirdPartySourceIDs)
        hasher.combine(publisher.config.hideZeroSources)
        hasher.combine(publisher.config.windowDays)
        hasher.combine(publisher.config.showAPIValue)
        hasher.combine(publisher.config.publishScope)
        hasher.combine(publisher.config.accentTheme)
        hasher.combine(publisher.config.theme)
        hasher.combine(publisher.config.allHistory)
        hasher.combine(publisher.config.dailyChartStyle)
        hasher.combine(publisher.config.cardLanguage)
        hasher.combine(publisher.config.cardCurrencyChoice)
        hasher.combine(store.settings.effectiveDisplayCurrency)
        hasher.combine(store.settings.usdRate)
        hasher.combine(store.settings.exchangeRatesPerUSD)
        hasher.combine(store.settings.customCurrencyRatesPerUSD)
        hasher.combine(publisher.ledgerRevision)
        hasher.combine(publisher.config.sanitizedRepository)
        hasher.combine(publisher.config.sanitizedDeviceFilename)
        hasher.combine(codexMonitor.snapshot?.scannedAt)
        hasher.combine(antigravityMonitor.snapshot?.scannedAt)
        hasher.combine(antigravityMonitor.snapshot?.quotaBridge?.updatedAt)
        hasher.combine(claudeCodeMonitor.snapshot?.scannedAt)
        hasher.combine(geminiCLIMonitor.snapshot?.lastUpdatedAt)
        hasher.combine(cursorMonitor.snapshot?.lastUpdatedAt)
        hasher.combine(availableThirdPartyAgents)
        hasher.combine(source.enabledThirdPartyReports.map { "\($0.id):\($0.displayName):\($0.updatedAt.timeIntervalSince1970)" })
        hasher.combine(thirdPartyPricing.configs)
        return hasher.finalize()
    }

    private func refreshVisibleCards() {
        guard isPageActive, shareMode == .githubCard else { return }
        previewModel.scheduleRefresh(
            key: previewRefreshKey, input: currentInput, publisher: publisher,
            options: publisher.config.renderOptions(availableThirdPartyAgents: availableThirdPartyAgents, settings: store.settings)
        )
    }

    var body: some View {
        @Bindable var publisher = publisher
        let thirdPartyAgents = availableThirdPartyAgents
        let renderOptions = publisher.config.renderOptions(availableThirdPartyAgents: thirdPartyAgents, settings: store.settings)
        let summary = previewModel.options == renderOptions ? previewModel.summary : nil
        let readmeSnippet = GitHubCardReadmeSnippet.profileMarkdown(
            layout: cardLayout, language: renderOptions.language
        )

        let images = summary == nil ? nil : (previewTheme == .light ? previewModel.light : previewModel.dark)
        WorkspacePane {
            HStack(spacing: 12) {
                CohesiveSegmentedBar(items: [.init(ShareStudioTab.githubCard, "用量卡片"), .init(.warReport, "年度与月度战报")],
                                     selection: $shareMode, expandsHorizontally: true, label: "分享类型")
                    .frame(maxWidth: 270)
                    .accessibilityIdentifier("share.mode.segmented")
                Spacer(minLength: 0)
                exportButtons(images, summary: summary, options: renderOptions)
                    .opacity(shareMode == .githubCard ? 1 : 0)
                    .allowsHitTesting(shareMode == .githubCard)
                    .disabled(shareMode != .githubCard)
                    .accessibilityHidden(shareMode != .githubCard)
                    .switchingPane(shareMode)
            }
        } content: { width in
            ZStack(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 18) {
                    profileHeader(width: width)
                    previewCanvas(images, width: max(0, width - 36), options: renderOptions)
                        .padding(18)
                        .background { ReadingSurface(radius: 23) }
                    VStack(spacing: 0) {
                        DisclosureGroup(isExpanded: $editingContent) {
                            if editingContent {
                                customizationCard(publisher: $publisher, thirdPartyAgents: thirdPartyAgents)
                                    .padding(.bottom, 14)
                            }
                        } label: {
                            settingsRow("卡片内容", detail: scopeDescription)
                        }
                        Divider()
                        DisclosureGroup(isExpanded: $editingPublication) {
                            if editingPublication {
                                repositoryControls.padding(.bottom, 16)
                            }
                        } label: {
                            settingsRow("仓库与更新频率", detail: repositoryDescription)
                        }
                        Divider()
                        readmeSnippetCard(snippet: readmeSnippet)
                    }
                    .padding(.horizontal, 18)
                    .padding(.vertical, 4)
                    .background { ReadingSurface(radius: 19) }
                    .animation(FillMotion.selection(reduceMotion: reduceMotion), value: editingPublication)
                    .animation(FillMotion.selection(reduceMotion: reduceMotion), value: editingContent)
                    .animation(FillMotion.selection(reduceMotion: reduceMotion), value: showSnippet)
                }
                .modifier(SharePane(visible: shareMode == .githubCard))

                if openedReport || shareMode == .warReport {
                    WarReportStudioView(width: max(320, width), visible: shareMode == .warReport, sourceRevision: previewRefreshKey)
                        .modifier(SharePane(visible: shareMode == .warReport))
                        .onAppear { openedReport = true }
                }
            }
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .animation(nil, value: shareMode)
        }
        .background(Color.clear)
        .onPageActivity { active in
            if !active { previewModel.suspend() }
        }
        .pageTask {
            if !activated {
                previewTheme = preferredAppearance(for: publisher.config.theme)
                activated = true
            }
            await publisher.refreshCachedLedgers()
            guard !Task.isCancelled else { return }
            refreshVisibleCards()
        }
        .onChange(of: shareMode) { _, mode in
            if mode == .githubCard { refreshVisibleCards() }
            else { previewModel.suspend() }
        }
        .onChange(of: publisher.config.theme) { _, theme in
            previewTheme = preferredAppearance(for: theme)
        }
        .onChange(of: scheme) { _, _ in
            previewTheme = preferredAppearance(for: self.publisher.config.theme)
        }
        .onChange(of: readmeSnippet) { _, _ in
            copiedReadme = false
            copyTask?.cancel()
        }
        .onDisappear {
            previewModel.suspend()
            copyTask?.cancel()
            copiedReadme = false
        }
        .onActiveChange(of: previewRefreshKey) { before, next in
            // Activation already refreshes from disk in the task above.
            guard before != nil, next != nil else { return }
            refreshVisibleCards()
        }
        .onChange(of: self.publisher.config.sanitizedDeviceFilename) { _, _ in
            guard isPageActive else { return }
            Task { await self.publisher.refreshCachedLedgers() }
        }
        .onSubmit {
            Task { await self.publisher.refreshCachedLedgers() }
        }
        .workspaceSheet(item: $publicationReview) { review in
            GitHubCardPublicationSheet(preview: review, localOnly: self.publisher.localOnly) { plan in
                publicationReview = nil
                let input = currentInput
                Task {
                    await self.publisher.publishNow(input: input, approvedPreview: plan,
                                                    enablesSchedule: review.enablesSchedule)
                }
            }
        }
        .workspaceSheet(isPresented: $showingCardCustomCurrencySheet) {
            CustomDisplayCurrencySheet(
                initialCurrency: activeCustomCardCurrency ?? store.settings.customDisplayCurrency ?? DisplayCurrency(code: "EUR", symbol: "€"),
                settings: store.settings
            ) { chosen, manualRate in
                if let manualRate {
                    _ = store.setManualCurrencyRate(code: chosen.code, ratePerUSD: manualRate)
                }
                if chosen.code == "CNY" {
                    publisher.config.cardCurrencyChoice = .fixed(.cny)
                } else if chosen.code == "USD" {
                    publisher.config.cardCurrencyChoice = .fixed(.usd)
                } else {
                    publisher.config.cardCurrencyChoice = .fixed(chosen)
                }
            }
        }
        .fileImporter(
            isPresented: $selectingRepoFolder,
            allowedContentTypes: [.folder],
            allowsMultipleSelection: false
        ) { result in
            let intent = pendingFolderReview
            pendingFolderReview = nil
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                Task { @MainActor in
                    if await self.publisher.setRepositoryFolder(url), let intent, isPageActive {
                        reviewPublication(enablesSchedule: intent)
                    }
                }
            case .failure(let error):
                if (error as? CocoaError)?.code != .userCancelled {
                    self.publisher.reportSelectionError("请重新选择仓库根目录。")
                }
            }
        }
    }

    // MARK: - Profile controls

    private func preferredAppearance(for theme: ShareCardTheme) -> GitHubCardTheme {
        switch theme {
        case .automatic, .pink, .blue: return scheme == .dark ? .dark : .light
        case .christmas, .dark, .light: return theme.appearance(for: .light)
        }
    }

    private var scopeDescription: String {
        let cfg = publisher.config
        let period = cfg.allHistory ? "全部历史" : "近 \(cfg.windowDays) 天"
        let details = cfg.publishScope.includesJSONL ? "含每日明细" : "仅图片"
        return [period, details, cfg.showAPIValue ? "含 API 估值" : "不含金额"].joined(separator: " · ")
    }

    private var frequency: String {
        let minutes = publisher.config.clampedAutoPublishIntervalMinutes
        return minutes == 1440 ? "每天一次" : GitHubCardConfig.formatAutoPublishInterval(minutes)
    }

    private var repositoryDescription: String {
        guard publisher.hasLocalRepository else { return "未选择仓库" }
        return "\(publisher.config.sanitizedRepository ?? "请检查仓库地址") · \(frequency)"
    }

    private func settingsRow(_ title: LocalizedStringKey, detail: String) -> some View {
        HStack(spacing: 10) {
            Text(title).font(.body.weight(.semibold)).fixedSize()
            Spacer(minLength: 0)
            Text(verbatim: detail).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
        }
        .frame(minHeight: 48)
        .contentShape(Rectangle())
    }

    private var profileCaption: String {
        if publisher.isBusy {
            return publisher.progress ?? (publisher.isPreparing ? "正在生成四张预览" :
                publisher.isCompactingCache ? "正在整理 Git 缓存" : "正在检查仓库")
        }
        if publisher.localOnly {
            return publisher.config.autoPublishDaily
                ? "本次仅预览，自动发布已暂停。"
                : "本次仅在本机预览，正常启动后可发布。"
        }
        if publisher.scheduleNeedsReview { return "自动发布已暂停，请重新确认分支与公开范围。" }
        if publisher.isAutomatic {
            let state = publisher.lastStatusIsError ? "自动发布受阻" : "自动发布中"
            if let next = publisher.nextCheckAt, next > Date() {
                return "\(state) · 下次检查 \(next.formatted(.dateTime.locale(Locale(identifier: "zh_CN")).month().day().hour().minute()))"
            }
            return "\(state) · \(frequency)"
        }
        if !publisher.lastStatusIsError, let message = publisher.lastStatusMessage { return message }
        if publisher.config.enabled { return "当前为手动发布" }
        return "总量和每日用量随访客的深浅外观切换。"
    }

    private var actionTitle: LocalizedStringKey {
        if publisher.localOnly { return "预览四张卡片" }
        if publisher.isAutomatic { return "立即发布…" }
        if publisher.scheduleNeedsReview { return "重新确认…" }
        return "开启自动发布…"
    }

    private var profileActions: some View {
        HStack(spacing: 10) {
            if !publisher.localOnly {
                Button {
                    if publisher.isAutomatic { publisher.pauseSchedule() }
                    else { reviewPublication(enablesSchedule: false) }
                } label: {
                    Text(publisher.isAutomatic ? "暂停" : "发布一次…").frame(minWidth: 62)
                        .contentTransition(.opacity)
                }
                .buttonStyle(ContinuumGlassButtonStyle())
                .accessibilityIdentifier(publisher.isAutomatic ? "settings.github-card.pause" : "settings.github-card.publish-now")
            }
            Button { reviewPublication(enablesSchedule: !publisher.isAutomatic) } label: {
                Label {
                    Text(actionTitle).contentTransition(.opacity)
                } icon: {
                    Image(systemName: publisher.localOnly ? "eye" : publisher.isAutomatic ? "arrow.up" : "arrow.triangle.2.circlepath")
                        .contentTransition(.symbolEffect(.replace))
                }.frame(minWidth: 112)
            }
            .buttonStyle(ContinuumGlassButtonStyle(prominent: !publisher.localOnly))
            .accessibilityIdentifier(publisher.isAutomatic ? "settings.github-card.publish-now" : "settings.github-card.auto-daily")
        }
        .animation(FillMotion.selection(reduceMotion: reduceMotion), value: publisher.isAutomatic)
        .disabled(publisher.isBusy || selectingRepoFolder)
    }

    private func profileHeader(width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            let row = width > (publisher.localOnly ? 440 : 551) ? AnyLayout(HStackLayout(alignment: .center, spacing: 14))
                : AnyLayout(VStackLayout(alignment: .leading, spacing: 10))
            row {
                VStack(alignment: .leading, spacing: 5) {
                    Text("GitHub 主页卡片").font(.title2.weight(.semibold))
                    HStack(spacing: 6) {
                        if publisher.isBusy { ProgressView().controlSize(.mini) }
                        if publisher.isAutomatic && !publisher.localOnly && !publisher.lastStatusIsError && !publisher.isBusy {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        }
                        Text(verbatim: profileCaption)
                            .lineLimit(1).truncationMode(.middle)
                            .contentTransition(.opacity)
                    }
                    .frame(height: 18, alignment: .leading)
                    .font(.callout).foregroundStyle(.secondary)
                    .help(publisher.lastStatusMessage ?? profileCaption)
                    .accessibilityIdentifier("share.profile.caption")
                    .animation(FillMotion.selection(reduceMotion: reduceMotion), value: profileCaption)
                }.frame(maxWidth: .infinity, alignment: .leading)
                profileActions
            }
            if publisher.lastStatusIsError, let message = publisher.lastStatusMessage {
                Label {
                    Text(verbatim: message).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                } icon: { Image(systemName: "exclamationmark.circle") }
                .font(.callout).foregroundStyle(BrandPalette.critical)
                .accessibilityIdentifier("settings.github-card.status")
            }
        }
        .animation(FillMotion.page(reduceMotion: reduceMotion), value: publisher.lastStatusIsError)
    }

    private var repositoryControls: some View {
        @Bindable var publisher = publisher
        let interval = self.publisher.config.clampedAutoPublishIntervalMinutes
        let presets = GitHubCardConfig.presetAutoPublishIntervals
        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 8) {
                Image(systemName: "folder").foregroundStyle(.secondary)
                Text(verbatim: self.publisher.localRepoDisplayPath.map { URL(fileURLWithPath: $0).lastPathComponent }
                        ?? "选择已克隆的 GitHub 主页仓库，将自动识别 origin。")
                    .help(self.publisher.localRepoDisplayPath ?? "选择仓库根目录")
                    .font(.callout).lineLimit(2).truncationMode(.middle).textSelection(.enabled)
                    .frame(maxWidth: .infinity, alignment: .leading)
                Button(self.publisher.hasLocalRepository ? "更换文件夹…" : "选择文件夹…") {
                    pendingFolderReview = nil
                    selectingRepoFolder = true
                }
                .accessibilityIdentifier("settings.github-card.choose-folder")
                if self.publisher.hasLocalRepository {
                    Button { self.publisher.clearRepositoryFolder() } label: {
                        Image(systemName: "xmark.circle").foregroundStyle(.secondary)
                    }
                    .buttonStyle(WorkspacePressStyle()).help("取消关联并暂停自动发布，保留本地文件")
                    .accessibilityLabel("取消仓库关联")
                }
            }

            Grid(alignment: .leading, horizontalSpacing: 16, verticalSpacing: 12) {
                GridRow {
                    Text("目标仓库")
                    TextField("用户名/仓库名", text: $publisher.config.repository)
                        .textFieldStyle(.roundedBorder)
                        .accessibilityIdentifier("settings.github-card.repository")
                }
                GridRow {
                    Text("更新频率")
                    HStack {
                        Picker("更新频率", selection: $publisher.config.autoPublishIntervalMinutes) {
                            ForEach(Array(Set(presets + [interval])).sorted(), id: \.self) { minutes in
                                Text(minutes == 1440 ? "每天一次" : GitHubCardConfig.formatAutoPublishInterval(minutes)).tag(minutes)
                            }
                        }.labelsHidden().frame(maxWidth: 178)
                        Stepper("每次调整 15 分钟", value: $publisher.config.autoPublishIntervalMinutes,
                                in: GitHubCardConfig.minAutoPublishIntervalMinutes...GitHubCardConfig.maxAutoPublishIntervalMinutes,
                                step: 15).labelsHidden()
                        Text("应用运行时检查").foregroundStyle(.secondary).font(.callout)
                    }
                }
                GridRow {
                    Text("本机名称")
                    HStack {
                        TextField("设备名称", text: $publisher.config.deviceName).textFieldStyle(.roundedBorder)
                            .frame(maxWidth: 178)
                        Text("仅用于区分本地历史").font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
            if self.publisher.hasLocalRepository {
                if let message = self.publisher.lastStatusMessage, !self.publisher.lastStatusIsError {
                    Text(verbatim: message).textSelection(.enabled).font(.callout).foregroundStyle(.secondary)
                }
                HStack(spacing: 12) {
                    Button(self.publisher.localOnly ? "检查本地仓库" : "检查连接") {
                        Task { await self.publisher.testGitConnection() }
                    }
                    .accessibilityIdentifier("settings.github-card.test-connection")
                    if !self.publisher.localOnly {
                        Button("整理 Git 缓存") { Task { await self.publisher.compactGitCache() } }
                            .accessibilityIdentifier("settings.github-card.compact-git-cache")
                    }
                    Spacer()
                    if let last = self.publisher.config.lastPublishedAt {
                        Text("上次发布 \(last.formatted(.dateTime.locale(Locale(identifier: "zh_CN")).month().day().hour().minute()))")
                            .font(.callout).foregroundStyle(.secondary)
                    }
                }
            }
        }
        .padding(.vertical, 6)
        .disabled(self.publisher.isBusy)
    }

    // MARK: - Customization Options (Agents, Days, Theme, Chart Style, Privacy)

    private func customizationCard(
        publisher: Bindable<GitHubCardPublisherStore>,
        thirdPartyAgents: [GitHubCardThirdPartyAgent]
    ) -> some View {
        let cfg = self.publisher.config
        let thirdPartyIDs = thirdPartyAgents.map(\.id)

        return ContinuumCard(padding: 18, cornerRadius: 18) {
            VStack(alignment: .leading, spacing: 2) {
                Text("卡片内容与外观")
                    .font(.headline)
            }

            // 1. Agent visibility selection (built-in + dynamically connected third-party agents)
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("展示的 AI 工具")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Toggle("自动隐藏 0 消耗工具", isOn: publisher.config.hideZeroSources)
                        .toggleStyle(.checkbox)
                        .font(.caption)
                }

                LazyVGrid(columns: [GridItem(.adaptive(minimum: 182, maximum: 310), spacing: 14, alignment: .leading)],
                          alignment: .leading, spacing: 12) {
                    ForEach(GitHubCardSource.allCases) { source in
                        Toggle(isOn: Binding(
                            get: { self.publisher.config.isSourceVisible(source) },
                            set: { self.publisher.config.setSource(source, visible: $0, availableThirdPartyIDs: thirdPartyIDs) }
                        )) {
                            HStack(spacing: 7) {
                                ToolMark(id: source.rawValue, size: 21)
                                Text(verbatim: source.displayName)
                            }
                        }.toggleStyle(.checkbox)
                    }
                    ForEach(thirdPartyAgents) { agent in
                        Toggle(isOn: Binding(
                            get: { self.publisher.config.isThirdPartySourceVisible(agent.id) },
                            set: { self.publisher.config.setThirdPartySource(agent.id, visible: $0, availableThirdPartyIDs: thirdPartyIDs) }
                        )) {
                            HStack(spacing: 7) {
                                ToolMark(id: agent.id, size: 21)
                                Text(verbatim: agent.displayName).fixedSize(horizontal: false, vertical: true)
                            }
                        }.toggleStyle(.checkbox).accessibilityIdentifier("settings.github-card.third-party.\(agent.id)")
                    }
                }
            }
            Divider()

            // 2. Day window selection
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("卡片统计范围")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Toggle("全部历史", isOn: publisher.config.allHistory)
                        .toggleStyle(.checkbox)
                        .font(.caption)
                }

                Text(cfg.allHistory ? "总量卡统计全部历史，趋势卡展示近 \(cfg.windowDays) 天。" : "两张卡片均统计近 \(cfg.windowDays) 天。")
                    .font(.caption)
                    .foregroundStyle(.secondary)

                HStack(spacing: 8) {
                    CohesiveSegmentedBar(
                        items: GitHubCardRenderOptions.presetWindowDays.map { .init($0, "\($0) 天") },
                        selection: Binding(get: { self.publisher.config.windowDays },
                                           set: { self.publisher.config.windowDays = $0 }),
                        expandsHorizontally: true, label: "时间范围", compact: true
                    )
                    .frame(maxWidth: 320)
                    .accessibilityIdentifier("share.window-days")

                    Spacer()

                    Stepper(
                        value: Binding(
                            get: { self.publisher.config.windowDays },
                            set: { self.publisher.config.windowDays = GitHubCardRenderOptions.clampWindowDays($0) }
                        ),
                        in: GitHubCardRenderOptions.minWindowDays...GitHubCardRenderOptions.maxWindowDays,
                        step: 1
                    ) {
                        Text("自定义天数")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }
                    .controlSize(.small)
                }
            }

            Divider()


            if cfg.theme == .automatic {
                Picker("强调色", selection: publisher.config.accentTheme) {
                    ForEach(GitHubCardAccentTheme.allCases) { theme in
                        Text(LocalizedStringKey(theme.displayName)).tag(theme)
                    }
                }
                .pickerStyle(.menu)
                .frame(maxWidth: 192, alignment: .leading)
            }

            HStack(alignment: .center, spacing: 12) {
                VStack(alignment: .leading, spacing: 6) {
                    Text("卡片币种")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.secondary)
                    HStack(spacing: 8) {
                        CohesiveSegmentedBar(
                            items: [
                                .init(CardCurrencyTab.followApp, title: "跟随应用（\(store.settings.effectiveDisplayCurrency.code)）"),
                                .init(CardCurrencyTab.cny, title: "人民币 ¥"),
                                .init(CardCurrencyTab.usd, title: "美元 $"),
                                .init(
                                    CardCurrencyTab.custom,
                                    title: activeCustomCardCurrency.map { "自定义 · \($0.code)" } ?? "自定义"
                                )
                            ],
                            selection: Binding(
                                get: { selectedCardCurrencyTab },
                                set: { tab in
                                    switch tab {
                                    case .followApp:
                                        self.publisher.config.cardCurrencyChoice = .followApp
                                    case .cny:
                                        self.publisher.config.cardCurrencyChoice = .fixed(.cny)
                                    case .usd:
                                        self.publisher.config.cardCurrencyChoice = .fixed(.usd)
                                    case .custom:
                                        showingCardCustomCurrencySheet = true
                                    }
                                }
                            )
                        )
                        .accessibilityIdentifier("settings.github-card.currency")

                        if selectedCardCurrencyTab == .custom {
                            Button("更改…") {
                                showingCardCustomCurrencySheet = true
                            }
                            .buttonStyle(ContinuumGlassButtonStyle())
                            .controlSize(.small)
                        }
                    }
                }
                Spacer(minLength: 4)
            }

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("展示等价 API 价值")
                        .font(.subheadline.weight(.medium))
                    Text("以模型单价估计所选用量的 API 等值。关闭后图片改为显示连续活跃天数，公开 JSONL 也会省略金额字段。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 10)
                Toggle("展示等价 API 价值", isOn: publisher.config.showAPIValue)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }

            Divider()

            VStack(alignment: .leading, spacing: 6) {
                Toggle("附带每日明细 JSONL", isOn: Binding(
                    get: { self.publisher.config.publishScope.includesJSONL },
                    set: { self.publisher.config.publishScope = $0 ? .imagesAndJSONL : .images }
                ))
                .toggleStyle(.checkbox)
                .font(.subheadline.weight(.medium))
                .accessibilityIdentifier("settings.github-card.include-jsonl")
                Text(cfg.publishScope.includesJSONL
                     ? "明细包含所选工具的每日 Token，金额开关同时适用。详情在发布预览中可逐行核对。"
                     : "仅图片可用于 GitHub README。其他设备可继续读取已保存的旧历史。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .disabled(self.publisher.isPublishing)
    }

    // MARK: - Live Visual Preview & Publish Now

    private func showGallery(fileIndex: Int? = nil, phone: Bool = false) {
        guard let bundle = previewModel.bundle, let options = previewModel.options,
              options == publisher.config.renderOptions(availableThirdPartyAgents: availableThirdPartyAgents, settings: store.settings),
              publisher.config.publishScope.includesJSONL == (bundle.publicJSONL != nil) else {
            publisher.reportShareStatus("正在更新卡片，请稍后再试。", isError: true)
            return
        }
        let file = fileIndex.map { GitHubCardPublicationPreview.targetPaths[$0] }
        publicationReview = GitHubCardReview(bundle: bundle, options: options, initialFile: file,
                                             layout: cardLayout, appearance: previewTheme, phone: phone)
    }

    private func reviewPublication(enablesSchedule: Bool) {
        guard !publisher.isBusy, publicationReview == nil else { return }
        if publisher.localOnly { showGallery(); return }
        if !publisher.hasLocalRepository {
            pendingFolderReview = enablesSchedule
            selectingRepoFolder = true
            return
        }
        let input = currentInput
        let agents = availableThirdPartyAgents
        Task { @MainActor in
            let preview = await publisher.preparePublication(input: input, availableThirdPartyAgents: agents)
            guard let preview, isPageActive, shareMode == .githubCard else { return }
            publicationReview = GitHubCardReview(plan: preview, enablesSchedule: enablesSchedule)
        }
    }

    private func exportButtons(_ images: GitHubCardRenderedPair?, summary: GitHubCardSummary?,
                               options: GitHubCardRenderOptions) -> some View {
        HStack(spacing: 8) {
            Button {
                if let images { copySharePNG(images: images, options: options) }
            } label: {
                Image(systemName: "doc.on.doc").frame(width: 16)
            }
            .help("复制 PNG").accessibilityLabel("复制 PNG")
            .buttonStyle(ContinuumGlassButtonStyle())
            .accessibilityIdentifier("settings.github-card.copy-png")
            Button {
                if let images, let summary { saveSharePNG(images: images, date: summary.referenceDate, options: options) }
            } label: {
                Label("保存 PNG", systemImage: "square.and.arrow.down")
            }
            .buttonStyle(ContinuumGlassButtonStyle())
            .accessibilityIdentifier("settings.github-card.save-png")
        }.disabled(images == nil)
    }

    private func previewCanvas(_ images: GitHubCardRenderedPair?, width: CGFloat, options: GitHubCardRenderOptions) -> some View {
        @Bindable var publisher = publisher
        let compact = width < 738
        let height = min(338, max(184, (width - 12) * 0.32))
        let previous = previewModel.options
        let reuse = previous.map { options.canCrossfade(from: $0) } == true && !previewModel.failed
        let retained = reuse ? (previewTheme == .light ? previewModel.light : previewModel.dark) : nil
        let style = [previous?.selectedTheme.rawValue, previous?.dailyChartStyle.rawValue,
                     previous?.accentTheme.rawValue, previous?.language.rawValue].compactMap { $0 }.joined(separator: "-")
        let key = "\(style)-\(previewTheme.rawValue)-\(cardLayout)"
        return VStack(alignment: .center, spacing: 16) {
            ZStack {
                if let shown = images ?? retained {
                    Group {
                        let variant = previewTheme == .light ? 0 : 1
                        HStack(alignment: .top, spacing: 12) {
                            if cardLayout != .daily {
                                galleryButton(shown.stats, index: variant, label: "放大 Token 总量卡")
                            }
                            if cardLayout != .totals {
                                galleryButton(shown.daily, index: variant + 2, label: "放大每日 Token 趋势卡")
                            }
                        }
                    }
                    .id(key)
                    .allowsHitTesting(images != nil)
                    .accessibilityHidden(images == nil)
                    .transition(.opacity)
                    .shadow(color: .black.opacity(scheme == .dark ? 0.18 : 0.055), radius: 8, y: 4)
                } else if previewModel.failed {
                    Label("无法显示卡片，请重新选择主题。", systemImage: "exclamationmark.circle")
                } else {
                    Color.clear.accessibilityLabel("正在生成预览").overlay { CardPreviewProgress() }
                }
            }
            .frame(maxWidth: .infinity)
            .frame(height: height)
            .padding(.vertical, 6)
            .background {
                RoundedRectangle(cornerRadius: 14, style: .continuous)
                    .fill(BrandPalette.paper)
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(BrandPalette.hairline(), lineWidth: 0.75)
                    }
                    .allowsHitTesting(false)
            }
            .animation(reuse ? FillMotion.page(reduceMotion: reduceMotion) : nil, value: key)
            .transaction { transaction in
                if !reuse { transaction.disablesAnimations = true }
            }
            .accessibilityIdentifier("share.profile.preview")

            HStack(spacing: 10) {
                CohesiveSegmentedBar(items: [.init(CardLayout.pair, "组合"), .init(.totals, "总量"), .init(.daily, "每日")],
                                     selection: $cardLayout, expandsHorizontally: true, label: "预览与导出内容", compact: true)
                    .frame(width: 184)
                    .accessibilityIdentifier("share.layout")
                Spacer(minLength: 0)
                if !compact { ShareCardThemePicker(selection: $publisher.config.theme, profileAccent: options.accentTheme) }
                Spacer(minLength: 0)
                CohesiveSegmentedBar(items: [.init(GitHubCardTheme.light, "浅色", symbol: "sun.max"),
                                             .init(.dark, "深色", symbol: "moon")],
                                     selection: $previewTheme, expandsHorizontally: true, label: "预览外观", compact: true)
                    .frame(width: 152)
                    .accessibilityIdentifier("share.appearance")
            }
            if compact { ShareCardThemePicker(selection: $publisher.config.theme, profileAccent: options.accentTheme) }
            HStack(spacing: 12) {
                Menu {
                    Picker("每日图", selection: $publisher.config.dailyChartStyle) {
                        ForEach(GitHubCardDailyChartStyle.allCases) { style in
                            Text(LocalizedStringKey(style.displayName)).tag(style)
                        }
                    }.pickerStyle(.inline)
                } label: {
                    Label(LocalizedStringKey(publisher.config.dailyChartStyle.displayName),
                          systemImage: publisher.config.dailyChartStyle == .bars ? "chart.bar" : "square.grid.3x3")
                }
                .fixedSize()
                .accessibilityIdentifier("share.profile.chart")
                Menu {
                    Picker("卡片语言", selection: $publisher.config.cardLanguage) {
                        ForEach(GitHubCardLanguage.allCases) { language in
                            Text(verbatim: language.displayName).tag(language)
                        }
                    }.pickerStyle(.inline)
                } label: {
                    Label(publisher.config.cardLanguage.displayName, systemImage: "globe")
                }
                .fixedSize()
                .accessibilityIdentifier("share.profile.language")
                Spacer(minLength: 0)
                Button { showGallery(phone: true) } label: {
                    Label("手机预览", systemImage: "iphone")
                }
                .buttonStyle(ContinuumGlassButtonStyle())
                .disabled(images == nil)
                .accessibilityIdentifier("share.profile.phone")
            }
            .controlSize(.regular)
        }
        .frame(maxWidth: .infinity)
    }

    private func galleryButton(_ image: NSImage, index: Int, label: LocalizedStringKey) -> some View {
        Button { showGallery(fileIndex: index) } label: {
            Image(nsImage: image)
                .resizable().interpolation(.high).scaledToFit()
                .contentShape(Rectangle())
        }
        .buttonStyle(WorkspacePressStyle())
        .accessibilityLabel(label)
        .help("放大查看 · 可切换至全部四张预览")
        .accessibilityIdentifier("share.card.\(index)")
    }

    private var snippetHint: String {
        switch cardLayout {
        case .pair: "复制到主页 README.md，窄屏会自动换行。"
        case .totals: "只引用总量卡。发布时仍会更新四张图片。"
        case .daily: "只引用每日卡。发布时仍会更新四张图片。"
        }
    }

    private func readmeSnippetCard(snippet: String) -> some View {
        HStack(alignment: .top, spacing: 12) {
            DisclosureGroup(isExpanded: $showSnippet) {
                ScrollView(.horizontal) {
                    Text(verbatim: snippet).font(.system(.caption, design: .monospaced)).textSelection(.enabled)
                        .padding(12)
                }.background(.quaternary.opacity(0.4), in: RoundedRectangle(cornerRadius: 9))
            } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text("在 README 中显示").font(.body.weight(.semibold))
                    Text(verbatim: snippetHint)
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }.padding(.vertical, 12).frame(maxWidth: .infinity, alignment: .leading)
            }

            Button {
                NSPasteboard.general.clearContents()
                copiedReadme = NSPasteboard.general.setString(snippet, forType: .string)
                copyTask?.cancel()
                copyTask = Task {
                    do { try await Task.sleep(for: .seconds(2)) } catch { return }
                    copiedReadme = false
                }
            } label: {
                Label(copiedReadme ? "已复制" : "复制引用代码", systemImage: copiedReadme ? "checkmark" : "doc.on.doc")
                    .frame(minWidth: 94)
            }
            .buttonStyle(ContinuumGlassButtonStyle())
            .accessibilityIdentifier("settings.github-card.copy-readme")
            .padding(.top, 12)
        }
    }

    // MARK: - High-DPI @2x PNG Share Export (Zero Git Setup Required)

    @MainActor
    private func renderSharePNGData(images: GitHubCardRenderedPair, options: GitHubCardRenderOptions) -> Data? {
        let palette = options.selectedTheme.profilePalette(for: previewTheme, accent: options.accentTheme)
        return images.png(layout: cardLayout, background: Color(hex: palette.background))
    }

    @MainActor
    private func copySharePNG(images: GitHubCardRenderedPair, options: GitHubCardRenderOptions) {
        let isEN = AppLocalization.isEnglish()
        guard let data = renderSharePNGData(images: images, options: options),
              let image = NSImage(data: data) else {
            publisher.reportShareStatus(isEN ? "Failed to render share image." : "生成分享图失败，请重试。", isError: true)
            return
        }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setData(data, forType: .png)
        pb.writeObjects([image])
        publisher.reportShareStatus(
            isEN ? "Copied @2x PNG share card to clipboard." : "已复制 @2x 高清分享图到剪贴板，可直接粘贴发帖。"
        )
    }

    @MainActor
    private func saveSharePNG(images: GitHubCardRenderedPair, date: String, options: GitHubCardRenderOptions) {
        let isEN = AppLocalization.isEnglish()
        guard let data = renderSharePNGData(images: images, options: options) else {
            publisher.reportShareStatus(isEN ? "Failed to render share image." : "生成分享图失败，请重试。", isError: true)
            return
        }
        let panel = NSSavePanel()
        panel.title = isEN ? "Save Fill Share Card" : "保存 Fill 高清分享图"
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "fill-card-\(date).png"
        panel.canCreateDirectories = true
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try data.write(to: url, options: .atomic)
                Task { @MainActor in
                    publisher.reportShareStatus(
                        isEN ? "Saved PNG card to \(url.lastPathComponent)." : "已保存高清 PNG 分享图：\(url.lastPathComponent)"
                    )
                }
            } catch {
                Task { @MainActor in
                    publisher.reportShareStatus(
                        isEN ? "Failed to save PNG: \(error.localizedDescription)" : "保存 PNG 失败：\(error.localizedDescription)",
                        isError: true
                    )
                }
            }
        }
    }
}

struct ShareCardThemePicker: View {
    @Namespace private var themeSelection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var selection: ShareCardTheme
    var profileAccent: GitHubCardAccentTheme? = nil

    /// Sample the export palette directly. The split swatch previews the two GitHub variants.
    private func swatch(_ palette: ShareCardPalette) -> some View {
        ZStack(alignment: .leading) {
            LinearGradient(colors: [Color(hex: palette.background), Color(hex: palette.backgroundEnd)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            VStack(alignment: .leading, spacing: 3) {
                Capsule().fill(Color(hex: palette.ink)).frame(width: 13, height: 2)
                HStack(spacing: 2) {
                    Capsule().fill(Color(hex: palette.accent)).frame(width: 18)
                    Capsule().fill(Color(hex: palette.secondaryAccent)).frame(width: 7)
                }.frame(height: 4)
                Capsule().fill(Color(hex: palette.muted).opacity(0.7)).frame(width: 18, height: 1)
            }.padding(.leading, 6)
        }
    }

    private func sample(_ theme: ShareCardTheme) -> some View {
        let outline = RoundedRectangle(cornerRadius: 6, style: .continuous)
        return ZStack {
            if let profileAccent {
                swatch(theme.profilePalette(for: .light, accent: profileAccent))
                swatch(theme.profilePalette(for: .dark, accent: profileAccent))
                    .mask(alignment: .trailing) { Rectangle().frame(width: 15) }
            } else {
                swatch(theme.palette(for: .light))
            }
        }
        .frame(width: 40, height: 27)
        .clipShape(outline)
        .overlay { outline.strokeBorder(Color.primary.opacity(0.16), lineWidth: 0.75) }
        .accessibilityHidden(true)
    }

    var body: some View {
        HStack(spacing: 0) {
            ForEach(ShareCardTheme.allCases) { theme in
                let selected = selection == theme
                Button { selection = theme } label: {
                    VStack(spacing: 7) {
                        sample(theme)
                            .overlay {
                                if selected {
                                    RoundedRectangle(cornerRadius: 9, style: .continuous)
                                        .strokeBorder(BrandPalette.tide, lineWidth: 1.75).padding(-4)
                                        .matchedGeometryEffect(id: "theme", in: themeSelection)
                                }
                            }
                        Text(LocalizedStringKey(theme.displayName))
                            .font(.callout.weight(selected ? .semibold : .medium))
                            .foregroundStyle(selected ? BrandPalette.tide : BrandPalette.readingLabel)
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .padding(.vertical, 4).frame(maxWidth: .infinity).contentShape(Rectangle())
                }.buttonStyle(WorkspacePressStyle()).accessibilityAddTraits(selected ? .isSelected : [])
                    .accessibilityIdentifier("share.theme.\(theme.rawValue)")
            }
        }.frame(maxWidth: 440).frame(maxWidth: .infinity)
            .animation(FillMotion.selection(reduceMotion: reduceMotion), value: selection)
    }
}

private extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r = Double((int >> 16) & 0xFF) / 255.0
        let g = Double((int >> 8) & 0xFF) / 255.0
        let b = Double(int & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }
}
#endif
