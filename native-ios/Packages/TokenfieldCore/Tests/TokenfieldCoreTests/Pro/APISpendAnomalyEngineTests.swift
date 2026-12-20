import XCTest
@testable import TokenfieldCore

final class APISpendAnomalyEngineTests: XCTestCase {
    func testRepeatedSubCentBalanceDropsAccumulateWithoutRounding() throws {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let now = cal.date(from: DateComponents(year: 2026, month: 11, day: 30, hour: 10))!
        let settings = AppSettings(usdRate: 7.2, jpyRate: 0.048, displayCurrency: .cny, remindHours: 1)

        for (provider, currency, drop) in [
            (DirectBalanceProvider.deepseek, Currency.cny, 0.005),
            (.openrouter, .usd, 0.001)
        ] {
            var records: [APISpendBalanceDeltaRecord] = []
            var previous = DirectAPIBalanceReading(
                provider: provider, balanceAmount: 10, currency: currency, checkedAt: now
            )
            for step in 1...10 {
                let current = DirectAPIBalanceReading(
                    provider: provider, balanceAmount: 10 - Double(step) * drop,
                    currency: currency, checkedAt: now.addingTimeInterval(Double(step) * 60)
                )
                let delta = APISpendAnomalyEngine.recordBalanceDelta(
                    previous: previous, current: current, settings: settings,
                    records: &records, now: now, calendar: cal
                )
                XCTAssertEqual(delta, drop * (currency == .usd ? settings.usdRate : 1), accuracy: 1e-10)
                // Refresh persists every reading, including those whose drop used to be discarded.
                previous = current
            }

            let expected = (10 - previous.balanceAmount) * (currency == .usd ? settings.usdRate : 1)
            XCTAssertEqual(records.count, 1)
            XCTAssertEqual(records.first?.spentCNY ?? 0, expected, accuracy: 1e-10)
            let persisted = try JSONDecoder().decode(
                [APISpendBalanceDeltaRecord].self, from: JSONEncoder().encode(records)
            )
            let report = APISpendAnomalyEngine.analyze(
                manualEntries: [], balanceDeltas: persisted, monthlyLimitCNY: 300,
                now: now, calendar: cal
            )
            XCTAssertEqual(report.todaySpendCNY, expected, accuracy: 1e-10)
            XCTAssertEqual(report.windowTotalCNY, expected, accuracy: 1e-10)
            XCTAssertNil(report.spikeAlert)
        }
    }

    func testOneCentDropCountsWhileUnchangedBalanceDoesNot() {
        let now = Date(timeIntervalSince1970: 1_796_000_000)
        let previous = DirectAPIBalanceReading(provider: .deepseek, balanceAmount: 0.02, currency: .cny, checkedAt: now)
        let current = DirectAPIBalanceReading(provider: .deepseek, balanceAmount: 0.01, currency: .cny, checkedAt: now)
        var records: [APISpendBalanceDeltaRecord] = []
        XCTAssertEqual(APISpendAnomalyEngine.recordBalanceDelta(
            previous: previous, current: current, settings: AppSettings(), records: &records, now: now
        ), 0.01, accuracy: 1e-10)
        let recorded = records
        XCTAssertEqual(APISpendAnomalyEngine.recordBalanceDelta(
            previous: current, current: current, settings: AppSettings(), records: &records, now: now
        ), 0)
        XCTAssertEqual(records, recorded)
    }

