import Foundation
import XCTest
import FillCore
@testable import MacMonitorHarness

final class ConnectionChoiceTests: XCTestCase {
    @MainActor
    func testOnlyTheChosenMonitorStartsAndASecondSelectionIsAdditive() async throws {
        let suite = "fill.connection." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let first = AgentVisibilityPreferences(defaults: defaults)
        var updates = 0
        first.onMonitoringChange = { updates += 1 }
        first.connect(.codex, startingEmpty: true)
        XCTAssertEqual(updates, 1)
        XCTAssertEqual(first.enabledSources, [.codex])
        XCTAssertTrue(first.shouldMonitor(.codex))
        XCTAssertFalse(first.shouldMonitor(.antigravity))
        XCTAssertFalse(first.shouldMonitor(LocalAgentKind.deepSeekHarness.source))
        XCTAssertFalse(first.monitorBridge)
        let next = AgentVisibilityPreferences(defaults: defaults)
        next.connect(LocalAgentKind.deepSeekHarness.source, startingEmpty: true)
        XCTAssertTrue(next.shouldMonitor(.codex))
        XCTAssertTrue(next.shouldMonitor(LocalAgentKind.deepSeekHarness.source))
        XCTAssertFalse(next.shouldMonitor(.claudeCode))
        next.setEnabled(.codex, false)
        XCTAssertFalse(next.shouldMonitor(.codex))
        next.setBridgeEnabled(true)
        XCTAssertTrue(AgentVisibilityPreferences(defaults: defaults).monitorBridge)
    }

    @MainActor
    func testAnUpgradeKeepsExistingHiddenToolsAndTheirReaders() async throws {
        let suite = "fill.upgrade." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let old = AgentVisibilityPreferences(defaults: defaults)
        old.setEnabled(.claudeCode, false)
        old.setCustomLabels(for: .antigravity, displayName: "Research", shortTag: "R")
        let current = AgentVisibilityPreferences(defaults: defaults)
        current.connect(.codex, startingEmpty: false)
        XCTAssertFalse(current.isEnabled(.claudeCode))
        XCTAssertTrue(current.shouldMonitor(.claudeCode))
        XCTAssertTrue(current.monitorBridge)
        XCTAssertFalse(current.isEnabled(.geminiCLI))
        XCTAssertFalse(current.isEnabled(.cursor))
        XCTAssertFalse(current.shouldMonitor(.cursor))
        XCTAssertFalse(current.shouldMonitor(.geminiCLI))
        XCTAssertTrue(current.isEnabled(LocalAgentKind.qwenCode.source))
        XCTAssertEqual(current.displayName(for: .antigravity), "Research")
        current.connect(.antigravity, startingEmpty: true)
        XCTAssertFalse(current.isEnabled(.claudeCode))
        XCTAssertTrue(current.isEnabled(.codex))
    }

    @MainActor
    func testInspectingAndSkippingDoNotPersistASelection() async throws {
        let suite = "fill.skip." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = AgentVisibilityPreferences(defaults: defaults)
        _ = preferences.isEnabled(.codex)
        _ = preferences.monitorBridge
        XCTAssertTrue((defaults.persistentDomain(forName: suite) ?? [:]).isEmpty)
    }

    func testAccessIsNotEvidenceOfUsageAndFailuresOverrideOldRecords() {
        let now = Date(timeIntervalSince1970: 1_700_000_000)
        XCTAssertEqual(ConnectionEvidence(at: now, attempted: false).state, .idle)
        XCTAssertEqual(ConnectionEvidence(at: now, attempted: true, checking: true).state, .checking)
        XCTAssertEqual(ConnectionEvidence(at: now, attempted: true).state, .noFolder)
        let empty = ConnectionEvidence(at: now, attempted: true, folder: true, checkedAt: now)
        XCTAssertEqual(empty.state, .empty)
        XCTAssertNil(empty.observedAt)
        let denied = ConnectionEvidence(at: now, attempted: true, folder: true, failed: true, records: 1, observedAt: now)
        XCTAssertEqual(denied.state, .access)
        let incomplete = ConnectionEvidence(at: now, attempted: true, folder: true, records: 2, warning: true)
        XCTAssertEqual(incomplete.state, .partial)
        let ready = ConnectionEvidence(at: now, attempted: true, folder: true, records: 3, observedAt: now.addingTimeInterval(60))
        XCTAssertEqual(ready.state, .ready)
        XCTAssertNil(ready.observedAt)
    }

    @MainActor
    func testImmediateRecheckSeesFirstNewFileWithoutDroppingTheConnection() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let folder = root.appendingPathComponent("sessions/2026/12/01")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let suite = "fill.empty." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        let store = CodexMonitorStore(defaults: defaults, discovery: { root })
        defer {
            store.disconnect()
            defaults.removePersistentDomain(forName: suite)
            try? FileManager.default.removeItem(at: root)
        }
        await store.restore()
        XCTAssertTrue(store.snapshot?.sessions.isEmpty == true)
        let record = """
        {"timestamp":"2026-12-01T08:01:00Z","type":"session_meta","payload":{"id":"welcome-test","cwd":"/tmp/sample"}}
        {"timestamp":"2026-12-01T08:01:01Z","type":"event_msg","payload":{"type":"task_started"}}

        """
        try Data(record.utf8).write(to: folder.appendingPathComponent("rollout-first.jsonl"))
        await store.checkForFirstSession()
        XCTAssertEqual(store.snapshot?.sessions.first?.id, "welcome-test")
        XCTAssertEqual(store.directory, root)
        XCTAssertNil(defaults.data(forKey: "codex.monitor.readonly-folder.v1"))
    }
}
