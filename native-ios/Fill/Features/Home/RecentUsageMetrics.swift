#if os(macOS)
import SwiftUI
import FillCore

/// A measured interval has a balance, not a fabricated hourly curve. Keep
/// both units visible, and never treat missing prices as free usage.
struct RecentUsageMetrics: View {
    let trend: UsageTrend
    let window: RecentUsage.Window
    let metric: OverviewMetric
    let title: String
    let pointed: String?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var coverage: String {
        if metric.isCost && trend.estimate.usd == nil { return "暂无可核对的模型单价" }
        if metric.isCost && trend.estimate.partial { return "仅计有单价的部分" }
        if window.partial { return "只计入时段内可核对的部分" }
        return "按本机记录统计"
    }

    var body: some View {
        let total = metric.isCost ? metric.money(trend.estimate.usd) : trend.total.formatted()
        let alternate = metric.isCost ? metric.tokens(trend.total) + " Token" : "API 等值  " + metric.money(trend.estimate.usd)
        let isLowerBound = metric.isCost ? (window.partial || trend.estimate.partial) && trend.estimate.usd != nil : window.partial
        let full = (isLowerBound ? "≥ " : "") + total
        VStack(alignment: .leading, spacing: 9) {
            HStack(spacing: 6) {
                Text(verbatim: "近 " + title + " · " + metric.title).lineLimit(1)
                Image(systemName: "info.circle")
                    .help("从当前时间往前计算。只使用本机可核对的用量，无法定位到窗口内的整日记录不计入。API 等值按已知模型价格估算。")
            }
            .foregroundStyle(BrandPalette.readingLabel)
            Text(verbatim: full)
                .font(ReadingType.total).foregroundStyle(BrandPalette.ink).monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.5)
                .contentTransition(reduceMotion ? .opacity : .numericText())
                .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                .accessibilityIdentifier("overview.total")
            if let agent = trend.sources.first(where: { $0.id == pointed }) {
                Text(verbatim: agent.name + " · " + metric.label(for: agent))
                    .lineLimit(1).minimumScaleFactor(0.7).frame(height: 20)
            } else {
                Text(verbatim: alternate).monospacedDigit().lineLimit(1).frame(height: 20)
            }
            VStack(alignment: .leading, spacing: 8) {
                let ranked = trend.rankedSources(for: metric.measure)
                let sum = ranked.compactMap { $0.value(for: metric.measure) }.reduce(0, +)
                if sum.isFinite && sum > 0 {
                    GeometryReader { proxy in
                        HStack(spacing: 0) {
                            ForEach(Array(ranked.enumerated()), id: \.element.id) { i, agent in
                                let ratio = min(1, max(0, (agent.value(for: metric.measure) ?? 0) / sum))
                                let highlight = pointed ?? trend.selected?.id
                                let opacity = highlight == nil ? max(0.28, 1 - 0.23 * Double(i)) : highlight == agent.id ? 1.0 : 0.22
                                Rectangle().fill(BrandPalette.tide.opacity(opacity))
                                    .frame(width: proxy.size.width * ratio)
                                    .help(agent.name + " · " + metric.label(for: agent))
                            }
                        }
                        .clipShape(Capsule())
                    }
                    .frame(height: 7).accessibilityHidden(true)
                }
                HStack(spacing: 0) {
                    Text(window.from, format: .dateTime.month().day().hour().minute())
                    Spacer()
                    Text(window.through, format: .dateTime.month().day().hour().minute())
                }.font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            }.frame(height: 59)
            Text(verbatim: coverage).font(.callout).foregroundStyle(.secondary)
            if let date = window.bridgeAt, trend.selected == nil || trend.selected?.id == GitHubCardSource.antigravity.rawValue {
                Text("Antigravity 更新于 \(date.formatted(date: .omitted, time: .shortened))")
                    .font(.caption).foregroundStyle(.secondary)
            }
        }
        .animation(FillMotion.gentleFade, value: pointed)
        .animation(FillMotion.selection(reduceMotion: reduceMotion), value: title)
    }
}
#endif