    func testRecordBalanceDeltaTracksDropsAndIgnoresTopUps() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let now = cal.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 10))!
        let settings = AppSettings(usdRate: 7.2, jpyRate: 0.048, displayCurrency: .cny, remindHours: 1)

        let prev = DirectAPIBalanceReading(provider: .deepseek, balanceAmount: 100.0, currency: .cny, checkedAt: now.addingTimeInterval(-3600))
        let lower = DirectAPIBalanceReading(provider: .deepseek, balanceAmount: 82.5, currency: .cny, checkedAt: now)
        let toppedUp = DirectAPIBalanceReading(provider: .deepseek, balanceAmount: 282.5, currency: .cny, checkedAt: now.addingTimeInterval(600))

        var records: [APISpendBalanceDeltaRecord] = [
            APISpendBalanceDeltaRecord(dayKey: "2026-09-01", providerName: "DeepSeek API", spentCNY: 12)
        ]

        let drop = APISpendAnomalyEngine.recordBalanceDelta(previous: prev, current: lower, settings: settings, records: &records, now: now, calendar: cal)
        XCTAssertEqual(drop, 17.5, accuracy: 0.01)
        XCTAssertEqual(records.count, 1) // Old 2026-09-01 record pruned (>45d)
        XCTAssertEqual(records[0].dayKey, "2026-11-29")
        XCTAssertEqual(records[0].spentCNY, 17.5, accuracy: 0.01)

        let topUpDelta = APISpendAnomalyEngine.recordBalanceDelta(previous: lower, current: toppedUp, settings: settings, records: &records, now: now, calendar: cal)
        XCTAssertEqual(topUpDelta, 0, accuracy: 0.001)
        XCTAssertEqual(records[0].spentCNY, 17.5, accuracy: 0.01)
    }

    func testAnalyzeDetectsAbnormalSpendSpikeWithCulpritProvider() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let now = cal.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 15))!

        func daysAgo(_ d: Int) -> Date {
            cal.date(byAdding: .day, value: -d, to: now)!
        }

        let entries: [APIBudgetManualEntry] = [
            APIBudgetManualEntry(providerName: "OpenRouter", amountCNY: 12, recordedAt: daysAgo(5)),
            APIBudgetManualEntry(providerName: "OpenRouter", amountCNY: 15, recordedAt: daysAgo(3)),
            APIBudgetManualEntry(providerName: "DeepSeek API", amountCNY: 18, recordedAt: daysAgo(1)),
            APIBudgetManualEntry(providerName: "DeepSeek API", amountCNY: 42, recordedAt: now),
            APIBudgetManualEntry(providerName: "OpenRouter", amountCNY: 8, recordedAt: now)
        ]

        let report = APISpendAnomalyEngine.analyze(
            manualEntries: entries,
            monthlyLimitCNY: 300,
            windowDays: 14,
            now: now,
            calendar: cal
        )

        XCTAssertEqual(report.days.count, 14)
        XCTAssertEqual(report.todaySpendCNY, 50, accuracy: 0.01)
        XCTAssertEqual(report.sevenDayBaselineAvgCNY, 15, accuracy: 0.01)
        XCTAssertEqual(report.peakDay?.dayKey, "2026-11-29")
        XCTAssertNotNil(report.spikeAlert)
        XCTAssertEqual(report.spikeAlert?.topProvider, "DeepSeek API")
        XCTAssertGreaterThan(report.spikeAlert?.multiplier ?? 0, 3.0)
    }

    func testAnalyzeStaysQuietUnderNormalVariance() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 8 * 3600)!
        let now = cal.date(from: DateComponents(year: 2026, month: 11, day: 29, hour: 15))!

        func daysAgo(_ d: Int) -> Date {
            cal.date(byAdding: .day, value: -d, to: now)!
        }

        let entries: [APIBudgetManualEntry] = [
            APIBudgetManualEntry(providerName: "DeepSeek API", amountCNY: 15, recordedAt: daysAgo(3)),
            APIBudgetManualEntry(providerName: "DeepSeek API", amountCNY: 14, recordedAt: daysAgo(2)),
            APIBudgetManualEntry(providerName: "DeepSeek API", amountCNY: 16, recordedAt: daysAgo(1)),
            APIBudgetManualEntry(providerName: "DeepSeek API", amountCNY: 22, recordedAt: now)
        ]

        let report = APISpendAnomalyEngine.analyze(
            manualEntries: entries,
            monthlyLimitCNY: 300,
            windowDays: 14,
            now: now,
            calendar: cal
        )
        XCTAssertNil(report.spikeAlert)
    }
}
