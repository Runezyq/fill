import XCTest
@testable import TokenfieldCore

final class DirectAPIBalanceAndSyncTests: XCTestCase {
    func testDirectBalanceParsersHandleAllFourProviders() throws {
        let now = Date(timeIntervalSince1970: 1_795_800_000)

        let deepSeekJSON = """
        {
          "is_available": true,
          "balance_infos": [
            { "currency": "USD", "total_balance": "4.20" },
            { "currency": "CNY", "total_balance": "86.50" }
          ]
        }
        """
        let ds = try APIBalanceResponseParser.parse(provider: .deepseek, data: Data(deepSeekJSON.utf8), now: now)
        XCTAssertEqual(ds.currency, .cny)
        XCTAssertEqual(ds.balanceAmount, 86.50, accuracy: 0.001)
        XCTAssertTrue(ds.isAvailable)

        let openRouterJSON = """
        { "data": { "total_credits": 25.0, "total_usage": 6.45 } }
        """
        let orReading = try APIBalanceResponseParser.parse(provider: .openrouter, data: Data(openRouterJSON.utf8), now: now)
        XCTAssertEqual(orReading.currency, .usd)
        XCTAssertEqual(orReading.balanceAmount, 18.55, accuracy: 0.001)
        XCTAssertEqual(orReading.monthlyUsageAmount ?? 0, 6.45, accuracy: 0.001)

        let siliconJSON = """
        { "code": 20000, "data": { "totalBalance": "42.8", "status": "normal" } }
        """
        let sf = try APIBalanceResponseParser.parse(provider: .siliconflow, data: Data(siliconJSON.utf8), now: now)
        XCTAssertEqual(sf.currency, .cny)
        XCTAssertEqual(sf.balanceAmount, 42.8, accuracy: 0.001)

        let moonshotJSON = """
        { "code": 0, "data": { "available_balance": 19.25 } }
        """
        let ms = try APIBalanceResponseParser.parse(provider: .moonshot, data: Data(moonshotJSON.utf8), now: now)
        XCTAssertEqual(ms.currency, .cny)
        XCTAssertEqual(ms.balanceAmount, 19.25, accuracy: 0.001)
    }

    func testBudgetEngineAndAlertEvaluatorWithDirectBalances() {
        let now = Date(timeIntervalSince1970: 1_795_800_000)
        let settings = AppSettings(usdRate: 7.2, jpyRate: 0.048, displayCurrency: .cny, remindHours: 1)
        let readings = [
            DirectAPIBalanceReading(provider: .deepseek, balanceAmount: 12.0, currency: .cny, checkedAt: now),
            DirectAPIBalanceReading(provider: .openrouter, balanceAmount: 10.0, currency: .usd, monthlyUsageAmount: 5.0, checkedAt: now)
        ]

        let snapshot = APIBudgetEngine.analyze(
            accounts: [],
            manualEntries: [APIBudgetManualEntry(providerName: "DeepSeek API", amountCNY: 180, recordedAt: now)],
            directBalances: readings,
            monthlyLimitCNY: 200,
            settings: settings,
            now: now
        )

        // OpenRouter usage 5 USD * 7.2 = 36 CNY; total = 216 CNY (> 200 cap)
        XCTAssertEqual(snapshot.monthSpendCNY, 216.0, accuracy: 0.01)
        XCTAssertEqual(snapshot.totalDirectBalanceCNY ?? 0, 84.0, accuracy: 0.01)
        XCTAssertEqual(snapshot.status, .exceeded)

        var lastAlerted: [String: Date] = [:]
        let alerts = APIBudgetAlertEvaluator.evaluate(
            snapshot: snapshot,
            directBalances: readings,
            lowBalanceThresholdCNY: 20,
            settings: settings,
            lastAlertedAt: &lastAlerted,
            now: now
        )
        XCTAssertEqual(alerts.count, 2)
        XCTAssertTrue(alerts.contains { $0.id == "low-balance:deepseek" })
        XCTAssertTrue(alerts.contains { $0.id == "budget-exceeded" })

        // Cooldown suppresses duplicate alerts within 12h
        let secondPass = APIBudgetAlertEvaluator.evaluate(
            snapshot: snapshot,
            directBalances: readings,
            lowBalanceThresholdCNY: 20,
            settings: settings,
            lastAlertedAt: &lastAlerted,
            now: now.addingTimeInterval(600)
        )
        XCTAssertTrue(secondPass.isEmpty)
    }

    func testSharedUsageSummary292BackwardsCompatAndMerging() throws {
        let now = Date(timeIntervalSince1970: 1_795_800_000)

        // Old 2.9.0 JSON payload without budget/heatmap must decode cleanly
        let legacyJSON = """
        { "codex": { "remaining": 80, "observedAt": 1795800000 } }
        """
        let legacy = try JSONDecoder().decode(SharedUsageSummary.self, from: Data(legacyJSON.utf8))
        XCTAssertNil(legacy.budget)
        XCTAssertNil(legacy.heatmap)

        // New 2.9.2 payload round-trips and merges freshest
        let budget = SharedUsageSummary.BudgetSummary(
            monthlyLimitCNY: 300,
            monthSpendCNY: 128.5,
            todaySpendCNY: 14.2,
            dailyBurnRateCNY: 6.4,
            projectedMonthEndCNY: 192.0,
            directBalanceTotalCNY: 95.0,
            providers: [.init(name: "DeepSeek API", monthSpendCNY: 128.5, remainingBalanceCNY: 95.0)],
            observedAt: now
        )
        let heatmap = SharedUsageSummary.HeatmapSnapshot(
            weeks: 12,
            activeDaysCount: 31,
            currentStreakDays: 6,
            totalCapHits: 2,
            peakHourLabel: "21:00–22:00",
            levels: Array(repeating: 2, count: 84),
            observedAt: now
        )
        let full = SharedUsageSummary(codex: legacy.codex, budget: budget, heatmap: heatmap)
        let encoded = try JSONEncoder().encode(full)
        let decoded = try JSONDecoder().decode(SharedUsageSummary.self, from: encoded)
        XCTAssertEqual(decoded, full)

        let merged = legacy.merging(decoded, now: now)
        XCTAssertEqual(merged.budget, budget)
        XCTAssertEqual(merged.heatmap, heatmap)
    }
}
