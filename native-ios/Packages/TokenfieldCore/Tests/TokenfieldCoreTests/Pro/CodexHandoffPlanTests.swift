import XCTest
@testable import TokenfieldCore

final class CodexHandoffPlanTests: XCTestCase {
    let sessionID = "8e586aed-af1d-40bb-b981-468b66026078"
    let now = Date(timeIntervalSince1970: 1_800_000_000)

    private func session(_ event: String? = nil, provider: String = "openai", id: String? = nil,
                         prior: String? = nil) -> CodexSessionSnapshot {
        var log = CodexTelemetryAccumulator(fileID: "fixture")
        func append(_ payload: String, offset: Double, type: String = "event_msg") {
            let time = now.addingTimeInterval(offset).ISO8601Format()
            log.consume(line: Data("{\"timestamp\":\"\(time)\",\"type\":\"\(type)\",\"payload\":{\(payload)}}".utf8))
        }
        append("\"id\":\"\(id ?? sessionID)\",\"cwd\":\"/tmp/work\",\"model_provider\":\"\(provider)\"", offset: -10, type: "session_meta")
        append(#""type":"task_started","turn_id":"a""#, offset: -9)
        if let prior { append(prior, offset: 1) }
        if let event { append(event, offset: 2) }
        return log.snapshot()
    }

    private func account(_ id: String, five: Double = 50, week: Double = 60,
                         age: Double = 0, remote: Bool = false, live: Bool = true) -> ManagedAccountProfile {
        func reading(_ value: Double) -> AccountWindowSnapshot {
            .init(remainingPercent: value, resetsAt: now.addingTimeInterval(600),
                  observedAt: now.addingTimeInterval(3 - age), source: live ? .live : .inferred)
        }
        return .init(id: id, provider: .codex, alias: id, usedElsewhere: remote, hasVaultSnapshot: true,
                     pools: [.init(id: "codex", fiveHour: reading(five), weekly: reading(week))])
    }

    func testOnlyStructuredInterruptionOnOriginalTurn() throws {
        let plan = try XCTUnwrap(CodexHandoffPlan(session: session(), active: "a", backups: ["b"], now: now))
        let failure = #""type":"error","codex_error_info":"usage_limit_exceeded","turn_id":"a""#
        let date = now.addingTimeInterval(5)
        XCTAssertNotNil(plan.interruption(session(failure), at: date))
        XCTAssertNotNil(plan.interruption(session(#""type":"turn_failed","error":{"codexErrorInfo":"usageLimitExceeded"}"#), at: date))
        XCTAssertNil(plan.interruption(session(#""type":"error","message":"usage_limit_exceeded""#), at: date))
        XCTAssertNil(plan.interruption(session(failure + #","willRetry":true"#), at: date))
        XCTAssertNil(plan.interruption(session(failure.replacingOccurrences(of: #""a""#, with: #""b""#)), at: date))
        XCTAssertNil(plan.interruption(session(#""type":"turn_aborted""#, prior: failure), at: date))
        XCTAssertNil(plan.interruption(session(#""type":"turn_started","turn_id":"b""#, prior: failure), at: date))
        XCTAssertNil(plan.interruption(session(failure), at: date.addingTimeInterval(600)))
        XCTAssertNil(CodexHandoffPlan(session: session(provider: "relay"), active: "a", backups: ["b"], now: now))
        XCTAssertNil(CodexHandoffPlan(session: session(id: "not-uuid"), active: "a", backups: ["b"], now: now))
        XCTAssertNil(CodexHandoffPlan(session: session(), active: "a", backups: ["a"], now: now))
    }

    func testMustRefreshAndSelectOnlyFreshConsentingBackup() throws {
        let backups = ["zero-week", "zero-five", "stale", "used", "est", "usable", "also-ok"]
        let plan = try XCTUnwrap(CodexHandoffPlan(session: session(), active: "a", backups: backups, now: now))
        let stopped = session(#""type":"error","code":"usage_limit_reached""#)
        let source = account("a", five: 0)
        let accounts = [source, account("zero-week", week: 0), account("zero-five", five: 0),
                        account("stale", age: 5), account("used", remote: true), account("est", live: false),
                        account("unselected")]
        func step(_ extra: [ManagedAccountProfile], active: String = "a", busy: Bool = false,
                  refreshed: Bool = true) -> CodexHandoffPlan.Step {
            plan.next(session: stopped, active: active, profiles: accounts + extra, busy: busy,
                      refreshedAfterInterruption: refreshed, now: now.addingTimeInterval(5))
        }
        XCTAssertEqual(step([], refreshed: false), .refreshQuota)
        XCTAssertEqual(step([]), .noCapacity)
        XCTAssertEqual(step([account("usable")], active: "changed"), .stop)
        XCTAssertEqual(step([account("usable")], busy: true), .busy)
        XCTAssertEqual(step([account("also-ok"), account("usable")]), .switchTo("usable"))
        XCTAssertEqual(plan.next(session: stopped, active: "a", profiles: [account("a"), account("usable")],
                                 busy: false, refreshedAfterInterruption: true, now: now.addingTimeInterval(5)), .stop)
    }
}
