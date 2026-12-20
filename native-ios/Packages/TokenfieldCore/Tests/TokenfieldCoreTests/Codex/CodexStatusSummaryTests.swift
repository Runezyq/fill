import XCTest
@testable import TokenfieldCore

final class CodexStatusSummaryTests: XCTestCase {
    func testHomeAndMenuDescribeWaitingAndQuietWithoutInventingIdle() {
        let quiet = CodexStatusSummary.make(snapshot: snapshot(sessions: [session("task_started", secondsAgo: 100)]), connected: true, now: now)
        XCTAssertEqual(quiet.taskDescription, "暂无新活动")
        var log = CodexTelemetryAccumulator(fileID: "wait")
        let stamp = now.ISO8601Format()
        log.consume(line: Data("{\"type\":\"response_item\",\"timestamp\":\"\(stamp)\",\"payload\":{\"type\":\"function_call\",\"name\":\"request_user_input\",\"call_id\":\"q\"}}".utf8))
        let waiting = CodexStatusSummary.make(snapshot: snapshot(sessions: [log.snapshot()]), connected: true, now: now)
        XCTAssertEqual(waiting.taskDescription, "等待回复")
        XCTAssertEqual(waiting.activeTaskState?.phase, .waitingForInput)
        XCTAssertEqual(waiting.activeTaskState?.taskCount, 1)
    }
    let now = Date(timeIntervalSince1970: 1_800_000_000)
    func snapshot(remaining: Double = 70, secondary: Double? = 20, age: Double = 0, expired: Bool = false,
                  sessions: [CodexSessionSnapshot] = []) -> CodexMonitorSnapshot {
        let reset = now.addingTimeInterval(expired ? -1 : 3600)
        let quota = CodexQuotaSnapshot(reportedAt: now.addingTimeInterval(-age), limitID: "codex", plan: nil,
            primary: .init(usedPercent: 100 - remaining, durationMinutes: 300, resetsAt: reset),
            secondary: secondary.map { .init(usedPercent: 100 - $0, durationMinutes: 10080, resetsAt: reset) })
        return .init(sessions: sessions, quota: quota, scannedAt: now, warnings: 0, bytesRead: 0)
    }
    func session(_ event: String, secondsAgo: Double = 0) -> CodexSessionSnapshot {
        var accumulator = CodexTelemetryAccumulator(fileID: UUID().uuidString)
        let stamp = now.addingTimeInterval(-secondsAgo).ISO8601Format()
        let line = "{\"type\":\"event_msg\",\"timestamp\":\"\(stamp)\",\"payload\":{\"type\":\"\(event)\"}}"
        accumulator.consume(line: Data(line.utf8))
        return accumulator.snapshot()
    }
    func testUsesLowerValidQuotaWindow() {
        let value = CodexStatusSummary.make(snapshot: snapshot(), connected: true, now: now)
        XCTAssertEqual(value.remainingPercent, 20)
        XCTAssertEqual(value.windowMinutes, 10080)
    }
    func testProjectsFiveHourAndWeeklySeparatelyEvenWhenReportedInReverseOrder() {
        let original = snapshot()
        let quota = CodexQuotaSnapshot(reportedAt: now, limitID: "codex", plan: nil,
            primary: original.quota?.secondary, secondary: original.quota?.primary)
        let value = CodexStatusSummary.make(snapshot: .init(sessions: [], quota: quota, scannedAt: now, warnings: 0, bytesRead: 0), connected: true, now: now)
        XCTAssertTrue(value.hasFiveHourWindow)
        XCTAssertEqual(value.fiveHour?.observation.remaining, 70)
        XCTAssertEqual(value.weekly?.observation.remaining, 20)
    }
    func testAnotherDurationIsNotRelabeledAsFiveHoursOrWeek() {
        let quota = CodexQuotaSnapshot(reportedAt: now, limitID: "codex", plan: nil,
            primary: .init(usedPercent: 30, durationMinutes: 60, resetsAt: now.addingTimeInterval(500)), secondary: nil)
        let value = CodexStatusSummary.make(snapshot: .init(sessions: [], quota: quota, scannedAt: now, warnings: 0, bytesRead: 0), connected: true, now: now)
        XCTAssertFalse(value.hasFiveHourWindow); XCTAssertNil(value.fiveHour); XCTAssertNil(value.weekly)
    }
    func testIndependentRingsExpireWithoutTurningUnknownIntoZero() {
        let value = CodexStatusSummary.make(snapshot: snapshot(age: 301), connected: true, now: now)
        XCTAssertTrue(value.hasFiveHourWindow)
        XCTAssertEqual(value.fiveHour?.isCurrent, false)
        XCTAssertEqual(value.weekly?.isCurrent, false)
        let quota = CodexQuotaSnapshot(reportedAt: now, limitID: "codex", plan: nil,
            primary: .init(usedPercent: 100, durationMinutes: 300, resetsAt: now),
            secondary: .init(usedPercent: 40, durationMinutes: 10080, resetsAt: now.addingTimeInterval(60)))
        let partial = CodexStatusSummary.make(snapshot: .init(sessions: [], quota: quota, scannedAt: now, warnings: 0, bytesRead: 0), connected: true, now: now)
        XCTAssertEqual(partial.fiveHour?.isCurrent, false)
        XCTAssertEqual(partial.weekly?.observation.remaining, 60)
    }

