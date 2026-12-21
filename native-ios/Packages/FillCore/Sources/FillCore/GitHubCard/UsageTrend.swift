import Foundation

/// One local-calendar series feeds the chart, agents, filter and timeline. All
/// financial values here are model-price equivalents in USD, never cash payments.
public struct UsageTrend: Sendable {
    public enum Measure: String, Sendable, CaseIterable { case tokens, apiValue }

    /// Absence of pricing is not a free request. Only amounts that can be
    /// attributed to a source participate in the overview, even without a filter.
    public struct Estimate: Sendable, Equatable {
        public private(set) var usd: Double?
        public private(set) var pricedTokens: Int64 = 0
        public private(set) var partial = false

        fileprivate init(_ rate: GitHubCardSourceEstimate? = nil, tokens: Int64 = 0, incomplete: Bool = false) {
            guard let rate, rate.usd.isFinite, rate.usd > 0,
                  rate.pricedTokens > 0, rate.pricedTokens <= tokens else {
                partial = tokens > 0 || incomplete
                return
            }
            usd = rate.usd
            pricedTokens = rate.pricedTokens
            partial = incomplete || rate.pricedTokens < tokens
        }

        fileprivate mutating func include(_ other: Self) {
            partial = partial || other.partial
            guard let amount = other.usd else { return }
            let next = (usd ?? 0) + amount
            guard next.isFinite else { partial = true; return }
            usd = next
            pricedTokens = addGitHubCardTokens(pricedTokens, other.pricedTokens)
        }
    }

    public struct Day: Identifiable, Sendable, Equatable {
        public let id: String
        public let date: Date
        public let tokens: Int64?
        public let leader: String?
        public let partial: Bool
        public let estimate: Estimate
        public let costLeader: String?

        public func value(for measure: Measure) -> Double? {
            switch measure {
            case .tokens: tokens.map(Double.init)
            case .apiValue: estimate.usd
            }
        }
    }

    public struct Source: Identifiable, Sendable, Equatable {
        public let id: String
        public let name: String
        public fileprivate(set) var tokens: Int64 = 0
        public fileprivate(set) var estimate = Estimate()
        public fileprivate(set) var partial = false

        public func value(for measure: Measure) -> Double? {
            measure == .tokens ? Double(tokens) : estimate.usd
        }
    }

    public let days: [Day]
    public let sources: [Source]
    public let total: Int64
    public let previous: Int64?
    public let activeDays: Int
    public let partial: Bool
    public let selected: Source?
    public var unpricedTokens: Int64 { max(0, total - estimate.pricedTokens) }
    public let estimate: Estimate
    public let previousUSD: Double?
    public let pricedDays: Int

    /// Unknown costs are available in the source filter but never given a
    /// fictitious radius. Stable tie breaking keeps the lenses in place.
    public func rankedSources(for measure: Measure) -> [Source] {
        guard measure == .apiValue else { return sources }
        return sources.filter { $0.estimate.usd != nil }.sorted { lhs, rhs in
            let a = lhs.estimate.usd ?? 0, b = rhs.estimate.usd ?? 0
            return a == b ? lhs.id < rhs.id : a > b
        }
    }

    public init(records: [GitHubCardDailyRecord], through date: Date, length: Int = 30,
                filter: String? = nil, calendar: Calendar = .current) {
        let span = min(90, max(1, length))
        let cal = DateCodec.gregorianCalendar(calendar)
        let today = cal.startOfDay(for: date)
        let timeline = ((1 - span * 2)...0).compactMap { cal.date(byAdding: .day, value: $0, to: today) }
        let keys = timeline.map { DateCodec.day($0, calendar: cal) }
        let lookup = Dictionary(records.map { ($0.date, $0) }, uniquingKeysWith: { _, last in last })
        let codex = GitHubCardSource.codex.rawValue
        let rows = keys.map { key -> [String: Int64] in
            guard let row = lookup[key] else { return [:] }
            var values = Dictionary(uniqueKeysWithValues: row.thirdParty.map {
                (GitHubCardDailyRecord.estimateKey(forThirdParty: $0.key), $0.value)
            })
            for source in GitHubCardSource.allCases where row.tokens(for: source) > 0 {
                values[source.rawValue] = row.tokens(for: source)
            }
            return values
        }
        func cost(_ id: String, _ value: Int64, _ row: GitHubCardDailyRecord?) -> Estimate {
            Estimate(row?.sourceEstimates[id], tokens: value, incomplete: id == codex && row?.hasPartialCodexUsage == true)
        }
        var sums = [String: Source]()
        for i in timeline.indices.suffix(span) {
            let row = lookup[keys[i]]
            for (id, value) in rows[i] where value > 0 {
                if sums[id] == nil {
                    let name = AgentIdentity(source: id)?.displayName
                        ?? GitHubCardThirdPartyAgent(id: String(id.dropFirst("bridge:".count))).displayName
                    sums[id] = Source(id: id, name: name)
                }
                let count = addGitHubCardTokens(sums[id]?.tokens ?? 0, value)
                sums[id]?.tokens = count
                sums[id]?.estimate.include(cost(id, value, row))
                if id == codex && row?.hasPartialCodexUsage == true { sums[id]?.partial = true }
            }
        }
        let items = sums.values.sorted { lhs, rhs in
            lhs.tokens == rhs.tokens ? lhs.id < rhs.id : lhs.tokens > rhs.tokens
        }
        let chosen = filter.flatMap { sums[$0] }
        let allDays = timeline.indices.map { i -> Day in
            let row = lookup[keys[i]]
            let values = rows[i]
            let tokens: Int64? = if let chosen { values[chosen.id] } else { row?.total }
            let incomplete = (chosen == nil || chosen?.id == codex) && row?.hasPartialCodexUsage == true
            var estimate = Estimate(incomplete: incomplete)
            var leader: String?, costLeader: String?
            var high: Int64 = 0
            var highCost = 0.0
            for id in values.keys.sorted() where chosen == nil || id == chosen?.id {
                guard let amount = values[id], amount > 0 else { continue }
                let priced = cost(id, amount, row)
                estimate.include(priced)
                if amount > high { high = amount; leader = id }
                if let usd = priced.usd, usd > highCost { highCost = usd; costLeader = id }
            }
            return Day(id: keys[i], date: timeline[i], tokens: tokens, leader: leader, partial: incomplete,
                       estimate: estimate, costLeader: costLeader)
        }
        let series = Array(allDays.suffix(span))
        let baseline = allDays.dropLast(span)
        let complete = allDays.allSatisfy { $0.tokens != nil && !$0.partial }
        self.previous = complete ? baseline.compactMap(\.tokens).reduce(0, addGitHubCardTokens) : nil
        let fullyPriced = complete && allDays.allSatisfy { $0.estimate.usd != nil && !$0.estimate.partial }
        let priorCost = baseline.compactMap(\.estimate.usd).reduce(0, +)
        self.previousUSD = fullyPriced && priorCost.isFinite ? priorCost : nil
        self.estimate = series.reduce(into: Estimate()) { $0.include($1.estimate) }
        self.pricedDays = series.filter { $0.estimate.usd != nil }.count
        self.days = series
        self.sources = items
        self.selected = chosen
        self.total = series.compactMap(\.tokens).reduce(0, addGitHubCardTokens)
        self.activeDays = series.filter { ($0.tokens ?? 0) > 0 }.count
        self.partial = series.contains(where: \.partial)
    }
}
