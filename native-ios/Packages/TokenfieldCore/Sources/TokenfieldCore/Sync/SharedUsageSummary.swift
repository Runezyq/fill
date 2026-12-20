import Foundation

/// Aggregate observations, independent of the ledger and its monetary totals.
public struct SharedUsageSummary: Codable, Equatable, Sendable {
    public enum FanWindow: String, CaseIterable, Sendable {
        case fiveHours = "5h", daily = "1d", weekly = "7d"

        public var title: String {
            switch self {
            case .fiveHours: "5 小时"
            case .daily: "1 天"
            case .weekly: "7 天"
            }
        }
    }

    public struct Gateway: Codable, Equatable, Sendable {
        public struct DailyCharge: Codable, Equatable, Sendable, Identifiable {
            public let date: String
            public let deepSeek: Double
            public let claude: Double

            public var id: String { date }

            public init(date: String, deepSeek: Double, claude: Double) {
                self.date = date
                self.deepSeek = deepSeek
                self.claude = claude
            }
        }

        public struct Account: Codable, Equatable, Sendable {
            public let wallet: Bool
            public let balance: Double?
            public let remaining: Double?
            public let today: Double?
            public let resets: [String: Date]

            public init(wallet: Bool, balance: Double?, remaining: Double?, today: Double?, resets: [String: Date] = [:]) {
                self.wallet = wallet
                self.balance = balance.flatMap { $0.isFinite ? $0 : nil }
                self.remaining = remaining.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
                self.today = today.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
                self.resets = resets.filter { FanWindow(rawValue: $0.key) != nil && $0.value.timeIntervalSince1970.isFinite }
            }
        }

        public let month: String
        public let deepSeek: Double
        public let claude: Double
        public let limit: Int
        public let observedAt: Date
        public let accounts: [String: Account]?
        public let daily: [DailyCharge]?

        public init(month: String, deepSeek: Double, claude: Double, limit: Int, observedAt: Date,
                    accounts: [String: Account]? = nil, daily: [DailyCharge]? = nil) {
            self.month = month; self.deepSeek = deepSeek; self.claude = claude; self.limit = limit; self.observedAt = observedAt
            self.accounts = accounts
            self.daily = daily
        }

        public var recordedDays: [DailyCharge]? {
            guard let daily, daily.count <= 31,
                  let monthDate = StatementMonth.date(month) else { return nil }
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "Asia/Taipei")!
            guard let validDays = calendar.range(of: .day, in: .month, for: monthDate) else { return nil }
            let inMonth = daily.filter { row in
                row.date.hasPrefix(month + "-") &&
                    row.date.range(of: #"^[0-9]{4}-[0-9]{2}-(0[1-9]|[12][0-9]|3[01])$"#, options: .regularExpression) != nil &&
                    Int(row.date.suffix(2)).map(validDays.contains) == true &&
                    row.deepSeek.isFinite && row.deepSeek >= 0 && row.claude.isFinite && row.claude >= 0
            }
            guard daily.count == inMonth.count, Set(inMonth.map(\.date)).count == inMonth.count else { return nil }
            return inMonth.sorted { $0.date < $1.date }
        }

        public var nextMonth: Date? {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(identifier: "Asia/Taipei")!
            let fields = month.split(separator: "-").compactMap { Int($0) }
            guard fields.count == 2, (1...12).contains(fields[1]),
                  let date = calendar.date(from: DateComponents(year: fields[0], month: fields[1], day: 1)) else { return nil }
            return calendar.date(byAdding: .month, value: 1, to: date)
        }
    }
    public struct Codex: Codable, Equatable, Sendable {
        public let remaining: Double
        public let resetsAt: Date?
        public let observedAt: Date

        public init(remaining: Double, resetsAt: Date?, observedAt: Date) {
            self.remaining = remaining; self.resetsAt = resetsAt; self.observedAt = observedAt
        }
    }

    /// 2.9.2 cross-device privacy-safe API budget & direct-balance digest (Mac -> iPhone).
    public struct BudgetSummary: Codable, Equatable, Sendable {
        public struct ProviderRow: Codable, Equatable, Identifiable, Sendable {
            public var id: String { name }
            public let name: String
            public let monthSpendCNY: Double
            public let remainingBalanceCNY: Double?

            public init(name: String, monthSpendCNY: Double, remainingBalanceCNY: Double? = nil) {
                self.name = name
                self.monthSpendCNY = monthSpendCNY.isFinite && monthSpendCNY >= 0 ? monthSpendCNY : 0
                self.remainingBalanceCNY = remainingBalanceCNY.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
            }
        }

