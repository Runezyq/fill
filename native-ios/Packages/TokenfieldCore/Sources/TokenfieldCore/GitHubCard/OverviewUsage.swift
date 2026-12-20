import Foundation

/// A local presentation calculation. It does not change saved history,
/// public card data, the API payment ledger or any provider's log reader.
public enum OverviewUsage {
    public static func records(input: GitHubCardAggregationInput, local: [GitHubCardDailyRecord],
                               others: [[GitHubCardDailyRecord]], day: String? = nil) -> [GitHubCardDailyRecord] {
        func inScope(_ row: GitHubCardDailyRecord) -> Bool { day == nil || row.date == day }
        let fresh = GitHubCardAggregator.aggregate(input: input).filter(inScope)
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
        return GitHubCardLedger.mergeAcrossDevices([device.map(validated)] + others.map { $0.filter(inScope).map(validated) })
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
