import Foundation
import XCTest
import TokenfieldCore
@testable import MacMonitorHarness

@MainActor final class HandoffIntegrationTests: XCTestCase {
    func testQuotaRefreshAndOneSwitchForOnlyThePinnedSession() throws { try exercise(.success) }
    func testMismatchedReceiptNeverContinues() throws { try exercise(.mismatch) }
    func testFailedRefreshNeverUsesCachedQuota() throws { try exercise(.failed) }
    func testUndatedReadingCannotMakeAnAccountAvailable() throws { try exercise(.undated) }
    func testStoppingWhileSwitchIsQueuedDisarmsContinuation() throws { try exercise(.cancelled) }

    private enum Scenario { case success, mismatch, failed, undated, cancelled }

    private func exercise(_ test: Scenario) throws {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let start = Date(timeIntervalSince1970: 1_800_000_000)
        var now = start
        let current = "aa11aa11", target = "bb22bb22", empty = "cc33cc33"
        let sessionID = UUID().uuidString.lowercased()
        let path = root.appendingPathComponent("account-helper-requests.json")
        typealias Fields = [String:Any]
        func save(_ data: Fields, _ name: String) throws {
            try JSONSerialization.data(withJSONObject: data).write(to: root.appendingPathComponent(name), options: .atomic)
        }
        try save(["version": 1, "profiles": [], "activeAccountIDs": [:], "switchEvents": [],
            "preferences": try JSONSerialization.jsonObject(with: JSONEncoder().encode(MultiAccountPreferences(helperEnabled: true)))],
            "multi-accounts.json")
        let store = MultiAccountStore(directory: root, handoffNow: { now })
        var log = CodexTelemetryAccumulator(fileID: "fixture")
        func record(_ payload: String, at date: Date, type: String = "event_msg") {
            log.consume(line: Data("{\"timestamp\":\"\(date.ISO8601Format())\",\"type\":\"\(type)\",\"payload\":{\(payload)}}".utf8))
        }
        record("\"id\":\"\(sessionID)\",\"cwd\":\"/tmp/project\",\"model_provider\":\"openai\"",
               at: start.addingTimeInterval(-10), type: "session_meta")
        record(#""type":"task_started","turn_id":"t""#, at: start.addingTimeInterval(-5))
        var workerBusy = false
        var holds = [Bool]()
        var enqueued = [(String,UUID,String)]()
        store.pinnedSnapshot = { id in id == sessionID ? log.snapshot() : nil }
        store.otherCodexWork = { _ in workerBusy }
        store.holdRecovery = { holds.append($0) }
        store.canQueueHandoff = { true }
        store.queueHandoff = { plan, receipt, account in
            enqueued.append((plan.sessionID, receipt, account))
            return true
        }
        func status(_ active: String, receipt: String? = nil, switching: Bool = false) throws {
            let timestamp = now.timeIntervalSince1970
            let date = now.ISO8601Format()
            func quota(_ remaining: Double, omit: Bool = false) -> Fields {
                var first: Fields = ["remainingPercent": remaining, "resetsAt": now.addingTimeInterval(1800).ISO8601Format()]
                if !omit { first["observedAt"] = date }
                return ["fiveHour":first, "weekly":first, "updatedAt":date]
            }
            var snapshot: Fields = [
                "version":1, "handoffVersion":1, "heartbeat":timestamp, "codexBusyCount":0,
                "codexStoreMode":"file", "codexSubscriptionConfirmed":true, "codexActiveFingerprint":active,
                "codexVaultFingerprints":[current, empty, target],
                "codexAccountQuotas":[current:quota(0), empty:quota(0), target:quota(55, omit:test == .undated)]
            ]
            if let receipt {
                var record:Fields = ["state":test == .failed ? "failed" : "succeeded", "updatedAt":timestamp,
                                    "action":switching ? "persistentSwitchCodex" : "refreshQuotas"]
                if switching { record["fingerprint"] = test == .mismatch ? empty : target }
                snapshot["receipts"] = [receipt:record]
            }
            try save(snapshot,"account-helper-status.json")
            store.refreshHelperStatus()
        }
        func requests() throws -> [Fields] {
            let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(contentsOf:path)) as? Fields)
            return try XCTUnwrap(json["requests"] as? [Fields])
        }
        try status(current)
        XCTAssertTrue(store.handoffReady)
        store.armHandoff(sessionID: sessionID, backups: [empty, target])
        XCTAssertNotNil(store.handoff)
        workerBusy = true
        now = start.addingTimeInterval(1)
        record(#""type":"error","codex_error_info":"usage_limit_exceeded","turn_id":"t""#, at: now)
        try status(current)
        XCTAssertFalse(FileManager.default.fileExists(atPath: path.path))
        workerBusy = false
        now = start.addingTimeInterval(2)
        try status(current)
        let first = try XCTUnwrap(requests().last)
        XCTAssertEqual(first["action"] as? String, "refreshQuotas")
        let refresh = try XCTUnwrap(first["id"] as? String)
        now = start.addingTimeInterval(3)
        try status(current, receipt: refresh)
        if test == .failed || test == .undated {
            XCTAssertNil(store.handoff)
            XCTAssertFalse(try requests().contains { $0["action"] as? String == "persistentSwitchCodex" })
        } else {
            let item = try XCTUnwrap(requests().last)
            XCTAssertEqual(item["action"] as? String, "persistentSwitchCodex")
            XCTAssertEqual(item["expectedSource"] as? String, current)
            XCTAssertEqual(item["targetFingerprint"] as? String, target)
            XCTAssertEqual(item["policy"] as? String, "cliOnlyNoAppRestart")
            let switchID = try XCTUnwrap(item["id"] as? String)
            if test == .cancelled { store.stopHandoff() }
            now = start.addingTimeInterval(4)
            try status(target, receipt: switchID, switching: true)
            store.refreshHelperStatus()
            XCTAssertNil(store.handoff)
            if test == .success {
                let job = try XCTUnwrap(enqueued.first)
                XCTAssertEqual(job.0, sessionID)
                XCTAssertEqual(job.1.uuidString.lowercased(), switchID)
                XCTAssertEqual(job.2, target)
            }
        }
        XCTAssertEqual(enqueued.count, test == .success ? 1 : 0)
        XCTAssertEqual(holds, [true,false])
    }
}
