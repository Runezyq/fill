#if os(macOS)
import SwiftUI
import FillCore

/// Reads existing in-memory observations. No extra directory scans or network requests.
struct OverviewHistory: View {
    let now: Date
    let width: CGFloat
    let onOpen: () -> Void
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
    @AppStorage("overview.measure.v1") private var measure = UsageTrend.Measure.tokens
    @State private var calculation: OverviewUsage.Calculation?
    @State private var receipt: OverviewReceipt?
    @State private var span = HistorySpan.month
    private var recent: RecentUsage.Window? {
        guard let period = span.period else { return nil }
        return RecentUsageStore.shared.windows?[period]
    }
    private var days: Int { span.rawValue }

    private enum HistorySpan: Int, CaseIterable {
        case fiveHours = 5, oneDay = 24, week = 7, month = 30, quarter = 90
        var period: RecentUsage.Period? { RecentUsage.Period(rawValue: rawValue) }
        var label: String { "\(rawValue) " + (period != nil ? "小时" : "天") }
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
        VStack(spacing: 14) {
            if let trend {
                summary(trend)
                if span.period == nil { ExtensionCards(trend: trend) }
                if span.period == nil && !trend.sources.isEmpty {
                    UsageTimeline(trend: trend, metric: metric, width: width, hovered: $hovered, show: show)
                        .transition(.opacity)
                }
            } else {
                ProgressView("正在汇总用量").controlSize(.small).frame(maxWidth: .infinity, minHeight: 156)
            }
        }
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

    @ViewBuilder
    private func controls(_ trend: UsageTrend) -> some View {
        if width < 560 {
            VStack(alignment: .leading, spacing: 9) {
                HStack(spacing: 8) { sourceFilter(trend); Spacer(minLength: 0); measureControl }
                rangeControl
            }
        } else if width < 795 {
            VStack(alignment: .leading, spacing: 12) {
                sourceFilter(trend)
                HStack(spacing: 6) { measureControl; Spacer(minLength: 0); rangeControl }
            }
        } else {
            HStack(spacing: 14) {
                sourceFilter(trend)
                Spacer(minLength: 0)
                measureControl
                Divider().frame(height: 16)
                rangeControl
            }.frame(minHeight: 34)
        }
    }

    private func summary(_ trend: UsageTrend) -> some View {
        ContinuumCard(padding: width < 630 ? 18 : 24, cornerRadius: 22, emphasized: true) {
            controls(trend)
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
                    .frame(minHeight: 178)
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
                let layout = compact ? AnyLayout(VStackLayout(spacing: 10)) : AnyLayout(HStackLayout(spacing: 24))
                layout {
                    Group {
                        if let window = recent {
                            RecentUsageMetrics(trend: trend, window: window, metric: metric,
                                               title: span.label, pointed: pointed)
                        } else {
                            metrics(trend)
                        }
                    }
                        .frame(width: compact ? nil : max(255, (width - 68) * 0.41), alignment: .leading)
                    SourceCloud(trend: trend, metric: metric, change: change, select: filter, showTokens: {
                        withAnimation(FillMotion.selection(reduceMotion: reduceMotion)) { measure = .tokens }
                    }, pointed: $pointed)
                        .frame(maxWidth: .infinity).frame(height: compact ? 216 : 258)
                }
                if span.period == nil, let spend = codex.billing.spend {
                    Divider()
                    HStack(spacing: 10) {
                        ToolMark(id: "codex", size: 26)
                        Text(spend.route.name).font(.callout.weight(.semibold)).lineLimit(1).help(spend.route.name)
                        Text("今天").foregroundStyle(.secondary)
                        Text(spend.tokens == nil ? spend.tokenLabel : spend.tokenLabel + " Token").lineLimit(1).minimumScaleFactor(0.8)
                        Text(spend.amountLabel).bold()
                        if width >= 620 && spend.amount != nil { Text(spend.source.rawValue).foregroundStyle(.secondary) }
                        Spacer(minLength: 1)
                        UsageBudgetButton(compact: true).foregroundStyle(BrandPalette.accent)
                    }.monospacedDigit().font(.callout)
                }
            }
            Divider().opacity(0.7)
            provenance(trend)
        }
    }

