import Foundation

/// A rolling window is elapsed seconds, even across a short or long local day.
/// Keep only the numeric counters already delivered by the active monitors.
/// Neither this cache nor its per-window rollups enter the share-card ledger.
public struct RecentUsage: Codable, Sendable {
    public enum Period: Int, CaseIterable, Sendable {
        case five = 5, day = 24
        public func start(at date: Date) -> Date {
            date.addingTimeInterval(-Double(rawValue) * 3_600)
        }
    }

    public struct Window: Equatable, Sendable {
        public let from: Date
        public let through: Date
        public let partial: Bool
        public let bridgeAt: Date?
        private let aggregate: GitHubCardDailyRecord

        fileprivate init(from: Date, through: Date, partial: Bool, bridgeAt: Date?, aggregate: GitHubCardDailyRecord) {
            self.from = from
            self.through = through
            self.partial = partial
            self.bridgeAt = bridgeAt
            self.aggregate = aggregate
        }

        /// Reuse the same source ranking and price coverage as the day view.
        /// The single bucket is a total only. It has no per-day breakdown.
        public func trend(filter: String? = nil, calendar: Calendar = .current) -> UsageTrend {
            UsageTrend(records: [aggregate], through: through, length: 1, filter: filter, calendar: calendar)
        }
    }

    public struct Pair: Equatable, Sendable {
        public let five: Window
        public let day: Window
        public subscript(_ period: Period) -> Window { period == .five ? five : day }
    }

    struct Count: Codable, Equatable, Sendable {
        var tokens: Int64 = 0
        var priced: Int64 = 0
        var usd: Double = 0

        init(_ tokens: Int64 = 0, _ rate: GitHubCardSourceEstimate? = nil) {
            self.tokens = max(0, tokens)
            if let rate, rate.usd.isFinite, rate.usd > 0, rate.pricedTokens > 0, rate.pricedTokens <= tokens {
                priced = rate.pricedTokens
                usd = rate.usd
            }
        }
        mutating func include(_ other: Self) {
            tokens = addGitHubCardTokens(tokens, other.tokens)
            priced = addGitHubCardTokens(priced, other.priced)
            usd += other.usd
        }
        func after(_ earlier: Self) -> Self {
            let delta = max(0, tokens - earlier.tokens)
            guard delta > 0, earlier.tokens == 0 || earlier.priced > 0,
                  priced >= earlier.priced, priced - earlier.priced <= delta,
                  usd.isFinite, usd > earlier.usd else { return Count(delta) }
            return Count(delta, .init(usd: usd - earlier.usd, pricedTokens: priced - earlier.priced))
        }
    }

    private struct Reading: Codable, Sendable {
        let time: Date
        let count: Count
    }
    private struct Counter: Codable, Sendable {
        let date: String
        let id: String
        var samples: [Reading]
    }
    private var zone: String = ""
    private var counters: [String: Counter] = [:]
    public init() {}

    /// Always use fresh local observations. Old device totals, user-entered
    /// bills and peer days have no reliable intraday timestamps.
    public mutating func observe(_ input: GitHubCardAggregationInput, at now: Date, calendar: Calendar = .current) -> Pair {
        let records = OverviewUsage.records(input: input, local: [], others: [], now: now, calendar: calendar)
        return observe(records, at: now, calendar: calendar, input: input)
    }

