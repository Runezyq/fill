import CoreFoundation
import Foundation

/// Observed usage for one model on one local calendar day.
public struct CodexDailyUsage: Codable, Equatable, Sendable {
    public let day: Date
    public let input: Int64
    public let cachedInput: Int64
    public let output: Int64
    public let total: Int64
    public let model: String?
    public let isPartial: Bool
    /// Whether the observed tokens include the input, cache and output fields needed for pricing.
    public let hasCompleteBreakdown: Bool

    public init(day: Date, input: Int64, cachedInput: Int64, output: Int64, total: Int64,
                model: String?, isPartial: Bool = false, hasCompleteBreakdown: Bool? = nil) {
        self.day = day
        self.input = input
        self.cachedInput = cachedInput
        self.output = output
        self.total = total
        self.model = model
        self.isPartial = isPartial
        self.hasCompleteBreakdown = hasCompleteBreakdown ?? !isPartial
    }

    private enum CodingKeys: String, CodingKey {
        case day, input, cachedInput, output, total, model, isPartial, hasCompleteBreakdown
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        day = try values.decode(Date.self, forKey: .day)
        input = try values.decode(Int64.self, forKey: .input)
        cachedInput = try values.decode(Int64.self, forKey: .cachedInput)
        output = try values.decode(Int64.self, forKey: .output)
        total = try values.decode(Int64.self, forKey: .total)
        model = try values.decodeIfPresent(String.self, forKey: .model)
        isPartial = try values.decodeIfPresent(Bool.self, forKey: .isPartial) ?? false
        hasCompleteBreakdown = try values.decodeIfPresent(Bool.self, forKey: .hasCompleteBreakdown) ?? !isPartial
    }
}

extension CodexTokens {
    init?(usage value: Any?) {
        guard let usage = value as? [String: Any] else { return nil }
        self.init(input: Self.count(usage["input_tokens"]), cachedInput: Self.count(usage["cached_input_tokens"]),
                  output: Self.count(usage["output_tokens"]), reasoningOutput: Self.count(usage["reasoning_output_tokens"]),
                  total: Self.count(usage["total_tokens"]))
        if input == nil && cachedInput == nil && output == nil && reasoningOutput == nil && total == nil { return nil }
    }

    static func count(_ value: Any?) -> Int64? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              let count = number as? Int64, count >= 0 else { return nil }
        return count
    }

    func decreased(from earlier: Self) -> Bool {
        if let current = effectiveTotal, let previous = earlier.effectiveTotal { return current < previous }
        return [(input, earlier.input), (output, earlier.output)].contains { current, previous in
            guard let current, let previous else { return false }
            return current < previous
        }
    }

    func difference(from earlier: Self) -> Self {
        func delta(_ current: Int64?, _ previous: Int64?) -> Int64? {
            guard let current, let previous, current >= previous else { return nil }
            return current - previous
        }
        return Self(input: delta(input, earlier.input), cachedInput: delta(cachedInput, earlier.cachedInput),
                    output: delta(output, earlier.output), reasoningOutput: delta(reasoningOutput, earlier.reasoningOutput),
                    total: delta(effectiveTotal, earlier.effectiveTotal))
    }

    fileprivate var effectiveTotal: Int64? {
        if let total { return total }
        guard let input, let output else { return nil }
        let (sum, overflow) = input.addingReportingOverflow(output)
        return overflow ? nil : sum
    }
}

struct CodexUsageAccumulator: Sendable {
    private struct Counts: Sendable {
        var input: Int64 = 0
        var cachedInput: Int64 = 0
        var output: Int64 = 0
        var reasoningOutput: Int64 = 0
        var total: Int64 = 0
        var isPartial = false

        init() {}

        init(_ usage: CodexTokens) {
            input = usage.input ?? 0
            cachedInput = min(usage.cachedInput ?? 0, input)
            output = usage.output ?? 0
            reasoningOutput = usage.reasoningOutput ?? 0
            isPartial = usage.input == nil || usage.cachedInput == nil || usage.output == nil || (usage.cachedInput ?? 0) > input
            let measuredTotal = Self.sum(input, output, isPartial: &isPartial)
            total = usage.total ?? measuredTotal
            if measuredTotal != total { isPartial = true }
        }

        var hasUsage: Bool { total > 0 || input > 0 || output > 0 }

        var tokens: CodexTokens {
            CodexTokens(input: input, cachedInput: cachedInput, output: output, reasoningOutput: reasoningOutput, total: total)
        }

        static func totalOnly(_ total: Int64) -> Self {
            Self(CodexTokens(input: nil, cachedInput: nil, output: nil, reasoningOutput: nil, total: total))
        }