    func testAccountReadingsWorkWithoutAnySessionAndAllowUnknownResetTime() {
        let account = SharedUsageSummary(codex: .init(remaining: 100, resetsAt: nil, observedAt: now),
                                         codexWeekly: .init(remaining: 42, resetsAt: nil, observedAt: now))
        let value = CodexStatusSummary.make(snapshot: nil, connected: false, accountUsage: account, now: now)
        XCTAssertEqual(value.fiveHour?.observation.remaining, 100)
        XCTAssertEqual(value.fiveHour?.isCurrent, true)
        XCTAssertEqual(value.weekly?.source, .account)
        XCTAssertEqual(value.remainingPercent, 42)
        XCTAssertEqual(value.phase, .unknown)
    }

    func testAccountAndLogAreComparedPerWindowAndExpiredValuesStayHistorical() {
        let account = SharedUsageSummary(codex: .init(remaining: 91, resetsAt: nil, observedAt: now),
            codexWeekly: .init(remaining: 1, resetsAt: now, observedAt: now))
        let value = CodexStatusSummary.make(snapshot: snapshot(age: 45), connected: true,
                                            accountUsage: account, now: now)
        XCTAssertEqual(value.fiveHour?.observation.remaining, 91)
        XCTAssertEqual(value.weekly?.source, .sessionLog)
        let later = CodexStatusSummary.make(snapshot: nil, connected: false, accountUsage: account,
                                            now: now.addingTimeInterval(301))
        XCTAssertNil(later.remainingPercent)
        XCTAssertEqual(later.fiveHour?.isCurrent, false)
        XCTAssertEqual(later.weekly?.isCurrent, false)
    }
    func testExplicitWaitingNeedsAttentionAheadOfOtherRunningSessions() {
        var log = CodexTelemetryAccumulator(fileID: "waiting")
        let stamp = now.ISO8601Format()
        for payload in [#"{"type":"task_started"}"#, #"{"type":"request_permissions","call_id":"permission"}"#] {
            let type = payload.contains("call_id") ? "function_call" : "event_msg"
            let actual = type == "function_call" ? #"{"type":"function_call","name":"functions.request_permissions","call_id":"permission"}"# : payload
            log.consume(line: Data("{\"type\":\"\(type == "event_msg" ? "event_msg" : "response_item")\",\"timestamp\":\"\(stamp)\",\"payload\":\(actual)}".utf8))
        }
        var input = CodexTelemetryAccumulator(fileID: "input")
        input.consume(line: Data("{\"type\":\"response_item\",\"timestamp\":\"\(stamp)\",\"payload\":{\"type\":\"function_call\",\"name\":\"request_user_input\",\"call_id\":\"q\"}}".utf8))
        let value = CodexStatusSummary.make(snapshot: snapshot(sessions: [session("task_started"), input.snapshot(), log.snapshot()]), connected: true, now: now)
        XCTAssertEqual(value.phase, .waitingForApproval)
        XCTAssertEqual(value.activeTasks, 3)
        XCTAssertEqual(value.activeTaskState?.phase, .waitingForApproval)
        XCTAssertEqual(value.activeTaskState?.taskCount, 3)
    }
    func testStaleExpiredFutureAndDisconnectedNeverShowFakePercentage() {
        XCTAssertNil(CodexStatusSummary.make(snapshot: snapshot(age: 301), connected: true, now: now).remainingPercent)
        XCTAssertNil(CodexStatusSummary.make(snapshot: snapshot(expired: true), connected: true, now: now).remainingPercent)
        XCTAssertNil(CodexStatusSummary.make(snapshot: snapshot(age: -1), connected: true, now: now).remainingPercent)
        XCTAssertNil(CodexStatusSummary.make(snapshot: snapshot(), connected: false, now: now).remainingPercent)
    }
    func testRunningTaskShowsActivityEvenWithoutQuota() {
        let data = CodexMonitorSnapshot(sessions: [session("task_started")], quota: nil, scannedAt: now, warnings: 0, bytesRead: 0)
        let value = CodexStatusSummary.make(snapshot: data, connected: true, now: now)
        XCTAssertNil(value.remainingPercent)
        XCTAssertEqual(value.phase, .running)
        XCTAssertEqual(value.activeTasks, 1)
    }
    func testQuietIsNotCompleteAndExplicitCompleteIsComplete() {
        let quiet = CodexStatusSummary.make(snapshot: snapshot(sessions: [session("task_started", secondsAgo: 91)]), connected: true, now: now)
        XCTAssertEqual(quiet.phase, .quiet)
        let completed = CodexStatusSummary.make(snapshot: snapshot(sessions: [session("task_complete")]), connected: true, now: now)
        XCTAssertEqual(completed.phase, .completed)
    }
    func testActiveTaskWinsOverAnotherRecentCompletedTask() {
        let value = CodexStatusSummary.make(snapshot: snapshot(sessions: [session("task_complete"), session("task_started", secondsAgo: 10)]), connected: true, now: now)
        XCTAssertEqual(value.phase, .running)
        XCTAssertEqual(value.activeTasks, 1)
    }

