import XCTest
@testable import MacQuotaAlertsHarness
@testable import FillCore

@MainActor
final class QuotaResetReminderStoreTests: XCTestCase {
    func testOffDoesNotRequestPermissionAndUsableWindowsDoNotScheduleRoutineResets() async {
        let f = Fixture()
        f.transport.permission = .notDetermined
        f.observe(primary: 3_600, secondary: 86_400, primaryUsed: 25, secondaryUsed: 40)
        await f.store.refresh()
        XCTAssertEqual(f.transport.permissionRequests, 0)
        XCTAssertTrue(f.transport.pending.isEmpty)

        await f.store.setEnabled(true)
        XCTAssertEqual(f.transport.permissionRequests, 1)
        // Strict contract: when Codex is usable (neither window exhausted), never schedule routine 5h/7d reset notifications.
        XCTAssertTrue(f.transport.pending.isEmpty)
    }

    func testBlockedWindowsScheduleSingleFixedIDRecoveryAndRescheduleReplacesInPlace() async {
        let f = Fixture()
        f.observe(primary: 3_600, secondary: 7_200, primaryUsed: 100, secondaryUsed: 40)
        await f.store.setEnabled(true)
        XCTAssertEqual(f.transport.enqueued.count, 1)
        XCTAssertEqual(f.transport.pending.keys.sorted(), [CodexQuotaResetReminderStore.recoveryIdentifier])
        let request = f.transport.pending.values.first
        XCTAssertEqual(request?.destination, "codex-quota")
        XCTAssertEqual(request.flatMap { CodexQuotaNotificationRequest.route(for: $0.identifier) }, "codex-quota")
        XCTAssertEqual(request?.deliveryDate, f.base.addingTimeInterval(3_600))
        XCTAssertEqual(request?.title, "Codex 额度预计恢复可用")

        // Shifted reset overwrites the exact same fixed identifier without stacking duplicates.
        f.now = f.base.addingTimeInterval(20)
        f.observe(primary: 5_400, secondary: 7_200, primaryUsed: 100, secondaryUsed: 40)
        await f.store.refresh()
        XCTAssertEqual(f.transport.pending.count, 1)
        XCTAssertEqual(f.transport.pending.keys.sorted(), [CodexQuotaResetReminderStore.recoveryIdentifier])
        XCTAssertEqual(f.transport.pending.values.first?.deliveryDate, f.base.addingTimeInterval(5_400))
    }

    func testRecoveryUsesOnlyOneSecondForCalendarPrecision() async {
        XCTAssertEqual(CodexQuotaResetReminderStore.defaultRecoveryGraceSeconds, 1)
        let f = Fixture(graceSeconds: CodexQuotaResetReminderStore.defaultRecoveryGraceSeconds)
        f.observe(primary: 3_600, secondary: 86_400, primaryUsed: 0, secondaryUsed: 100)
        await f.store.setEnabled(true)
        XCTAssertEqual(f.transport.pending.count, 1)
        XCTAssertEqual(
            f.transport.pending.values.first?.deliveryDate,
            f.base.addingTimeInterval(86_400 + CodexQuotaResetReminderStore.defaultRecoveryGraceSeconds)
        )
    }

    func testWeeklyExhaustedWithExpiredFiveHourStillSchedulesWeeklyRecovery() async {
        let f = Fixture()
        // 5h window expired (nil), weekly window is 100% used with future reset.
        f.observe(primary: nil, secondary: 172_800, primaryUsed: 0, secondaryUsed: 100)
        await f.store.setEnabled(true)
        XCTAssertEqual(f.transport.pending.count, 1)
        XCTAssertEqual(f.transport.pending.values.first?.deliveryDate, f.base.addingTimeInterval(172_800))
        XCTAssertEqual(f.transport.pending.values.first?.title, "Codex 额度预计恢复可用")
    }

