import Foundation

public enum ROIVerdict: String, Codable, Equatable, Sendable {
    case greatValue
    case healthy
    case underused
    case freeTier

    public var label: String {
        switch self {
        case .greatValue: return "高性价比"
        case .healthy: return "正常使用"
        case .underused: return "吃灰预警"
        case .freeTier: return "免费/零费"
        }
    }
}

public struct SubscriptionActivitySignal: Equatable, Sendable {
    public var sessionsLast30Days: Int
    public var estimatedHoursLast30Days: Double
    public var lastActiveAt: Date?

    public init(sessionsLast30Days: Int = 0, estimatedHoursLast30Days: Double = 0, lastActiveAt: Date? = nil) {
        self.sessionsLast30Days = sessionsLast30Days
        self.estimatedHoursLast30Days = estimatedHoursLast30Days
        self.lastActiveAt = lastActiveAt
    }
}

public struct SubscriptionROIItem: Identifiable, Equatable, Sendable {
    public var id: Int
    public var accountName: String
    public var provider: String
    public var monthlyCostDisplay: Double
    public var displayCurrency: Currency
    public var sessionsLast30Days: Int
    public var estimatedHoursLast30Days: Double
    public var daysSinceLastActive: Int?
    public var costPerHour: Double?
    public var costPerSession: Double?
    public var verdict: ROIVerdict
    public var recommendation: String
    public var potentialMonthlySaving: Double

    public init(
        id: Int,
        accountName: String,
        provider: String,
        monthlyCostDisplay: Double,
        displayCurrency: Currency,
        sessionsLast30Days: Int,
        estimatedHoursLast30Days: Double,
        daysSinceLastActive: Int?,
        costPerHour: Double?,
        costPerSession: Double?,
        verdict: ROIVerdict,
        recommendation: String,
        potentialMonthlySaving: Double
    ) {
        self.id = id
        self.accountName = accountName
        self.provider = provider
        self.monthlyCostDisplay = monthlyCostDisplay
        self.displayCurrency = displayCurrency
        self.sessionsLast30Days = sessionsLast30Days
        self.estimatedHoursLast30Days = estimatedHoursLast30Days
        self.daysSinceLastActive = daysSinceLastActive
        self.costPerHour = costPerHour
        self.costPerSession = costPerSession
        self.verdict = verdict
        self.recommendation = recommendation
        self.potentialMonthlySaving = potentialMonthlySaving
    }
}

public struct SubscriptionROIAuditReport: Equatable, Sendable {
    public var generatedAt: Date
    public var displayCurrency: Currency
    public var items: [SubscriptionROIItem]
    public var totalMonthlySpend: Double
    public var underusedCount: Int
    public var potentialMonthlySavings: Double
    public var potentialYearlySavings: Double

    public init(
        generatedAt: Date,
        displayCurrency: Currency,
        items: [SubscriptionROIItem],
        totalMonthlySpend: Double,
        underusedCount: Int,
        potentialMonthlySavings: Double,
        potentialYearlySavings: Double
    ) {
        self.generatedAt = generatedAt
        self.displayCurrency = displayCurrency
        self.items = items
        self.totalMonthlySpend = totalMonthlySpend
        self.underusedCount = underusedCount
        self.potentialMonthlySavings = potentialMonthlySavings
        self.potentialYearlySavings = potentialYearlySavings
    }
}

