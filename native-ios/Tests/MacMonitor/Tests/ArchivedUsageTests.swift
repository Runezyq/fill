import Foundation
import XCTest
import FillCore
@testable import MacMonitorHarness

final class ArchivedUsageTests: XCTestCase {
    // No live dispatcher or real credentials are used by these tests.
    private func read(_ json: String, status: Int = 200) throws -> SharedUsageSummary {
        let url = try XCTUnwrap(DispatchReader.Scope.all.request.url)
        let response = try XCTUnwrap(HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil))
        return try DispatchReader.report(Data(json.utf8), response: response).sharedSummary
    }

    func testOnlyLocalUsageEndpointsAreReadWithoutMutationHeadersOrBody() {
        for (scope, path, timeout) in [(DispatchReader.Scope.all, "usage", 16.0), (.codex, "usage?scope=codex", 25.0)] {
            let request = scope.request
            XCTAssertEqual(request.url?.absoluteString, "http://127.0.0.1:3351/api/\(path)")
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertNil(request.httpBody)
            XCTAssertEqual(request.value(forHTTPHeaderField: "X-Fill-Dashboard"), "1")
            XCTAssertNil(request.value(forHTTPHeaderField: "X-Fill-Action"))
            XCTAssertEqual(request.timeoutInterval, timeout)
            XCTAssertEqual(request.cachePolicy, .reloadIgnoringLocalCacheData)
        }
    }

    func testWindowTimestampsAreIndependentAndAccountHolesAreSkipped() throws {
        let report = try read("""
        {
            "wallet":{"used":5,"deepseek":2.5,"claude":2.5,"cap":10,"month":"2026-05","checkedAt":12000,
                      "accounts":{"present":{"wallet":true,"balance":7,"resets":{}},"missing":null}},
            "codex":{"active":true,"allowed":true,"remaining":13,"checkedAt":1000},
            "codexWindows":{
                "fiveHour":{"remaining":0,"checkedAt":5000,"resetsAt":"1970-01-01T02:00:00.250Z"},
                "weekly":{"remaining":62,"checkedAt":"1970-01-01T00:00:09Z"}
            }
        }
        """)
        XCTAssertEqual(report.gateway?.deepSeek, 2.5)
        XCTAssertEqual(report.gateway?.accounts?.count, 1)
        XCTAssertEqual(report.gateway?.accounts?["present"]?.balance, 7)
        XCTAssertEqual(report.codex?.remaining, 0)
        XCTAssertEqual(report.codex?.observedAt.timeIntervalSince1970, 5)
        XCTAssertEqual(report.codex?.resetsAt?.timeIntervalSince1970, 7200.25)
        XCTAssertEqual(report.codexWeekly?.remaining, 62)
        XCTAssertEqual(report.codexWeekly?.observedAt.timeIntervalSince1970, 9)
        XCTAssertNil(report.codexWeekly?.resetsAt)
    }

    func testLegacyQuotaFillsOnlyFiveHourAndDoesNotInventAMissingTimestamp() throws {
        let old = try read(#"{"codex":{"active":true,"allowed":true,"remaining":51,"checkedAt":1000}}"#)
        XCTAssertEqual(old.codex?.remaining, 51)
        XCTAssertNil(old.codexWeekly)
        XCTAssertNil(old.gateway)
        let missing = try read(#"{"codex":{"active":true,"allowed":true,"remaining":51}}"#)
        XCTAssertNil(missing.codex)
        XCTAssertNil(missing.codexWeekly)
    }

    func testHTTPFailureOrMalformedTimestampCannotBecomeAFreshReading() {
        let valid = #"{"codex":{"active":true,"allowed":true,"remaining":90,"checkedAt":1000}}"#
        for code in [302, 404, 500] {
            XCTAssertThrowsError(try read(valid, status: code)) { error in
                XCTAssertEqual((error as? URLError)?.code, .badServerResponse)
            }
        }
        XCTAssertThrowsError(try read(#"{"codex":{"active":true,"allowed":true,"checkedAt":"bad"}}"#))
    }

    @MainActor
    func testLegacyBalanceSnapshotIsReadOnlyAndKeepsLastSavedProviderValue() async throws {
        let name = "fill.archive." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let before = DirectAPIBalanceReading(provider: .deepseek, balanceAmount: 8, currency: .cny)
        let after = DirectAPIBalanceReading(provider: .deepseek, balanceAmount: 0, currency: .cny)
        let other = DirectAPIBalanceReading(provider: .openrouter, balanceAmount: 3, currency: .usd)
        let key = "api-balance.readings.v1"
        let data = try JSONEncoder().encode([other, before, after])
        defaults.set(data, forKey: key)
        defaults.set(Data([1, 2]), forKey: "api-balance.daily-deltas.v1")
        XCTAssertEqual(DirectAPIBalanceStore(defaults: defaults).allReadingsSorted, [after, other])
        XCTAssertEqual(defaults.data(forKey: key), data)
        XCTAssertEqual(defaults.data(forKey: "api-balance.daily-deltas.v1"), Data([1, 2]))
        defaults.set(Data([0]), forKey: key)
        XCTAssertTrue(DirectAPIBalanceStore(defaults: defaults).allReadingsSorted.isEmpty)
        XCTAssertEqual(defaults.data(forKey: key), Data([0]))
    }

    func testOldTeamFileFeedsOnlyTheOptedInSummaryAndRemainsUnchanged() throws {
        let name = "fill.old-team." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(name, isDirectory: true)
        let file = folder.appendingPathComponent("team-seats-v1.json")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: folder)
        }
        let now = Date(timeIntervalSince1970: 2_000_000)
        func summary() -> SharedUsageSummary.TeamSummary? {
            ArchivedTeamSummary.read(defaults: defaults, settings: AppSettings(), now: now, directory: folder)
        }

        let seat = TeamMemberSeat(memberName: "Example", projectName: "Fixture", toolName: "Demo",
                                  monthlyCostOriginal: 30, currency: .cny)
        let encoded = try JSONEncoder().encode([seat])
        try encoded.write(to: file)
        XCTAssertNil(summary())
        defaults.set(true, forKey: "features.team-studio.enabled.v1")
        defaults.set(720.0, forKey: "team-studio.monthly-budget-cny.v1")
        let result = try XCTUnwrap(summary())
        XCTAssertEqual(result.seatCount, 1)
        XCTAssertEqual(result.memberCount, 1)
        XCTAssertEqual(result.observedAt, now)
        XCTAssertEqual(result.totalMonthlyCNY, 30)
        XCTAssertEqual(result.monthlyBudgetCNY, 720)
        XCTAssertEqual(result.topProjectName, "Fixture")
        XCTAssertEqual(try Data(contentsOf: file), encoded)
        defaults.set(false, forKey: "features.team-studio.enabled.v1")
        XCTAssertNil(summary())
    }

    func testMissingEmptyAndDamagedTeamFilesYieldNoFabricatedSummary() throws {
        let name = "fill.empty-team." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defaults.set(true, forKey: "features.team-studio.enabled.v1")
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(name, isDirectory: true)
        let file = folder.appendingPathComponent("team-seats-v1.json")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer {
            defaults.removePersistentDomain(forName: name)
            try? FileManager.default.removeItem(at: folder)
        }
        func summary() -> SharedUsageSummary.TeamSummary? {
            ArchivedTeamSummary.read(defaults: defaults, settings: AppSettings(), now: Date(), directory: folder)
        }
        XCTAssertNil(summary())
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        for data in [Data("[]".utf8), Data("{".utf8)] {
            try data.write(to: file)
            XCTAssertNil(summary())
            XCTAssertEqual(try Data(contentsOf: file), data)
        }
    }
}
