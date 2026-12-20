import XCTest
@testable import MacQuotaAlertsHarness
@testable import TokenfieldCore

@MainActor
final class QuotaHistoryStoreTests: XCTestCase {
    func testOrdinaryRestartPreservesAnArmedWatchAndSendsExactlyOnce() async throws {
        for loadFirst in [false, true] {
            let f = HistoryFixture(); defer { f.clean() }
            f.observe(18); _ = await f.store.startRecording(); _ = await f.store.armRecovery(kind: .primary)
            let transport = HistoryTransport()
            let second = f.newStore(transport: transport)
            if loadFirst { await second.refresh() }
            second.updateContext(quota: f.quota(18), directory: f.directory, healthy: true)
            await second.refresh(); f.clock.date.addTimeInterval(1)
            second.updateContext(quota: f.quota(45), directory: f.directory, healthy: true)
            await second.refresh(); await second.refresh()
            XCTAssertEqual(transport.accepted.count, 1, "loadFirst=\(loadFirst)")
            XCTAssertNil(second.recoveryWatch)
        }
    }
    func testPausedAccountReconfirmationDoesNotEnableOrReuseTheOldRange() async throws {
        let f = HistoryFixture(); defer { f.clean() }
        f.observe(18); _ = await f.store.startRecording(); let old = f.store.currentScope?.id
        _ = await f.store.stopRecording(); f.clock.date.addTimeInterval(1)
        _ = await f.store.reconfirmSource()
        XCTAssertFalse(f.store.isRecording)
        XCTAssertNotEqual(f.store.currentScope?.id, old)
        f.clock.date.addTimeInterval(1); f.observe(17)
        _ = await f.store.startRecording()
        XCTAssertNil(f.store.currentQuota, "Resume confirmation must wait for a new report, including when low alerts are off")
        let fresh = try XCTUnwrap(f.store.currentScope?.id)
        f.clock.date.addTimeInterval(1); f.observe(16); await f.store.refresh()
        XCTAssertEqual(f.store.observations.filter { $0.scopeID == fresh && $0.kind == .primary }.map(\.remainingPercent), [16])
    }
    func testResumeAlwaysConfirmsANewRangeWithoutReusingPausedAccountData() async throws {
        let f = HistoryFixture(); defer { f.clean() }
        f.observe(18); _ = await f.store.startRecording(); let old = f.store.currentScope?.id
        _ = await f.store.stopRecording(); f.clock.date.addTimeInterval(1); f.observe(17)
        _ = await f.store.startRecording()
        XCTAssertNotEqual(f.store.currentScope?.id, old)
        XCTAssertNil(f.store.currentQuota)
    }
    func testPermissionPromptDoesNotBlockDistinctObservedChanges() async throws {
        let f = HistoryFixture(); defer { f.clean() }
        f.observe(18); _ = await f.store.startRecording()
        f.transport.permission = .notDetermined; f.transport.pausePrompt = true
        let arm = Task { await f.store.armRecovery(kind: .primary) }
        await f.transport.waitForPrompt()
        let recorded = expectation(description: "History writes continue while permission is open")
        let changes = Task {
            for value in [17.0, 16, 15] { f.clock.date.addTimeInterval(1); f.observe(value); await f.store.refresh() }
            recorded.fulfill()
        }
        await fulfillment(of: [recorded], timeout: 1)
        let duringPrompt = f.store.observations.filter { $0.kind == .primary }.map(\.remainingPercent)
        f.transport.resumePrompt(); _ = await arm.value; await changes.value
        XCTAssertEqual(duringPrompt, [18, 17, 16, 15])
    }
    func testLatePrefixCancellationCannotRemoveANewerWatchRequest() async throws {
        let f = HistoryFixture(); defer { f.clean() }
        f.observe(18); _ = await f.store.startRecording(); _ = await f.store.armRecovery(kind: .primary)
        f.transport.pauseCancellation = true
        let cancel = Task { await f.store.cancelRecovery() }
        await f.transport.waitForPausedCancellation(); _ = await cancel.value
        f.clock.date.addTimeInterval(1); f.observe(17); _ = await f.store.armRecovery(kind: .primary)
        f.clock.date.addTimeInterval(1); f.observe(45)
        let early = expectation(description: "A new request must wait for old cleanup"); early.isInverted = true
        let refresh = Task { await f.store.refresh(); early.fulfill() }
        await fulfillment(of: [early], timeout: 0.3)
        f.transport.resumeCancellation(); await refresh.value
        XCTAssertEqual(f.transport.pending.count, 1)
        XCTAssertNotNil(f.store.lastQueuedAt)
    }
    func testTemporaryReadFailureKeepsAnAlreadyAcceptedRecoveryRequest() async throws {
        let f = HistoryFixture(); defer { f.clean() }
        f.observe(18); _ = await f.store.startRecording(); _ = await f.store.armRecovery(kind: .primary)
        f.clock.date.addTimeInterval(1); f.observe(45); await f.store.refresh()
        let accepted = f.transport.pending
        f.store.updateContext(quota: nil, directory: f.directory, healthy: false); await f.store.refresh()
        XCTAssertFalse(accepted.isEmpty)
        XCTAssertEqual(f.transport.pending, accepted)
    }
    func testIdlePausedHistoryExpiresWithoutAMonitorChangeOrRefresh() async throws {
        let f = HistoryFixture(); defer { f.clean() }
        let wake = HistoryWakeup()
        let persistence = RetryHistoryPersistence(url: f.url)
        let store = CodexQuotaHistoryStore(transport: f.transport, persistence: persistence, now: { f.clock.date }, sleep: { await wake.sleep($0) })
        let scheduled = expectation(description: "Retention deadline scheduled")
        wake.onSleep = { scheduled.fulfill() }
        store.updateContext(quota: f.quota(18), directory: f.directory, healthy: true)
        _ = await store.startRecording(); _ = await store.stopRecording()
        await fulfillment(of: [scheduled], timeout: 1)
        guard wake.isSleeping else { return }
        f.clock.date.addTimeInterval(30 * 86400 + 1)
        let expired = expectation(description: "Expiry prunes paused history without refresh")
        await persistence.onNextSave { _ in expired.fulfill() }
        wake.resume()
        await fulfillment(of: [expired], timeout: 1)
        let disk = try JSONDecoder().decode(CodexQuotaHistorySavedState.self, from: Data(contentsOf: f.url))
        XCTAssertTrue(disk.observations.isEmpty)
    }
    func testRetryRepeatsAFailedPauseAndSurvivesRestart() async throws {
        let f = HistoryFixture(); defer { f.clean() }
        let persistence = RetryHistoryPersistence(url: f.url)
        let store = CodexQuotaHistoryStore(transport: f.transport, persistence: persistence, now: { f.clock.date })
        store.updateContext(quota: f.quota(18), directory: f.directory, healthy: true); _ = await store.startRecording()
        await persistence.setFail(true); _ = await store.stopRecording()
        XCTAssertTrue(store.isRecording); XCTAssertNotNil(store.lastIssue)
        await persistence.setFail(false); await store.retryIssue()
        let restored = f.newStore(); await restored.refresh()
        XCTAssertFalse(store.isRecording); XCTAssertFalse(restored.isRecording)
        XCTAssertNil(store.lastIssue)
    }
    func testTemporaryReadFailurePausesAndThenResumesRecoveryOnFreshData() async throws {
        let f = HistoryFixture(); defer { f.clean() }
        f.observe(18); _ = await f.store.startRecording(); _ = await f.store.armRecovery(kind: .primary)
        f.store.updateContext(quota: nil, directory: f.directory, healthy: false)
        await f.store.refresh()
        XCTAssertNotNil(f.store.recoveryWatch)
        f.clock.date.addTimeInterval(1); f.observe(40); await f.store.refresh()
        XCTAssertEqual(f.transport.accepted.count, 1)
        XCTAssertNil(f.store.recoveryWatch)
    }
    func testRecoveryMessageUsesNewestReportAfterAuthorizationAwait() async throws {
        let f = HistoryFixture(); defer { f.clean() }
        f.observe(18); _ = await f.store.startRecording(); _ = await f.store.armRecovery(kind: .primary)
        f.transport.pauseAuthorization = true
        f.clock.date.addTimeInterval(1); f.observe(40)
        await f.transport.waitForAuthorization()
        f.clock.date.addTimeInterval(301); f.observe(45)
        f.transport.resumeAuthorization(); await f.store.refresh()
        XCTAssertEqual(f.transport.accepted.count, 1)
        XCTAssertTrue(f.transport.accepted.first?.body.contains("45%") == true)
        XCTAssertFalse(f.transport.accepted.first?.body.contains("40%") == true)
    }
    func testDefaultOffNeverCreatesHistoryFileOrRequestsPermission() async throws {
        let f = HistoryFixture(); defer { f.clean() }
        f.observe(18); await f.store.refresh()
        XCTAssertFalse(f.store.isRecording)
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.url.path))
        XCTAssertEqual(f.transport.prompts, 0)
        XCTAssertEqual(try Data(contentsOf: f.ledger), Data("ledger-sentinel".utf8))
    }
    func testOptInRecordsFreshWindowsDurablyAndSurvivesRestartWithoutPrompt() async throws {
        let f = HistoryFixture(); defer { f.clean() }
        f.observe(18)
        let enabled = await f.store.startRecording()
        XCTAssertTrue(enabled)
        XCTAssertEqual(f.store.observations.count, 2)
        XCTAssertEqual(f.transport.prompts, 0)
        let other = f.newStore()
        await other.refresh()
        XCTAssertTrue(other.isRecording)
        other.updateContext(quota: f.quota(18), directory: f.directory, healthy: true)
        await other.refresh()
        XCTAssertFalse(other.needsSourceConfirmation)
        XCTAssertEqual(other.observations.count, 2)
        XCTAssertEqual(try Data(contentsOf: f.ledger), Data("ledger-sentinel".utf8))
    }
    func testStoppingRetainsHistoryButStopsRecordingAndRecovery() async throws {
        let f = HistoryFixture(); defer { f.clean() }
        f.observe(18); _ = await f.store.startRecording()
        _ = await f.store.armRecovery(kind: .primary)
        let count = f.store.observations.count
        await f.store.stopRecording()
        f.clock.date.addTimeInterval(60); f.observe(40); await f.store.refresh()
        XCTAssertFalse(f.store.isRecording)
        XCTAssertEqual(f.store.observations.count, count)
        XCTAssertNil(f.store.recoveryWatch)
        XCTAssertTrue(f.transport.accepted.isEmpty)
    }
    func testSourceChangePausesUntilNewScopeAndNewReportWithoutDeletingArchive() async throws {
        let f = HistoryFixture(); defer { f.clean() }
        f.observe(18); _ = await f.store.startRecording()
        let original = try XCTUnwrap(f.store.currentScope?.id)
        f.clock.date.addTimeInterval(1)
        f.store.updateContext(quota: f.quota(15), directory: URL(fileURLWithPath: "/Example/OtherCodex"), healthy: true)
        await f.store.refresh()
        XCTAssertTrue(f.store.needsSourceConfirmation)
        XCTAssertEqual(f.store.observations.count, 2)
        let confirmed = await f.store.reconfirmSource()
        XCTAssertTrue(confirmed)
        XCTAssertNotEqual(f.store.currentScope?.id, original)
        XCTAssertEqual(f.store.scopes.count, 2)
        XCTAssertEqual(f.store.observations.count, 2)
        f.clock.date.addTimeInterval(1)
        f.store.updateContext(quota: f.quota(14), directory: URL(fileURLWithPath: "/Example/OtherCodex"), healthy: true)
        await f.store.refresh()
        XCTAssertEqual(f.store.observations.count, 4)
    }
    func testClearWaitsForNewReportAndLeavesBusinessLedgerAlone() async throws {
        let f = HistoryFixture(); defer { f.clean() }
        f.observe(18); _ = await f.store.startRecording(); _ = await f.store.armRecovery(kind: .primary)
        await f.store.clearHistory(); await f.store.refresh()
        XCTAssertTrue(f.store.observations.isEmpty)
        XCTAssertNil(f.store.recoveryWatch)
        XCTAssertTrue(f.store.isRecording)
        f.clock.date.addTimeInterval(1); f.observe(17); await f.store.refresh()
        XCTAssertEqual(f.store.observations.count, 2)
        XCTAssertEqual(try Data(contentsOf: f.ledger), Data("ledger-sentinel".utf8))
    }
    func testFutureAndOutOfOrderDataCannotPoisonLaterObservation() async throws {
        let f = HistoryFixture(); defer { f.clean() }
        f.observe(18); _ = await f.store.startRecording()
        f.store.updateContext(quota: f.quota(90, at: f.clock.date.addingTimeInterval(60)), directory: f.directory, healthy: true)
        await f.store.refresh()
        f.clock.date.addTimeInterval(2); f.observe(16); await f.store.refresh()
        f.store.updateContext(quota: f.quota(99, at: f.clock.date.addingTimeInterval(-1)), directory: f.directory, healthy: true)
        await f.store.refresh()
        XCTAssertEqual(f.store.observations.filter { $0.kind == .primary }.map(\.remainingPercent), [18, 16])
    }
    func testDeniedNotificationsDoNotDisableHistoryOrCreateAWatch() async throws {
        let f = HistoryFixture(); defer { f.clean() }
        f.transport.permission = .denied
        f.observe(18); _ = await f.store.startRecording()
        let armed = await f.store.armRecovery(kind: .primary)
        XCTAssertFalse(armed)
        XCTAssertTrue(f.store.isRecording)
        XCTAssertNil(f.store.recoveryWatch)
        XCTAssertNotNil(f.store.lastIssue)
        XCTAssertEqual(f.transport.prompts, 0)
    }
    func testConfirmedRecoveryQueuesOnceWithNoPrivateMetadata() async throws {
        let f = HistoryFixture(); defer { f.clean() }
        f.transport.permission = .notDetermined
        f.observe(18); _ = await f.store.startRecording()
        let armed = await f.store.armRecovery(kind: .primary)
        XCTAssertTrue(armed); XCTAssertEqual(f.transport.prompts, 1)
        f.clock.date.addTimeInterval(1); f.observe(29); await f.store.refresh()
        XCTAssertTrue(f.transport.accepted.isEmpty)
        f.clock.date.addTimeInterval(1); f.observe(30); await f.store.refresh(); await f.store.refresh()
        XCTAssertEqual(f.transport.accepted.count, 1)
        XCTAssertNil(f.store.recoveryWatch); XCTAssertNotNil(f.store.lastQueuedAt)
        let request = try XCTUnwrap(f.transport.accepted.first)
        XCTAssertTrue(request.identifier.hasPrefix(CodexQuotaNotificationRequest.recoveryPrefix))
        XCTAssertTrue(request.body.contains("30%"))
        XCTAssertFalse(request.body.contains("Example")); XCTAssertFalse(request.body.contains("/"))
        let restored = f.newStore(); restored.updateContext(quota: f.quota(30), directory: f.directory, healthy: true)
        await restored.refresh()
        XCTAssertNil(restored.recoveryWatch); XCTAssertEqual(f.transport.accepted.count, 1)
    }
    func testDurableIntentBeforeEnqueueAndCrashRecoveryDoesNotRepeat() async throws {
        let f = HistoryFixture(); defer { f.clean() }
        f.observe(18); _ = await f.store.startRecording(); _ = await f.store.armRecovery(kind: .primary)
        f.transport.pause = true
        f.clock.date.addTimeInterval(1); f.observe(40)
        await f.transport.waitForEnqueue()
        let disk = try JSONDecoder().decode(CodexQuotaHistorySavedState.self, from: Data(contentsOf: f.url))
        XCTAssertNotNil(disk.intent)
        let otherTransport = HistoryTransport()
        let other = f.newStore(transport: otherTransport)
        other.updateContext(quota: f.quota(40), directory: f.directory, healthy: true)
        await other.refresh()
        XCTAssertTrue(otherTransport.accepted.isEmpty)
        XCTAssertNil(other.recoveryWatch); XCTAssertNotNil(other.interruptionNotice)
        f.transport.resume(); await f.store.refresh()
    }
    func testFailedIntentWriteNeverEnqueues() async throws {
        let f = HistoryFixture(); defer { f.clean() }
        f.observe(18); _ = await f.store.startRecording(); _ = await f.store.armRecovery(kind: .primary)
        try FileManager.default.removeItem(at: f.url)
        try FileManager.default.removeItem(at: f.historyFolder)
        try Data([1]).write(to: f.historyFolder)
        f.clock.date.addTimeInterval(1); f.observe(40); await f.store.refresh()
        XCTAssertTrue(f.transport.accepted.isEmpty)
        XCTAssertNotNil(f.store.lastIssue)
        XCTAssertNil(f.store.lastQueuedAt)
    }
    func testFailedEnqueueCanRetrySameWatchWithoutDuplicateRequestIDs() async throws {
        let f = HistoryFixture(); defer { f.clean() }
        f.observe(18); _ = await f.store.startRecording(); _ = await f.store.armRecovery(kind: .primary)
        f.transport.fail = true; f.clock.date.addTimeInterval(1); f.observe(40); await f.store.refresh()
        XCTAssertNotNil(f.store.recoveryWatch); XCTAssertNil(f.store.lastQueuedAt)
        f.transport.fail = false; await f.store.refresh(); await f.store.refresh()
        XCTAssertEqual(f.transport.accepted.count, 1)
        XCTAssertEqual(Set(f.transport.attempts.map(\.identifier)).count, 1)
    }
    func testOrdinaryRefreshDoesNotCancelAnInFlightRecovery() async throws {
        let f = HistoryFixture(); defer { f.clean() }
        f.observe(18); _ = await f.store.startRecording(); _ = await f.store.armRecovery(kind: .primary)
        f.transport.pause = true; f.clock.date.addTimeInterval(1); f.observe(40)
        await f.transport.waitForEnqueue()
        let refresh = Task { await f.store.refresh() }
        f.transport.resume(); await refresh.value
        XCTAssertEqual(f.transport.pending.count, 1)
        XCTAssertNotNil(f.store.lastQueuedAt)
    }
    func testCancellingDuringEnqueueCancelsLateAcceptanceAndKeepsOtherAlerts() async throws {
        let f = HistoryFixture(); defer { f.clean() }
        f.transport.pending = ["tokenfield-codex-quota.other", "tokenfield.renewal"]
        f.observe(18); _ = await f.store.startRecording(); _ = await f.store.armRecovery(kind: .primary)
        f.transport.pause = true; f.clock.date.addTimeInterval(1); f.observe(40)
        await f.transport.waitForEnqueue()
        let count = f.transport.cancellations
        let cancel = Task { await f.store.cancelRecovery() }
        await f.transport.waitForCancellation(after: count)
        f.transport.resume(); _ = await cancel.value; await f.store.refresh()
        XCTAssertEqual(f.transport.pending, ["tokenfield-codex-quota.other", "tokenfield.renewal"])
        XCTAssertNil(f.store.recoveryWatch)
        XCTAssertNil(f.store.lastQueuedAt)
    }
    func testSourceSwitchDuringEnqueueCancelsLateAcceptance() async throws {
        let f = HistoryFixture(); defer { f.clean() }
        f.observe(18); _ = await f.store.startRecording(); _ = await f.store.armRecovery(kind: .primary)
        f.transport.pause = true; f.clock.date.addTimeInterval(1); f.observe(40)
        await f.transport.waitForEnqueue()
        let count = f.transport.cancellations
        f.store.updateContext(quota: f.quota(40), directory: URL(fileURLWithPath: "/Example/Other"), healthy: true)
        await f.transport.waitForCancellation(after: count)
        f.transport.resume(); await f.store.refresh()
        XCTAssertTrue(f.transport.pending.isEmpty)
        XCTAssertTrue(f.store.needsSourceConfirmation)
        XCTAssertNil(f.store.recoveryWatch)
    }
    func testStopAndClearDuringEnqueueCancelLateAcceptanceAndPreserveOtherAlerts() async throws {
        for clearing in [false, true] {
            let f = HistoryFixture(); defer { f.clean() }
            f.transport.pending = ["tokenfield-codex-quota.other", "tokenfield.renewal"]
            f.observe(18); _ = await f.store.startRecording(); _ = await f.store.armRecovery(kind: .primary)
            f.transport.pause = true; f.clock.date.addTimeInterval(1); f.observe(40)
            await f.transport.waitForEnqueue()
            let count = f.transport.cancellations
            let operation = Task { clearing ? await f.store.clearHistory() : await f.store.stopRecording() }
            await f.transport.waitForCancellation(after: count)
            f.transport.resume(); _ = await operation.value; await f.store.refresh()
            XCTAssertEqual(f.transport.pending, ["tokenfield-codex-quota.other", "tokenfield.renewal"])
            XCTAssertNil(f.store.recoveryWatch); XCTAssertNil(f.store.lastQueuedAt)
            XCTAssertEqual(f.store.isRecording, clearing)
        }
    }
    func testCorruptFileIsPreservedUntilExplicitRebuildAndThenBackedUp() async throws {
        let f = HistoryFixture(); defer { f.clean() }
        await f.store.refresh()
        try FileManager.default.createDirectory(at: f.historyFolder, withIntermediateDirectories: true)
        let broken = Data("unreadable-history-fixture".utf8)
        try broken.write(to: f.url)
        let other = f.newStore(); other.updateContext(quota: f.quota(18), directory: f.directory, healthy: true)
        await other.refresh()
        XCTAssertTrue(other.hasUnreadableHistory)
        XCTAssertEqual(try Data(contentsOf: f.url), broken)
        let rebuilt = await other.startRecording()
        XCTAssertTrue(rebuilt)
        let backups = try FileManager.default.contentsOfDirectory(at: f.historyFolder, includingPropertiesForKeys: nil)
            .filter { $0.lastPathComponent.hasPrefix("state.json.backup-") }
        XCTAssertEqual(backups.count, 1)
        XCTAssertEqual(try Data(contentsOf: XCTUnwrap(backups.first)), broken)
    }
    func testOversizeHistoryIsRejectedBeforeDecoding() async throws {
        let f = HistoryFixture(); defer { f.clean() }
        await f.store.refresh()
        try FileManager.default.createDirectory(at: f.historyFolder, withIntermediateDirectories: true)
        try Data(repeating: 0, count: 6 * 1024 * 1024 + 1).write(to: f.url)
        let other = f.newStore(); await other.refresh()
        XCTAssertTrue(other.hasUnreadableHistory)
        XCTAssertFalse(other.isRecording)
        XCTAssertTrue(other.observations.isEmpty)
    }
}

