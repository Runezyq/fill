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
    @State private var copyTask: Task<Void, Never>?
    @State private var activated = false
    @State private var editingContent = false
    @State private var editingPublication = false
    @State private var previewTheme: GitHubCardTheme = .light
    @State private var publicationReview: GitHubCardReview?
    @State private var shareMode: ShareStudioTab = .githubCard
    @State private var openedReport = false
    @State private var reportPreview: WarReportPreview?
    @State private var reportRevision = 0
    @State private var reportFeedback: String?
    @State private var shareAnchorView: NSView?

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
            WorkspacePageMasthead(
                page: 10,
                title: "分享卡片",
                subtitle: shareMode == .githubCard ? "本地生成 GitHub 主页静态卡片与日夜双版" : "导出月度与年度战报长图"
            ) {
                CohesiveSegmentedBar(items: [.init(ShareStudioTab.githubCard, "主页卡片"), .init(.warReport, "月报与年报")],
                                     selection: $shareMode, expandsHorizontally: true, label: "分享类型", compact: true)
                    .frame(width: 210)
                    .accessibilityIdentifier("share.mode.segmented")
                exportButtons(images, summary: summary, options: renderOptions)
                    .switchingPane(shareMode)
            }
        } content: { width in
            ZStack(alignment: .topLeading) {
                VStack(alignment: .leading, spacing: 18) {
                    profileHeader(width: width)
                    previewCanvas(images, width: width, options: renderOptions)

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
                    WarReportStudioView(
                        width: max(320, width), visible: shareMode == .warReport, sourceRevision: previewRefreshKey,
                        preview: $reportPreview, revision: $reportRevision, exportFeedback: reportFeedback
                    )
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
            refreshVisibleCards()
            if shareMode == .githubCard && !publisher.hasLocalRepository {
                await publisher.findProfile()
            }
            guard !Task.isCancelled, shareMode == .githubCard else { return }
            await publisher.refreshCachedLedgers()
            guard !Task.isCancelled else { return }
            refreshVisibleCards()
        }
        .task(id: reportFeedback) {
            guard reportFeedback != nil else { return }
            do { try await Task.sleep(for: .seconds(3)) } catch { return }
            reportFeedback = nil
        }
        .onChange(of: reportRevision) { _, _ in reportFeedback = nil }
        .onChange(of: shareMode) { _, mode in
            reportFeedback = nil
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
            switch result {
            case .success(let urls):
                guard let url = urls.first else { return }
                Task { @MainActor in
                    await self.publisher.setRepositoryFolder(url, requireProfile: true)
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
        if AppLocalization.isEnglish() {
            let range = cfg.allHistory ? "All time" : "Last \(cfg.windowDays) days"
            return [range, cfg.publishScope.includesJSONL ? "Daily records" : "Images only",
                    cfg.showAPIValue ? "With cost" : "No cost"].joined(separator: " · ")
        }
        let period = cfg.allHistory ? "全部历史" : "近 \(cfg.windowDays) 天"
        let details = cfg.publishScope.includesJSONL ? "含每日明细" : "仅图片"
        return [period, details, cfg.showAPIValue ? "含 API 估值" : "不含金额"].joined(separator: " · ")
    }

    private var frequency: String {
        let minutes = publisher.config.clampedAutoPublishIntervalMinutes
        return minutes == 1440 ? "每天一次" : GitHubCardConfig.formatAutoPublishInterval(minutes)
    }

    private var repositoryDescription: String {
        guard publisher.hasLocalRepository else { return publisher.localOnly ? "仅本机预览" : "未连接" }
        return "\(publisher.config.sanitizedRepository ?? "请检查仓库地址") · \(frequency)"
    }

    private func settingsRow(_ title: LocalizedStringKey, detail: String) -> some View {
        HStack(spacing: 10) {
            Text(title).font(.body.weight(.semibold)).fixedSize()
            Spacer(minLength: 0)
            Text(verbatim: AppLocalization.localize(detail)).foregroundStyle(.secondary).lineLimit(1).truncationMode(.middle)
        }
        .frame(minHeight: 48)
        .contentShape(Rectangle())
    }

    private var profileCaption: String {
        if publisher.isBusy {
            return publisher.progress ?? (publisher.isPreparing ? "正在生成四张预览" :
                "正在检查仓库")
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
        return "先预览公开内容，确认后才会发布。"
    }

    private var actionTitle: LocalizedStringKey {
        if publisher.localOnly { return "预览四张卡片" }
        if publisher.isAutomatic { return "立即发布…" }
        if publisher.scheduleNeedsReview { return "重新确认…" }
        return "预览并开启…"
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
                    Text(verbatim: publisher.config.sanitizedRepository ?? AppLocalization.localize("GitHub 主页"))
                        .font(.title2.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                    HStack(spacing: 6) {
                        if publisher.isBusy { ProgressView().controlSize(.mini) }
                        if publisher.isAutomatic && !publisher.localOnly && !publisher.lastStatusIsError && !publisher.isBusy {
                            Image(systemName: "checkmark.circle.fill").foregroundStyle(.green)
                        }
                        Text(verbatim: AppLocalization.localize(profileCaption))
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
        return VStack(alignment: .leading, spacing: 14) {
            if !self.publisher.hasLocalRepository {
                if !self.publisher.localOnly {
                    HStack(spacing: 12) {
                        Text("使用 GitHub CLI 当前登录的同名公开仓库。")
                            .font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Button("重新识别") {
                            Task {
                                if await self.publisher.findProfile(explicit: true) { await self.publisher.refreshCachedLedgers() }
                            }
                        }.buttonStyle(ContinuumGlassButtonStyle())
                    }
                    Button("已有本地副本…") {
                        selectingRepoFolder = true
                    }
                    .buttonStyle(.link)
                    .accessibilityIdentifier("settings.github-card.choose-folder")
                } else {
                    Text("正常启动盏后会识别 GitHub 主页仓库。").font(.callout).foregroundStyle(.secondary)
                }
            } else {
                HStack(spacing: 10) {
                    Image(systemName: "folder")
                    Text(verbatim: self.publisher.config.sanitizedRepository ?? "请检查仓库地址")
                        .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                        .help(self.publisher.localRepoDisplayPath ?? "")
                        .accessibilityIdentifier("settings.github-card.repository")
                    Spacer()
                    Button(self.publisher.localOnly ? "检查本地仓库" : "检查连接") {
                        Task { await self.publisher.testGitConnection() }
                    }
                    .buttonStyle(ContinuumGlassButtonStyle())
                    .accessibilityIdentifier("settings.github-card.test-connection")
                    if !self.publisher.localOnly {
                        Button("断开") { self.publisher.clearRepositoryFolder() }
                            .buttonStyle(ContinuumGlassButtonStyle())
                            .help("暂停自动发布，保留已有文件")
                    }
                }
            }
            HStack(spacing: 12) {
                Text("更新频率")
                Spacer()
                Text("盏运行时检查").font(.callout).foregroundStyle(.secondary)
                Picker("更新频率", selection: $publisher.config.autoPublishIntervalMinutes) {
                    ForEach(Array(Set(presets + [interval])).sorted(), id: \.self) { minutes in
                        Text(minutes == 1440 ? "每天一次" : GitHubCardConfig.formatAutoPublishInterval(minutes)).tag(minutes)
                    }
                }.labelsHidden().frame(width: 160)
            }
            if let last = self.publisher.config.lastPublishedAt, self.publisher.hasLocalRepository {
                Text("上次发布 \(last.formatted(.dateTime.locale(Locale(identifier: "zh_CN")).month().day().hour().minute()))")
                    .font(.callout).foregroundStyle(.secondary)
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

        return VStack(alignment: .leading, spacing: 16) {
            HStack(spacing: 12) {
                Menu {
                    Picker("每日图", selection: publisher.config.dailyChartStyle) {
                        ForEach(GitHubCardDailyChartStyle.allCases) { style in
                            Text(LocalizedStringKey(style.displayName)).tag(style)
                        }
                    }.pickerStyle(.inline)
                } label: {
                    Label(LocalizedStringKey(cfg.dailyChartStyle.displayName),
                          systemImage: cfg.dailyChartStyle == .bars ? "chart.bar" : "square.grid.3x3")
                }
                .fixedSize()
                .accessibilityIdentifier("share.profile.chart")
                Menu {
                    Picker("卡片语言", selection: publisher.config.cardLanguage) {
                        ForEach(GitHubCardLanguage.allCases) { language in
                            Text(verbatim: language.displayName).tag(language)
                        }
                    }.pickerStyle(.inline)
                } label: {
                    Label(cfg.cardLanguage.displayName, systemImage: "globe")
                }
                .fixedSize()
                .accessibilityIdentifier("share.profile.language")
                Spacer()
            }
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
                    ForEach([GitHubCardSource.codex, .claudeCode, .antigravity]) { source in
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

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("显示 API 等值")
                        .font(.subheadline.weight(.medium))
                    Text("按模型参考价估算。关闭后，图片和每日明细都不含金额。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 10)
                Toggle("展示等价 API 价值", isOn: publisher.config.showAPIValue)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
            if cfg.showAPIValue {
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
                     : "默认只上传四张图片。")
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
            Task { @MainActor in
                if await publisher.findProfile(explicit: true) {
                    await publisher.refreshCachedLedgers()
                    if isPageActive && shareMode == .githubCard { reviewPublication(enablesSchedule: enablesSchedule) }
                } else if isPageActive && shareMode == .githubCard {
                    editingPublication = true
                }
            }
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
        let profile = shareMode == .githubCard
        let prefix = profile ? "settings.github-card" : "war-report"
        return HStack(spacing: 8) {
            if profile {
                Button { showGallery(phone: true) } label: { Image(systemName: "iphone").frame(width: 16) }
                    .accessibilityLabel("手机预览").help("手机预览")
                    .accessibilityIdentifier("share.profile.phone")
            } else {
                Button { shareReport() } label: { Image(systemName: "square.and.arrow.up").frame(width: 16) }
                    .background(ShareAnchorRepresentable(view: $shareAnchorView))
                    .accessibilityLabel("分享").help("分享")
                    .accessibilityIdentifier("war-report.share-png")
            }
            Button {
                if profile {
                    if let images { copySharePNG(images: images, options: options) }
                } else if let output = exportableReport {
                    let copied = WarReportPNGExporter.copyToPasteboard(metrics: output.metrics, options: output.options)
                    reportFeedback = copied
                        ? (AppLocalization.isEnglish() ? "PNG copied" : "已复制 PNG")
                        : (AppLocalization.isEnglish() ? "Could not copy PNG" : "无法复制 PNG")
                }
            } label: {
                Image(systemName: "doc.on.doc").frame(width: 16)
            }
            .help("复制 PNG").accessibilityLabel("复制 PNG")
            .accessibilityIdentifier(prefix + ".copy-png")
            Button {
                if profile {
                    if let images, let summary { saveSharePNG(images: images, date: summary.referenceDate, options: options) }
                } else if let output = exportableReport,
                          let url = WarReportPNGExporter.saveWithPanel(metrics: output.metrics, options: output.options) {
                    reportFeedback = (AppLocalization.isEnglish() ? "Saved " : "已保存 ") + url.lastPathComponent
                }
            } label: {
                Label("保存 PNG", systemImage: "square.and.arrow.down")
            }
            .accessibilityIdentifier(prefix + ".save-png")
        }
        .buttonStyle(ContinuumGlassButtonStyle())
        .disabled(profile ? images == nil : exportableReport == nil)
    }

    private var exportableReport: (metrics: WarReportMetrics, options: WarReportOptions)? {
        guard isPageActive, shareMode == .warReport, let reportPreview, let metrics = reportPreview.metrics,
              reportPreview.matches(reportRevision, source: previewRefreshKey) else { return nil }
        return (metrics, reportPreview.options)
    }

    private func shareReport() {
        guard let output = exportableReport, let view = shareAnchorView else { return }
        guard let data = WarReportPNGExporter.renderPNGData(metrics: output.metrics, options: output.options),
              let image = NSImage(data: data) else {
            reportFeedback = AppLocalization.isEnglish() ? "Could not create PNG" : "无法生成 PNG"
            return
        }
        NSSharingServicePicker(items: [image]).show(relativeTo: view.bounds, of: view, preferredEdge: .minY)
    }

    private func previewCanvas(_ images: GitHubCardRenderedPair?, width: CGFloat, options: GitHubCardRenderOptions) -> some View {
        @Bindable var publisher = publisher
        let compact = width < 734
        let height = min(350, max(184, (width - 12) * 0.321))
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
            .padding(.horizontal, 2)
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
                let supportsDualPreview = [.automatic, .blue, .pink].contains(publisher.config.theme)
                if supportsDualPreview {
                    CohesiveSegmentedBar(items: [.init(GitHubCardTheme.light, "浅色预览", symbol: "sun.max"),
                                                 .init(.dark, "深色预览", symbol: "moon")],
                                         selection: $previewTheme, expandsHorizontally: true, label: "预览外观", compact: true)
                        .frame(width: 176)
                        .accessibilityIdentifier("share.appearance")
                } else {
                    Text(publisher.config.theme == .light ? "固定浅色纸面" : "固定深色主题")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .frame(width: 112, alignment: .trailing)
                }
            }
            if compact { ShareCardThemePicker(selection: $publisher.config.theme, profileAccent: options.accentTheme) }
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
                    Text(verbatim: AppLocalization.localize(snippetHint))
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

    private func ink(_ theme: ShareCardTheme) -> some View {
        let light = theme.profilePalette(for: .light, accent: profileAccent ?? .ocean)
        let dark = theme.profilePalette(for: .dark, accent: profileAccent ?? .ocean)
        return HStack(spacing: 0) {
            Color(hex: light.backgroundEnd)
            Color(hex: dark.backgroundEnd)
        }
        .frame(width: 23, height: 23)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(.primary.opacity(0.16), lineWidth: 0.6))
        .accessibilityHidden(true)
    }

    var body: some View {
        HStack(spacing: 4) {
            ForEach(ShareCardTheme.allCases) { theme in
                let selected = selection == theme
                Button { selection = theme } label: {
                    VStack(spacing: 6) {
                        ink(theme)
                            .overlay {
                                if selected {
                                    Circle().strokeBorder(.primary, lineWidth: 1.5).padding(-4)
                                        .matchedGeometryEffect(id: "theme", in: themeSelection)
                                }
                            }
                        Text(LocalizedStringKey(theme.displayName))
                            .font(.callout.weight(.medium))
                            .foregroundStyle(selected ? .primary : .secondary)
                            .lineLimit(1).minimumScaleFactor(0.8)
                    }
                    .padding(.top, 5).frame(maxWidth: .infinity, minHeight: 53)
                    .contentShape(Rectangle())
                }
                .buttonStyle(WorkspacePressStyle()).accessibilityAddTraits(selected ? .isSelected : [])
                .accessibilityIdentifier("share.theme.\(theme.rawValue)")
            }
        }
        .frame(maxWidth: 438).frame(maxWidth: .infinity)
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

private struct ShareAnchorRepresentable: NSViewRepresentable {
    @Binding var view: NSView?

    func makeNSView(context: Context) -> NSView {
        let v = NSView(frame: .zero)
        DispatchQueue.main.async { self.view = v }
        return v
    }

    func updateNSView(_ nsView: NSView, context: Context) {
        if self.view !== nsView {
            DispatchQueue.main.async { self.view = nsView }
        }
    }
}
#endif
