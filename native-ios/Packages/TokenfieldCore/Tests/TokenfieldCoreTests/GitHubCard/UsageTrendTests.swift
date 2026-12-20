import XCTest
@testable import TokenfieldCore

final class UsageTrendTests: XCTestCase {
    private var calendar: Calendar {
        var c = Calendar(identifier: .gregorian)
        c.timeZone = TimeZone(identifier: "America/Los_Angeles")!
        return c
    }
    private var now: Date { calendar.date(from: DateComponents(year: 2026, month: 3, day: 9))! }

    func testCalendarDaysAcrossDSTAndGapsDoNotBecomeSpend() {
        let series = UsageTrend(records: [.init(date:"2026-03-08",codex: 100),
                                          .init(date:"2026-03-10",codex: 300)], through: now, length: 3, calendar: calendar)
        XCTAssertEqual(series.days.map(\.id), ["2026-03-07","2026-03-08","2026-03-09"])
        XCTAssertEqual(series.days.map(\.tokens), [nil,100,nil])
        XCTAssertNil(series.previous)
        XCTAssertEqual(series.total,100)
        XCTAssertEqual(series.activeDays,1)
    }

    func testSourceIdentityTiesAndSaturation() {
        let rows: [GitHubCardDailyRecord] = [.init(date:"2026-03-08", codex: 1, thirdParty:["codex":12]),
                                             .init(date:"2026-03-09",codex:.max,hasPartialCodexUsage:true)]
        let full = UsageTrend(records: rows, through: now, calendar: calendar)
        XCTAssertEqual(full.total,.max)
        XCTAssertTrue(full.partial)
        let filtered = UsageTrend(records: rows, through: now, filter:"bridge:codex",calendar:calendar)
        XCTAssertEqual(filtered.total,12)
        XCTAssertFalse(filtered.partial)
        XCTAssertEqual(filtered.sources.count,2)
        XCTAssertEqual(filtered.activeDays,1)
        XCTAssertNil(filtered.days.last?.leader)
    }

    func testCompleteComparisonRequiresBothWindows() {
        let rows: [GitHubCardDailyRecord] = [.init(date:"2026-03-08",codex:10),.init(date:"2026-03-09",codex:3)]
        XCTAssertEqual(UsageTrend(records:rows,through:now,length:1,calendar:calendar).previous,10)
        XCTAssertNil(UsageTrend(records:rows,through:now,length:2,calendar:calendar).previous)
    }

    func testCostAndTokenRankingsCanDisagreeWithinTheSameWindow() {
        let data = GitHubCardDailyRecord(date: "2026-03-09", codex: 10, antigravity: 500, thirdParty: ["deepseek-harness": 90],
            sourceEstimates: ["codex": .init(usd: 5, pricedTokens: 10), "antigravity": .init(usd: 1, pricedTokens: 500),
                              "bridge:deepseek-harness": .init(usd: 2, pricedTokens: 90)])
        let trend = UsageTrend(records: [data], through: now, length: 7, calendar: calendar)
        XCTAssertEqual(trend.rankedSources(for: .tokens).map(\.tokens), [500, 90, 10])
        XCTAssertEqual(trend.rankedSources(for: .apiValue).map(\.estimate.usd), [5, 2, 1])
        XCTAssertEqual(trend.days.last?.leader, "antigravity")
        XCTAssertEqual(trend.days.last?.costLeader, "codex")
        XCTAssertEqual(trend.estimate.usd, 8)
        XCTAssertEqual(trend.estimate.pricedTokens, 600)
        XCTAssertFalse(trend.estimate.partial)
        XCTAssertEqual(trend.pricedDays, 1)
        XCTAssertNil(trend.previousUSD)
        let filtered = UsageTrend(records: [data], through: now, filter:"bridge:deepseek-harness", calendar:calendar)
        XCTAssertEqual(filtered.estimate.usd, 2)
        XCTAssertEqual(filtered.total, 90)
        XCTAssertEqual(filtered.days.last?.costLeader, "bridge:deepseek-harness")
        XCTAssertEqual(filtered.sources, trend.sources)
        XCTAssertEqual(filtered.selected?.name, "DeepSeek Harness")
    }

