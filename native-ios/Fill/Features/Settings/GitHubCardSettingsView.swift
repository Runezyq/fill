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

/// Calm, Yado-inspired Share Studio: clean preview stage + 5 direct controls on the right.
/// Advanced GitHub profile auto-publish lives neatly inside a sheet so everyday sharing stays uncluttered.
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
    @State private var showingPublishSheet = false
    @State private var copyFeedback: String?
    private typealias CardLayout = GitHubCardRenderedPair.Layout
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorScheme) private var scheme
    @State private var cardLayout = CardLayout.pair
    @State private var copyTask: Task<Void, Never>?
    @State private var activated = false
    @State private var previewTheme: GitHubCardTheme = .light
    @State private var publicationReview: GitHubCardReview?
    @State private var shareMode: ShareStudioTab = .githubCard
    @State private var openedReport = false
    @State private var reportPreview: WarReportPreview?
    @State private var reportRevision = 0
    @State private var reportFeedback: String?

    private enum ShareStudioTab: String, Hashable {
        case githubCard
        case warReport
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

    private var normalizedWindowDays: Int {
        let d = publisher.config.windowDays
        if d <= 14 { return 7 }
        if d <= 45 { return 30 }
        return 90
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
        FixedWorkspacePane(headerHeight: 34) {
            WorkspaceActionStrip {
                CohesiveSegmentedBar(items: [.init(ShareStudioTab.githubCard, "主页卡片"), .init(.warReport, "月报与年报")],
                                     selection: $shareMode, expandsHorizontally: false, label: "分享类型", compact: true)
                    .fixedSize(horizontal: true, vertical: false)
                    .accessibilityIdentifier("share.mode.segmented")
            } trailing: {
                exportButtons(images, summary: summary, options: renderOptions)
                    .switchingPane(shareMode)
            }
        } content: { width, height in
            let deckWidth = width
            let inspectorW = BentoGrid.clamp(deckWidth * 0.34, min: 300, max: 384)
            let stageW = max(320, deckWidth - inspectorW - 1)
            let cardH = max(360, height)
            VStack(spacing: 0) {
                ZStack(alignment: .topLeading) {
                    // ONE Unified Hairline-Split Share Surface (Zero Competing Nested Boxes!)
                    HStack(alignment: .top, spacing: 0) {
                        previewStageCard(images: images, renderOptions: renderOptions, width: stageW, height: cardH)
                        Rectangle()
                            .fill(BrandPalette.hairline())
                            .frame(width: 1, height: cardH)
                        inspectorControlCard(publisher: $publisher, readmeSnippet: readmeSnippet, width: inspectorW, height: cardH)
                    }
                    .frame(width: deckWidth, height: cardH, alignment: .topLeading)
                    .background { ReadingSurface(radius: InstrumentMetrics.stageRadius, emphasized: true) }
                    .modifier(SharePane(visible: shareMode == .githubCard))

                    if openedReport || shareMode == .warReport {
                        WarReportStudioView(
                            width: max(320, deckWidth), height: cardH, visible: shareMode == .warReport, sourceRevision: previewRefreshKey,
                            preview: $reportPreview, revision: $reportRevision, exportFeedback: reportFeedback
                        )
                        .frame(width: deckWidth, height: cardH, alignment: .topLeading)
                        .modifier(SharePane(visible: shareMode == .warReport))
                        .onAppear { openedReport = true }
                    }
                }
                .frame(width: deckWidth, height: cardH, alignment: .topLeading)
                Spacer(minLength: 0)
            }
            .frame(width: width, height: height, alignment: .top)
            .animation(nil, value: shareMode)
        }
        .background(Color.clear)
        .onPageActivity { active in
            if !active { previewModel.suspend() }
        }
        #if DEBUG
        .onAppear {
            if Bundle.main.bundleIdentifier == "app.fill.quota.localrun" {
                switch ProcessInfo.processInfo.environment["FILL_PREVIEW_SUBTAB"] {
                case "war-report": shareMode = .warReport
                default: break
                }
            }
        }
        #endif
        .pageTask {
            if !activated {
                if publisher.config.theme != .automatic {
                    publisher.config.theme = .automatic
                }
                if publisher.config.cardCurrencyChoice != .followApp {
                    publisher.config.cardCurrencyChoice = .followApp
                }
                previewTheme = scheme == .dark ? .dark : .light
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
        .onChange(of: scheme) { _, next in
            previewTheme = next == .dark ? .dark : .light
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
            guard before != nil, next != nil else { return }
            refreshVisibleCards()
        }
        .onChange(of: self.publisher.config.sanitizedDeviceFilename) { _, _ in
            guard isPageActive else { return }
            Task { await self.publisher.refreshCachedLedgers() }
        }
        .workspaceSheet(isPresented: $showingPublishSheet) {
            githubPublishSheet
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

    // MARK: - Split Subviews

    private func previewStageCard(
        images: GitHubCardRenderedPair?,
        renderOptions: GitHubCardRenderOptions,
        width: CGFloat,
        height: CGFloat
    ) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Text("卡片预览")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(BrandPalette.ink)
                Spacer(minLength: 6)
                if let status = copyFeedback {
                    Text(verbatim: status)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(BrandPalette.ink)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3)
                        .background(Color.primary.opacity(0.06), in: Capsule())
                        .transition(.opacity)
                } else {
                    Text("点击卡片可放大查看")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }
            }

            previewCanvas(images, options: renderOptions)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
        .padding(FillDesignTokens.space5)
        .frame(width: width, height: height, alignment: .topLeading)
    }

    private func inspectorControlCard(
        publisher: Bindable<GitHubCardPublisherStore>,
        readmeSnippet: String,
        width: CGFloat,
        height: CGFloat
    ) -> some View {
        VStack(alignment: .leading, spacing: FillDesignTokens.space5) {
            controlSection("统计周期") {
                CohesiveSegmentedBar(
                    items: [.init(7, "7 天"), .init(30, "30 天"), .init(90, "90 天")],
                    selection: Binding(
                        get: { normalizedWindowDays },
                        set: { days in
                            self.publisher.config.allHistory = false
                            self.publisher.config.windowDays = days
                        }
                    ),
                    expandsHorizontally: true,
                    label: "统计周期",
                    compact: true
                )
                .accessibilityIdentifier("share.window-days")
            }

            controlSection("每日图表") {
                CohesiveSegmentedBar(
                    items: [
                        .init(GitHubCardDailyChartStyle.bars, "柱状图"),
                        .init(GitHubCardDailyChartStyle.heatmap, "格子")
                    ],
                    selection: publisher.config.dailyChartStyle,
                    expandsHorizontally: true,
                    label: "每日图表",
                    compact: true
                )
                .accessibilityIdentifier("share.profile.chart")
            }

            controlSection("卡片语言") {
                CohesiveSegmentedBar(
                    items: [
                        .init(GitHubCardLanguage.zhHans, "简体中文"),
                        .init(GitHubCardLanguage.en, "English")
                    ],
                    selection: publisher.config.cardLanguage,
                    expandsHorizontally: true,
                    label: "卡片语言",
                    compact: true
                )
                .accessibilityIdentifier("share.profile.language")
            }

            Rectangle().fill(BrandPalette.hairline()).frame(height: 1)

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("显示估算金额")
                        .font(.callout.weight(.medium))
                        .foregroundStyle(BrandPalette.ink)
                    Text("按 \(store.settings.effectiveDisplayCurrency.code) 估算，关闭后卡片不含金额")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                Toggle("显示估算金额", isOn: publisher.config.showAPIValue)
                    .labelsHidden()
                    .toggleStyle(.switch)
                    .controlSize(.small)
            }

            Spacer(minLength: 0)

            Rectangle().fill(BrandPalette.hairline()).frame(height: 1)

            VStack(alignment: .leading, spacing: 8) {
                HStack(spacing: 8) {
                    Button {
                        NSPasteboard.general.clearContents()
                        copiedReadme = NSPasteboard.general.setString(readmeSnippet, forType: .string)
                        flashCopy("已复制 README 引用代码")
                        copyTask?.cancel()
                        copyTask = Task {
                            do { try await Task.sleep(for: .seconds(2)) } catch { return }
                            copiedReadme = false
                        }
                    } label: {
                        Label(copiedReadme ? "已复制 README" : "复制 README", systemImage: copiedReadme ? "checkmark" : "doc.on.doc")
                            .frame(maxWidth: .infinity)
                    }
                    .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                    .accessibilityIdentifier("settings.github-card.copy-readme")

                    Button {
                        showingPublishSheet = true
                    } label: {
                        Label("自动发布…", systemImage: "arrow.triangle.2.circlepath")
                    }
                    .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                    .fixedSize()
                    .accessibilityIdentifier("settings.github-card.open-publish")
                }

                Text(verbatim: AppLocalization.localize(compactPublishFootnote))
                    .font(.caption2)
                    .foregroundStyle(self.publisher.lastStatusIsError ? BrandPalette.quotaCritical : Color.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
            }
        }
        .padding(FillDesignTokens.space5)
        .frame(width: width, height: height, alignment: .topLeading)
    }

    // MARK: - Clean Helpers

    private func controlSection<Content: View>(_ title: LocalizedStringKey, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(title)
                .font(.caption.weight(.semibold))
                .foregroundStyle(.secondary)
            content()
        }
    }

    private func flashCopy(_ message: String) {
        withAnimation(.easeOut(duration: 0.16)) {
            copyFeedback = message
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.4))
            if copyFeedback == message {
                withAnimation(.easeOut(duration: 0.16)) {
                    copyFeedback = nil
                }
            }
        }
    }

    private var frequency: String {
        let minutes = publisher.config.clampedAutoPublishIntervalMinutes
        return minutes == 1440 ? "每天一次" : GitHubCardConfig.formatAutoPublishInterval(minutes)
    }

    private var compactPublishFootnote: String {
        if publisher.lastStatusIsError {
            return "GitHub 仓库需重新确认 · 点「自动发布…」处理"
        }
        if publisher.isAutomatic && !publisher.localOnly {
            return "自动同步中 · \(publisher.config.sanitizedRepository ?? "GitHub 主页")（\(frequency)）"
        }
        if let repo = publisher.config.sanitizedRepository {
            return "已关联 \(repo) · 点「自动发布…」推送到主页"
        }
        return "无需配置 Git 也可直接复制或保存高清 PNG"
    }

    // MARK: - Compact GitHub Auto-Publish Sheet

    private var githubPublishSheet: some View {
        @Bindable var publisher = publisher
        let interval = self.publisher.config.clampedAutoPublishIntervalMinutes
        let presets = GitHubCardConfig.presetAutoPublishIntervals
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("GitHub 主页自动发布")
                    .font(.headline.weight(.semibold))
                    .foregroundStyle(BrandPalette.ink)
                Spacer()
                Button("完成") { showingPublishSheet = false }
                    .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                    .keyboardShortcut(.cancelAction)
            }

            Rectangle().fill(BrandPalette.hairline()).frame(height: 1)

            if !self.publisher.hasLocalRepository {
                if !self.publisher.localOnly {
                    HStack(spacing: 10) {
                        Text("使用 GitHub CLI 当前登录的同名公开仓库。")
                            .font(.callout).foregroundStyle(.secondary)
                        Spacer()
                        Button("重新识别") {
                            Task {
                                if await self.publisher.findProfile(explicit: true) { await self.publisher.refreshCachedLedgers() }
                            }
                        }
                        .buttonStyle(ContinuumGlassButtonStyle(size: .small))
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
                    Image(systemName: "folder").foregroundStyle(.secondary)
                    Text(verbatim: self.publisher.config.sanitizedRepository ?? "请检查仓库地址")
                        .lineLimit(1).truncationMode(.middle).textSelection(.enabled)
                        .accessibilityIdentifier("settings.github-card.repository")
                    Spacer()
                    Button(self.publisher.localOnly ? "检查本地仓库" : "检查连接") {
                        Task { await self.publisher.testGitConnection() }
                    }
                    .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                    .accessibilityIdentifier("settings.github-card.test-connection")
                    if !self.publisher.localOnly {
                        Button("断开") { self.publisher.clearRepositoryFolder() }
                            .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                    }
                }
            }

            HStack(spacing: 12) {
                Text("更新频率").font(.callout)
                Spacer()
                Picker("更新频率", selection: $publisher.config.autoPublishIntervalMinutes) {
                    ForEach(Array(Set(presets + [interval])).sorted(), id: \.self) { minutes in
                        Text(minutes == 1440 ? "每天一次" : GitHubCardConfig.formatAutoPublishInterval(minutes)).tag(minutes)
                    }
                }
                .labelsHidden()
                .frame(width: 150)
            }

            if self.publisher.lastStatusIsError, let message = self.publisher.lastStatusMessage {
                Label {
                    Text(verbatim: message).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
                } icon: { Image(systemName: "exclamationmark.circle") }
                .font(.caption).foregroundStyle(BrandPalette.critical)
                .accessibilityIdentifier("settings.github-card.status")
            }

            Rectangle().fill(BrandPalette.hairline()).frame(height: 1)

            HStack(spacing: 8) {
                if let last = self.publisher.config.lastPublishedAt, self.publisher.hasLocalRepository {
                    Text("上次发布 \(last.formatted(.dateTime.locale(Locale(identifier: "zh_CN")).month().day().hour().minute()))")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("仅在预览确认后推送四张卡片。")
                        .font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                profileActions
            }
        }
        .padding(20)
        .frame(width: 480)
        .background(BrandPalette.paper)
        .disabled(self.publisher.isBusy)
    }

    private var actionTitle: LocalizedStringKey {
        if publisher.localOnly { return "预览四张卡片" }
        if publisher.isAutomatic { return "立即发布…" }
        if publisher.scheduleNeedsReview { return "重新确认…" }
        return "预览并开启…"
    }

    private var profileActions: some View {
        HStack(spacing: 8) {
            if !publisher.localOnly {
                Button {
                    if publisher.isAutomatic { publisher.pauseSchedule() }
                    else {
                        showingPublishSheet = false
                        reviewPublication(enablesSchedule: false)
                    }
                } label: {
                    Text(publisher.isAutomatic ? "暂停" : "发布一次…")
                }
                .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                .accessibilityIdentifier(publisher.isAutomatic ? "settings.github-card.pause" : "settings.github-card.publish-now")
            }
            Button {
                showingPublishSheet = false
                reviewPublication(enablesSchedule: !publisher.isAutomatic)
            } label: {
                Label {
                    Text(actionTitle)
                } icon: {
                    Image(systemName: publisher.localOnly ? "eye" : publisher.isAutomatic ? "arrow.up" : "arrow.triangle.2.circlepath")
                }
            }
            .buttonStyle(ContinuumGlassButtonStyle(prominent: !publisher.localOnly, size: .small))
            .accessibilityIdentifier(publisher.isAutomatic ? "settings.github-card.publish-now" : "settings.github-card.auto-daily")
        }
        .disabled(publisher.isBusy || selectingRepoFolder)
    }

    // MARK: - Preview & Export

    private func showGallery(fileIndex: Int? = nil) {
        guard let bundle = previewModel.bundle, let options = previewModel.options,
              options == publisher.config.renderOptions(availableThirdPartyAgents: availableThirdPartyAgents, settings: store.settings) else {
            flashCopy("正在更新卡片，请稍候")
            return
        }
        let file = fileIndex.map { GitHubCardPublicationPreview.targetPaths[$0] }
        publicationReview = GitHubCardReview(bundle: bundle, options: options, initialFile: file,
                                             layout: cardLayout, appearance: previewTheme, phone: false)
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
                    showingPublishSheet = true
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
                Label("复制图片", systemImage: "doc.on.doc")
            }
            .buttonStyle(ContinuumGlassButtonStyle(size: .small))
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
            .buttonStyle(ContinuumGlassButtonStyle(prominent: true, size: .small))
            .accessibilityIdentifier(prefix + ".save-png")
        }
        .disabled(profile ? images == nil : exportableReport == nil)
    }

    private var exportableReport: (metrics: WarReportMetrics, options: WarReportOptions)? {
        guard isPageActive, shareMode == .warReport, let reportPreview, let metrics = reportPreview.metrics,
              reportPreview.matches(reportRevision, source: previewRefreshKey) else { return nil }
        return (metrics, reportPreview.options)
    }

    private func previewCanvas(_ images: GitHubCardRenderedPair?, options: GitHubCardRenderOptions) -> some View {
        let previous = previewModel.options
        let reuse = previous.map { options.canCrossfade(from: $0) } == true && !previewModel.failed
        let retained = reuse ? (previewTheme == .light ? previewModel.light : previewModel.dark) : nil
        let style = [previous?.selectedTheme.rawValue, previous?.dailyChartStyle.rawValue,
                     previous?.accentTheme.rawValue, previous?.language.rawValue].compactMap { $0 }.joined(separator: "-")
        let key = "\(style)-\(previewTheme.rawValue)-\(cardLayout)"
        return VStack(alignment: .center, spacing: 14) {
            GeometryReader { proxy in
                let availW = max(120, proxy.size.width - 8)
                let availH = max(120, proxy.size.height - 8)
                ZStack {
                    if let shown = images ?? retained {
                        let variant = previewTheme == .light ? 0 : 1
                        let sW = max(1, shown.stats.size.width)
                        let sH = max(1, shown.stats.size.height)
                        let dW = max(1, shown.daily.size.width)
                        let dH = max(1, shown.daily.size.height)
                        let gap: CGFloat = 12
                        let scaleH = min(availW / (sW + dW + gap), availH / max(sH, dH))
                        let scaleV = min(availW / max(sW, dW), availH / (sH + dH + gap))
                        let useVertical = cardLayout == .pair && scaleV > scaleH
                        let pairScale = max(0.1, min(1.0, max(scaleH, scaleV)))
                        let singleStatsScale = max(0.1, min(1.0, min(availW / sW, availH / sH)))
                        let singleDailyScale = max(0.1, min(1.0, min(availW / dW, availH / dH)))

                        Group {
                            if cardLayout == .pair {
                                if useVertical {
                                    VStack(spacing: gap) {
                                        galleryButton(shown.stats, index: variant, label: "放大 Token 总量卡")
                                            .frame(width: sW * pairScale, height: sH * pairScale)
                                        galleryButton(shown.daily, index: variant + 2, label: "放大每日 Token 趋势卡")
                                            .frame(width: dW * pairScale, height: dH * pairScale)
                                    }
                                } else {
                                    HStack(spacing: gap) {
                                        galleryButton(shown.stats, index: variant, label: "放大 Token 总量卡")
                                            .frame(width: sW * pairScale, height: sH * pairScale)
                                        galleryButton(shown.daily, index: variant + 2, label: "放大每日 Token 趋势卡")
                                            .frame(width: dW * pairScale, height: dH * pairScale)
                                    }
                                }
                            } else if cardLayout == .totals {
                                galleryButton(shown.stats, index: variant, label: "放大 Token 总量卡")
                                    .frame(width: sW * singleStatsScale, height: sH * singleStatsScale)
                            } else {
                                galleryButton(shown.daily, index: variant + 2, label: "放大每日 Token 趋势卡")
                                    .frame(width: dW * singleDailyScale, height: dH * singleDailyScale)
                            }
                        }
                        .id(key)
                        .allowsHitTesting(images != nil)
                        .accessibilityHidden(images == nil)
                        .transition(.opacity)
                        .shadow(color: .black.opacity(scheme == .dark ? 0.18 : 0.055), radius: 8, y: 4)
                    } else if previewModel.failed {
                        Label("无法显示卡片，请重试。", systemImage: "exclamationmark.circle")
                    } else {
                        Color.clear.accessibilityLabel("正在生成预览").overlay { CardPreviewProgress() }
                    }
                }
                .frame(width: proxy.size.width, height: proxy.size.height, alignment: .center)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .animation(reuse ? FillMotion.page(reduceMotion: reduceMotion) : nil, value: key)
            .transaction { transaction in
                if !reuse { transaction.disablesAnimations = true }
            }
            .accessibilityIdentifier("share.profile.preview")

            HStack(spacing: 8) {
                HStack(spacing: 4) {
                    ForEach([(CardLayout.pair, "组合"), (.totals, "总量"), (.daily, "每日")], id: \.0) { layoutOption, label in
                        Button {
                            cardLayout = layoutOption
                        } label: {
                            Text(LocalizedStringKey(label))
                                .font(.caption.weight(cardLayout == layoutOption ? .semibold : .regular))
                                .foregroundStyle(cardLayout == layoutOption ? BrandPalette.ink : .secondary)
                                .padding(.horizontal, 10)
                                .frame(height: 26)
                                .background(
                                    Capsule(style: .continuous)
                                        .fill(cardLayout == layoutOption ? Color.primary.opacity(scheme == .dark ? 0.12 : 0.07) : Color.clear)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .accessibilityIdentifier("share.layout")

                Spacer(minLength: 8)

                Button {
                    if publisher.config.theme != .automatic {
                        publisher.config.theme = .automatic
                    }
                    previewTheme = previewTheme == .light ? .dark : .light
                } label: {
                    Label(previewTheme == .light ? "浅色卡片" : "深色卡片", systemImage: previewTheme == .light ? "sun.max" : "moon")
                }
                .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                .accessibilityIdentifier("share.appearance")
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private func galleryButton(_ image: NSImage, index: Int, label: LocalizedStringKey) -> some View {
        Button { showGallery(fileIndex: index) } label: {
            Image(nsImage: image)
                .resizable().interpolation(.high).scaledToFit()
                .contentShape(Rectangle())
        }
        .buttonStyle(WorkspacePressStyle())
        .accessibilityLabel(label)
        .help("点击放大查看")
        .accessibilityIdentifier("share.card.\(index)")
    }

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
            flashCopy(isEN ? "Failed to render image" : "生成分享图失败")
            return
        }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setData(data, forType: .png)
        pb.writeObjects([image])
        flashCopy(isEN ? "Copied @2x PNG" : "已复制高清分享图")
    }

    @MainActor
    private func saveSharePNG(images: GitHubCardRenderedPair, date: String, options: GitHubCardRenderOptions) {
        let isEN = AppLocalization.isEnglish()
        guard let data = renderSharePNGData(images: images, options: options) else {
            flashCopy(isEN ? "Failed to render image" : "生成分享图失败")
            return
        }
        let panel = NSSavePanel()
        panel.title = isEN ? "Save Fill Share Card" : "保存 Fill 分享图"
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = "fill-card-\(date).png"
        panel.canCreateDirectories = true
        panel.begin { response in
            guard response == .OK, let url = panel.url else { return }
            do {
                try data.write(to: url, options: .atomic)
                Task { @MainActor in
                    flashCopy(isEN ? "Saved \(url.lastPathComponent)" : "已保存 \(url.lastPathComponent)")
                }
            } catch {
                Task { @MainActor in
                    flashCopy(isEN ? "Failed to save PNG" : "保存失败")
                }
            }
        }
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
