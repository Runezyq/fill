#if os(macOS)
import SwiftUI
import FillCore

/// Historical amounts stay pinned to the selection that opened the sheet.
/// The second pane only consults live in-memory windows. No new reads, timers
/// for providers, or account identifiers enter the historical calculation.
struct OverviewReceipt: Identifiable {
    let id = UUID()
    let trend: UsageTrend
    let period: String
    let hourly: Bool
    let window: RecentUsage.Window?
    let breakdown: OverviewUsage.Breakdown?
    let metric: OverviewMetric

    var dates: String {
        if let window { return Self.time(window.from) + " – " + Self.time(window.through) }
        if hourly { return "等待本机采样" }
        guard let first = trend.days.first, let last = trend.days.last else { return "暂无日期" }
        return first.id + " – " + last.id
    }

    static func time(_ value: Date) -> String {
        value.formatted(.dateTime.locale(Locale(identifier: "zh_CN")).month().day().hour().minute().second())
    }
}

struct OverviewSourceSheet: View {
    let receipt: OverviewReceipt
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var pane = Pane.usage
    private enum Pane: Hashable { case usage, live }
    private var trend: UsageTrend { receipt.trend }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Text("读数来源").font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                Spacer(minLength: 0)
                CohesiveSegmentedBar(items: [.init(Pane.usage, "时段用量"), .init(.live, "额度与档位")],
                                     selection: $pane, expandsHorizontally: true, label: "读数类型")
                    .frame(width: 228)
                    .accessibilityIdentifier("overview.provenance.tabs")
            }.padding(.horizontal, 24).frame(height: 70)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    if pane == .usage { usage }
                    else { LiveSourceDetails() }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 24).padding(.vertical, 17).textSelection(.enabled)
            }
            .id(pane)
            .transition(FillMotion.contentSwap(reduceMotion: reduceMotion))
            .animation(FillMotion.page(reduceMotion: reduceMotion), value: pane)
            Divider()
            HStack(spacing: 10) {
                Text(pane == .usage ? "切换工具或时段后，可重新打开核对。" : "仅查看现有读数，无需重新授权。")
                    .font(.callout).foregroundStyle(.secondary)
                Spacer()
                Button("完成") { dismiss() }.keyboardShortcut(.cancelAction)
                    .buttonStyle(ContinuumGlassButtonStyle())
            }.frame(height: 58).padding(.horizontal, 24)
        }
        .frame(width: 596, height: min(634, (NSScreen.main?.visibleFrame.height ?? 768) - 78))
        .accessibilityIdentifier("overview.provenance.sheet")
    }

    private var usage: some View {
        let incomplete = trend.partial || receipt.window?.partial == true
        let price = receipt.metric.money(trend.estimate.usd)
        let scope = trend.selected?.name ?? "全部 Agent"
        return Group {
            VStack(alignment: .leading, spacing: 6) {
                Text(verbatim: scope + " · 近 " + receipt.period).font(.headline)
                Text(verbatim: receipt.dates).font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                if trend.total > 0 {
                    HStack(alignment: .firstTextBaseline, spacing: 7) {
                        Text(verbatim: (incomplete ? "≥ " : "") + trend.total.formatted())
                            .font(.system(size: 28, weight: .semibold)).monospacedDigit()
                            .minimumScaleFactor(0.7).lineLimit(1)
                        Text("Token").foregroundStyle(.secondary)
                    }.padding(.top, 4)
                } else {
                    Text("这段时间没有可核对的记录。").font(.title3.weight(.medium))
                }
            }
            if trend.total > 0 {
                VStack(spacing: 10) {
                    if let split = receipt.breakdown {
                        line("这台 Mac", split.device.formatted() + " Token")
                        line("其他设备 · 已同步到本机", split.otherDevices.formatted() + " Token")
                    }
                    line("按模型单价估算", price)
                    line("已计价", trend.estimate.pricedTokens.formatted() + " / " + trend.total.formatted() + " Token")
                    if trend.unpricedTokens > 0 {
                        line("未计价", trend.unpricedTokens.formatted() + " Token")
                    }
                }.padding(15).background(.quaternary.opacity(0.38), in: RoundedRectangle(cornerRadius: 13))
            }
            VStack(alignment: .leading, spacing: 7) {
                Text("计算依据").font(.headline)
                if receipt.hourly {
                    Text("按滚动时间统计本机可核对的增量。只有每日合计时，无法推算每小时的用量。")
                    if let time = receipt.window?.bridgeAt, trend.selected == nil || trend.selected?.id == "antigravity" {
                        Text("Antigravity 的窗口数据更新于 \(OverviewReceipt.time(time))。")
                    }
                } else {
                    Text("按本地日期合并用量记录。本机同日记录先去重，再加上已缓存的其他设备记录。")
                }
                if incomplete {
                    Text("记录不完整，实际用量可能更高。").foregroundStyle(BrandPalette.warning)
                }
                if trend.unpricedTokens > 0 {
                    Text("部分记录缺少模型单价、输入与输出明细，或无法分到具体工具。用量仍计入总数。")
                }
                Text("API 等值只统计可计价的部分。倍速不直接乘入金额。核对支出时请查看账单。")
            }
            .font(.callout).lineSpacing(2).fixedSize(horizontal: false, vertical: true)
            if !trend.sources.isEmpty {
                Divider()
                VStack(alignment: .leading, spacing: 10) {
                    Text("按工具核对").font(.headline)
                    ForEach(trend.selected.map { [$0] } ?? trend.sources) { source in
                        HStack(spacing: 10) {
                            ToolMark(id: source.id, size: 24)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(verbatim: source.name).fontWeight(.medium)
                                Text("已计价 \(source.estimate.pricedTokens.formatted()) / \(source.tokens.formatted()) Token")
                                    .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
                            }
                            Spacer(minLength: 5)
                            Text(verbatim: receipt.metric.money(source.estimate.usd)).monospacedDigit()
                        }
                    }
                }
            }
        }
    }

    private func line(_ label: LocalizedStringKey, _ value: String) -> some View {
        HStack {
            Text(label).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(verbatim: value).fontWeight(.medium).monospacedDigit()
                .minimumScaleFactor(0.8).lineLimit(1)
        }
    }
}
#endif
