import XCTest
@testable import TokenfieldCore
@testable import MacQuotaAlertsHarness

@MainActor
final class QuotaAutoResumeStoreTests: XCTestCase {
    func testStartupWithUsableQuotaAndOutOfOrderBlockNeverDispatch() throws {
        let f = try Fixture()
        f.observe(50, 80, observed: 10)
        f.observe(0, 0, observed: 5)
        f.observe(50, 80, observed: 11)
        XCTAssertEqual(f.jobs.count, 0)
    }

    func testBothWindowsMustActuallyRecoverAndTheCycleSendsExactlyOnce() throws {
        let f = try Fixture()
        f.observe(0, 0, observed: 0, fiveReset: 180, weekReset: 90)
        f.observe(0, 80, observed: 90, fiveReset: 180)
        XCTAssertEqual(f.jobs.count, 0)
        f.observe(50, 80, observed: 120)
        XCTAssertEqual(f.jobs.count, 0)
        f.observe(60, nil, observed: 180)
        XCTAssertEqual(f.jobs.count, 0)
        f.observe(60, 80, observed: 181)
        let first = try XCTUnwrap(f.jobs.first)
        XCTAssertEqual(first.provider, .codex)
        XCTAssertEqual(first.target.sessionID, "session-a")
        XCTAssertEqual(first.prompt, "继续任务")
        f.observe(60, 80, observed: 182)
        XCTAssertEqual(f.jobs.map(\.id), [first.id])

        f.reopen()
        f.observe(0, 0, observed: 183, fiveReset: 180, weekReset: 90, session: "session-b")
        f.observe(61, 81, observed: 184)
        XCTAssertEqual(f.jobs.map(\.id), [first.id])
        f.observe(0, 80, observed: 185, fiveReset: 250, weekReset: 30_000, session: "session-b")
        f.observe(80, 80, observed: 251, fiveReset: 650, weekReset: 30_000)
        XCTAssertEqual(f.jobs.count, 2)
        XCTAssertEqual(f.jobs.last?.target.sessionID, "session-b")
    }

    func testMissingDeadlineOnlyAllowsARealNewReadingAndDisabledProviderCannotArm() throws {
        let f = try Fixture()
        f.observe(40, 0, observed: 0, weekReset: nil)
        f.observe(50, 0, observed: 60, weekReset: nil)
        XCTAssertEqual(f.jobs.count, 0)
        f.observe(55, 30, observed: 61, weekReset: nil)
        XCTAssertEqual(f.jobs.count, 1)
        f.store.setSelected(false, for: .codex)
        XCTAssertEqual(f.jobs.first?.disposition, .cancelled)
        f.observe(0, 30, observed: 80, fiveReset: 180)
        f.store.setSelected(true, for: .codex)
        f.observe(80, 30, observed: 181)
        XCTAssertEqual(f.jobs.count, 1)
    }

    func testStaleAndCrossSourceReadingsDoNotDispatch() throws {
        let f = try Fixture()
        f.observe(50, 0, observed: 0, weekReset: 100)
        f.now = f.base.addingTimeInterval(1_000)
        f.observe(50, 50, observed: 102, advanceClock: false)
        XCTAssertTrue(f.jobs.isEmpty)
        f.store.setSource("other-source", for: .codex)
        f.observe(50, 50, observed: 1_001, scope: "other-source")
        XCTAssertTrue(f.jobs.isEmpty)
    }

    func testFallbackOnlyWithAwakeDisplayAndSharedClaim() throws {
        let f = try Fixture()
        f.observe(0, 50, observed: 0, fiveReset: 60)
        f.observe(50, 50, observed: 61)
        let job = try XCTUnwrap(f.jobs.first)
        f.now = f.base.addingTimeInterval(80)
        f.store.refreshStatus()
        XCTAssertTrue(f.manual.isEmpty)
        f.awake = true
        f.store.refreshStatus()
        f.store.refreshStatus()
        XCTAssertEqual(f.manual.map(\.id), [job.id])
        XCTAssertEqual(f.jobs.first?.disposition, .manual)
        let claim = f.directory.appendingPathComponent("auto-resume-claims/" + job.id.uuidString.lowercased())
        XCTAssertTrue(FileManager.default.fileExists(atPath: claim.path))
    }

    func testFreshDaemonStatusAndReceiptSuppressManualFallback() throws {
        let f = try Fixture()
        f.observe(0, 50, observed: 0, fiveReset: 60)
        f.observe(50, 50, observed: 61)
        let job = try XCTUnwrap(f.jobs.first)
        f.awake = true
        for (now, state, expected) in [(80.0, "running", QuotaAutoResumeStore.Execution.running), (100, "succeeded", .succeeded)] {
            f.now = f.base.addingTimeInterval(now)
            let timestamp = f.now.timeIntervalSince1970
            try Data("""
                {"version":1,"heartbeat":\(timestamp),"jobs":{"\(job.id.uuidString.lowercased())":{"state":"\(state)","updatedAt":\(timestamp)}}}
                """.utf8).write(to: f.directory.appendingPathComponent("auto-resume-status.json"), options: .atomic)
            f.store.refreshStatus()
            XCTAssertTrue(f.store.isHelperRunning)
            XCTAssertEqual(f.store.lastExecutions[.codex], expected)
        }
        XCTAssertTrue(f.manual.isEmpty)
    }

