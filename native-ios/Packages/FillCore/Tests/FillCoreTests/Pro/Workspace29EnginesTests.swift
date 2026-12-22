import Foundation
import XCTest
@testable import FillCore

final class Workspace29EnginesTests: XCTestCase {
    func testAPIBudgetEngineCalculatesBurnRateProjectionAndCaution() {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let now = cal.date(from: DateComponents(year: 2026, month: 11, day: 15, hour: 12))!
        let settings = AppSettings(usdRate: 7.2, jpyRate: 0.048, displayCurrency: .cny, remindHours: 24, handle: "")

        let apiAccount = Account(
            id: 1,
            name: "DeepSeek API",
            provider: "deepseek",
            billing: .payg,
            monthlyCost: 120,
            currency: .cny,
            balance: 80,
            resetKind: .none
        )
        let entries = [
            APIBudgetManualEntry(providerName: "OpenRouter", amountCNY: 90, recordedAt: now, note: "Batch run")
        ]

        let snapshot = APIBudgetEngine.analyze(
            accounts: [apiAccount],
            manualEntries: entries,
            orgSpendByProviderCNY: ["OpenAI Org": 60],
            monthlyLimitCNY: 300,
            settings: settings,
            now: now,
            calendar: cal
        )

        XCTAssertEqual(snapshot.monthSpendCNY, 270, accuracy: 0.01)
        XCTAssertEqual(snapshot.todaySpendCNY, 90, accuracy: 0.01)
        XCTAssertEqual(snapshot.dailyBurnRateCNY, 18, accuracy: 0.01)
        XCTAssertEqual(snapshot.projectedMonthEndCNY, 540, accuracy: 0.01)
        XCTAssertEqual(snapshot.status, .caution)
        XCTAssertEqual(snapshot.daysUntilLimit, 1)
        XCTAssertEqual(snapshot.providers.count, 3)
    }

    func testAPIBudgetEngineFlagsExceededBudget() {
        let now = Date()
        let settings = AppSettings(usdRate: 7.2, jpyRate: 0.048, displayCurrency: .cny, remindHours: 24, handle: "")
        let entries = [APIBudgetManualEntry(providerName: "Claude API", amountCNY: 420, recordedAt: now)]
        let snapshot = APIBudgetEngine.analyze(
            accounts: [],
            manualEntries: entries,
            monthlyLimitCNY: 400,
            settings: settings,
            now: now
        )
        XCTAssertEqual(snapshot.status, .exceeded)
        XCTAssertEqual(snapshot.daysUntilLimit, 0)
        XCTAssertLessThan(snapshot.remainingBudgetCNY, 0)
    }
}