@MainActor private final class HistoryClock { var date = Date(timeIntervalSince1970: 1_800_000_000) }
@MainActor private final class HistoryFixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("TokenfieldHistoryTests-" + UUID().uuidString)
    var historyFolder: URL { root.appendingPathComponent("history") }
    var url: URL { historyFolder.appendingPathComponent("state.json") }
    var ledger: URL { root.appendingPathComponent("ledger.json") }
    let directory = URL(fileURLWithPath: "/Example/Codex")
    let clock = HistoryClock(), transport = HistoryTransport()
    lazy var store = newStore()
    init() {
        try! FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try! Data("ledger-sentinel".utf8).write(to: ledger)
    }
    func newStore(transport other: HistoryTransport? = nil, sleep: @escaping (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }) -> CodexQuotaHistoryStore {
        let clock = clock
        return CodexQuotaHistoryStore(transport: other ?? transport, persistence: CodexQuotaHistoryFilePersistence(url: url), now: { clock.date }, sleep: sleep)
    }
    func quota(_ remaining: Double, at: Date? = nil) -> CodexQuotaSnapshot {
        .init(reportedAt: at ?? clock.date, limitID: "codex", plan: nil,
              primary: .init(usedPercent: 100 - remaining, durationMinutes: 300, resetsAt: clock.date.addingTimeInterval(3600)),
              secondary: .init(usedPercent: 50, durationMinutes: 10080, resetsAt: clock.date.addingTimeInterval(86400)))
    }
    func observe(_ remaining: Double) { store.updateContext(quota: quota(remaining), directory: directory, healthy: true) }
    func clean() { try? FileManager.default.removeItem(at: root) }
}