        mutating func add(_ other: Self) {
            isPartial = isPartial || other.isPartial
            input = Self.sum(input, other.input, isPartial: &isPartial)
            cachedInput = Self.sum(cachedInput, other.cachedInput, isPartial: &isPartial)
            output = Self.sum(output, other.output, isPartial: &isPartial)
            reasoningOutput = Self.sum(reasoningOutput, other.reasoningOutput, isPartial: &isPartial)
            total = Self.sum(total, other.total, isPartial: &isPartial)
        }

        func subtracting(_ other: Self) -> Self {
            var difference = self
            difference.input = max(0, input - other.input)
            difference.cachedInput = min(difference.input, max(0, cachedInput - other.cachedInput))
            difference.output = max(0, output - other.output)
            difference.reasoningOutput = max(0, reasoningOutput - other.reasoningOutput)
            difference.total = max(0, total - other.total)
            return difference
        }

        private static func sum(_ left: Int64, _ right: Int64, isPartial: inout Bool) -> Int64 {
            let (sum, overflow) = left.addingReportingOverflow(right)
            if overflow { isPartial = true }
            return overflow ? Int64.max : sum
        }
    }

    private struct Bucket: Hashable, Sendable {
        let day: Date
        let model: String?
    }

    private struct LastOnlyEvent: Equatable, Sendable {
        let timestamp: Date
        let usage: CodexTokens
    }

    private struct LegacyObservation: Sendable {
        let key: Bucket
        var counts: Counts
        /// Position in the thread's cumulative token count, when a baseline is known.
        let range: Range<Int64>?
    }

    private let calendar: Calendar
    private var history: [Bucket: Counts] = [:]
    // Hold the current turn's legacy usage until the next turn, in case a detailed record also arrives.
    private var currentTurn: [LegacyObservation] = []
    private var partialDays: Set<Date> = []
    private var hasMissingHistory = false
    private var nextDayMayBePartial = false
    private var needsBaseline = false
    private var legacyBaseline: CodexTokens?
    private var legacyBaselineAt: Date?
    private var legacyBaselineTurnAt: Date?
    private var baselineFromResponse = false
    private var settledThrough: Int64 = 0
    private var lastUnconfirmed = Counts()
    private var recentLastOnly: [LastOnlyEvent] = []
    private var recentResponseIDs: Set<String> = []
    private var responseOrder: [String] = []
    private var lastResponseAt: Date?
    private var turnHasResponse = false
    private let bucketLimit = 128

    private(set) var tokens: CodexTokens?

    init(calendar: Calendar) { self.calendar = calendar }

    var dailyUsage: [CodexDailyUsage] {
        var daily = history
        for pending in currentTurn { daily[pending.key, default: Counts()].add(pending.counts) }
        return daily.map { key, value in
            CodexDailyUsage(day: key.day, input: value.input, cachedInput: value.cachedInput,
                            output: value.output, total: value.total, model: key.model,
                            isPartial: value.isPartial || partialDays.contains(key.day), hasCompleteBreakdown: !value.isPartial)
        }.sorted { ($0.day, $0.model ?? "") > ($1.day, $1.model ?? "") }
    }

    var isPartial: Bool {
        hasMissingHistory || !partialDays.isEmpty || history.values.contains(where: \.isPartial)
            || currentTurn.contains { $0.counts.isPartial }
    }

    mutating func markGap() {
        hasMissingHistory = true
        nextDayMayBePartial = true
        needsBaseline = true
        lastUnconfirmed = Counts()
    }

    mutating func markPartial(at timestamp: Date) {
        markIncomplete(calendar.startOfDay(for: timestamp))
    }

    mutating func startTurn() {
        let settled = currentTurn
        currentTurn.removeAll(keepingCapacity: true)
        for observation in settled { settle(observation) }
        turnHasResponse = false
    }