    func testStaleWeeklyExhaustedReportStillReconcilesAndCancelsLegacyFiveHourNotification() async {
        let f = Fixture()
        // Seed a legacy pending 5h notification in the system notification center before migration.
        let legacyID = CodexQuotaNotificationRequest.resetPrefix + "1800003600.主要"
        f.transport.pending[legacyID] = CodexQuotaNotificationRequest(
            identifier: legacyID,
            title: "Codex 主要额度窗口预计重置",
            body: "legacy",
            deliveryDate: f.base.addingTimeInterval(3_600)
        )
        // Codex went quiet 20 minutes ago (>300s) after exhausting 7d weekly quota.
        f.now = f.base.addingTimeInterval(1_200)
        f.observe(primary: 3_600, secondary: 172_800, primaryUsed: 0, secondaryUsed: 100, reportAt: f.base)
        await f.store.setEnabled(true)

        XCTAssertNil(f.transport.pending[legacyID], "Legacy 5h reset notification must be purged on policy v3 migration")
        XCTAssertEqual(f.transport.pending.count, 1)
        XCTAssertEqual(f.transport.pending.values.first?.identifier, CodexQuotaResetReminderStore.recoveryIdentifier)
        XCTAssertEqual(f.transport.pending.values.first?.deliveryDate, f.base.addingTimeInterval(172_800))
    }

    func testEarlyUnlockCancelsPendingRecoveryReminderImmediately() async {
        let f = Fixture()
        f.observe(primary: 3_600, secondary: 172_800, primaryUsed: 0, secondaryUsed: 100)
        await f.store.setEnabled(true)
        XCTAssertEqual(f.transport.pending.count, 1)

        // Fresh report shows server unlocked early (both windows usable).
        f.now = f.base.addingTimeInterval(60)
        f.observe(primary: 18_000, secondary: 604_800, primaryUsed: 5, secondaryUsed: 10)
        await f.store.refresh()
        XCTAssertTrue(f.transport.pending.isEmpty)
    }

    func testStaleUnavailableReportPreservesConfirmedRecoveryAcrossRelaunch() async {
        let f = Fixture()
        f.observe(primary: 3_600, secondary: 86_400, primaryUsed: 100, secondaryUsed: 20)
        await f.store.setEnabled(true)
        let pending = f.transport.pending
        XCTAssertEqual(pending.count, 1)

        f.now = f.base.addingTimeInterval(450)
        f.store = f.makeStore()
        await f.store.refresh()
        f.observe(primary: nil, secondary: nil, healthy: false)
        await f.store.refresh()
        XCTAssertEqual(f.transport.pending, pending)
        XCTAssertEqual(f.transport.enqueued.count, 1)
    }

    func testRelaunchRestoresKnownFutureRecoveryWhenSystemQueueWasCleared() async {
        let f = Fixture()
        f.observe(primary: 3_600, secondary: 86_400, primaryUsed: 100, secondaryUsed: 20)
        await f.store.setEnabled(true)
        let request = f.transport.pending.values.first
        XCTAssertNotNil(request)
        f.transport.pending.removeAll()

        f.now = f.base.addingTimeInterval(450)
        f.store = f.makeStore()
        f.observe(primary: 3_600, secondary: 86_400, primaryUsed: 100, secondaryUsed: 20, reportAt: f.base)
        await f.store.refresh()

        XCTAssertEqual(f.transport.pending.values.first, request)
    }

    func testDisconnectAndSourceReconfirmationCancelAndWaitForNewReport() async {
        let f = Fixture()
        f.observe(primary: 3_600, secondary: 86_400, primaryUsed: 100, secondaryUsed: 20)
        await f.store.setEnabled(true)
        XCTAssertEqual(f.transport.pending.count, 1)

        f.store.updateContext(quota: nil, directory: nil, healthy: false, disconnected: true)
        await f.store.refresh()
        XCTAssertTrue(f.transport.pending.isEmpty)

        f.observe(primary: 3_600, secondary: 86_400, primaryUsed: 100, secondaryUsed: 20)
        await f.store.refresh()
        XCTAssertTrue(f.transport.pending.isEmpty)

        f.now = f.base.addingTimeInterval(1)
        f.observe(primary: 3_600, secondary: 86_400, primaryUsed: 100, secondaryUsed: 20)
        await f.store.refresh()
        XCTAssertEqual(f.transport.pending.count, 1)

        f.directory = URL(fileURLWithPath: "/tmp/quota-reset-test-other")
        f.observe(primary: 5_400, secondary: 86_400, primaryUsed: 100, secondaryUsed: 20)
        await f.store.refresh()
        XCTAssertTrue(f.store.needsSourceConfirmation)
        XCTAssertTrue(f.transport.pending.isEmpty)

        await f.store.reconfirmSource()
        XCTAssertFalse(f.store.needsSourceConfirmation)
        XCTAssertTrue(f.transport.pending.isEmpty)

        f.now = f.base.addingTimeInterval(2)
        f.observe(primary: 5_400, secondary: 86_400, primaryUsed: 100, secondaryUsed: 20)
        await f.store.refresh()
        XCTAssertEqual(f.transport.pending.values.first?.deliveryDate, f.base.addingTimeInterval(5_400))
    }

