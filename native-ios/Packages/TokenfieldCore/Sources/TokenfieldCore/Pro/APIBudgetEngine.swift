import Foundation

public struct APIBudgetProviderItem: Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var monthSpendCNY: Double
    public var todaySpendCNY: Double
    public var remainingBalanceCNY: Double?
    public var shareRatio: Double

    public init(
        id: String,
        name: String,
        monthSpendCNY: Double,
        todaySpendCNY: Double,
        remainingBalanceCNY: Double? = nil,
        shareRatio: Double = 0
    ) {
        self.id = id
        self.name = name
        self.monthSpendCNY = monthSpendCNY
        self.todaySpendCNY = todaySpendCNY
        self.remainingBalanceCNY = remainingBalanceCNY
        self.shareRatio = shareRatio
    }
}

public enum APIBudgetStatus: String, Equatable, Sendable {
    case healthy
    case caution
    case exceeded

    public var label: String {
        switch self {
        case .healthy: return "预算充裕"
        case .caution: return "接近红线"
        case .exceeded: return "已超软预算"
        }
    }
}

public struct APIBudgetSnapshot: Equatable, Sendable {
    public var monthlyLimitCNY: Double
    public var monthSpendCNY: Double
    public var todaySpendCNY: Double
    public var dailyBurnRateCNY: Double
    public var projectedMonthEndCNY: Double
    public var remainingBudgetCNY: Double
    public var utilizationRatio: Double
    public var daysUntilLimit: Int?
    public var status: APIBudgetStatus
    public var providers: [APIBudgetProviderItem]
    public var totalDirectBalanceCNY: Double?

    public init(
        monthlyLimitCNY: Double,
        monthSpendCNY: Double,
        todaySpendCNY: Double,
        dailyBurnRateCNY: Double,
        projectedMonthEndCNY: Double,
        remainingBudgetCNY: Double,
        utilizationRatio: Double,
        daysUntilLimit: Int?,
        status: APIBudgetStatus,
        providers: [APIBudgetProviderItem],
        totalDirectBalanceCNY: Double? = nil
    ) {
        self.monthlyLimitCNY = monthlyLimitCNY
        self.monthSpendCNY = monthSpendCNY
        self.todaySpendCNY = todaySpendCNY
        self.dailyBurnRateCNY = dailyBurnRateCNY
        self.projectedMonthEndCNY = projectedMonthEndCNY
        self.remainingBudgetCNY = remainingBudgetCNY
        self.utilizationRatio = utilizationRatio
        self.daysUntilLimit = daysUntilLimit
        self.status = status
        self.providers = providers
        self.totalDirectBalanceCNY = totalDirectBalanceCNY
    }
}

public struct APIBudgetManualEntry: Identifiable, Codable, Equatable, Sendable {
    public var id: String
    public var providerName: String
    public var amountCNY: Double
    public var recordedAt: Date
    public var note: String

    public init(
        id: String = UUID().uuidString,
        providerName: String,
        amountCNY: Double,
        recordedAt: Date = Date(),
        note: String = ""
    ) {
        self.id = id
        self.providerName = providerName
        self.amountCNY = amountCNY
        self.recordedAt = recordedAt
        self.note = note
    }
}