    @discardableResult
    mutating func consumeLegacy(total: CodexTokens?, last: CodexTokens?, at timestamp: Date,
                                model: String?, turnStartedAt: Date?) -> Bool {
        guard total != nil || last != nil else { return false }
        if let legacyBaselineAt, timestamp < legacyBaselineAt { return false }
        // A context estimate can appear as last_token_usage with an estimated total but zero measured input/output.
        let last = last.flatMap { $0.input == 0 && $0.output == 0 ? nil : $0 }
        let day = observe(timestamp)
        let key = Bucket(day: day, model: model)
        var counts: Counts
        let upperBound: Int64?
        if let total {
            if let legacyBaseline, total.decreased(from: legacyBaseline) {
                // A replay in the same turn cannot lower the watermark. A subsequent turn can resume
                // from a reduced checkpoint following a revision or reset.
                guard let turnStartedAt, turnStartedAt > (legacyBaselineTurnAt ?? .distantPast) else { return false }
                markIncomplete(day)
                // A legacy context checkpoint can lag the detailed stream, including in a new turn.
                guard !baselineFromResponse else { return false }
                startTurn()
                settledThrough = 0
                needsBaseline = true
                lastUnconfirmed = Counts()
            }
            let delta: Counts
            if needsBaseline {
                let validLast = last.flatMap { total.decreased(from: $0) ? nil : $0 }
                delta = validLast.map(Counts.init) ?? Counts()
            } else {
                delta = Counts(legacyBaseline.map { total.difference(from: $0) } ?? total)
            }
            counts = delta.subtracting(lastUnconfirmed)
            if delta.total > 0, counts.total == 0 {
                counts = Counts()
            } else if delta.total > counts.total, lastUnconfirmed.isPartial {
                counts = Counts.totalOnly(counts.total)
            }
            if let last, let total = last.total, total > 0, total == counts.total, counts.isPartial {
                let measured = Counts(last)
                if !measured.isPartial { counts = measured }
            }
            lastUnconfirmed = lastUnconfirmed.subtracting(delta)
            if needsBaseline || delta.hasUsage || legacyBaseline == nil {
                legacyBaselineTurnAt = turnStartedAt
                baselineFromResponse = false
            }
            needsBaseline = false
            legacyBaseline = total
            legacyBaselineAt = timestamp
            upperBound = total.effectiveTotal
            if lastUnconfirmed.hasUsage {
                var reported = Counts(total)
                reported.add(lastUnconfirmed)
                tokens = reported.tokens
            } else {
                tokens = total
            }
        } else if let last {
            let event = LastOnlyEvent(timestamp: timestamp, usage: last)
            guard !recentLastOnly.contains(event) else { return false }
            recentLastOnly.append(event)
            if recentLastOnly.count > 64 { recentLastOnly.removeFirst() }
            counts = Counts(last)
            guard counts.hasUsage else { return false }
            // A last-only line in a turn with detailed records may be a copy of a response.
            guard !turnHasResponse else {
                markIncomplete(day)
                return false
            }
            let latest = tokens.map(Counts.init) ?? Counts()
            var combined = latest
            combined.add(counts)
            tokens = combined.tokens
            let (_, tentativeOverflow) = lastUnconfirmed.total.addingReportingOverflow(counts.total)
            lastUnconfirmed.add(counts)
            let base = legacyBaseline?.effectiveTotal ?? 0
            let (end, overflow) = base.addingReportingOverflow(lastUnconfirmed.total)
            upperBound = needsBaseline || tentativeOverflow || overflow ? nil : end
        } else {
            return false
        }
        guard counts.hasUsage else { return false }
        let range = upperBound.flatMap { counts.total > 0 && $0 >= counts.total ? ($0 - counts.total)..<$0 : nil }
        currentTurn.append(LegacyObservation(key: key, counts: counts, range: range))
        if currentTurn.count > bucketLimit { settle(currentTurn.removeFirst()) }
        return true
    }

    @discardableResult
    mutating func consumeResponse(_ usage: CodexTokens, cumulative: CodexTokens?, id: String,
                                  at timestamp: Date, model: String?, turnStartedAt: Date?) -> Bool {
        let counts = Counts(usage)
        guard counts.hasUsage, lastResponseAt.map({ timestamp >= $0 }) ?? true,
              recentResponseIDs.insert(id).inserted else { return false }
        lastResponseAt = timestamp
        responseOrder.append(id)
        if responseOrder.count > 512 { recentResponseIDs.remove(responseOrder.removeFirst()) }
        let day = observe(timestamp)
        let key = Bucket(day: day, model: model)
        turnHasResponse = true
        let through = cumulative?.effectiveTotal
        let range = through.flatMap { counts.total > 0 && $0 >= counts.total ? ($0 - counts.total)..<$0 : nil }
        if through != nil, range == nil { markIncomplete(day) }
        let newlyObserved = reconcileResponse(counts, at: key, range: range)

        if let cumulative, let through, range != nil {
            let previous = legacyBaseline?.effectiveTotal ?? 0
            if through >= previous {
                let added = legacyBaseline.map { cumulative.difference(from: $0) } ?? cumulative
                lastUnconfirmed = lastUnconfirmed.subtracting(Counts(added))
                setResponseBaseline(cumulative, at: timestamp, turnStartedAt: turnStartedAt)
                var reported = Counts(cumulative)
                reported.add(lastUnconfirmed)
                tokens = lastUnconfirmed.hasUsage ? reported.tokens : cumulative
            }
        } else if let newlyObserved {
            var reported = tokens.map(Counts.init) ?? Counts()
            reported.add(newlyObserved)
            tokens = reported.tokens
            // With a complete prefix, response deltas also give the next legacy line a baseline.
            if !needsBaseline, !reported.isPartial {
                setResponseBaseline(reported.tokens, at: timestamp, turnStartedAt: turnStartedAt)
                settledThrough = max(settledThrough, reported.total)
            } else {
                needsBaseline = true
                markIncomplete(day)
            }
        }
        return true
    }