@MainActor private final class HistoryTransport: CodexQuotaAlertTransport {
    var permission = CodexQuotaNotificationPermission.allowed
    var prompts = 0, cancellations = 0
    var fail = false, pause = false
    var pauseAuthorization = false
    var pausePrompt = false, pauseCancellation = false
    private var prompt: CheckedContinuation<Void, Never>?, cancelled: CheckedContinuation<Void, Never>?
    private var promptWaiters: [CheckedContinuation<Void, Never>] = [], pausedCancelWaiters: [CheckedContinuation<Void, Never>] = []
    var accepted: [CodexQuotaNotificationRequest] = [], attempts: [CodexQuotaNotificationRequest] = []
    var pending: Set<String> = []
    private var continuation: CheckedContinuation<Void, Never>?
    private var enqueueWaiters: [CheckedContinuation<Void, Never>] = []
    private var cancelWaiters: [(Int, CheckedContinuation<Void, Never>)] = []
    private var authorizationContinuation: CheckedContinuation<Void, Never>?
    private var authorizationWaiters: [CheckedContinuation<Void, Never>] = []
    func authorization() async -> CodexQuotaNotificationPermission {
        if pauseAuthorization {
            await withCheckedContinuation {
                authorizationContinuation = $0
                authorizationWaiters.forEach { $0.resume() }; authorizationWaiters = []
            }
        }
        return permission
    }
    func requestAuthorization() async throws -> CodexQuotaNotificationPermission {
        prompts += 1
        if pausePrompt { await withCheckedContinuation { prompt = $0; promptWaiters.forEach { $0.resume() }; promptWaiters = [] } }
        permission = .allowed; return permission
    }
    func enqueue(_ request: CodexQuotaNotificationRequest) async throws {
        attempts.append(request)
        if pause { await withCheckedContinuation { continuation = $0; enqueueWaiters.forEach { $0.resume() }; enqueueWaiters = [] } }
        if fail { throw CocoaError(.fileWriteUnknown) }
        pending.insert(request.identifier); accepted.append(request)
    }
    func cancelPending(prefix: String) async {
        if pauseCancellation { await withCheckedContinuation { cancelled = $0; pausedCancelWaiters.forEach { $0.resume() }; pausedCancelWaiters = [] } }
        pending = pending.filter { !$0.hasPrefix(prefix) }; cancellations += 1
        let ready = cancelWaiters.filter { cancellations > $0.0 }; cancelWaiters.removeAll { cancellations > $0.0 }
        ready.forEach { $0.1.resume() }
    }
    func cancelPending(identifier: String) async { pending.remove(identifier) }
    func waitForEnqueue() async { if continuation != nil { return }; await withCheckedContinuation { enqueueWaiters.append($0) } }
    func waitForCancellation(after value: Int) async { if cancellations > value { return }; await withCheckedContinuation { cancelWaiters.append((value, $0)) } }
    func resume() { pause = false; continuation?.resume(); continuation = nil }
    func waitForAuthorization() async { if authorizationContinuation != nil { return }; await withCheckedContinuation { authorizationWaiters.append($0) } }
    func resumeAuthorization() { pauseAuthorization = false; authorizationContinuation?.resume(); authorizationContinuation = nil }
    func waitForPrompt() async { if prompt != nil { return }; await withCheckedContinuation { promptWaiters.append($0) } }
    func resumePrompt() { pausePrompt = false; prompt?.resume(); prompt = nil }
    func waitForPausedCancellation() async { if cancelled != nil { return }; await withCheckedContinuation { pausedCancelWaiters.append($0) } }
    func resumeCancellation() { pauseCancellation = false; cancelled?.resume(); cancelled = nil }
}

