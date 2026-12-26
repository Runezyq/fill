import Foundation
import XCTest
@testable import FillCore

final class QuotaLevelTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func status(_ short: Double?, _ week: Double?) -> CodexStatusSummary {
        func value(_ amount: Double, _ delay: Double) -> SharedUsageSummary.Codex {
            .init(remaining: amount, resetsAt: now.addingTimeInterval(delay), observedAt: now)
        }
        let usage = SharedUsageSummary(codex: short.map { value($0, 6) }, codexWeekly: week.map { value($0, 46) })
        return .make(snapshot: nil, connected: true, accountUsage: usage, now: now)
    }

    func testLowerWindowAndZeroAreRealReadings() {
        let summary = status(0, 70)
        let first = QuotaLevel.codex(summary, at: now)
        XCTAssertEqual(first?.remaining, 0)
        XCTAssertEqual(first?.weekly, false)
        XCTAssertEqual(QuotaLevel.codex(status(93, 12.5), at: now)?.remaining, 12.5)
        XCTAssertEqual(QuotaLevel.codex(status(55, 55), at: now)?.weekly, false)
        XCTAssertEqual(QuotaLevel.codex(status(nil, 100), at: now)?.weekly, true)
    }

    func testExpiryAndUnknownAreNeverAnEmptyVessel() {
        let summary = status(0, 70)
        let first = QuotaLevel.codex(summary, at: now)
        let boundary = now.addingTimeInterval(6)
        XCTAssertNil(first?.current(at: boundary))
        XCTAssertEqual(QuotaLevel.codex(summary, at: boundary)?.remaining, 70)
        XCTAssertNil(QuotaLevel.codex(summary, at: now.addingTimeInterval(46)))
        XCTAssertNil(QuotaLevel.codex(status(nil, nil), at: now))
        XCTAssertNil(QuotaLevel.codex(status(.nan, .infinity), at: now))
        XCTAssertNil(QuotaLevel.codex(status(-1, 101), at: now))
    }

    func testNoInventedCrossAgentOrAPIQuota() {
        let summary = status(23, 71)
        for active: [DevTaskSource] in [[.codex], []] {
            XCTAssertNil(QuotaLevel.select(summary: summary, usingAPI: true, report: nil, active: active, now: now))
        }
        for active: [DevTaskSource] in [[.claudeCode], [.antigravity], [.codex, .antigravity]] {
            XCTAssertNil(QuotaLevel.select(summary: summary, usingAPI: false, report: nil, active: active, now: now))
        }
    }

    func testFailedOrAmbiguousPoolRetainsHistoryWithoutClaimingLiveWater() throws {
        let sample = AntigravityQuotaWindow(remainingPercent: 31, usedPercent: 69,
                                           resetsAt: now.addingTimeInterval(3600), observedAt: now)
        func report(_ ids: [String]) -> AntigravityQuotaReport {
            .init(account: .init(schemaVersion: 1, updatedAt: now, pools: ids.map {
                .init(id: $0, fiveHour: sample, weekly: sample)
            }), bridge: nil, now: now)
        }
        func selected(_ value: AntigravityQuotaReport) -> QuotaLevel? {
            .select(summary: status(3, 4), usingAPI: false, report: value, active: [.antigravity], now: now)
        }
        let current = report(["gemini"])
        let level = try XCTUnwrap(selected(current))
        XCTAssertEqual(level.remaining, 31)
        XCTAssertTrue(level.source.contains("Gemini"))
        XCTAssertNil(level.current(at: now.addingTimeInterval(181)))
        XCTAssertNil(selected(report(["3p", "gemini"])))
        let last = current.unavailable(.unreadable)
        XCTAssertNil(selected(last))
        XCTAssertEqual(last.samples.first?.remaining, 31)
    }

    func testWaterLevelUsesTightestSourceAcrossAllReportedAgents() {
        XCTAssertEqual(QuotaWaterLevel.remaining([83, 100, 0]), 0)
        XCTAssertEqual(QuotaWaterLevel.remaining([83, nil, 92]), 83)
        XCTAssertNil(QuotaWaterLevel.remaining([nil, nil]))
        XCTAssertNil(QuotaWaterLevel.remaining([]))
        XCTAssertEqual(QuotaWaterLevel.remaining([.nan, .infinity, 120, -4]), 0)
    }
}