    private mutating func reconcileResponse(_ counts: Counts, at key: Bucket, range: Range<Int64>?) -> Counts? {
        if let range {
            let previous = settledThrough
            settledThrough = max(previous, range.upperBound)
            if range.lowerBound >= previous, replaceProvisionalUsage(counts, range: range, model: key.model) {
                return nil
            }

            var start = max(range.lowerBound, previous)
            let end = range.upperBound
            if start >= end {
                markIncomplete(key.day)
                return nil
            }
            var remaining = end - start
            for index in currentTurn.indices {
                if let observed = currentTurn[index].range {
                    let overlap = min(observed.upperBound, end) - max(observed.lowerBound, start)
                    if overlap > 0 {
                        remaining -= overlap
                        start = max(start, min(observed.upperBound, end))
                    } else {
                        continue
                    }
                } else {
                    remaining = 0
                }
                currentTurn[index].counts.isPartial = true
                markIncomplete(currentTurn[index].key.day)
            }
            if remaining == counts.total {
                if range.lowerBound > previous,
                   !currentTurn.contains(where: { $0.range?.upperBound == range.lowerBound }) {
                    markIncomplete(key.day)
                }
                store(counts, in: key)
                return counts
            }
            markIncomplete(key.day)
            if remaining > 0 {
                let difference = Counts.totalOnly(remaining)
                store(difference, in: key)
                return difference
            }
            return nil
        }

        guard currentTurn.isEmpty else {
            for pending in currentTurn { markIncomplete(pending.key.day) }
            markIncomplete(key.day)
            return nil
        }
        store(counts, in: key)
        return counts
    }

    private mutating func replaceProvisionalUsage(_ counts: Counts, range: Range<Int64>, model: String?) -> Bool {
        let overlaps = currentTurn.indices.filter { currentTurn[$0].range?.overlaps(range) == true }
        guard let first = overlaps.first, let last = overlaps.last,
              let firstRange = currentTurn[first].range, let lastRange = currentTurn[last].range,
              firstRange.lowerBound <= range.lowerBound, lastRange.upperBound >= range.upperBound else { return false }
        let day = currentTurn[first].key.day
        var through = firstRange.lowerBound
        for index in first...last {
            guard currentTurn[index].key.day == day, let observed = currentTurn[index].range,
                  observed.lowerBound == through else { return false }
            through = observed.upperBound
        }

        // Keep cumulative-only portions as totals until another response supplies their breakdown.
        let residuals = [
            firstRange.lowerBound..<range.lowerBound,
            range.upperBound..<lastRange.upperBound
        ].filter { !$0.isEmpty }.map { residual in
            LegacyObservation(key: Bucket(day: day, model: nil),
                              counts: .totalOnly(residual.upperBound - residual.lowerBound), range: residual)
        }
        currentTurn.replaceSubrange(first...last, with: residuals)
        // Preserve the original day if this request was already observed before midnight.
        store(counts, in: Bucket(day: day, model: model))
        return true
    }

    private mutating func setResponseBaseline(_ tokens: CodexTokens, at timestamp: Date, turnStartedAt: Date?) {
        legacyBaseline = tokens
        legacyBaselineAt = max(legacyBaselineAt ?? timestamp, timestamp)
        legacyBaselineTurnAt = turnStartedAt
        baselineFromResponse = true
        needsBaseline = false
    }

    private mutating func observe(_ timestamp: Date) -> Date {
        let day = calendar.startOfDay(for: timestamp)
        if nextDayMayBePartial {
            markIncomplete(day)
            nextDayMayBePartial = false
        }
        return day
    }

    private mutating func markIncomplete(_ day: Date) {
        partialDays.insert(day)
        if partialDays.count > bucketLimit, let oldest = partialDays.min() { partialDays.remove(oldest) }
    }

    private mutating func settle(_ observation: LegacyObservation) {
        store(observation.counts, in: observation.key)
        if let range = observation.range { settledThrough = max(settledThrough, range.upperBound) }
    }

    private mutating func store(_ counts: Counts, in key: Bucket) {
        history[key, default: Counts()].add(counts)
        guard history.count > bucketLimit, let oldest = history.keys.min(by: {
                  ($0.day, $0.model ?? "") < ($1.day, $1.model ?? "")
              }) else { return }
        history.removeValue(forKey: oldest)
        hasMissingHistory = true
    }
}