    func testUnknownAndUnallocatedAmountsAreNotZeroOrInventedSlices() {
        let rows = [
            GitHubCardDailyRecord(date:"2026-03-08", codex: 100, antigravity: 200, estimatedCostUSD: 123),
            GitHubCardDailyRecord(date:"2026-03-09", codex: 500, cursor: 200, thirdParty:["local":50],
                                  sourceEstimates:["codex": .init(usd: 1.5, pricedTokens: 300),
                                                   "bridge:local":.init(usd: 7, pricedTokens: 0),
                                                   "cursor":.init(usd: 10, pricedTokens: 300)])
        ]
        let full = UsageTrend(records: rows, through: now, length: 2, calendar: calendar)
        XCTAssertEqual(full.total, 1050)
        XCTAssertEqual(full.estimate.usd, 1.5)
        XCTAssertTrue(full.estimate.partial)
        XCTAssertEqual(full.pricedDays, 1)
        XCTAssertEqual(full.estimate.pricedTokens, 300)
        XCTAssertEqual(full.rankedSources(for: .apiValue).map(\.id), ["codex"])
        XCTAssertEqual(full.days.map(\.estimate.usd), [nil, 1.5])
        XCTAssertEqual(full.days.map(\.costLeader), [nil, "codex"])
        let unknown = UsageTrend(records: rows, through: now, filter:"antigravity", calendar:calendar)
        XCTAssertNil(unknown.estimate.usd)
        XCTAssertEqual(unknown.activeDays, 1)
        XCTAssertEqual(unknown.pricedDays, 0)
        XCTAssertTrue(unknown.estimate.partial)
    }

    func testWindowsAdvanceTogetherWithCalendarAndDoNotLeakFutureOrDuplicateRows() {
        let records: [GitHubCardDailyRecord] = [(-90,50),(-89,12),(-30,6),(-29,3),(-7,2),(-6,1),(0,50),(0,4),(1,99)].map { offset, amount in
            let day = calendar.date(byAdding:.day, value:offset, to:now)!
            return .init(date: DateCodec.day(day, calendar:calendar), codex: Int64(amount*100),
                         sourceEstimates:["codex":.init(usd:Double(amount), pricedTokens: Int64(amount*100))])
        }
        for (length, sum) in [(7,5),(30,10),(90,28)] {
            let trend = UsageTrend(records: records, through: now, length: length, calendar:calendar)
            XCTAssertEqual(trend.days.count, length)
            XCTAssertEqual(trend.estimate.usd, Double(sum))
            XCTAssertEqual(trend.total, Int64(sum*100))
            XCTAssertEqual(trend.sources.first?.estimate.usd, trend.estimate.usd)
        }
    }

    func testPreviousCostRequiresBothWindowsFullyPricedAndComplete() {
        var rows = ["2026-03-08","2026-03-09"].map {
            GitHubCardDailyRecord(date:$0, codex:10,sourceEstimates:["codex":.init(usd:2,pricedTokens:10)])
        }
        func series() -> UsageTrend { UsageTrend(records: rows, through: now, length:1, calendar:calendar) }
        XCTAssertEqual(series().previousUSD, 2)
        rows[0].sourceEstimates = [:]
        XCTAssertNil(series().previousUSD)
        XCTAssertEqual(series().previous, 10)
        rows[0].sourceEstimates = rows[1].sourceEstimates
        rows[1].hasPartialCodexUsage = true
        XCTAssertNil(series().previousUSD)
        XCTAssertTrue(series().estimate.partial)
        XCTAssertEqual(series().estimate.usd, 2)
    }

    func testBridgeAndBuiltInAmountsStaySeparateAndStableOnTies() {
        let row = GitHubCardDailyRecord(date:"2026-03-09", codex:10,thirdParty:["codex":20],
                     sourceEstimates:["codex":.init(usd:4,pricedTokens:10), "bridge:codex":.init(usd:4,pricedTokens:20)],
                     hasPartialCodexUsage:true)
        let trend = UsageTrend(records:[row], through:now, filter:"bridge:codex",calendar:calendar)
        XCTAssertEqual(trend.rankedSources(for: .apiValue).map(\.id), ["bridge:codex","codex"])
        XCTAssertFalse(trend.estimate.partial)
        XCTAssertEqual(trend.estimate.usd, 4)
        XCTAssertEqual(trend.estimate.pricedTokens, 20)
    }

