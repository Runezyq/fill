import Foundation
import XCTest
import TokenfieldCore
@testable import MacMonitorHarness

@MainActor final class APIAccountStateTests: XCTestCase {
    func testProxyChurnDoesNotCreateAccountsOrClobberSubscription() async throws {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let state: [String: Any] = ["version": 1, "profiles": [], "activeAccountIDs": [:], "switchEvents": [],
            "preferences": try JSONSerialization.jsonObject(with: JSONEncoder().encode(MultiAccountPreferences(helperEnabled: true)))]
        try JSONSerialization.data(withJSONObject: state).write(to: root.appendingPathComponent("multi-accounts.json"))
        let store = MultiAccountStore(directory: root)
        let api: [String: Any] = ["id": "local-1", "providerID": "relay", "name": "Demo", "source": "external"]
        func status(_ fp: String, isAPI: Bool, age: Double = 0) throws {
            var value: [String: Any] = ["version": 1, "heartbeat": Date().timeIntervalSince1970 - age,
                "codexActiveFingerprint": fp, "codexVaultFingerprints": [fp], "codexSubscriptionConfirmed": !isAPI,
                "codexAPIAccounts": [api]]
            if isAPI { value["activeCodexAPI"] = api }
            try JSONSerialization.data(withJSONObject: value).write(to: root.appendingPathComponent("account-helper-status.json"))
            store.refreshHelperStatus()
        }
        try status("aa11aa11", isAPI: false)
        XCTAssertEqual(store.profiles(for: .codex).count, 1)
        for fp in ["bb22bb22", "cc33cc33", "dd44dd44"] {
            try status(fp, isAPI: true)
            XCTAssertTrue(store.resolvedAccounts(for: .codex).isEmpty)
            XCTAssertEqual(store.activeCodexAPI?.id, "local-1")
            XCTAssertNil(store.recommendation(for: .codex))
            XCTAssertEqual(store.profiles(for: .codex).count, 1)
        }
        try status("aa11aa11", isAPI: false)
        XCTAssertTrue(store.codexSubscriptionConfirmed)
        XCTAssertEqual(store.resolvedAccounts(for: .codex).first?.id, "aa11aa11")
        try status("cc33cc33", isAPI: true, age: 60)
        XCTAssertNil(store.activeCodexAPI)
        XCTAssertFalse(store.codexSubscriptionConfirmed)
    }

    func testSwitchDropsPreviousAccountsQuotaAndOlderSamples() async throws {
        let root = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = MultiAccountStore(directory:root)
        _ = store.addManualAccount(provider:.codex, alias:"First")
        let second = store.addManualAccount(provider:.codex,alias:"Second")
        let now = Date()
        store.markActiveManually(provider:.codex,accountID:second.id,now:now)
        func report(_ seconds: Double, _ remaining: Double) {
            let sample = SharedUsageSummary.Codex(remaining: remaining, resetsAt: now.addingTimeInterval(7200),
                observedAt:now.addingTimeInterval(seconds))
            let time = now.addingTimeInterval(5)
            store.observeCodexQuota(CodexWorkspaceQuota(report:nil,accountUsage:.init(codex:sample),now:time),now:time)
        }
        report(-2,98)
        XCTAssertTrue(store.activeAccount(for:.codex)?.pools.isEmpty == true)
        report(3,30)
        report(1,56)
        XCTAssertEqual(store.activeAccount(for:.codex)?.pools.first?.fiveHour?.remainingPercent,30)
    }

    func testAPISwitchAndFormUseTheSameModelBounds() async {
        XCTAssertTrue(CodexAPIForm.validModel(String(repeating: "a", count: 120)))
        XCTAssertTrue(CodexAPIForm.validModel("relay/group:model-v2.0+fast"))
        for bad in ["", "sk-placeholder", "a@b", "/model", "id with space", "line\n", String(repeating: "b", count: 121)] {
            XCTAssertFalse(CodexAPIForm.validModel(bad))
        }
    }

    func testMetadataFormRejectsInlineSecretsAndPlainHTTP() async {
        for url in ["https://api.example.com/v1", "http://localhost:8080/v1", "http://127.0.0.1:3000"] {
            XCTAssertTrue(CodexAPIForm.validEndpoint(url))
        }
        for url in ["http://api.example.com", "https://user:pass@example.com", "https://example.com?key=test",
                    "https://example.com/sk-test", "file:///private", "https://example.com#fragment"] {
            XCTAssertFalse(CodexAPIForm.validEndpoint(url))
        }
        XCTAssertFalse(CodexAPIForm.validLabel("sk-sample"))
    }
}