private actor RetryHistoryPersistence: CodexQuotaHistoryPersistence {
    let file: CodexQuotaHistoryFilePersistence
    var fail = false
    var observer: (@Sendable (Data) -> Void)?
    init(url: URL) { file = .init(url: url) }
    func setFail(_ value: Bool) { fail = value }
    func onNextSave(_ callback: @escaping @Sendable (Data) -> Void) { observer = callback }
    func load() async throws -> Data? { try await file.load() }
    func save(_ data: Data, backupExisting: Bool) async throws {
        if fail { throw CocoaError(.fileWriteUnknown) }
        try await file.save(data, backupExisting: backupExisting)
        let callback = observer; observer = nil; callback?(data)
    }
}
@MainActor private final class HistoryWakeup {
    private var continuation: CheckedContinuation<Void, Never>?
    private var waiters: [CheckedContinuation<Void, Never>] = []
    var onSleep: (() -> Void)?
    var isSleeping: Bool { continuation != nil }
    func sleep(_ seconds: TimeInterval) async {
        await withCheckedContinuation { continuation = $0; waiters.forEach { $0.resume() }; waiters = []; onSleep?() }
    }
    func waitUntilSleeping() async { if continuation != nil { return }; await withCheckedContinuation { waiters.append($0) } }
    func resume() { continuation?.resume(); continuation = nil }
}