        public let monthlyLimitCNY: Double
        public let monthSpendCNY: Double
        public let todaySpendCNY: Double
        public let dailyBurnRateCNY: Double
        public let projectedMonthEndCNY: Double
        public let directBalanceTotalCNY: Double?
        public let providers: [ProviderRow]
        public let observedAt: Date

        public init(
            monthlyLimitCNY: Double,
            monthSpendCNY: Double,
            todaySpendCNY: Double,
            dailyBurnRateCNY: Double,
            projectedMonthEndCNY: Double,
            directBalanceTotalCNY: Double? = nil,
            providers: [ProviderRow] = [],
            observedAt: Date
        ) {
            self.monthlyLimitCNY = monthlyLimitCNY.isFinite && monthlyLimitCNY > 0 ? monthlyLimitCNY : 300
            self.monthSpendCNY = monthSpendCNY.isFinite && monthSpendCNY >= 0 ? monthSpendCNY : 0
            self.todaySpendCNY = todaySpendCNY.isFinite && todaySpendCNY >= 0 ? todaySpendCNY : 0
            self.dailyBurnRateCNY = dailyBurnRateCNY.isFinite && dailyBurnRateCNY >= 0 ? dailyBurnRateCNY : 0
            self.projectedMonthEndCNY = projectedMonthEndCNY.isFinite && projectedMonthEndCNY >= 0 ? projectedMonthEndCNY : 0
            self.directBalanceTotalCNY = directBalanceTotalCNY.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
            self.providers = Array(providers.prefix(24))
            self.observedAt = observedAt
        }
    }

    /// 2.9.2 cross-device compact 12-week consumption heatmap snapshot (Mac -> iPhone).
    public struct HeatmapSnapshot: Codable, Equatable, Sendable {
        public let weeks: Int
        public let activeDaysCount: Int
        public let currentStreakDays: Int
        public let totalCapHits: Int
        public let peakHourLabel: String?
        /// Normalized 0...4 intensity levels per day (oldest -> newest).
        public let levels: [Int]
        public let observedAt: Date

        public init(
            weeks: Int,
            activeDaysCount: Int,
            currentStreakDays: Int,
            totalCapHits: Int,
            peakHourLabel: String?,
            levels: [Int],
            observedAt: Date
        ) {
            self.weeks = min(max(weeks, 4), 52)
            self.activeDaysCount = max(0, activeDaysCount)
            self.currentStreakDays = max(0, currentStreakDays)
            self.totalCapHits = max(0, totalCapHits)
            self.peakHourLabel = peakHourLabel
            self.levels = levels.prefix(364).map { min(max($0, 0), 4) }
            self.observedAt = observedAt
        }
    }

    /// 3.0 Beta cross-device privacy-safe Team / Studio cost digest (Mac -> iPhone).
    public struct TeamSummary: Codable, Equatable, Sendable {
        public let memberCount: Int
        public let seatCount: Int
        public let totalMonthlyCNY: Double
        public let monthlyBudgetCNY: Double
        public let idleSeatCount: Int
        public let potentialYearlySavingCNY: Double
        public let topProjectName: String?
        public let observedAt: Date

        public init(
            memberCount: Int,
            seatCount: Int,
            totalMonthlyCNY: Double,
            monthlyBudgetCNY: Double,
            idleSeatCount: Int,
            potentialYearlySavingCNY: Double,
            topProjectName: String?,
            observedAt: Date
        ) {
            self.memberCount = max(0, memberCount)
            self.seatCount = max(0, seatCount)
            self.totalMonthlyCNY = totalMonthlyCNY.isFinite && totalMonthlyCNY >= 0 ? totalMonthlyCNY : 0
            self.monthlyBudgetCNY = monthlyBudgetCNY.isFinite && monthlyBudgetCNY > 0 ? monthlyBudgetCNY : 2000
            self.idleSeatCount = max(0, idleSeatCount)
            self.potentialYearlySavingCNY = potentialYearlySavingCNY.isFinite && potentialYearlySavingCNY >= 0 ? potentialYearlySavingCNY : 0
            self.topProjectName = topProjectName
            self.observedAt = observedAt
        }
    }

    public let gateway: Gateway?
    public let codex: Codex?
    public let codexWeekly: Codex?
    public let budget: BudgetSummary?
    public let heatmap: HeatmapSnapshot?
    public let team: TeamSummary?

    public init(
        gateway: Gateway? = nil,
        codex: Codex? = nil,
        codexWeekly: Codex? = nil,
        budget: BudgetSummary? = nil,
        heatmap: HeatmapSnapshot? = nil,
        team: TeamSummary? = nil
    ) {
        self.gateway = gateway
        self.codex = codex
        self.codexWeekly = codexWeekly
        self.budget = budget
        self.heatmap = heatmap
        self.team = team
    }