    mutating func observe(_ records: [GitHubCardDailyRecord], at now: Date, calendar: Calendar,
                          input: GitHubCardAggregationInput = .init()) -> Pair {
        let cal = DateCodec.gregorianCalendar(calendar)
        if zone != cal.timeZone.identifier { counters.removeAll(); zone = cal.timeZone.identifier }
        let today = DateCodec.day(now, calendar: cal)
        let cutoff = Period.day.start(at: now)
        let oldestDay = DateCodec.day(cutoff, calendar: cal)
        var present = Set<String>()
        var partialCodex = false
        for row in records where row.date >= oldestDay && row.date <= today {
            partialCodex = partialCodex || row.hasPartialCodexUsage
            var counts = Dictionary(uniqueKeysWithValues: row.thirdParty.map {
                (GitHubCardDailyRecord.estimateKey(forThirdParty: $0.key), $0.value)
            })
            for source in GitHubCardSource.allCases where row.tokens(for: source) > 0 {
                counts[source.rawValue] = row.tokens(for: source)
            }
            for (id, tokens) in counts where tokens > 0 {
                let key = row.date + "/" + id
                present.insert(key)
                var counter = counters.removeValue(forKey: key) ?? Counter(date: row.date, id: id, samples: [])
                let next = Reading(time: now, count: Count(tokens, row.sourceEstimates[id]))
                if let last = counter.samples.last {
                    if last.time > now || last.count.tokens > tokens {
                        // Clock reversal, source replacement or counter reset.
                        counter.samples.removeAll()
                    } else if last.count.tokens == tokens && last.count != next.count {
                        // A repricing is not new usage. Keep the count history
                        // but never subtract USD denominated at an old price.
                        counter.samples = counter.samples.map { Reading(time: $0.time, count: Count($0.count.tokens)) }
                    } else if last.time == now {
                        counter.samples.removeLast()
                    } else if counter.samples.count >= 2 {
                        let previous = counter.samples[counter.samples.count - 2]
                        let plateau = previous.count == last.count && last.count == next.count
                        let sameMinute = floor(last.time.timeIntervalSince1970 / 60) == floor(now.timeIntervalSince1970 / 60)
                        // Two endpoints prove that a quiet interval straddled a cutoff.
                        // Do not write an identical row every minute while the Mac is idle.
                        if plateau || (sameMinute && previous.count != last.count && last.count != next.count) {
                            counter.samples.removeLast()
                        }
                    }
                }
                counter.samples.append(next)
                // Keep one baseline before the boundary and at most a minute
                // of resolution. Never interpolate a single token across it.
                if let i = counter.samples.lastIndex(where: { $0.time <= cutoff }), i > 0 {
                    counter.samples.removeFirst(i)
                }
                counters[key] = counter
            }
        }
        // Providers arrive asynchronously after launch. Keep the missing
        // provider's baseline for one window but never display stale values.
        counters = counters.filter { _, counter in
            guard counter.date >= oldestDay, counter.date <= today,
                  let last = counter.samples.last else { return false }
            return last.time >= cutoff && last.time <= now
        }
        func window(_ period: Period) -> Window {
            let start = period.start(at: now)
            let boundary = DateCodec.day(start, calendar: cal)
            let dayStartsInWindow = start == cal.startOfDay(for: start)
            var partial = partialCodex
            var totals: [String: Count] = [:]
            var bridgeAt: Date?
            for key in present {
                guard let series = counters[key], series.date >= boundary else { continue }
                guard let latest = series.samples.last else { continue }
                var amount = latest.count
                if series.date == boundary && !dayStartsInWindow {
                    guard let inside = series.samples.first(where: { $0.time >= start }) else { continue }
                    amount = latest.count.after(inside.count)
                    let prior = series.samples.last(where: { $0.time < start })
                    if inside.time > start && prior?.count.tokens != inside.count.tokens { partial = true }
                    // A whole session that started after the cutoff is also
                    // evidence on the first launch. The two lower bounds can
                    // overlap, so use the larger, never their sum.
                    if series.id == GitHubCardSource.codex.rawValue {
                        let known = Self.containedCodex(input, since: start, through: now, day: boundary, calendar: cal)
                        if known.tokens <= latest.count.tokens && known.tokens > amount.tokens { amount = known }
                    }
                }
                totals[series.id, default: Count()].include(amount)
            }
            if let bridge = input.antigravitySnapshot?.quotaBridge,
               let stamp = bridge.updatedAt, (0...AntigravityQuotaReport.freshness).contains(now.timeIntervalSince(stamp)),
               let usage = bridge.window5hUsage, usage.effectiveTotalTokens > 0 {
                let id = GitHubCardSource.antigravity.rawValue
                // Five hours are a subset of the last 24. If the plugin
                // supplies more than the day evidence, show that lower bound
                // once. Never extrapolate a daily price to a shorter window.
                if usage.effectiveTotalTokens > (totals[id]?.tokens ?? 0) {
                    totals[id] = Count(usage.effectiveTotalTokens)
                    partial = partial || period == .day
                    bridgeAt = stamp
                } else if period == .five && usage.effectiveTotalTokens == totals[id]?.tokens {
                    bridgeAt = stamp
                }
            }
            if boundary != today && !dayStartsInWindow && !totals.isEmpty {
                // A device with no samples from the previous day cannot prove
                // that a missing boundary was quiet. Mark its result conservatively.
                if totals.keys.contains(where: { id in
                    !(period == .five && bridgeAt != nil && id == GitHubCardSource.antigravity.rawValue)
                        && !present.contains(boundary + "/" + id)
                }) { partial = true }
            }
            var row = GitHubCardDailyRecord(date: today)
            for (id, value) in totals where value.tokens > 0 {
                if let source = GitHubCardSource(rawValue: id) {
                    row.setTokens(value.tokens, for: source)
                } else if id.hasPrefix("bridge:") {
                    row.setTokens(value.tokens, forThirdParty: String(id.dropFirst(7)))
                } else { continue }
                if value.priced > 0 && value.usd.isFinite && value.usd > 0 {
                    row.sourceEstimates[id] = .init(usd: value.usd, pricedTokens: value.priced)
                }
            }
            return .init(from: start, through: now, partial: partial, bridgeAt: bridgeAt, aggregate: row)
        }
        return Pair(five: window(.five), day: window(.day))
    }

    private static func containedCodex(_ input: GitHubCardAggregationInput, since start: Date,
                                       through now: Date, day: String, calendar: Calendar) -> Count {
        guard let snapshot = input.codexSnapshot else { return Count() }
        let prices = CodexUsagePricing.modelRates(catalog: input.catalog)
        var count = Count()
        for session in snapshot.usageSessions {
            guard let began = session.startedAt, began >= start, began <= now,
                  let last = session.lastActivityAt, last >= began, last <= now else { continue }
            for item in session.dailyUsage where item.total > 0 && DateCodec.day(item.day, calendar: calendar) == day {
                let rate = CodexUsagePricing.rate(for: item.model, in: prices)
                let usd = CodexUsagePricing.costUSD(item, day: day, pricing: rate, settings: input.settings)
                count.include(Count(item.total, usd.map { .init(usd: $0, pricedTokens: item.total) }))
            }
        }
        return count
    }
}
