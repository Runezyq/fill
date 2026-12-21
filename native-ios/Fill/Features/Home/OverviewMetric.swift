#if os(macOS)
import SwiftUI
import FillCore

/// Shared text and unit conversion for the inspector, source lenses and graph.
struct OverviewMetric {
    let measure: UsageTrend.Measure
    let settings: AppSettings

    var isCost: Bool { measure == .apiValue }
    var title: String { isCost ? String(localized: "API 等值") : String(localized: "Token 用量") }
    var explanation: String {
        isCost
            ? "按模型单价和所选时段的用量估算。Codex 使用标准短上下文参考价，倍速不直接乘入费用。实付以账单为准。圆越大，估值越高。无单价或无法分到具体 Agent 的历史总额不参与估算。"
            : "汇总这段时间的用量日志和已缓存的设备记录。圆越大，Token 越多。虚线表示记录缺失或不完整。"
    }

    func money(_ usd: Double?, short: Bool = false) -> String {
        guard let usd, usd.isFinite, usd > 0 else { return String(localized: "未计价") }
        let money = Finance.convertFromUSD(usd, to: settings.effectiveDisplayCurrency, settings: settings)
        let amount = money.amount
        guard amount.isFinite else { return "超出范围" }
        let symbol = money.isFallbackUSD ? "US$" : money.currency.resolvedSymbol
        let unit = money.currency.zeroFractionDigits ? 1.0 : 0.01
        if amount < unit { return "<" + symbol + (unit == 1 ? "1" : "0.01") }
        if short && amount >= 10_000 { return symbol + compact(amount) }
        return symbol + amount.formatted(.number.precision(.fractionLength(unit == 1 ? 0 : 2)).locale(Locale(identifier: "zh_CN")))
    }

    private func compact(_ value: Double) -> String {
        for (scale, suffix) in [(1e15, "Q"), (1e12, "T"), (1e9, "B"), (1e6, "M"), (1e3, "K")] where value >= scale {
            return (value / scale).formatted(.number.precision(.fractionLength(0...1))) + suffix
        }
        return value.formatted(.number.precision(.fractionLength(0)))
    }

    func tokens(_ value: Int64) -> String { compact(Double(value)) }

    func label(for agent: UsageTrend.Source, short: Bool = false) -> String {
        if isCost {
            let value = money(agent.estimate.usd, short: short)
            return (agent.estimate.partial && agent.estimate.usd != nil ? "约 " : "") + value
        }
        return (agent.partial ? "≥ " : "") + (short ? tokens(agent.tokens) : agent.tokens.formatted() + " Token")
    }

    func label(for day: UsageTrend.Day, short: Bool = false) -> String {
        guard let value = day.tokens else { return short ? "—" : String(localized: "无记录") }
        if isCost {
            guard day.estimate.usd != nil else { return String(localized: "未计价") }
            return money(day.estimate.usd, short: short) + (!short && day.estimate.partial ? " · 部分计价" : "")
        }
        return (day.partial ? "≥ " : "") + (short ? tokens(value) : value.formatted() + " Token")
    }
}

struct OverviewChange: Hashable {
    let measure: UsageTrend.Measure
    let days: Int
    let agent: String?
}
#endif
