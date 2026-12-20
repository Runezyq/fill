import XCTest
@testable import TokenfieldCore

final class CodexQuotaRecoveryTests: XCTestCase {
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func quota(_ remaining: Double, at: Date? = nil, reset: Date? = nil, minutes: Int = 300) -> CodexQuotaSnapshot {
        .init(reportedAt: at ?? now, limitID: "codex", plan: nil,
              primary: .init(usedPercent: 100 - remaining, durationMinutes: minutes, resetsAt: reset ?? now.addingTimeInterval(3600)), secondary: nil)
    }
    var watch: CodexQuotaRecoveryWatch {
        .init(id: "watch-a", scopeID: "range-a", kind: .primary, durationMinutes: 300, armedAt: now.addingTimeInterval(-60))
    }
    func recovered(_ q: CodexQuotaSnapshot?, scope: String = "range-a", after: Date? = nil) -> CodexQuotaObservation? {
        CodexQuotaRecoveryPolicy.recovered(quota: q, watch: watch, scopeID: scope, reportAfter: after, now: now)
    }
    func testRecoveryCanBeArmedOnlyForAnAvailableLowWindow() {
        XCTAssertTrue(CodexQuotaRecoveryPolicy.canArm(quota: quota(20), kind: .primary, now: now))
        XCTAssertFalse(CodexQuotaRecoveryPolicy.canArm(quota: quota(21), kind: .primary, now: now))
        XCTAssertFalse(CodexQuotaRecoveryPolicy.canArm(quota: quota(10), kind: .secondary, now: now))
        XCTAssertFalse(CodexQuotaRecoveryPolicy.canArm(quota: quota(10, at: now.addingTimeInterval(-301)), kind: .primary, now: now))
    }
    func testNewReportMustReachThirtyPercent() {
        XCTAssertNil(recovered(quota(29)))
        XCTAssertEqual(recovered(quota(30))?.remainingPercent, 30)
        XCTAssertEqual(recovered(quota(100))?.remainingPercent, 100)
    }
    func testResetClockAloneAndOldOrFutureReportsCannotClaimRecovery() {
        XCTAssertNil(recovered(quota(100, reset: now)))
        XCTAssertNil(recovered(quota(100, at: watch.armedAt)))
        XCTAssertNil(recovered(quota(100, at: now.addingTimeInterval(1))))
        XCTAssertNil(recovered(quota(100, at: now.addingTimeInterval(-301))))
    }
    func testNewCycleIsAcceptedOnlyWithNewValidQuota() {
        XCTAssertEqual(recovered(quota(75, reset: now.addingTimeInterval(7200)))?.remainingPercent, 75)
        XCTAssertNil(recovered(nil))
    }
    func testSourceReconfirmationAndWindowLengthMustMatch() {
        XCTAssertNil(recovered(quota(100), scope: "range-b"))
        XCTAssertNil(recovered(quota(100), after: now))
        XCTAssertNil(recovered(quota(100, minutes: 60)))
    }
}
