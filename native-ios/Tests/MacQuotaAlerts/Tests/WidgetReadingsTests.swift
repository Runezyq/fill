import Foundation
import XCTest
import FillCore
@testable import MacQuotaAlertsHarness

final class WidgetReadingsTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testResetsExpireIndependentlyAndNoStaleSnapshotIsCurrent() throws {
        let reset = now.addingTimeInterval(40)
        let snapshot = WidgetReadings.snapshot(codex: .init(remaining: 0, resetsAt: reset, observedAt: now),
            weekly: .init(remaining: 63, resetsAt: nil, observedAt: now), budget: nil)
        let fresh = WidgetReadings(snapshot, at: now)
        XCTAssertEqual(fresh.short?.observation.remaining, 0)
        XCTAssertEqual(fresh.short?.isCurrent, true)
        XCTAssertEqual(fresh.expirations, [reset, now.addingTimeInterval(300)])
        let first = WidgetReadings(snapshot, at: reset)
        XCTAssertEqual(first.short?.isCurrent, false)
        XCTAssertEqual(first.week?.isCurrent, true)
        XCTAssertEqual(first.expirations, [now.addingTimeInterval(300)])
        let expired = WidgetReadings(snapshot, at: now.addingTimeInterval(300))
        XCTAssertTrue(expired.expirations.isEmpty)
        XCTAssertEqual(expired.week?.isCurrent, false)
        XCTAssertNil(WidgetReadings(snapshot, at: now.addingTimeInterval(-1)).short)
    }

    func testMissingOrInvalidWindowDoesNotResurrectAnotherLogin() throws {
        let short = SharedUsageSummary.Codex(remaining: 37, resetsAt: nil, observedAt: now)
        let bad = SharedUsageSummary.Codex(remaining: 101, resetsAt: nil, observedAt: now)
        let partial = WidgetReadings.snapshot(codex: short, weekly: bad, budget: nil)
        let view = WidgetReadings(partial, at: now)
        XCTAssertEqual(view.short?.observation.remaining, 37)
        XCTAssertNil(view.week)
        let cleared = WidgetReadings.snapshot(codex: nil, weekly: nil, budget: nil)
        XCTAssertNil(cleared.codex)
        XCTAssertNil(cleared.codexWeekly)
        XCTAssertTrue(WidgetReadings(cleared, at: now).expirations.isEmpty)
    }

    func testBudgetIsBoundToCalendarMonthAndHasNoProviderLabels() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 8 * 3600))
        let boundary = try XCTUnwrap(calendar.dateInterval(of: .month, for: now)?.end)
        for (spend, left) in [(0.0, 100.0), (25.0, 75.0), (125.0, 0.0)] {
            let data = WidgetReadings.snapshot(codex: nil, weekly: nil, budget: .init(
                monthlyLimitCNY: 100, monthSpendCNY: spend, todaySpendCNY: 0, dailyBurnRateCNY: 1,
                projectedMonthEndCNY: 100, providers: [.init(name: "NOT-FOR-WIDGETS", monthSpendCNY: spend)], observedAt: now))
            XCTAssertFalse(String(decoding: try JSONEncoder().encode(data), as: UTF8.self).contains("NOT-FOR-WIDGETS"))
            XCTAssertEqual(WidgetReadings(data, at: now, calendar: calendar).budgetRemaining, left)
            XCTAssertNil(WidgetReadings(data, at: boundary, calendar: calendar).budget)
            XCTAssertNil(WidgetReadings(data, at: now.addingTimeInterval(-1), calendar: calendar).budget)
            XCTAssertNil(data.heatmap)
            XCTAssertNil(data.team)
        }
    }
}
