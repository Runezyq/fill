#if os(macOS)
import SwiftUI
import FillCore

/// Resolve only the selected day. Heatmap intensity and billable tokens are different metrics.
struct HeatmapDayDetail: View {
    let cell: HeatmapDayCell
    var includesActivity = true
    var selectedSource: String? = nil
    @Environment(\.dismiss) private var dismiss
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
    @State private var record: GitHubCardDailyRecord?
    @State private var loaded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Label(cell.id, systemImage: "calendar").font(.title3.weight(.semibold))
                Spacer()
                Button("完成") { dismiss() }.workspaceAction()
                    .keyboardShortcut(.cancelAction)
                    .accessibilityIdentifier("overview.day.dismiss")
            }
            if includesActivity {
                Text("活跃指数 \(cell.score.formatted(.number.precision(.fractionLength(0...1)))) · 触顶 \(cell.capHits) 次")
                    .font(.callout).foregroundStyle(.secondary)
            }
            Divider()
            if !loaded {
                ProgressView().controlSize(.small)
            } else if let record, record.total > 0, matchesFilter(record) {
                HStack {
                    Text("工具")
                    Spacer()
                    Text("Token")
                    Text("API 等值").frame(width: 118, alignment: .trailing)
                }.font(.caption).foregroundStyle(.secondary)
                let summary = UsageTrend(records: [record], through: cell.date, length: 1, filter: selectedSource)
                ScrollView {
                    VStack(spacing: 9) {
                        ForEach(GitHubCardSource.allCases) { source in
                            if record.tokens(for: source) > 0 && (selectedSource == nil || selectedSource == source.rawValue) {
                                row(source.rawValue, name: source.displayName, tokens: record.tokens(for: source), estimate: record.sourceEstimates[source.rawValue])
                            }
                        }
                        ForEach(record.thirdParty.keys.sorted(), id: \.self) { key in
                            let id = GitHubCardDailyRecord.estimateKey(forThirdParty: key)
                            if selectedSource == nil || selectedSource == id {
                                row(id, name: GitHubCardThirdPartyAgent(id: key).displayName,
                                    tokens: record.tokens(forThirdParty: key), estimate: record.sourceEstimates[id])
                            }
                        }
                    }
                }.frame(height: min(208, CGFloat(selectedSource == nil ? summary.sources.count : 1) * 34))
                Divider()
                HStack(spacing: 8) {
                    Text("合计").fontWeight(.semibold)
                    Spacer()
                    Text(verbatim: (summary.partial ? "≥ " : "") + summary.total.formatted() + " Token")
                    let amount = OverviewMetric(measure: .apiValue, settings: store.settings).money(summary.estimate.usd)
                    let note = summary.estimate.partial && summary.estimate.usd != nil ? "部分 " : ""
                    Text(verbatim: note + amount).frame(width: 118, alignment: .trailing)
                }.lineLimit(1).minimumScaleFactor(0.7).monospacedDigit().font(.headline)
            } else {
                Label("这一天没有可核对的 Token 记录", systemImage: "chart.bar.xaxis")
                Text("可能未使用，也可能缺少对应日志。").font(.callout).foregroundStyle(.secondary)
            }
            Text("按本机日期汇总近期日志、账本和缓存的设备记录。API 估值按模型单价计算，实际支出以账单为准。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
        .padding(22).frame(width: 470)
        .onExitCommand { dismiss() }
        .onKeyPress(.return) { dismiss(); return .handled }
        .animation(FillMotion.gentleFade, value: loaded)
        .task(id: cell.id) {
            let input = GitHubCardDataSource(store: store, publisher: cards, codexMonitor: codex, antigravityMonitor: agy,
                claudeCodeMonitor: claude, geminiCLIMonitor: gemini, cursorMonitor: cursor, agentBridge: bridge,
                thirdPartyPricing: prices, agentVisibility: visibility).currentInput
            let day = DateCodec.day(cell.date)
            let local = cards.cachedDeviceLedger, others = cards.cachedOtherLedgers
            let result = await Task.detached(priority: .userInitiated) {
                OverviewUsage.records(input: input, local: local, others: others, day: day).first
            }.value
            guard !Task.isCancelled else { return }
            record = result
            loaded = true
        }
    }

    private func matchesFilter(_ record: GitHubCardDailyRecord) -> Bool {
        guard let selectedSource else { return true }
        if let builtin = GitHubCardSource(rawValue: selectedSource) { return record.tokens(for: builtin) > 0 }
        return selectedSource.hasPrefix("bridge:") && record.tokens(forThirdParty: String(selectedSource.dropFirst(7))) > 0
    }

    private func row(_ id: String, name: String, tokens: Int64, estimate: GitHubCardSourceEstimate?) -> some View {
        HStack {
            ToolMark(id: id, size: 20)
            Text(name).lineLimit(1).help(name)
            Spacer()
            Text(tokens.formatted()).monospacedDigit()
            Group {
                if let estimate, estimate.pricedTokens > 0, estimate.pricedTokens <= tokens, estimate.usd > 0 {
                    let prefix = estimate.pricedTokens < tokens ? "部分 " : "≈ "
                    Text(verbatim: prefix + OverviewMetric(measure: .apiValue, settings: store.settings).money(estimate.usd))
                        .lineLimit(1).minimumScaleFactor(0.7)
                } else {
                    Text("未计价").foregroundStyle(.secondary)
                }
            }
            .monospacedDigit().frame(width: 118, alignment: .trailing)
        }
    }
}
#endif