/// Fill 2.5 Pro — Subscription ROI & Idle Waste Audit Engine.
/// Combines monthly subscription fees (converted into the user's unified display currency)
/// with local read-only telemetry activity + ledger usage records to spot underused plans.
public enum SubscriptionROIAuditEngine {
    public static func audit(
        accounts: [Account],
        usages: [Usage],
        settings: AppSettings,
        liveSignalsByProvider: [String: SubscriptionActivitySignal] = [:],
        idleThresholdDays: Int = 14,
        now: Date = Date()
    ) -> SubscriptionROIAuditReport {
        let targetCurrency = settings.displayCurrency
        let cutoff = now.addingTimeInterval(-30 * 86400)
        var items: [SubscriptionROIItem] = []

        for account in accounts where account.billing == .subscription {
            let costCNY = Finance.cny(account.monthlyCost, currency: account.currency, rate: settings.usdRate, jpyRate: settings.jpyRate)
            let monthlyDisplay = Finance.fromCNY(costCNY, to: targetCurrency, settings: settings)

            // Combine ledger Usage entries over the last 30 days
            let accountUsages = usages.filter { usage in
                guard usage.accountId == account.id, let date = DateCodec.date(usage.day) else { return false }
                return date >= cutoff
            }
            let usageSessions = accountUsages.reduce(0) { $0 + max(0, $1.count) }
            let usageHours = accountUsages.reduce(0.0) { partial, entry in
                let hoursPerCount: Double = switch entry.intensity {
                case .chat: 0.15
                case .write: 0.30
                case .code: 0.45
                case .agent: 0.60
                }
                return partial + Double(max(0, entry.count)) * hoursPerCount
            }
            let usageLastDate = accountUsages.compactMap { DateCodec.date($0.day) }.max()

            // Combine live telemetry signals matching this account's provider/name
            let signalKey = normalizedProviderKey(account: account)
            let live = liveSignalsByProvider[signalKey] ?? SubscriptionActivitySignal()

            let totalSessions = max(usageSessions, live.sessionsLast30Days)
            let totalHours = max(usageHours, live.estimatedHoursLast30Days)
            let lastActive = [usageLastDate, live.lastActiveAt].compactMap { $0 }.max()
            let daysIdle: Int? = lastActive.map { max(0, Int(floor(now.timeIntervalSince($0) / 86400))) }

            let costPerHour = totalHours > 0.05 ? (monthlyDisplay / totalHours) : nil
            let costPerSession = totalSessions > 0 ? (monthlyDisplay / Double(totalSessions)) : nil

            let verdict: ROIVerdict
            let recommendation: String
            let saving: Double

            if monthlyDisplay <= 0.01 {
                verdict = .freeTier
                recommendation = "零月费账户，无需优化"
                saving = 0
            } else if let idle = daysIdle, idle >= idleThresholdDays {
                verdict = .underused
                saving = monthlyDisplay
                recommendation = "已连续 \(idle) 天未检测到活跃，建议暂停续费（年省 \(Finance.formatMoney(monthlyDisplay * 12, currency: targetCurrency))）"
            } else if lastActive == nil && totalSessions == 0 {
                // Only flag as underused if account was created at least idleThresholdDays ago
                let createdDaysAgo = DateCodec.date(account.createdAt).map { Int(floor(now.timeIntervalSince($0) / 86400)) } ?? idleThresholdDays
                if createdDaysAgo >= idleThresholdDays {
                    verdict = .underused
                    saving = monthlyDisplay
                    recommendation = "近 30 天无使用记录，建议检查是否已吃灰（年省 \(Finance.formatMoney(monthlyDisplay * 12, currency: targetCurrency))）"
                } else {
                    verdict = .healthy
                    saving = 0
                    recommendation = "新添加订阅，正在持续累计真实使用时长"
                }
            } else if totalSessions < 2 && totalHours < 1.0 {
                verdict = .underused
                saving = monthlyDisplay
                recommendation = "近 30 天仅使用 \(totalSessions) 次，建议改按量付费或暂停续费"
            } else if let cph = costPerHour, Finance.cny(cph, currency: targetCurrency, rate: settings.usdRate, jpyRate: settings.jpyRate) <= 10.0 {
                verdict = .greatValue
                saving = 0
                recommendation = "高频主力工具，单小时成本仅 \(Finance.formatMoney(cph, currency: targetCurrency))"
            } else {
                verdict = .healthy
                saving = 0
                if let cph = costPerHour {
                    recommendation = "使用稳定，折合单小时成本 \(Finance.formatMoney(cph, currency: targetCurrency))"
                } else {
                    recommendation = "近 30 天活跃 \(totalSessions) 次，保持当前方案即可"
                }
            }

            items.append(SubscriptionROIItem(
                id: account.id,
                accountName: account.name,
                provider: account.provider,
                monthlyCostDisplay: monthlyDisplay,
                displayCurrency: targetCurrency,
                sessionsLast30Days: totalSessions,
                estimatedHoursLast30Days: totalHours,
                daysSinceLastActive: daysIdle,
                costPerHour: costPerHour,
                costPerSession: costPerSession,
                verdict: verdict,
                recommendation: recommendation,
                potentialMonthlySaving: saving
            ))
        }

        // Surface underused savings opportunities first, then highest spend.
        items.sort { lhs, rhs in
            if (lhs.verdict == .underused) != (rhs.verdict == .underused) {
                return lhs.verdict == .underused
            }
            return lhs.monthlyCostDisplay > rhs.monthlyCostDisplay
        }

        let totalSpend = items.reduce(0) { $0 + $1.monthlyCostDisplay }
        let underusedCount = items.filter { $0.verdict == .underused }.count
        let monthlySavings = items.reduce(0) { $0 + $1.potentialMonthlySaving }

        return SubscriptionROIAuditReport(
            generatedAt: now,
            displayCurrency: targetCurrency,
            items: items,
            totalMonthlySpend: totalSpend,
            underusedCount: underusedCount,
            potentialMonthlySavings: monthlySavings,
            potentialYearlySavings: monthlySavings * 12
        )
    }

    public static func normalizedProviderKey(account: Account) -> String {
        let lowerName = account.name.lowercased()
        let lowerProvider = account.provider.lowercased()
        if lowerProvider == "chatgpt" || lowerName.contains("codex") || lowerName.contains("openai") { return "codex" }
        if lowerProvider == "gemini" || lowerName.contains("antigravity") || lowerName.contains("gemini") { return "antigravity" }
        if lowerProvider == "claude" || lowerName.contains("claude") { return "claudeCode" }
        if lowerName.contains("cursor") { return "cursor" }
        return lowerProvider
    }
}