    private func provenance(_ trend: UsageTrend) -> some View {
        let task = codex.latestModelSession(at: now)
        let includeCodex = trend.selected == nil || trend.selected?.id == GitHubCardSource.codex.rawValue
        return HStack(spacing: 12) {
            if includeCodex, visibility.isEnabled(.codex), let task, !codex.isConnecting {
                CodexModelLine(session: task, speed: codex.speed(for: task, at: now), now: now,
                               coverage: trend.sources.first(where: { $0.id == GitHubCardSource.codex.rawValue }),
                               catalog: store.catalog, period: span.label, isCost: metric.isCost)
            } else {
                let text = trend.total > 0 ? String(localized: "已计价 \(trend.estimate.pricedTokens.formatted()) / \(trend.total.formatted()) Token") :
                    String(localized: "暂无可核对的明细")
                Text(verbatim: text).monospacedDigit().foregroundStyle(BrandPalette.readingLabel)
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
            .foregroundStyle(BrandPalette.accent)
            .accessibilityIdentifier("overview.provenance")
        }
        .font(.callout).frame(minHeight: 26)
    }

    private func metrics(_ trend: UsageTrend) -> some View {
        let item = trend.days.first { $0.id == hovered }
        let noPrices = metric.isCost && trend.estimate.usd == nil
        let amount = item.map { $0.value(for: measure) } ?? (metric.isCost ? trend.estimate.usd : Double(trend.total))
        let total = metric.isCost ? metric.money(trend.estimate.usd) : (trend.partial ? "≥ " : "") + trend.total.formatted()
        let current = item.map { day in
            if day.tokens == nil { return String(localized: "无记录") }
            if metric.isCost { return metric.money(day.estimate.usd) }
            return (day.partial ? "≥ " : "") + (day.tokens ?? 0).formatted()
        } ?? total
        return VStack(alignment: .leading, spacing: 10) {
            MetricSlot(measure: measure) {
                HStack(spacing: 6) {
                    Text(verbatim: (item.map { $0.id + " · " } ?? String(localized: "近 \(days) 天 · ")) + metric.title)
                        .lineLimit(1).minimumScaleFactor(0.86).contentTransition(.opacity)
                    Image(systemName: "info.circle").help(metric.explanation)
                        .accessibilityLabel(metric.explanation)
                }.font(.body).foregroundStyle(BrandPalette.readingLabel)
            }
            MetricSlot(measure: measure) {
                Text(verbatim: current)
                    .contentTransition(reduceMotion || amount == nil ? .opacity : .numericText(value: amount ?? 0))
            }
                .font(ReadingType.total).monospacedDigit()
                .foregroundStyle(BrandPalette.ink)
                .lineLimit(1).minimumScaleFactor(0.5).frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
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
                        comparison(trend, day: item)
                    }.transition(.opacity)
                }
            }
            .font(.callout).frame(maxWidth: .infinity, minHeight: 19, maxHeight: 19, alignment: .leading)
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
            }.frame(height: 89)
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
                        statistic("今天", trend.days.last.map { metric.label(for: $0, short: true) } ?? "—")
                        statistic("活跃日均", metric.tokens(trend.total / Int64(max(1, trend.activeDays))))
                        statistic("单日峰值", metric.tokens(trend.days.compactMap(\.tokens).max() ?? 0))
                    }
                }.frame(height: 42, alignment: .bottom)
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
                    .foregroundStyle(BrandPalette.accent).padding(.horizontal, 6).padding(.vertical, 3)
                    .background(BrandPalette.accent.opacity(0.09), in: Capsule())
                Text("较前 \(days) 天")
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