    func testDeniedPermissionRemovesOnlyResetRequestsAndRefreshDoesNotAsk() async {
        let f = Fixture()
        f.observe(primary: 3_600, secondary: 86_400, primaryUsed: 100, secondaryUsed: 20)
        await f.store.setEnabled(true)
        let low = CodexQuotaNotificationRequest(identifier: CodexQuotaNotificationRequest.prefix + "fixture",
                                                 title: "Low", body: "Fixture")
        f.transport.pending[low.identifier] = low
        f.transport.permission = .denied
        await f.store.refresh()
        XCTAssertEqual(f.store.permission, .denied)
        XCTAssertEqual(f.transport.pending, [low.identifier: low])
        XCTAssertEqual(f.transport.permissionRequests, 0)

        f.transport.permission = .allowed
        await f.store.refresh()
        XCTAssertEqual(f.transport.pending.count, 2)
    }

    func testLateEnqueueAfterDisableIsRemovedWithoutReenabling() async {
        let f = Fixture()
        f.observe(primary: 3_600, secondary: 86_400, primaryUsed: 100, secondaryUsed: 20)
        f.transport.pauseEnqueue = true
        let enabling = Task { await f.store.setEnabled(true) }
        await f.transport.waitForEnqueue()
        let disabling = Task { await f.store.setEnabled(false) }
        while f.store.isEnabled { await Task.yield() }
        f.transport.resumeEnqueue()
        await enabling.value
        await disabling.value
        XCTAssertFalse(f.store.isEnabled)
        XCTAssertTrue(f.transport.pending.isEmpty)
    }

    func testWeeklyExhaustedSuppressesEarlierFiveHourResetNotification() async {
        let f = Fixture()
        f.observe(primary: 7_200, secondary: 172_800, primaryUsed: 0, secondaryUsed: 100)
        await f.store.setEnabled(true)
        XCTAssertEqual(f.transport.pending.count, 1)
        XCTAssertEqual(f.transport.pending.values.first?.deliveryDate, f.base.addingTimeInterval(172_800))
        XCTAssertEqual(f.transport.pending.values.first?.title, "Codex 额度预计恢复可用")
    }

    func testFiveHourExhaustedSuppressesEarlierWeeklyResetNotification() async {
        let f = Fixture()
        f.observe(primary: 14_400, secondary: 3_600, primaryUsed: 100, secondaryUsed: 40)
        await f.store.setEnabled(true)
        XCTAssertEqual(f.transport.pending.count, 1)
        XCTAssertEqual(f.transport.pending.values.first?.deliveryDate, f.base.addingTimeInterval(14_400))
        XCTAssertEqual(f.transport.pending.values.first?.title, "Codex 额度预计恢复可用")
    }

    func testBothExhaustedSchedulesOnlyTheLatestResetDate() async {
        let f = Fixture()
        f.observe(primary: 7_200, secondary: 172_800, primaryUsed: 100, secondaryUsed: 100)
        await f.store.setEnabled(true)
        XCTAssertEqual(f.transport.pending.count, 1)
        XCTAssertEqual(f.transport.pending.values.first?.deliveryDate, f.base.addingTimeInterval(172_800))

        f.now = f.base.addingTimeInterval(30)
        f.observe(primary: 14_400, secondary: 3_600, primaryUsed: 100, secondaryUsed: 100)
        await f.store.refresh()
        XCTAssertEqual(f.transport.pending.count, 1)
        XCTAssertEqual(f.transport.pending.values.first?.deliveryDate, f.base.addingTimeInterval(14_400))
    }

