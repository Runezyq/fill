import Foundation
import XCTest
@testable import FillCore

final class CodexModelValueTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_797_811_200)
    private let rates = CodexUsagePricing.modelRates(catalog: .bundled)

    private func dollars(_ name: String?, complete: Bool = true, total: Int64 = 110_000) -> Double? {
        let item = CodexDailyUsage(day: now, input: 100_000, cachedInput: 50_000, output: 10_000,
                                   total: total, model: name, hasCompleteBreakdown: complete)
        return CodexUsagePricing.costUSD(item, day: "2026-12-20",
            pricing: CodexUsagePricing.rate(for: item.model, in: rates), settings: .init())
    }

    func testProjectCostsUseDailyRatesAndSkipUnpricedUsage() {
        let rows = ["gpt-6.3-astra", "gpt-6.2-sol", "unknown"].map {
            CodexDailyUsage(day: now, input: 100_000, cachedInput: 50_000, output: 10_000,
                            total: 110_000, model: $0, hasCompleteBreakdown: true)
        }
        let costs = GitHubCardAggregator.projectCosts(rows, settings: .init())
        XCTAssertEqual(costs.count, 2)
        XCTAssertEqual(costs.reduce(0, +), 1.025, accuracy: 0.000001)
    }

    func testRealModelIDsAndSeparateCachePrice() throws {
        for (id, usd) in [("gpt-6.3-astra", 0.82), ("GPT-6.2 Astra", 0.82), ("gpt-6.2-sol", 0.205)] {
            XCTAssertEqual(try XCTUnwrap(dollars(id), id), usd, accuracy: 0.000001)
        }
    }

    func testNoGuessesForUnrelatedModelsIncompleteUsageOrConflictingCounters() {
        for id in [nil, "", "codex-auto-review", "gpt-6.3-astra-internal", "gpt-6.3-sol", "ChatGPT Pro"] {
            XCTAssertNil(dollars(id))
        }
        XCTAssertNil(dollars("gpt-6.3-astra", complete: false))
        XCTAssertNil(dollars("gpt-6.3-astra", total: 80_000))
    }

    func testCurrentNamesReachDayAndHourWithoutValuingUnknownTokens() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 0))
        let stamp = "2026-12-20T13:00:00Z"
        let date = try XCTUnwrap(ISO8601DateFormatter().date(from: stamp))
        var acc = CodexTelemetryAccumulator(fileID: "fixture", calendar: cal)
        acc.consume(line: Data(#"{"type":"session_meta","timestamp":"2026-12-20T12:00:00Z","payload":{"id":"sample","model_provider":"openai"}}"#.utf8))
        for name in ["gpt-6.3-astra","gpt-6.2-sol","unknown"] {
            acc.consume(line: Data(#"{"type":"token_usage_record","timestamp":"\#(stamp)","payload":{"response_id":"\#(name)","model":"\#(name)","usage":{"input_tokens":100000,"cached_input_tokens":50000,"output_tokens":10000,"total_tokens":110000}}}"#.utf8))
        }
        let snapshot = CodexMonitorSnapshot(sessions: [acc.snapshot()], quota: nil, scannedAt: date,
                                            warnings: 0, bytesRead: 0)
        let input = GitHubCardAggregationInput(codexSnapshot: snapshot)
        let rows = OverviewUsage.records(input: input, local: [], others: [], now: date, calendar: cal)
        XCTAssertEqual(rows.first?.codex, 330_000)
        let summary = try XCTUnwrap(rows.first?.sourceEstimates["codex"])
        XCTAssertEqual(summary.usd, 1.025, accuracy: 0.0001)
        XCTAssertEqual(summary.pricedTokens, 220_000)
        var history = RecentUsage()
        let windows = history.observe(input, at: date, calendar: cal)
        for period in [windows.five, windows.day] {
            let trend = period.trend(filter: "codex", calendar: cal)
            XCTAssertEqual(trend.total, 330_000)
            XCTAssertEqual(try XCTUnwrap(trend.estimate.usd), 1.025, accuracy: 0.0001)
            XCTAssertTrue(trend.estimate.partial)
        }
    }
}
