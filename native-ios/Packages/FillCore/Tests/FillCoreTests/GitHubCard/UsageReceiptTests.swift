import Foundation
import XCTest
@testable import FillCore

final class UsageReceiptTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)

    func testQuotaProvenanceFollowsEachWindowAndDiscardsFutureEvidence() {
        let report = CodexQuotaSnapshot(reportedAt: now, limitID: "codex", plan: nil,
            primary: .init(usedPercent: 17, durationMinutes: 300, resetsAt: now.addingTimeInterval(60)),
            secondary: nil)
        let synced = SharedUsageSummary(
            codex: .init(remaining: 13, resetsAt: nil, observedAt: now.addingTimeInterval(1)),
            codexWeekly: .init(remaining: 61, resetsAt: nil, observedAt: now))
        let usage = SharedUsageSummary(codex: .init(remaining: 91, resetsAt: nil, observedAt: now.addingTimeInterval(-10)))
        let pair = CodexWorkspaceQuota(report: report, accountUsage: usage, syncedUsage: synced, now: now)
        XCTAssertEqual(pair.fiveHourOrigin, .session)
        XCTAssertEqual(pair.fiveHour?.remaining, 83)
        XCTAssertNil(pair.fiveHour?.remainingInCurrentWindow(at: now.addingTimeInterval(60)))
        XCTAssertEqual(pair.weeklyOrigin, .synced)
        XCTAssertEqual(CodexWorkspaceQuota(accountUsage: usage, now: now).fiveHourOrigin, .account)
        XCTAssertNil(CodexWorkspaceQuota(now: now).weeklyOrigin)
    }

    func testBreakdownFollowsDatesAndSelectedToolIncludingBridgedNamesakes() throws {
        let day = DateCodec.day(now)
        var record = GitHubCardDailyRecord(date: day, codex: 100, antigravity: 23)
        record.sourceEstimates = ["codex": .init(usd: 0.17, pricedTokens: 80)]
        let calculation = OverviewUsage.calculation(input: .init(), local: [record], others: [
            [.init(date: "2020-01-01", codex: 900), .init(date: day, codex: 11, thirdParty: ["codex":3])],
            [.init(date: day, antigravity: 12)]
        ], now: now)
        let all = UsageTrend(records: calculation.combined, through: now, length: 7)
        let split = calculation.breakdown(for: all)
        XCTAssertEqual(split.device, 123)
        XCTAssertEqual(split.otherDevices, 26)
        XCTAssertEqual(split.device + split.otherDevices, all.total)
        let selected = UsageTrend(records: calculation.combined, through: now, length: 7, filter: "codex")
        XCTAssertEqual(calculation.breakdown(for: selected).otherDevices, 11)
        XCTAssertEqual(selected.estimate.pricedTokens, 80)
        XCTAssertEqual(selected.unpricedTokens, 31)
        let custom = UsageTrend(records: calculation.combined, through: now, length: 7, filter: "bridge:codex")
        XCTAssertEqual(calculation.breakdown(for: custom).device, 0)
        XCTAssertEqual(calculation.breakdown(for: custom).otherDevices, 3)
        XCTAssertEqual(custom.unpricedTokens, 3)
        XCTAssertNil(custom.estimate.usd)
    }
}