    func testCustomModelPriceUsesRealBreakdownAndKeepsDirectPaymentsOutOfTheChart() {
        let generated = AgentBridgeReport(id: "local-tool", displayName: "Example", updatedAt: now,
            providesSessionStatus: false, sessions: [], quotaWindows: [], dailyUsage: [
                .init(date:"2026-03-08",totalTokens:2_000_000,requests:1,costUSD:872),
                .init(date:"2026-03-09",totalTokens:1_200_000,requests:3,inputTokens:1_000_000,
                      cachedTokens:750_000,outputTokens:200_000,costUSD:872)
            ])
        let custom = AgentModelPricing(inputPerMillion: 2, cachedInputPerMillion: 0.4, outputPerMillion: 6)
        let input = GitHubCardAggregationInput(thirdPartyReports:[generated],
            thirdPartyPricing:["local-tool":.init(mode:.custom,customPricing:custom)])
        let cached = GitHubCardDailyRecord(date:"2026-03-09", thirdParty:["local-tool":1_200_000])
        let rows = OverviewUsage.records(input: input, local:[cached], others:[])
        let trend = UsageTrend(records:rows,through:now,length:2,calendar:calendar)
        XCTAssertEqual(trend.total, 3_200_000)
        XCTAssertEqual(trend.estimate.usd ?? 0, 2, accuracy: 0.000001)
        XCTAssertEqual(trend.pricedDays,1)
        XCTAssertTrue(trend.estimate.partial)
        XCTAssertNil(trend.days.first?.estimate.usd)
        let byDay = OverviewUsage.records(input:input,local:[cached],others:[],day:"2026-03-09")
        XCTAssertEqual(byDay.count, 1)
        XCTAssertEqual(byDay.first,rows.last)
        XCTAssertTrue(cached.sourceEstimates.isEmpty)
        XCTAssertTrue(GitHubCardAggregator.aggregate(input:input).allSatisfy { $0.sourceEstimates.isEmpty })
    }

    func testAmountsWithConflictingBreakdownsCannotClaimFullCoverage() {
        let report = AgentBridgeReport(id: "tool", displayName: "Example", updatedAt: now,
            providesSessionStatus: false, sessions: [], quotaWindows: [], dailyUsage: [
                .init(date: "2026-03-08", totalTokens: 300, requests: 1, inputTokens: 700, outputTokens: 50, model: "deepseek-chat"),
                .init(date: "2026-03-09", totalTokens: 500, requests: 1, inputTokens: 300, cachedTokens: 100,
                      outputTokens: 80, model: "deepseek-chat")
            ])
        let records = OverviewUsage.records(input: .init(thirdPartyReports: [report]), local: [], others: [])
        let trend = UsageTrend(records: records, through: now, length: 2, calendar: calendar)
        XCTAssertEqual(trend.total, 800)
        XCTAssertNil(trend.days.first?.estimate.usd)
        XCTAssertNotNil(trend.days.last?.estimate.usd)
        XCTAssertTrue(trend.estimate.partial)
        XCTAssertEqual(trend.estimate.pricedTokens, 380)
    }

    func testDoNotLetAnUnattributedEstimateBorrowAnotherDevicesCounts() {
        let orphan = GitHubCardDailyRecord(date: "2026-03-09", codex: 1,
            sourceEstimates: ["codex": .init(usd: 999, pricedTokens: 100)])
        let second = GitHubCardDailyRecord(date: orphan.date, codex: 500,
            sourceEstimates: ["codex": .init(usd: 0.25, pricedTokens: 300)])
        let merged = OverviewUsage.records(input: .init(), local: [orphan], others: [[second]])
        let trend = UsageTrend(records: merged, through: now, length: 1, calendar: calendar)
        XCTAssertEqual(trend.estimate.pricedTokens, 300)
        XCTAssertEqual(trend.estimate.usd, 0.25)
        XCTAssertEqual(trend.total, 501)
        XCTAssertTrue(trend.estimate.partial)
    }

    func testAbsentModelCannotBePricedJustFromAnAgentName() {
        let report = AgentBridgeReport(id: "deepseek-harness", displayName: "DeepSeek", updatedAt: now,
            providesSessionStatus: false, sessions: [], quotaWindows: [], dailyUsage: [
                .init(date: "2026-03-09", totalTokens: 500, requests: 1, inputTokens: 300,
                      outputTokens: 200, model: nil, costUSD: 55)
            ])
        let records = OverviewUsage.records(input: .init(thirdPartyReports: [report]), local: [], others: [])
        let trend = UsageTrend(records: records, through: now, length: 1, calendar: calendar)
        XCTAssertEqual(trend.total, 500)
        XCTAssertNil(trend.estimate.usd)
        XCTAssertTrue(trend.rankedSources(for: .apiValue).isEmpty)
    }
}
