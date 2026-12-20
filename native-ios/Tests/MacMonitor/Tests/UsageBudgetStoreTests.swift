import XCTest
import TokenfieldCore
@testable import MacMonitorHarness

@MainActor final class UsageBudgetStoreTests: XCTestCase {
    func testAcknowledgementSurvivesRestartAndIsolatedByEntry() async throws {
        let suite = "meter-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let a = try XCTUnwrap(CodexBillingRoute(id: "proxy-a", provider: "relay", name: "Demo"))
        let b = try XCTUnwrap(CodexBillingRoute(id: "proxy-b", provider: "other", name: "Other"))
        let today = Date()
        let store = UsageBudgetStore(defaults: defaults, agentRoot: nil)
        store.setHelper(a, subscription: false)
        var config = store.preferences
        var policy = CodexBillingPolicy()
        policy.manualDay = DateCodec.day(today)
        policy.manualAmount = 3
        policy.threshold = 3
        config.policies = [a.id: policy, b.id: policy]
        store.save(config)
        let alert = try XCTUnwrap(store.notices.first)
        store.dismiss(alert)
        XCTAssertTrue(store.notices.isEmpty)
        let afterRestart = UsageBudgetStore(defaults: defaults, agentRoot: nil)
        afterRestart.setHelper(a, subscription: false)
        XCTAssertTrue(afterRestart.notices.isEmpty)
        afterRestart.setHelper(b, subscription: false)
        XCTAssertEqual(afterRestart.notices.count, 1)
        afterRestart.updateContext(antigravity: nil, scope: "default", showCodex: false, settings: .init(), now: today)
        XCTAssertTrue(afterRestart.notices.isEmpty)
        afterRestart.ingest(nil, now: today.addingTimeInterval(86_400))
        XCTAssertNil(afterRestart.spend?.amount)
    }

    func testEnteringAPIRejectsLateAccountRequestAndSyncedFallback() async throws {
        let suite = "meter-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let route = try XCTUnwrap(CodexBillingRoute(id: "proxy", provider: "proxy", name: "Demo"))
        let initial = SharedUsageSummary(codex: .init(remaining: 72, resetsAt: Date().addingTimeInterval(500), observedAt: Date()))
        let gate = UsageReaderGate()
        let monitor = CodexMonitorStore(defaults: defaults, discovery: { nil }, accountUsageReader: {
            await gate.wait()
            return initial
        })
        await monitor.restore()
        await gate.started()
        monitor.billing.setHelper(route, subscription: false)
        await gate.finish()
        await Task.yield()
        XCTAssertNil(monitor.accountUsage.codex)
        XCTAssertNil(monitor.workspaceQuota(syncedUsage: initial, now: Date()).fiveHour)
        monitor.billing.setHelper(nil, subscription: true)
        await monitor.refreshAccountQuota(force: true)
        XCTAssertEqual(monitor.accountUsage.codex?.remaining, 72)
        monitor.disconnect()
    }

    func testProxyWithoutQuotaProjectsTokensAndNeverUsesOldQuota() async throws {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = root.appendingPathComponent("sessions/2026/12/18")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let defaultsName = "meter-" + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: defaultsName))
        let monitor = CodexMonitorStore(defaults: defaults, discovery: { nil }, bookmarkCreator: { _ in Data([1]) })
        defer {
            monitor.disconnect()
            defaults.removePersistentDomain(forName: defaultsName)
            try? FileManager.default.removeItem(at: root)
        }
        let stamp = Date().addingTimeInterval(-1).ISO8601Format()
        let log = """
        {"timestamp":"\(stamp)","type":"session_meta","payload":{"id":"abc","model_provider":"relay","account_scoped":true}}
        {"timestamp":"\(stamp)","type":"event_msg","payload":{"type":"task_started","turn_id":"t1"}}
        {"timestamp":"\(stamp)","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":300,"cached_input_tokens":100,"output_tokens":50,"total_tokens":350}},"rate_limits":{"primary":{"used_percent":70,"window_minutes":300,"resets_at":\(Int(Date().timeIntervalSince1970)+600)}}}}
        {"timestamp":"\(stamp)","type":"response_item","payload":{"type":"custom_tool_call","name":"apply_patch"}}

        """
        try Data(log.utf8).write(to: folder.appendingPathComponent("rollout-demo.jsonl"))
        await monitor.connectSelectedDirectory(root)
        await monitor.refresh()
        XCTAssertEqual(monitor.billing.route?.provider, "relay")
        XCTAssertEqual(monitor.billing.spend?.tokens, 350)
        XCTAssertNil(monitor.snapshot?.quota)
        XCTAssertEqual(monitor.snapshot?.sessions.first?.phase(at: Date()), .running)
        XCTAssertEqual(monitor.snapshot?.sessions.first?.activities.last?.kind, .fileChange)
    }
}

private actor UsageReaderGate {
    private var continuation: CheckedContinuation<Void, Never>?
    private var open = false
    func wait() async {
        if open { return }
        await withCheckedContinuation { continuation = $0 }
    }
    func started() async { while continuation == nil { await Task.yield() } }
    func finish() { open = true; continuation?.resume(); continuation = nil }
}