/// Pure engine for Mode 5 (API Pay-As-You-Go Budget Center).
public enum APIBudgetEngine {
    public static func analyze(
        accounts: [Account],
        manualEntries: [APIBudgetManualEntry],
        orgSpendByProviderCNY: [String: Double] = [:],
        directBalances: [DirectAPIBalanceReading] = [],
        monthlyLimitCNY: Double,
        settings: AppSettings,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> APIBudgetSnapshot {
        let safeLimit = max(monthlyLimitCNY.isFinite ? monthlyLimitCNY : 300, 1)
        let dayOfMonth = max(calendar.component(.day, from: now), 1)
        let daysInMonth = calendar.range(of: .day, in: .month, for: now)?.count ?? 30
        let monthComponents = calendar.dateComponents([.year, .month], from: now)
        let startOfToday = calendar.startOfDay(for: now)

        var monthByName: [String: Double] = [:]
        var todayByName: [String: Double] = [:]
        var balanceByName: [String: Double] = [:]

        // 1. Pay-as-you-go / balance API accounts in ledger
        for account in accounts where account.billing == .payg || account.billing == .balance {
            let label = account.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? account.provider : account.name
            let monthlyCNY = max(Finance.cny(account.monthlyCost, currency: account.currency, rate: settings.usdRate, jpyRate: settings.jpyRate), 0)
            monthByName[label, default: 0] += monthlyCNY
            if let bal = account.balance, bal.isFinite {
                let balCNY = Finance.cny(bal, currency: account.currency, rate: settings.usdRate, jpyRate: settings.jpyRate)
                balanceByName[label] = balCNY
            }
        }

        // 2. Synced official org billing totals
        for (provider, amount) in orgSpendByProviderCNY where amount.isFinite && amount > 0 {
            monthByName[provider, default: 0] += amount
        }

        // 2b. Direct read-only API balances & usage (2.9.2)
        var directBalanceSum: Double = 0
        var hasDirectBalance = false
        for reading in directBalances {
            let label = reading.provider.title
            let balCNY = reading.balanceInCNY(settings: settings)
            if balCNY.isFinite && balCNY >= 0 {
                balanceByName[label] = balCNY
                directBalanceSum += balCNY
                hasDirectBalance = true
            }
            if let usageCNY = reading.monthlyUsageInCNY(settings: settings), usageCNY.isFinite, usageCNY > 0 {
                monthByName[label, default: 0] += usageCNY
            }
        }

        // 3. Manual quick-logged API charges in current month
        for entry in manualEntries where entry.amountCNY.isFinite && entry.amountCNY > 0 {
            let comp = calendar.dateComponents([.year, .month], from: entry.recordedAt)
            guard comp.year == monthComponents.year, comp.month == monthComponents.month else { continue }
            let name = entry.providerName.trimmingCharacters(in: .whitespacesAndNewlines)
            let key = name.isEmpty ? "自定义 API" : name
            monthByName[key, default: 0] += entry.amountCNY
            if entry.recordedAt >= startOfToday {
                todayByName[key, default: 0] += entry.amountCNY
            }
        }

        let totalMonth = monthByName.values.reduce(0, +)
        let totalToday = todayByName.values.reduce(0, +)
        let dailyBurn = totalMonth > 0 ? totalMonth / Double(dayOfMonth) : 0
        let projected = dailyBurn * Double(daysInMonth)
        let remaining = safeLimit - totalMonth
        let utilization = min(max(totalMonth / safeLimit, 0), 9.99)

        let daysUntilLimit: Int?
        if remaining <= 0 {
            daysUntilLimit = 0
        } else if dailyBurn > 0.01 {
            daysUntilLimit = Int(floor(remaining / dailyBurn))
        } else {
            daysUntilLimit = nil
        }

        let status: APIBudgetStatus
        if totalMonth >= safeLimit {
            status = .exceeded
        } else if utilization >= 0.80 || projected >= safeLimit {
            status = .caution
        } else {
            status = .healthy
        }

        let allNames = Set(monthByName.keys).union(balanceByName.keys)
        let providers = allNames.map { name -> APIBudgetProviderItem in
            let spend = monthByName[name] ?? 0
            return APIBudgetProviderItem(
                id: name,
                name: name,
                monthSpendCNY: spend,
                todaySpendCNY: todayByName[name] ?? 0,
                remainingBalanceCNY: balanceByName[name],
                shareRatio: totalMonth > 0 ? spend / totalMonth : 0
            )
        }.sorted { lhs, rhs in
            if lhs.monthSpendCNY != rhs.monthSpendCNY { return lhs.monthSpendCNY > rhs.monthSpendCNY }
            return lhs.name < rhs.name
        }

        return APIBudgetSnapshot(
            monthlyLimitCNY: safeLimit,
            monthSpendCNY: totalMonth,
            todaySpendCNY: totalToday,
            dailyBurnRateCNY: dailyBurn,
            projectedMonthEndCNY: projected,
            remainingBudgetCNY: remaining,
            utilizationRatio: utilization,
            daysUntilLimit: daysUntilLimit,
            status: status,
            providers: providers,
            totalDirectBalanceCNY: hasDirectBalance ? directBalanceSum : nil
        )
    }
}
