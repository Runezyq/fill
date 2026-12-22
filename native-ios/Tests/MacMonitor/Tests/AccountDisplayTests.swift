import Foundation
import XCTest
import FillCore
@testable import MacMonitorHarness

@MainActor final class AccountDisplayTests: XCTestCase {
    func testLoginAddsItsLabelBeforeVaultRefreshAndDoesNotWriteEmailToHistory() throws {
        try run(.login)
    }

    func testOnlyLatestVisibleProbeMaySupplyDisplayIdentity() throws {
        try run(.outOfOrder)
    }

    func testUntrustedFieldsAndLoosePermissionsAreDiscarded() throws {
        try run(.invalid)
    }

    private enum Scenario { case login, outOfOrder, invalid }

    private func run(_ scenario: Scenario) throws {
        typealias Fields = [String: Any]
        let directory = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let code = "aa11aa11", second = "bb22bb22"
        let preferences = try JSONSerialization.jsonObject(with: JSONEncoder().encode(MultiAccountPreferences(helperEnabled: true)))
        func save(_ fields: Fields, at name: String, mode: Int = 0o600) throws {
            let url = directory.appendingPathComponent(name)
            try JSONSerialization.data(withJSONObject: fields).write(to: url, options: .atomic)
            try FileManager.default.setAttributes([.posixPermissions: mode], ofItemAtPath: url.path)
        }
        try save(["version": 1, "profiles": [], "activeAccountIDs": [:], "switchEvents": [],
                  "preferences": preferences], at: "multi-accounts.json")
        let store = MultiAccountStore(directory: directory, handoffNow: { now })
        func report(_ receipts: Fields = [:]) throws {
            try save(["version": 1, "heartbeat": now.timeIntervalSince1970, "codexActiveFingerprint": code,
                      "codexSubscriptionConfirmed": true, "codexVaultFingerprints": [code], "receipts": receipts],
                     at: "account-helper-status.json")
            store.refreshHelperStatus()
        }
        func request(_ action: String = "probe") throws -> String {
            let data = try Data(contentsOf: directory.appendingPathComponent("account-helper-requests.json"))
            let envelope = try XCTUnwrap(JSONSerialization.jsonObject(with: data) as? Fields)
            let last = try XCTUnwrap((envelope["requests"] as? [Fields])?.last)
            XCTAssertEqual(last["action"] as? String, action)
            XCTAssertEqual(last["includeDisplay"] as? Bool, true)
            return try XCTUnwrap(last["id"] as? String)
        }
        func respond(_ id: String, action: String = "probe", fp: String = "aa11aa11",
                     plan: String = "Pro 200", email: String = "test@example.org", mode: Int = 0o600) throws {
            let name = "account-display-\(id).json"
            try save(["request": id, "accounts": [
                fp: ["provider": "codex", "email": email, "plan": plan],
                "dd44dd44": ["provider": "codex", "email": "ignored@example.org", "plan": "Plus"]
            ]], at: name, mode: mode)
            let receipt: Fields = ["state": "succeeded", "updatedAt": now.timeIntervalSince1970,
                                   "action": action, "fingerprint": fp]
            try report([id: receipt])
            XCTAssertFalse(FileManager.default.fileExists(atPath: directory.appendingPathComponent(name).path))
        }
        try report()
        _ = try XCTUnwrap(store.isHelperConnected ? true : nil)
        store.setAccountPageVisible(true)
        let initial = try request()
        switch scenario {
        case .login:
            store.loginAndAddAccount(provider: .codex)
            let id = try request("loginAddCodex")
            try respond(id, action: "loginAddCodex", fp: second, plan: "Workspace Business")
            let added = try XCTUnwrap(store.profiles.first(where: { $0.id == second }))
            XCTAssertEqual(store.accountCaption(added), "test@example.org · Workspace Business")
            XCTAssertEqual(store.activeAccountIDs[.codex], code)
        case .outOfOrder:
            store.requestProbe()
            let next = try request()
            try respond(next, plan: "Pro 500")
            try respond(initial, plan: "Plus")
            XCTAssertEqual(store.displayIdentities[code]?.plan, "Pro 500")
            XCTAssertEqual(store.displayIdentities.count, 1)
            store.requestProbe()
            let late = try request()
            store.setAccountPageVisible(false)
            try respond(late)
            XCTAssertTrue(store.displayIdentities.isEmpty)
        case .invalid:
            try respond(initial, mode: 0o644)
            XCTAssertTrue(store.displayIdentities.isEmpty)
            store.requestProbe()
            try respond(request(), plan: "pro 20x", email: "wrong\ninput@example.org")
            XCTAssertNil(store.displayIdentities[code]?.email)
            XCTAssertNil(store.displayIdentities[code]?.plan)
        }
        for name in ["multi-accounts.json", "account-helper-requests.json", "account-helper-status.json"] {
            let body = try String(contentsOf: directory.appendingPathComponent(name), encoding: .utf8)
            XCTAssertFalse(body.contains("@example.org"))
        }
        store.setAccountPageVisible(false)
        XCTAssertTrue(store.displayIdentities.isEmpty)
    }
}
