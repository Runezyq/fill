import Foundation

/// A local presentation calculation. It does not change saved history,
/// public card data, the API payment ledger or any provider's log reader.
public enum OverviewUsage {
    public static func records(input: GitHubCardAggregationInput, local: [GitHubCardDailyRecord],
                               others: [[GitHubCardDailyRecord]], day: String? = nil,
                               now: Date = Date(), calendar: Calendar = .current) -> [GitHubCardDailyRecord] {
        calculation(input: input, local: local, others: others, day: day, now: now, calendar: calendar).combined
    }

    public struct Breakdown: Sendable, Equatable {
        public let device: Int64
        public let otherDevices: Int64
    }

    /// Keep the exact inputs of the displayed series. A click must not reread the disk,
    /// recalculate live prices, or mix the current filter with a later monitor refresh.
    public struct Calculation: Sendable {
        public let combined: [GitHubCardDailyRecord]
        fileprivate let device: [GitHubCardDailyRecord]
        fileprivate let others: [[GitHubCardDailyRecord]]

        public func breakdown(for trend: UsageTrend) -> Breakdown {
            let dates = Set(trend.days.map(\.id))
            let selected = trend.selected?.id
            let builtin = selected.flatMap(GitHubCardSource.init(rawValue:))
            func sum(_ rows: [GitHubCardDailyRecord]) -> Int64 {
                rows.reduce(0) { sum, row in
                    guard dates.contains(row.date) else { return sum }
                    let tokens: Int64
                    if let builtin { tokens = row.tokens(for: builtin) }
                    else if let selected, selected.hasPrefix("bridge:") {
                        tokens = row.tokens(forThirdParty: String(selected.dropFirst("bridge:".count)))
                    } else { tokens = row.total }
                    return addGitHubCardTokens(sum, tokens)
                }
            }
            return Breakdown(device: sum(device), otherDevices: others.reduce(0) { addGitHubCardTokens($0, sum($1)) })
        }
    }

    public static func calculation(input: GitHubCardAggregationInput, local: [GitHubCardDailyRecord],
                                   others: [[GitHubCardDailyRecord]], day: String? = nil,
                                   now: Date = Date(), calendar: Calendar = .current) -> Calculation {
        func inScope(_ row: GitHubCardDailyRecord) -> Bool { day == nil || row.date == day }
        let fresh = GitHubCardAggregator.aggregate(input: input, now: now, calendar: calendar).filter(inScope)
        var device = GitHubCardLedger.upsert(existing: local.filter(inScope).map(validated), updates: fresh)
        var matchedModels = [String: Bool]()
        let byDate = Dictionary(uniqueKeysWithValues: device.indices.map { (device[$0].date, $0) })
        for report in input.thirdPartyReports {
            let user = input.thirdPartyPricing[report.id]
            for usage in report.dailyUsage {
                guard let index = byDate[usage.date], let rawInput = usage.inputTokens, let output = usage.outputTokens,
                      rawInput >= 0, output >= 0 else { continue }
                let key = GitHubCardDailyRecord.estimateKey(forThirdParty: report.id)
                let cached = max(0, usage.cachedTokens ?? 0)
                let withCache = rawInput >= cached ? rawInput : addGitHubCardTokens(rawInput, cached)
                let count = addGitHubCardTokens(withCache, output)
                let total = device[index].tokens(forThirdParty: report.id)
                let reported = usage.totalTokens ?? addGitHubCardTokens(rawInput, output)
                guard total > 0, reported == total else { continue }
                // Validate each breakdown before it can be pooled with another device.
                // A model guessed from the tool name alone is insufficient here.
                device[index].sourceEstimates[key] = nil
                guard count > 0, count <= total else { continue }
                // Strip direct bills so a prepaid or negotiated amount can never
                // substitute for a model price. Require actual input/output counts.
                let metered = AgentBridgeReport.DailyUsage(date: usage.date, totalTokens: total, requests: usage.requests,
                    inputTokens: rawInput, cachedTokens: cached, outputTokens: output, model: usage.model)
                if let result = AgentCostResolver.resolve(usage: metered, report: report, userConfig: user,
                                                          catalog: input.catalog, settings: input.settings),
                   result.isEstimated, result.costUSD.isFinite, result.costUSD > 0 {
                    if result.source == .autoMatchedModel {
                        guard let model = usage.model, !model.isEmpty else { continue }
                        if matchedModels[model] == nil {
                            matchedModels[model] = BuiltInAgentModelCatalog.match(modelName: model, catalog: input.catalog) != nil
                        }
                        guard matchedModels[model] == true else { continue }
                    }
                    device[index].sourceEstimates[key] = .init(usd: result.costUSD, pricedTokens: count)
                }
            }
        }
        let here = device.map(validated)
        let peers = others.map { $0.filter(inScope).map(validated) }
        return Calculation(combined: GitHubCardLedger.mergeAcrossDevices([here] + peers), device: here, others: peers)
    }

    private static func validated(_ input: GitHubCardDailyRecord) -> GitHubCardDailyRecord {
        var row = input
        row.sourceEstimates = input.sourceEstimates.filter { key, rate in
            let count: Int64
            if let source = GitHubCardSource(rawValue: key) {
                count = input.tokens(for: source)
            } else if key.hasPrefix("bridge:") {
                count = input.tokens(forThirdParty: String(key.dropFirst("bridge:".count)))
            } else {
                return false
            }
            return rate.usd.isFinite && rate.usd > 0 && rate.pricedTokens > 0 && rate.pricedTokens <= count
        }
        return row
    }
}
