#if os(macOS)
import SwiftUI
import FillCore

/// Reads existing in-memory observations. No extra directory scans or network requests.
struct OverviewHistory: View {
    let now: Date
    let width: CGFloat
    let onOpen: () -> Void
    var compact = false
    var availableHeight: CGFloat? = nil
    @Environment(AppStore.self) private var store
    @Environment(CodexMonitorStore.self) private var codex
    @Environment(AntigravityMonitorStore.self) private var agy
    @Environment(ClaudeCodeMonitorStore.self) private var claude
    @Environment(GeminiCLIMonitorStore.self) private var gemini
    @Environment(CursorMonitorStore.self) private var cursor
    @Environment(AgentBridgeMonitorStore.self) private var bridge
    @Environment(AgentVisibilityPreferences.self) private var visibility
    @Environment(ThirdPartyAgentPricingStore.self) private var prices
    @Environment(GitHubCardPublisherStore.self) private var cards
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @AppStorage("overview.measure.v1") private var measure = UsageTrend.Measure.tokens
    @State private var calculation: OverviewUsage.Calculation?
    @State private var receipt: OverviewReceipt?
    @State private var span = HistorySpan.month
    @State private var showProjects = false
    @State private var project: String?
    private var projects: some View {
        let sessions = visibility.isEnabled(.codex) ? (codex.snapshot?.usageSessions ?? []) : []
        let groups = Dictionary(grouping: sessions.filter { !$0.dailyUsage.isEmpty }) { $0.project ?? "" }
        let claudeGroups = visibility.isEnabled(.claudeCode) ? claude.snapshot?.projectUsage ?? [:] : [:]
        let agyGroups = visibility.isEnabled(.antigravity) ? agy.snapshot?.projectUsage ?? [:] : [:]
        let paths = Set(groups.keys).union(claudeGroups.keys).union(agyGroups.keys).sorted {
            if $0.isEmpty || $1.isEmpty { return !$0.isEmpty }
            return $0.localizedStandardCompare($1) == .orderedAscending
        }
        let key = project.flatMap { paths.contains($0) ? $0 : nil } ?? paths.first ?? ""
        let rows = (groups[key] ?? []).flatMap(\.dailyUsage).filter { $0.total > 0 }
        let cc = claudeGroups[key] ?? []
        let ag = agyGroups[key] ?? []
        let codexTotal = rows.reduce(Int64(0)) { $0 + $1.total }
        let claudeTotal = cc.reduce(Int64(0)) { $0 + $1.effectiveTotalTokens }
        let agyTotal = ag.reduce(Int64(0)) { $0 + $1.effectiveTotalTokens }
        let costs = GitHubCardAggregator.projectCosts(rows, settings: store.settings)
            + GitHubCardAggregator.projectCosts(claude: cc, antigravity: ag, settings: store.settings)
        return VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("项目用量").font(.headline)
                Spacer()
                Button("完成") { showProjects = false }.workspaceAction().keyboardShortcut(.cancelAction)
            }
            if paths.isEmpty { Text("暂无可归属的项目用量") }
            else {
                Picker("项目", selection: Binding(get: { key }, set: { project = $0 })) {
                    ForEach(paths, id: \.self) { path in
                        if path.isEmpty { Text("未归属").tag(path) }
                        else { Text(verbatim: (path as NSString).abbreviatingWithTildeInPath).tag(path) }
                    }
                }
                Divider()
                HStack {
                    Text(verbatim: (codexTotal + claudeTotal + agyTotal).formatted() + " tokens")
                    Spacer()
                    Text(verbatim: "API ≈ " + (costs.isEmpty ? "—" : costs.reduce(0,+).formatted(.currency(code: "USD").precision(.fractionLength(4)))))
                }.font(.title2.weight(.medium)).monospacedDigit()
                let totalProjectTokens = max(Int64(1), codexTotal + claudeTotal + agyTotal)
                let projectItems = [("Codex", codexTotal), ("Claude Code", claudeTotal), ("Antigravity", agyTotal)].filter { $0.1 > 0 }
                VStack(spacing: 0) {
                    ForEach(Array(projectItems.enumerated()), id: \.element.0) { idx, entry in
                        if idx > 0 {
                            Rectangle()
                                .fill(BrandPalette.hairline(increasedContrast: contrast == .increased))
                                .frame(height: 1)
                        }
                        projectLine(entry.0, entry.1, total: totalProjectTokens)
                            .padding(.vertical, 10)
                    }
                }
                Rectangle()
                    .fill(BrandPalette.hairline(increasedContrast: contrast == .increased))
                    .frame(height: 1)
                if (!rows.isEmpty && codex.snapshot?.isUsageScanLimited == true) || rows.contains(where: { $0.isPartial }) { Text("扫描范围有限，用量可能不完整") }
                if costs.count < rows.count + cc.count + ag.count { Text("部分会话缺少价格，金额仅含可估算部分") }
            }
            Text("按工作目录汇总已加载的本机会话，涵盖所有日期。缺少唯一目录的记录列入未归属。仅有全局总数的来源不计入。").font(.callout).foregroundStyle(.secondary)
        }.padding(24).frame(width: 510)
    }
    private func projectLine(_ name: String, _ count: Int64, total: Int64) -> some View {
        let ratio = min(1, max(0, Double(count) / Double(max(1, total))))
        return VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(verbatim: name).foregroundStyle(.secondary)
                Spacer()
                Text(verbatim: count.formatted()).monospacedDigit()
                Text(verbatim: ratio.formatted(.percent.precision(.fractionLength(0))))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.tertiary)
                    .frame(width: 36, alignment: .trailing)
            }
            proportionBar(ratio: ratio)
        }
    }

    private func sourceTone(for index: Int) -> Color {
        switch index % 4 {
        case 0: return BrandPalette.studioSky
        case 1: return BrandPalette.studioAmber
        case 2: return BrandPalette.studioSage
        default: return BrandPalette.studioLilac
        }
    }

    private func proportionBar(ratio: Double, color: Color = BrandPalette.meterFill) -> some View {
        let clamped = ratio.isFinite ? min(max(ratio, 0), 1) : 0
        return GeometryReader { proxy in
            ZStack(alignment: .leading) {
                Capsule(style: .continuous)
                    .fill(BrandPalette.meterTrack(increasedContrast: contrast == .increased))
                if clamped > 0 {
                    Capsule(style: .continuous)
                        .fill(color)
                        .frame(width: min(proxy.size.width, max(4, proxy.size.width * CGFloat(clamped))))
                }
            }
        }
        .frame(height: 4.5)
        .accessibilityHidden(true)
    }

    private var recent: RecentUsage.Window? {
        guard let period = span.period else { return nil }
        return RecentUsageStore.shared.windows?[period]
    }
    private var days: Int { span.rawValue }

    private enum HistorySpan: Int, CaseIterable {
        case fiveHours = 5, oneDay = 24, week = 7, month = 30, quarter = 90
        var period: RecentUsage.Period? { RecentUsage.Period(rawValue: rawValue) }
        var label: String { "\(rawValue) " + (period != nil ? "小时" : "天") }
        var compactLabel: String { period != nil ? "\(rawValue)h" : "\(rawValue)天" }
    }
    @State private var source: String?
    @State private var detail: HeatmapDayCell?
    @State private var trend: UsageTrend?
    @State private var hovered: String?
    @State private var pointed: String?
    @State private var loadedVersion: Version?

    private struct Version: Equatable {
        let day: Date
        let timeZone: String
        let revision: Int
        let ledger: Int
        let sources: [DevTaskSource]
        let observations: [Date?]
        let prices: [String: ThirdPartyAgentPricingConfig]
    }

    private var currentInput: GitHubCardAggregationInput {
        GitHubCardDataSource(store: store, publisher: cards, codexMonitor: codex, antigravityMonitor: agy,
                claudeCodeMonitor: claude, geminiCLIMonitor: gemini, cursorMonitor: cursor, agentBridge: bridge,
                thirdPartyPricing: prices, agentVisibility: visibility).currentInput
    }

    private var metric: OverviewMetric { .init(measure: measure, settings: store.settings) }
    private var change: OverviewChange { .init(measure: measure, days: days, agent: source) }

    var body: some View {
        let stamps: [Date?] = [codex.snapshot?.scannedAt, agy.snapshot?.scannedAt, agy.snapshot?.quotaBridge?.updatedAt,
                               claude.snapshot?.scannedAt, gemini.snapshot?.lastUpdatedAt, cursor.snapshot?.lastUpdatedAt]
        let version = Version(day: Calendar.current.startOfDay(for: now), timeZone: TimeZone.current.identifier,
                              revision: store.revision, ledger: cards.ledgerRevision,
                              sources: Array(visibility.enabledSources),
                              observations: stamps + bridge.reports.map { $0.updatedAt }, prices: prices.configs)
        VStack(spacing: compact ? 10 : 20) {
            if let trend {
                if compact {
                    compactSummary(trend)
                } else {
                    summary(trend)
                    if span.period == nil { ExtensionCards(trend: trend) }
                    if span.period == nil && !trend.sources.isEmpty {
                        UsageTimeline(trend: trend, metric: metric, width: width, hovered: $hovered, show: show)
                            .transition(.opacity)
                    }
                }
            } else {
                ProgressView("正在汇总用量").controlSize(.small).frame(maxWidth: .infinity, minHeight: 156)
            }
        }
        .workspaceSheet(isPresented: $showProjects) { projects }
        .animation(FillMotion.page(reduceMotion: reduceMotion), value: trend?.sources.isEmpty)
        .pageTask(id: version) {
            guard loadedVersion != version else { return }
            let input = currentInput
            let local = cards.cachedDeviceLedger, others = cards.cachedOtherLedgers
            let result = await Task.detached(priority: .utility) {
                OverviewUsage.calculation(input: input, local: local, others: others)
            }.value
            guard !Task.isCancelled else { return }
            calculation = result
            loadedVersion = version
            rebuild()
        }
        .pageTask(id: span.period == nil ? nil : Int(now.timeIntervalSince1970 / 60)) {
            // Reuse the active page clock, including after sleep. Do not
            // start a polling timer or ask any provider to read its logs.
            guard span.period != nil else { return }
            var input = currentInput
            if !visibility.isEnabled(.codex) { input.codexSnapshot = nil }
            if !visibility.isEnabled(.antigravity) { input.antigravitySnapshot = nil }
            if !visibility.isEnabled(.claudeCode) { input.claudeCodeSnapshot = nil }
            if !visibility.isEnabled(.geminiCLI) { input.geminiCLISnapshot = nil }
            if !visibility.isEnabled(.cursor) { input.cursorSnapshot = nil }
            RecentUsageStore.shared.observe(input, at: Date(), refresh: true)
        }
        .onChange(of: recent) { _, _ in
            if span.period != nil { rebuild() }
        }
        .onChange(of: change) { _, _ in
            hovered = nil
            pointed = nil
        }
        .workspaceSheet(item: $receipt) { OverviewSourceSheet(receipt: $0) }
        .workspaceSheet(item: $detail) { HeatmapDayDetail(cell: $0, includesActivity: false, selectedSource: source) }
    }

    private func show(_ day: UsageTrend.Day) {
        detail = .init(id: day.id, date: day.date, level: 0, score: 0, capHits: 0)
    }

    private func rebuild() {
        guard let records = calculation?.combined else { return }
        let result: UsageTrend
        if span.period != nil {
            result = recent?.trend(filter: source) ?? UsageTrend(records: [], through: now, length: 1)
        } else {
            result = UsageTrend(records: records, through: now, length: days, filter: source)
        }
        trend = result
        hovered = nil
        source = result.selected?.id
    }

    private func filter(_ id: String?) {
        withAnimation(FillMotion.selection(reduceMotion: reduceMotion)) {
            source = source == id ? nil : id
            rebuild()
        }
    }

    private func sourceFilter(_ trend: UsageTrend) -> some View {
        HStack(spacing: 5) {
            OverviewSourceMenu(title: trend.selected?.name ?? AppLocalization.tr("全部 Agent")) {
                if let agent = trend.selected {
                    ToolMark(id: agent.id, size: 19)
                } else {
                    Image(systemName: "square.stack.3d.up").imageScale(.medium)
                }
            } items: {
                Button("全部 Agent") { filter(nil) }
                Divider()
                let ranked = trend.rankedSources(for: measure)
                ForEach(ranked) { agent in
                    Button { filter(agent.id) } label: {
                        Text(verbatim: agent.name + "   " + metric.label(for: agent))
                    }
                }
                let unknown = trend.sources.filter { $0.estimate.usd == nil }
                if metric.isCost && !unknown.isEmpty {
                    Section("未计价") {
                        ForEach(unknown) { agent in
                            Button { filter(agent.id) } label: {
                                Text(verbatim: agent.name + "   " + metric.tokens(agent.tokens) + " Token")
                            }
                        }
                    }
                }
            }
            .foregroundStyle(BrandPalette.ink)
            .tint(BrandPalette.ink)
            .accessibilityLabel("筛选用量来源").accessibilityIdentifier("overview.source-filter")
            Button { filter(nil) } label: { Image(systemName: "xmark.circle.fill").frame(width: 24, height: 24) }
                    .buttonStyle(WorkspacePressStyle()).foregroundStyle(.secondary).help("取消筛选").accessibilityLabel("取消筛选")
                    .opacity(trend.selected == nil ? 0 : 1)
                    .disabled(trend.selected == nil)
                    .accessibilityHidden(trend.selected == nil)
        }.frame(maxWidth: 208, minHeight: 30, maxHeight: 30, alignment: .leading)
    }

    private var measureControl: some View {
        CohesiveSegmentedBar(items: [.init(UsageTrend.Measure.tokens, "Token"), .init(.apiValue, "API 等值")],
                             selection: $measure, expandsHorizontally: true, label: "按用量或 API 等值展示", compact: true)
            .frame(width: 154)
            .accessibilityIdentifier("overview.measure")
    }

    private var compactRangeControl: some View {
        let selection = Binding(get: { span }, set: { value in
            span = value
            rebuild()
        })
        return CohesiveSegmentedBar(items: HistorySpan.allCases.map { .init($0, $0.compactLabel) },
                                    selection: selection, expandsHorizontally: false, label: "时间范围", compact: true)
            .fixedSize()
            .accessibilityIdentifier("overview.range")
    }

    private var rangeControl: some View {
        let selection = Binding(get: { span }, set: { value in
            span = value
            rebuild()
        })
        return CohesiveSegmentedBar(items: HistorySpan.allCases.map { .init($0, $0.label) },
                                    selection: selection, expandsHorizontally: true, label: "时间范围", compact: true)
            .frame(maxWidth: 322)
            .accessibilityIdentifier("overview.range")
    }

    private var projectsButton: some View {
        Button { showProjects = true } label: {
            Label("项目用量", systemImage: "folder")
        }
        .buttonStyle(ContinuumGlassButtonStyle(size: .small))
        .fixedSize()
        .accessibilityIdentifier("overview.projects")
    }

    private var hairline: some View {
        Rectangle()
            .fill(BrandPalette.hairline(increasedContrast: contrast == .increased))
            .frame(height: 1)
    }

    @ViewBuilder
    private func controls(_ trend: UsageTrend) -> some View {
        if width < 860 {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) {
                    sourceFilter(trend)
                    projectsButton
                    Spacer(minLength: 0)
                }
                HStack(spacing: 10) {
                    measureControl
                    rangeControl
                    Spacer(minLength: 0)
                }
            }
        } else {
            HStack(spacing: 10) {
                sourceFilter(trend)
                projectsButton
                Spacer(minLength: 0)
                measureControl
                Rectangle()
                    .fill(BrandPalette.hairline(increasedContrast: contrast == .increased))
                    .frame(width: 1, height: 16)
                rangeControl
            }.frame(minHeight: 34)
        }
    }

    @ViewBuilder
    private func compactSummary(_ trend: UsageTrend) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 6) {
                sourceFilter(trend)
                Spacer(minLength: 4)
                CohesiveSegmentedBar(items: [.init(UsageTrend.Measure.tokens, "Token"), .init(.apiValue, "API 等值")],
                                     selection: $measure, expandsHorizontally: false, label: "按用量或 API 等值展示", compact: true)
                    .fixedSize()
                    .accessibilityIdentifier("overview.measure")
                compactRangeControl
            }
            hairline
            if trend.sources.isEmpty {
                HStack(spacing: 10) {
                    Image(systemName: "chart.xyaxis.line").font(.title3).foregroundStyle(.secondary)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(span.period != nil ? "这段时间暂无可核对的用量" : "还没有用量记录")
                            .font(.callout.weight(.medium))
                        Text(span.period != nil ? "可切换到近 7 天查看。" : "连接本机工具后，可按天查看各来源的 Token。")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 8)
                    if span.period != nil {
                        Button("看 7 天") {
                            withAnimation(FillMotion.selection(reduceMotion: reduceMotion)) {
                                span = .week
                                rebuild()
                            }
                        }
                        .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                    } else {
                        Button("查看连接", action: onOpen)
                            .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                    }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                HStack(alignment: .top, spacing: 16) {
                    VStack(alignment: .leading, spacing: 6) {
                        if let window = recent {
                            RecentUsageMetrics(trend: trend, window: window, metric: metric,
                                               title: span.label, pointed: pointed)
                        } else {
                            compactMetricBlock(trend)
                            compactDailyBars(trend)
                                .frame(minHeight: 36, maxHeight: .infinity)
                        }
                    }
                    .frame(maxWidth: max(190, width * 0.40), maxHeight: .infinity, alignment: .topLeading)

                    rankedSourceAllocation(trend, limit: 4, compactRows: true)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func compactMetricBlock(_ trend: UsageTrend) -> some View {
        let current = metric.isCost ? metric.money(trend.estimate.usd) : metric.tokens(trend.total)
        let todayStr = metric.isCost
            ? (trend.days.last.map { metric.label(for: $0, short: true) } ?? "—")
            : (trend.days.last?.tokens.map { metric.tokens($0) } ?? "—")
        let peakStr = metric.isCost
            ? metric.money(trend.days.compactMap(\.estimate.usd).max(), short: true)
            : metric.tokens(trend.days.compactMap(\.tokens).max() ?? 0)
        return VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(verbatim: current)
                    .font(.system(size: 26, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(BrandPalette.ink)
                    .lineLimit(1).minimumScaleFactor(0.6)
                Text(verbatim: "近 \(span.label) · \(trend.activeDays)天")
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            HStack(spacing: 10) {
                Text(verbatim: "今日 \(todayStr)")
                Text(verbatim: "峰值 \(peakStr)")
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
            .lineLimit(1)
        }
    }

    private func compactDailyBars(_ trend: UsageTrend) -> some View {
        let daysSlice = Array(trend.days.suffix(14))
        let maxVal = max(1.0, daysSlice.compactMap { $0.value(for: measure) }.max() ?? 1.0)
        return VStack(alignment: .leading, spacing: 4) {
            GeometryReader { proxy in
                let barAreaH = max(24, proxy.size.height - 16)
                HStack(alignment: .bottom, spacing: 4) {
                    ForEach(daysSlice) { day in
                        let val = day.value(for: measure) ?? 0
                        let ratio = val > 0 ? max(0.10, min(1.0, val / maxVal)) : 0.04
                        let isHover = hovered == day.id
                        Button { show(day) } label: {
                            VStack(spacing: 0) {
                                Spacer(minLength: 0)
                                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                                    .fill(val > 0
                                          ? (isHover ? BrandPalette.ink : BrandPalette.ink.opacity(0.28 + ratio * 0.56))
                                          : Color.primary.opacity(0.06))
                                    .frame(height: max(3, barAreaH * CGFloat(ratio)))
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .onHover { over in
                            if over { hovered = day.id } else if hovered == day.id { hovered = nil }
                        }
                    }
                }
            }
            HStack {
                if let first = daysSlice.first {
                    Text(first.date, format: .dateTime.month().day())
                }
                Spacer()
                if let hID = hovered, let hDay = daysSlice.first(where: { $0.id == hID }) {
                    Text(verbatim: "\(hID) · \(metric.label(for: hDay, short: true))")
                        .foregroundStyle(BrandPalette.ink)
                } else {
                    Text("今天")
                }
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.secondary)
        }
    }

    private func summary(_ trend: UsageTrend) -> some View {
        VStack(alignment: .leading, spacing: 18) {
            controls(trend)
            hairline
            if trend.sources.isEmpty {
                if let period = span.period {
                    HStack(spacing: 14) {
                        Image(systemName: "clock.badge.questionmark")
                            .font(.title).foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 5) {
                            Text("近 \(period.rawValue) 小时暂无可核对的用量").font(.headline)
                            Text("部分工具只提供每日合计。盏会在本机记录后续增量，也可以先查看近 7 天。")
                                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                        }
                        Spacer(minLength: 0)
                        Button("看 7 天") {
                            withAnimation(FillMotion.selection(reduceMotion: reduceMotion)) {
                                span = .week
                                rebuild()
                            }
                        }.workspaceAction()
                    }
                    .frame(minHeight: 164)
                } else if let spend = codex.billing.spend {
                    CodexAPIUsagePanel()
                    Text(spend.partial ? "仅显示可核对的日志。" : "有 Token 记录后，这里会显示用量趋势。")
                        .font(.callout).foregroundStyle(.secondary)
                } else {
                    HStack(spacing: 14) {
                        Image(systemName: "chart.xyaxis.line").font(.largeTitle).foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 4) {
                            Text("这一段时间没有用量记录").font(.headline)
                            Text("连接本机工具后，可按天查看各来源的 Token。").foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("查看连接", action: onOpen)
                    }.padding(.vertical, 20)
                }
            } else {
                let compact = width < 640
                let layout = compact ? AnyLayout(VStackLayout(spacing: 16)) : AnyLayout(HStackLayout(alignment: .top, spacing: 26))
                layout {
                    Group {
                        if let window = recent {
                            RecentUsageMetrics(trend: trend, window: window, metric: metric,
                                               title: span.label, pointed: pointed)
                        } else {
                            metrics(trend)
                        }
                    }
                    .frame(width: compact ? nil : max(270, (width - 26) * 0.46), alignment: .leading)

                    rankedSourceAllocation(trend)
                        .frame(maxWidth: .infinity, alignment: .topLeading)
                }
                if span.period == nil, let spend = codex.billing.spend {
                    hairline
                    HStack(spacing: 10) {
                        ToolMark(id: "codex", size: 24)
                        Text(spend.route.name).font(.callout.weight(.semibold)).lineLimit(1).help(spend.route.name)
                        Text("今天").foregroundStyle(.secondary)
                        Text(spend.tokens == nil ? spend.tokenLabel : spend.tokenLabel + " Token").lineLimit(1).minimumScaleFactor(0.8)
                        Text(spend.amountLabel).bold()
                        if width >= 620 && spend.amount != nil { Text(spend.source.rawValue).foregroundStyle(.secondary) }
                        Spacer(minLength: 1)
                        UsageBudgetButton(compact: true).foregroundStyle(BrandPalette.ink)
                    }.monospacedDigit().font(.callout)
                }
            }
            hairline
            provenance(trend)
        }
        .padding(22)
        .background { ReadingSurface(radius: 20) }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Unified architectural ranked allocation list replacing both 3D soap-bubble clouds and redundant bottom strips.
    /// Every source retains its full name, tabular readout, and share bar cleanly across wide and 820px compact windows.
    private func rankedSourceAllocation(_ trend: UsageTrend, limit: Int = 6, compactRows: Bool = false) -> some View {
        let ranked = trend.rankedSources(for: metric.measure)
        let items = ranked.isEmpty ? trend.sources : ranked
        let totalTokens = Double(max(Int64(1), trend.sources.reduce(Int64(0)) { $0 + $1.tokens }))
        let totalUSD = trend.sources.compactMap(\.estimate.usd).reduce(0, +)
        let isCostDenominator = metric.isCost && totalUSD > 0
        let unpriced = metric.isCost ? trend.sources.filter { $0.estimate.usd == nil } : []

        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text("来源占比")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer()
                if trend.selected != nil {
                    Button("显示全部") { filter(nil) }
                        .buttonStyle(WorkspacePressStyle())
                        .font(.caption.weight(.medium))
                        .foregroundStyle(BrandPalette.ink)
                } else {
                    Text("\(items.count) 项来源")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
            }
            .padding(.bottom, 10)

            if ranked.isEmpty && metric.isCost {
                VStack(alignment: .leading, spacing: 8) {
                    Text("所选时段暂无可用单价估算")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Button("切换到 Token 查看") {
                        withAnimation(FillMotion.selection(reduceMotion: reduceMotion)) { measure = .tokens }
                    }
                    .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                }
                .padding(.vertical, 16)
            } else {
                // Yado-style curated multi-hue segmented bar summarizing source shares at a glance
                segmentedShareBar(items: Array(items.prefix(limit)), totalTokens: totalTokens, totalUSD: totalUSD, isCost: isCostDenominator)
                    .padding(.bottom, 10)

                ForEach(Array(items.prefix(limit).enumerated()), id: \.element.id) { index, agent in
                    let ratio: Double = {
                        if isCostDenominator {
                            return (agent.estimate.usd ?? 0) / totalUSD
                        }
                        return Double(agent.tokens) / totalTokens
                    }()
                    let tone = sourceTone(for: index)
                    let selected = trend.selected?.id == agent.id
                    let dimmed = trend.selected != nil && !selected
                    let displayValue = isCostDenominator ? metric.label(for: agent, short: true) : metric.tokens(agent.tokens)
                    let pct = ratio >= 0.005
                        ? ratio.formatted(.percent.precision(.fractionLength(0)))
                        : (ratio > 0 ? "<1%" : "0%")

                    Button { filter(agent.id) } label: {
                        HStack(spacing: 9) {
                            Circle()
                                .fill(tone)
                                .frame(width: 6.5, height: 6.5)
                            ToolMark(id: agent.id, size: 17)
                            Text(verbatim: agent.name)
                                .font(.callout.weight(selected ? .semibold : .medium))
                                .foregroundStyle(BrandPalette.ink)
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            if !(compactRows && width < 600) {
                                proportionBar(ratio: ratio, color: tone)
                                    .frame(width: width < 820 ? 34 : 74)
                            }
                            Text(verbatim: displayValue)
                                .font(.callout.weight(.medium))
                                .monospacedDigit()
                                .foregroundStyle(BrandPalette.ink)
                                .lineLimit(1)
                                .frame(minWidth: 46, alignment: .trailing)
                            Text(verbatim: pct)
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 32, alignment: .trailing)
                        }
                        .padding(.vertical, compactRows ? 4 : 7)
                        .padding(.horizontal, compactRows ? 6 : 8)
                        .background(
                            RoundedRectangle(cornerRadius: 8, style: .continuous)
                                .fill(Color.primary.opacity(selected ? 0.075 : (pointed == agent.id ? 0.035 : 0)))
                        )
                        .opacity(dimmed ? 0.40 : 1)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(WorkspacePressStyle())
                    .onHover { inside in
                        if inside { pointed = agent.id } else if pointed == agent.id { pointed = nil }
                    }
                    .accessibilityIdentifier("overview.source." + agent.id)
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }

                if !unpriced.isEmpty {
                    Text("另有 \(unpriced.count) 项未配置模型单价，已计入 Token 总量")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .padding(.top, 8)
                }
            }
        }
    }

    private func segmentedShareBar(items: [UsageTrend.Source], totalTokens: Double, totalUSD: Double, isCost: Bool) -> some View {
        GeometryReader { proxy in
            let gap: CGFloat = 3
            let usable = max(1, proxy.size.width - gap * CGFloat(max(0, items.count - 1)))
            HStack(spacing: gap) {
                ForEach(Array(items.enumerated()), id: \.element.id) { index, agent in
                    let raw = isCost ? ((agent.estimate.usd ?? 0) / max(0.0001, totalUSD)) : (Double(agent.tokens) / totalTokens)
                    let fraction = max(0.015, min(1, raw))
                    RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                        .fill(sourceTone(for: index))
                        .frame(width: max(4, usable * CGFloat(fraction)))
                }
            }
        }
        .frame(height: 7)
        .accessibilityHidden(true)
    }

    private func provenance(_ trend: UsageTrend) -> some View {
        let task = codex.latestModelSession(at: now)
        let codexFocused = trend.selected?.id == GitHubCardSource.codex.rawValue
        return HStack(spacing: 12) {
            if codexFocused, visibility.isEnabled(.codex), let task, !codex.isConnecting {
                CodexModelLine(session: task, speed: codex.speed(for: task, at: now), now: now,
                               coverage: trend.sources.first(where: { $0.id == GitHubCardSource.codex.rawValue }),
                               catalog: store.catalog, period: span.label, isCost: metric.isCost)
            } else {
                let text = trend.total > 0
                    ? String(localized: "本地只读统计 · 已计价 \(trend.estimate.pricedTokens.formatted()) / \(trend.total.formatted()) Token")
                    : String(localized: "暂无可核对的明细")
                Text(verbatim: text).monospacedDigit().foregroundStyle(.secondary)
                    .lineLimit(1).truncationMode(.middle).frame(maxWidth: .infinity, alignment: .leading)
            }
            Button {
                receipt = .init(trend: trend, period: span.label, hourly: span.period != nil, window: recent,
                                breakdown: span.period == nil ? calculation?.breakdown(for: trend) : nil,
                                metric: metric)
            } label: {
                Label("读数来源", systemImage: "list.bullet.rectangle")
            }
            .fixedSize().buttonStyle(WorkspacePressStyle())
            .foregroundStyle(BrandPalette.ink.opacity(0.82))
            .accessibilityIdentifier("overview.provenance")
        }
        .font(.caption).frame(minHeight: 24)
    }

    private func metrics(_ trend: UsageTrend) -> some View {
        let item = trend.days.first { $0.id == hovered }
        let noPrices = metric.isCost && trend.estimate.usd == nil
        let amount = item.map { $0.value(for: measure) } ?? (metric.isCost ? trend.estimate.usd : Double(trend.total))
        let total = metric.isCost ? metric.money(trend.estimate.usd) : trend.total.formatted()
        let current = item.map { day in
            if day.tokens == nil { return String(localized: "无记录") }
            if metric.isCost { return metric.money(day.estimate.usd) }
            return (day.tokens ?? 0).formatted()
        } ?? total
        let isPartial = item?.partial ?? trend.partial
        return VStack(alignment: .leading, spacing: 10) {
            MetricSlot(measure: measure) {
                HStack(spacing: 6) {
                    Text(verbatim: (item.map { $0.id + " · " } ?? String(localized: "近 \(days) 天 · ")) + metric.title)
                        .lineLimit(1).minimumScaleFactor(0.86).contentTransition(.opacity)
                    if isPartial && !metric.isCost {
                        Text("· 下界")
                            .font(.caption)
                            .foregroundStyle(.tertiary)
                    }
                }
                .font(.callout)
                .foregroundStyle(BrandPalette.readingLabel)
                .help(metric.explanation)
            }
            MetricSlot(measure: measure) {
                let numericOnly = !current.isEmpty && current.allSatisfy { $0.isASCII || "—≈· ".contains($0) }
                Text(verbatim: current)
                    .tracking(numericOnly ? -0.6 : 0)
                    .contentTransition(reduceMotion || amount == nil ? .opacity : .numericText(value: amount ?? 0))
            }
                .font(.system(size: 36, weight: .medium, design: .default)).monospacedDigit()
                .foregroundStyle(BrandPalette.ink)
                .lineLimit(1).minimumScaleFactor(0.5).frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                .help(metric.isCost ? current + " · " + metric.explanation : current + " Token")
                .accessibilityIdentifier("overview.total")
            ZStack(alignment: .leading) {
                if let pointed, let agent = trend.sources.first(where: { $0.id == pointed }) {
                    HStack(spacing: 6) {
                        ToolMark(id: agent.id, size: 17)
                        Text(verbatim: agent.name + " · " + metric.label(for: agent))
                            .fontWeight(.medium).contentTransition(.opacity)
                    }.transition(.opacity)
                } else {
                    MetricSlot(measure: measure) {
                        let estimate = item?.estimate ?? trend.estimate
                        let tokens = item.map { $0.tokens ?? 0 } ?? trend.total
                        if metric.isCost && (estimate.partial || estimate.usd == nil) {
                            comparison(trend, day: item)
                        } else {
                            EverydayConversionChip(mode: metric.isCost ? .apiUSD(estimate.usd ?? 0) : .tokens(tokens)) {
                                comparison(trend, day: item)
                            }
                        }
                    }.transition(.opacity)
                }
            }
            .font(.callout).frame(maxWidth: .infinity, minHeight: 22, alignment: .leading)
            .lineLimit(1).minimumScaleFactor(0.78)
            .animation(FillMotion.gentleFade, value: pointed)
            ZStack(alignment: .leading) {
                if noPrices {
                    Text("暂时无法估算这段时间的费用。可在「设置」中检查模型价格，或切换到 Token 查看用量。")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                        .transition(.opacity)
                } else {
                    UsageCurve(trend: trend, measure: measure, change: change, hovered: $hovered, show: show)
                        .transition(.opacity)
                }
            }.frame(height: 82)
            MetricSlot(measure: measure) {
                HStack(spacing: 10) {
                    if noPrices {
                        statistic("活跃天数", "\(trend.activeDays) 天")
                        statistic("今日 Token", trend.days.last?.tokens.map { metric.tokens($0) } ?? "—")
                        statistic("峰值 Token", metric.tokens(trend.days.compactMap(\.tokens).max() ?? 0))
                    } else if metric.isCost {
                        statistic("今天", trend.days.last.map { metric.label(for: $0, short: true) } ?? "—")
                        statistic("计价日均", metric.money(trend.estimate.usd.map { $0 / Double(max(1, trend.pricedDays)) }, short: true))
                        statistic("单日峰值", metric.money(trend.days.compactMap(\.estimate.usd).max(), short: true))
                    } else {
                        let todayTokens = trend.days.last?.tokens.map { metric.tokens($0) } ?? "—"
                        statistic("今天", todayTokens)
                        statistic("活跃日均", metric.tokens(trend.total / Int64(max(1, trend.activeDays))))
                        statistic("单日峰值", metric.tokens(trend.days.compactMap(\.tokens).max() ?? 0))
                    }
                }.frame(height: 40, alignment: .bottom)
            }
        }
        .animation(FillMotion.page(reduceMotion: reduceMotion), value: change)
        .animation(reduceMotion ? nil : FillMotion.gentleFade, value: hovered)
    }

    @ViewBuilder
    private func comparison(_ trend: UsageTrend, day: UsageTrend.Day?) -> some View {
        let prior = metric.isCost ? trend.previousUSD : trend.previous.map(Double.init)
        let sum = metric.isCost ? trend.estimate.usd : Double(trend.total)
        let estimate = day?.estimate ?? trend.estimate
        let tokens = day.map { $0.tokens ?? 0 } ?? trend.total
        if metric.isCost && day != nil && day?.tokens == nil {
            Text("这一天没有用量记录").foregroundStyle(.secondary)
        } else if metric.isCost && estimate.usd == nil {
            Text("已记录 \(metric.tokens(tokens)) Token").foregroundStyle(.secondary)
        } else if metric.isCost && estimate.partial {
            HStack(spacing: 4) {
                Image(systemName: "circle.lefthalf.filled")
                Text("部分估算 · 已覆盖 \(metric.tokens(estimate.pricedTokens)) / \(metric.tokens(tokens)) Token")
                    .help("仅汇总有模型单价的用量。原始用量缺失时，覆盖范围以本机读到的记录为准。")
            }.foregroundStyle(BrandPalette.readingLabel)
        } else if day != nil && metric.isCost {
            Text("\(tokens.formatted()) Token · 按模型单价估算").foregroundStyle(.secondary)
        } else if let prior, let sum, prior > 0, (sum / prior).isFinite {
            HStack(spacing: 6) {
                Text((sum / prior - 1).formatted(.percent.precision(.fractionLength(1)).sign(strategy: .always())))
                    .fontWeight(.medium)
                    .monospacedDigit()
                    .foregroundStyle(BrandPalette.ink)
                Text("较前 \(days) 天")
                    .foregroundStyle(.secondary)
            }
        } else if metric.isCost {
            Text("\(trend.pricedDays) 天有计价 · 按模型单价估算").foregroundStyle(.secondary)
        } else {
            HStack(spacing: 6) {
                Text("有记录的日期").foregroundStyle(.secondary)
                Text("\(trend.activeDays) 天").bold()
            }
        }
    }

    private func statistic(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            Text(LocalizedStringKey(title)).font(.callout).foregroundStyle(BrandPalette.readingLabel)
            Text(verbatim: value).font(ReadingType.amount).monospacedDigit().foregroundStyle(BrandPalette.ink)
                .lineLimit(1).minimumScaleFactor(0.62).contentTransition(reduceMotion ? .opacity : .numericText())
        }.frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Scroll whole lines between units. Within one unit, numericText can still
/// roll just the digits that changed. Clip locally so siblings never move.
struct MetricSlot<Content: View>: View {
    let measure: UsageTrend.Measure
    var alignment: Alignment = .leading
    @ViewBuilder let content: () -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack(alignment: alignment) {
            content()
                .id(measure)
                .transition(reduceMotion ? .identity : .push(from: .bottom))
        }
        .clipped()
    }
}
#endif