    public struct Reset: Equatable, Sendable {
        public let id: String
        public let title: String
        public let at: Date
        public var isRecovery = false
    }

    public var withoutCodexQuota: Self {
        Self(gateway: gateway, budget: budget, heatmap: heatmap, team: team)
    }

    public func reportedCodexQuota(at now: Date) -> QuotaUsabilityResolver.Resolution {
        let readings = QuotaUsabilityResolver.Readings(fiveHour: codex?.usabilityReading, weekly: codexWeekly?.usabilityReading)
        let fresh = readings.fresh(at: now, maximumAge: 900)
        // An exhausted window stays blocking until a new reading replaces it, including after its ETA.
        func keepBlocked(_ reading: QuotaUsabilityResolver.Reading?) -> QuotaUsabilityResolver.Reading? {
            guard let reading, reading.remaining == 0, reading.observedAt <= now else { return nil }
            return .init(remaining: 0, resetsAt: nil, observedAt: reading.observedAt)
        }
        return QuotaUsabilityResolver.resolve(.init(fiveHour: fresh.fiveHour ?? keepBlocked(readings.fiveHour),
                                                     weekly: fresh.weekly ?? keepBlocked(readings.weekly)), at: now)
    }

    public func reportedResets(at now: Date) -> [Reset] {
        func reset(_ id: String, _ title: String, _ date: Date?, _ observed: Date, horizon: TimeInterval) -> Reset? {
            guard observed <= now.addingTimeInterval(120), now.timeIntervalSince(observed) <= 900,
                  let date, date > now, date.timeIntervalSince(now) <= horizon else { return nil }
            return .init(id: id, title: title, at: date)
        }
        var results: [Reset] = reportedCodexQuota(at: now).resets.map { item in
            let weekly = item.window == .weekly
            return .init(id: weekly ? "codex-weekly" : "codex-five-hour", title: weekly ? "Codex 7 天" : "Codex 5 小时",
                         at: item.at, isRecovery: item.isRecovery)
        }
        if let gateway {
            for (group, name) in [("deepseek", "DeepSeek"), ("claude", "Claude")] {
                guard let reading = gateway.accounts?[group] else { continue }
                results += FanWindow.allCases.compactMap { window in
                    reset("fan-\(group)-\(window.rawValue)", "APIKEY.FAN \(name) \(window.title)",
                          reading.resets[window.rawValue], gateway.observedAt, horizon: 8 * 86_400)
                }
            }
        }
        return results.sorted { $0.at == $1.at ? $0.id < $1.id : $0.at < $1.at }
    }

    public func merging(_ other: Self, now: Date = Date()) -> Self {
        let maxDate = now.addingTimeInterval(120)
        let gatewayCandidates: [Gateway] = [gateway, other.gateway].compactMap { $0 }
        let gateways = gatewayCandidates.filter { row in
            guard row.observedAt <= maxDate, row.limit > 0, row.deepSeek.isFinite, row.claude.isFinite,
                  row.deepSeek >= 0, row.claude >= 0 else { return false }
            return row.month.range(of: #"^[0-9]{4}-(0[1-9]|1[0-2])$"#, options: .regularExpression) != nil
        }
        func freshest(_ first: Codex?, _ second: Codex?) -> Codex? {
            [first, second].compactMap { $0 }.filter {
                $0.observedAt <= maxDate && $0.remaining.isFinite && (0...100).contains($0.remaining)
            }.max { $0.observedAt < $1.observedAt }
        }
        let freshestBudget = [budget, other.budget].compactMap { $0 }.filter {
            $0.observedAt <= maxDate && $0.monthlyLimitCNY.isFinite && $0.monthlyLimitCNY > 0 && $0.monthSpendCNY.isFinite && $0.monthSpendCNY >= 0
        }.max { $0.observedAt < $1.observedAt }
        let freshestHeatmap = [heatmap, other.heatmap].compactMap { $0 }.filter {
            $0.observedAt <= maxDate && !$0.levels.isEmpty
        }.max { $0.observedAt < $1.observedAt }
        let freshestTeam = [team, other.team].compactMap { $0 }.filter {
            $0.observedAt <= maxDate && $0.totalMonthlyCNY.isFinite && $0.totalMonthlyCNY >= 0
        }.max { $0.observedAt < $1.observedAt }
        return Self(
            gateway: gateways.max { $0.observedAt < $1.observedAt },
            codex: freshest(codex, other.codex),
            codexWeekly: freshest(codexWeekly, other.codexWeekly),
            budget: freshestBudget,
            heatmap: freshestHeatmap,
            team: freshestTeam
        )
    }
}