    func testSystemActivityPayloadOnlyContainsPhaseAndCountAndIgnoresQuotaRefresh() throws {
        let sessions = [session("task_started"), session("task_started"), session("task_complete")]
        let source = snapshot(sessions: sessions)
        let initial = CodexStatusSummary.make(snapshot: source, connected: true, now: now)
        let refreshed = CodexStatusSummary.make(snapshot: source, connected: true,
            accountUsage: .init(codex: .init(remaining: 61, resetsAt: nil, observedAt: now)), now: now)
        let activity = try XCTUnwrap(initial.activeTaskState)
        XCTAssertNotEqual(initial.fiveHour, refreshed.fiveHour)
        XCTAssertEqual(activity, refreshed.activeTaskState)
        XCTAssertEqual(activity.phase, .running)
        XCTAssertEqual(activity.taskCount, 2)
        let payload = try JSONEncoder().encode(activity)
        let fields = try XCTUnwrap(JSONSerialization.jsonObject(with: payload) as? [String: Any])
        XCTAssertEqual(Set(fields.keys), Set(["phase", "taskCount"]))
        XCTAssertEqual(try JSONDecoder().decode(CodexStatusSummary.ActiveTaskState.self, from: payload), activity)
    }

    func testSystemActivityIsAbsentForInactiveTasksAndUnhealthyLogs() {
        let ineligible = [session("task_complete"), session("turn_aborted"), session("task_started", secondsAgo: 91),
                          session("task_started", secondsAgo: -1)]
        XCTAssertNil(CodexStatusSummary.make(snapshot: snapshot(sessions: ineligible), connected: true, now: now).activeTaskState)
        XCTAssertNil(CodexStatusSummary.make(snapshot: snapshot(sessions: [session("task_started")]), connected: false, now: now).activeTaskState)
        XCTAssertNil(CodexStatusSummary.make(snapshot: nil, connected: true, now: now).activeTaskState)
    }
}