    func testWeeklyBlockWithoutValidResetCancelsPreviouslyPendingRecoveryReminder() async {
        let f = Fixture()
        f.observe(primary: 3_600, secondary: 90_000, primaryUsed: 100, secondaryUsed: 20)
        await f.store.setEnabled(true)
        XCTAssertEqual(f.transport.pending.count, 1)

        f.now = f.base.addingTimeInterval(20)
        let report = CodexQuotaSnapshot(reportedAt: f.now, limitID: "codex", plan: nil,
                                        primary: .init(usedPercent: 100, durationMinutes: 300, resetsAt: f.base.addingTimeInterval(3_600)),
                                        secondary: .init(usedPercent: 100, durationMinutes: 10_080, resetsAt: nil))
        f.store.updateContext(quota: report, directory: f.directory, healthy: true, disconnected: false)
        await f.store.refresh()
        XCTAssertTrue(f.transport.pending.isEmpty)
    }
}

@MainActor
private final class Fixture {
    let base = Date(timeIntervalSince1970: 1_800_000_000)
    let defaults = UserDefaults(suiteName: "quota-reset-test-" + UUID().uuidString)!
    let transport = ResetTransport()
    let graceSeconds: TimeInterval
    var now = Date(timeIntervalSince1970: 1_800_000_000)
    var directory = URL(fileURLWithPath: "/tmp/quota-reset-test")
    lazy var store = makeStore()

    init(graceSeconds: TimeInterval = 0) {
        self.graceSeconds = graceSeconds
    }

    func makeStore() -> CodexQuotaResetReminderStore {
        CodexQuotaResetReminderStore(
            defaults: defaults,
            transport: transport,
            now: { [unowned self] in now },
            recoveryGraceSeconds: graceSeconds
        )
    }

    func observe(primary: TimeInterval?, secondary: TimeInterval?, primaryUsed: Double = 21, secondaryUsed: Double = 32, reportAt: Date? = nil, healthy: Bool = true) {
        let quota = CodexQuotaSnapshot(reportedAt: reportAt ?? now, limitID: nil, plan: nil,
            primary: primary.map { .init(usedPercent: primaryUsed, durationMinutes: 300, resetsAt: base.addingTimeInterval($0)) },
            secondary: secondary.map { .init(usedPercent: secondaryUsed, durationMinutes: 10_080, resetsAt: base.addingTimeInterval($0)) })
        store.updateContext(quota: quota, directory: directory, healthy: healthy, disconnected: false)
    }
}

@MainActor
private final class ResetTransport: CodexQuotaResetNotificationTransport {
    var permission: CodexQuotaNotificationPermission = .allowed
    var permissionRequests = 0
    var enqueued: [CodexQuotaNotificationRequest] = []
    var pending: [String: CodexQuotaNotificationRequest] = [:]
    var pauseEnqueue = false
    private var inFlight: CheckedContinuation<Void, Never>?
    private var enqueueWaiter: CheckedContinuation<Void, Never>?

    func authorization() async -> CodexQuotaNotificationPermission { permission }
    func requestAuthorization() async throws -> CodexQuotaNotificationPermission {
        permissionRequests += 1
        permission = .allowed
        return permission
    }
    func enqueue(_ request: CodexQuotaNotificationRequest) async throws {
        enqueued.append(request)
        if pauseEnqueue {
            await withCheckedContinuation {
                inFlight = $0
                enqueueWaiter?.resume()
                enqueueWaiter = nil
            }
        }
        pending[request.identifier] = request
    }
    func cancelPending(prefix: String) async {
        pending = pending.filter { !$0.key.hasPrefix(prefix) }
    }
    func cancelPending(identifier: String) async { pending.removeValue(forKey: identifier) }
    func pendingResetReminders() async -> [String: Date] {
        pending.filter { $0.key.hasPrefix(CodexQuotaNotificationRequest.resetPrefix) }.compactMapValues(\.deliveryDate)
    }
    func waitForEnqueue() async {
        if inFlight == nil { await withCheckedContinuation { enqueueWaiter = $0 } }
    }
    func resumeEnqueue() {
        pauseEnqueue = false
        inFlight?.resume()
        inFlight = nil
    }
}
