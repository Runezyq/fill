#if os(macOS)
import SwiftUI
import TokenfieldCore

enum AgentBridgeUsageLabels {
    static func recordTime(_ date: Date, now: Date) -> String {
        String(format: AppLocalization.tr("最近记录 %@"), WorkspaceUsageLabel.time(date, now: now))
    }

    static func quotaValue(_ window: AgentBridgeReport.QuotaWindow) -> String {
        if let amount = window.remaining, let unit = window.unit {
            let remaining = amount.formatted(.number.precision(.significantDigits(1...10)))
            if let limit = window.limit {
                return "\(remaining) / \(limit.formatted(.number.precision(.significantDigits(1...10)))) \(unit)"
            }
            return "\(remaining) \(unit)"
        }
        return WorkspaceUsageLabel.percent(window.remainingPercent ?? 0)
    }

    static func quotaDetail(_ window: AgentBridgeReport.QuotaWindow, now: Date) -> String? {
        guard window.isCurrent(at: now) else { return AppLocalization.tr("上次额度 · 待更新") }
        return window.resetsAt.map { AppLocalization.localize("预计重置 \(WorkspaceUsageLabel.time($0, now: now))") }
    }

    static func dailyValue(_ usage: AgentBridgeReport.DailyUsage) -> String {
        let requests = usage.requests.map { "\($0.formatted()) \(AppLocalization.tr("次请求"))" }
        if let input = usage.inputTokens, let cached = usage.cachedTokens, let output = usage.outputTokens {
            var parts = [
                "\(AppLocalization.tr("输入")) \(input.formatted())",
                "\(AppLocalization.tr("缓存")) \(cached.formatted())",
                "\(AppLocalization.tr("输出")) \(output.formatted())"
            ]
            if let requests { parts.append(requests) }
            return parts.joined(separator: " · ")
        }
        let tokens = usage.totalTokens.map { "\($0.formatted()) tok" }
        return [tokens, requests].compactMap { $0 }.joined(separator: " · ")
    }

    static func compactTokensAndRequests(_ usage: AgentBridgeReport.DailyUsage) -> String {
        let tok: String? = {
            let total = usage.totalTokens ?? {
                guard usage.inputTokens != nil || usage.outputTokens != nil else { return nil }
                return max(0, (usage.inputTokens ?? 0) + (usage.outputTokens ?? 0))
            }()
            guard let total, total > 0 else { return nil }
            return "\(AntigravityQuotaBridgeSnapshot.formatTokens(total)) tok"
        }()
        let reqs = usage.requests.map { "\($0.formatted()) \(AppLocalization.tr("次调用"))" }
        let combined = [tok, reqs].compactMap { $0 }.joined(separator: " · ")
        return combined.isEmpty ? dailyValue(usage) : combined
    }

    static func formattedCost(_ resolved: ResolvedAgentDayCost, settings: AppSettings) -> String {
        let money = NativeFormat.displayMoney(usd: resolved.costUSD, settings: settings)
        return resolved.isEstimated ? "约 \(money)" : money
    }
}

struct AgentBridgeUsageView: View {
    @Environment(AppStore.self) private var store
    @Environment(ThirdPartyAgentPricingStore.self) private var thirdPartyPricing
    let report: AgentBridgeReport
    let now: Date

    var body: some View {
        ContinuumCard(padding: 16, cornerRadius: 18) {
            HStack(alignment: .firstTextBaseline) {
                Label { Text(verbatim: report.displayName) } icon: { ToolMark(id: report.source.rawValue, size: 18) }
                    .font(.headline)
                Spacer()
                Text(AgentBridgeUsageLabels.recordTime(report.updatedAt, now: now))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            if let today = report.usage(for: now) {
                let resolved = thirdPartyPricing.resolveDayCost(
                    usage: today,
                    report: report,
                    catalog: store.catalog,
                    settings: store.settings
                )
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("今日花费")
                            .font(.subheadline.weight(.medium))
                        Text(AgentBridgeUsageLabels.compactTokensAndRequests(today))
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    Spacer()
                    if let resolved {
                        VStack(alignment: .trailing, spacing: 1) {
                            Text(AgentBridgeUsageLabels.formattedCost(resolved, settings: store.settings))
                                .font(.headline.monospacedDigit())
                                .foregroundStyle(BrandPalette.accent)
                            if let modelLabel = resolved.modelLabel {
                                Text(modelLabel)
                                    .font(.caption2)
                                    .foregroundStyle(.secondary)
                            }
                        }
                    } else {
                        Text("—")
                            .font(.headline.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                .padding(.vertical, 2)
            }
            ForEach(report.quotaWindows) { window in
                HStack(alignment: .firstTextBaseline) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(window.label)
                        if let detail = AgentBridgeUsageLabels.quotaDetail(window, now: now) {
                            Text(detail).font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    Spacer()
                    Text(AgentBridgeUsageLabels.quotaValue(window))
                        .monospacedDigit()
                        .foregroundStyle(window.isCurrent(at: now) ? Color.primary : Color.secondary)
                }
            }
            if !report.dailyUsage.isEmpty {
                DisclosureGroup("每日花费与用量") {
                    LazyVStack(spacing: 8) {
                        ForEach(report.dailyUsage) { day in
                            usageRow(title: day.date, usage: day)
                        }
                    }
                    .padding(.top, 8)
                }
            } else {
                Text("本机暂无用量记录").font(.caption).foregroundStyle(.secondary)
            }
            if report.quotaWindows.isEmpty {
                Text("套餐剩余额度 · 本机未提供").font(.caption).foregroundStyle(.secondary)
            }
        }
        .accessibilityIdentifier("agent-bridge.usage.\(report.id)")
    }

    private func usageRow(title: String, usage: AgentBridgeReport.DailyUsage) -> some View {
        let resolved = thirdPartyPricing.resolveDayCost(
            usage: usage,
            report: report,
            catalog: store.catalog,
            settings: store.settings
        )
        return HStack(alignment: .firstTextBaseline) {
            Text(title).foregroundStyle(.secondary)
            Spacer()
            if let resolved {
                HStack(spacing: 8) {
                    Text(AgentBridgeUsageLabels.formattedCost(resolved, settings: store.settings))
                        .fontWeight(.semibold)
                        .foregroundStyle(.primary)
                    Text(AgentBridgeUsageLabels.compactTokensAndRequests(usage))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                .monospacedDigit()
            } else {
                Text(AgentBridgeUsageLabels.compactTokensAndRequests(usage))
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
            }
        }
        .font(.callout)
    }
}
#endif