    func testHandoffQueueRequiresRecentWorkerScopePinAndOriginalReceipt() throws {
        let f = try Fixture()
        let session = UUID().uuidString.lowercased()
        var log = CodexTelemetryAccumulator(fileID: "queue-test")
        let time = f.base.ISO8601Format()
        log.consume(line: Data("""
        {"timestamp":"\(time)","type":"session_meta","payload":{"id":"\(session)","model_provider":"openai","cwd":"/tmp/test"}}
        """.utf8))
        log.consume(line: Data("""
        {"timestamp":"\(time)","type":"event_msg","payload":{"type":"task_started","turn_id":"t1"}}
        """.utf8))
        let plan = try XCTUnwrap(CodexHandoffPlan(session: log.snapshot(), active: "aa00aa00",
                                                backups: ["ab10ab10"], now: f.base))
        let request = UUID()
        func status(_ age: Double, result: Bool = false) throws {
            let jobs = result ? #""\#(request.uuidString.lowercased())":{"state":"succeeded","updatedAt":1800000000}"# : ""
            try Data("""
            {"version":1,"handoffVersion":1,"heartbeat":\(f.now.timeIntervalSince1970-age),"jobs":{\(jobs)}}
            """.utf8).write(to: f.directory.appendingPathComponent("auto-resume-status.json"), options: .atomic)
            f.store.refreshStatus()
        }
        try status(60)
        XCTAssertFalse(f.store.canQueueHandoff)
        try status(0)
        XCTAssertTrue(f.store.canQueueHandoff)
        XCTAssertFalse(f.store.enqueueHandoff(plan, receipt: request, account: "ab10ab10"))
        f.store.holdCodexRecovery(true)
        XCTAssertFalse(f.store.enqueueHandoff(plan, receipt: request, account: "cc22cc22"))
        XCTAssertTrue(f.store.enqueueHandoff(plan, receipt: request, account: "ab10ab10"))
        f.store.holdCodexRecovery(false)
        XCTAssertEqual(f.jobs.count, 1)
        let job = try XCTUnwrap(f.jobs.first)
        XCTAssertEqual(job.target.sessionID, session)
        XCTAssertEqual(job.target.workingDirectory, "/tmp/test")
        XCTAssertEqual(job.handoffAccount, "ab10ab10")
        XCTAssertEqual(job.id, request)
        XCTAssertEqual(job.expiresAt.timeIntervalSince(job.createdAt), 30)
        XCTAssertFalse(f.store.canQueueHandoff)
        try status(0, result: true)
        XCTAssertEqual(f.store.handoffExecution, .succeeded)
        f.store.holdCodexRecovery(true)
        XCTAssertFalse(f.store.enqueueHandoff(plan, receipt: request, account: "ab10ab10"))
        XCTAssertEqual(f.jobs.count, 1)
    }

    func testNoManualFallbackWhenWorkerDisappearsDuringGuidedTransfer() throws {
        let f = try Fixture()
        f.store.setSource("agy", for: .antigravity)
        try Data("""
        {"version":1,"handoffVersion":1,"heartbeat":1800000000,"jobs":{}}
        """.utf8).write(to: f.directory.appendingPathComponent("auto-resume-status.json"), options: .atomic)
        f.store.refreshStatus()
        let request = UUID()
        f.store.holdGuidedResume(true)
        XCTAssertTrue(f.store.enqueueGuided(session: UUID().uuidString.lowercased(), directory: "/tmp",
                                           pool: "test", receipt: request, account: "aa00aa00"))
        f.awake = true
        f.now = f.base.addingTimeInterval(45)
        f.store.refreshStatus()
        XCTAssertTrue(f.manual.isEmpty)
        XCTAssertEqual(f.jobs.first?.id, request)
    }

    @MainActor
    private final class Fixture {
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        let defaults = UserDefaults(suiteName: "auto-resume-tests-" + UUID().uuidString)!
        var now = Date(timeIntervalSince1970: 1_800_000_000)
        var awake = false
        var manual: [QuotaAutoResumeStore.Job] = []
        var store: QuotaAutoResumeStore!

        init() throws {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            reopen()
            store.setEnabled(true)
            store.setSelected(true, for: .codex)
            store.prompt = "继续任务"
        }

        deinit { try? FileManager.default.removeItem(at: directory) }

        func reopen() {
            store = QuotaAutoResumeStore(directory: directory, defaults: defaults, now: { [unowned self] in now },
                                         isDisplayAwake: { [unowned self] in awake },
                                         onManualPrompt: { [unowned self] in manual.append($0) })
            store.setSource("codex-source", for: .codex)
        }

        var jobs: [QuotaAutoResumeStore.Job] {
            struct Queue: Decodable { let jobs: [QuotaAutoResumeStore.Job] }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .secondsSince1970
            let path = directory.appendingPathComponent("auto-resume-queue.json")
            return (try? decoder.decode(Queue.self, from: Data(contentsOf: path)).jobs) ?? []
        }

        func observe(_ five: Double?, _ week: Double?, observed: TimeInterval, fiveReset: TimeInterval? = 3_600,
                     weekReset: TimeInterval? = 30_000, session: String = "session-a", scope: String = "codex-source",
                     advanceClock: Bool = true) {
            let measured = base.addingTimeInterval(observed)
            if advanceClock { now = max(now, measured) }
            let readings = QuotaUsabilityResolver.Readings(
                fiveHour: five.map { .init(remaining: $0, resetsAt: fiveReset.map(base.addingTimeInterval), observedAt: measured) },
                weekly: week.map { .init(remaining: $0, resetsAt: weekReset.map(base.addingTimeInterval), observedAt: measured) }
            )
            store.observe(.codex, scope: scope, readings: readings, target: .init(sessionID: session, workingDirectory: "/tmp"))
        }
    }
}
