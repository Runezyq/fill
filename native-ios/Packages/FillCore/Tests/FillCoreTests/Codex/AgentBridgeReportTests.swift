import XCTest
@testable import FillCore

final class AgentBridgeReportTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_796_774_580) // 2026-12-09T00:03:00Z
    private let reported = "2026-12-09T00:03:00Z"

    func testQuotaAndDailyUsageKeepReportedUnitsZeroAndMissingFields() throws {
        let report = try decode([
            "quotaWindows": [
                ["id": "short", "label": "5h", "observedAt": reported, "remainingPercent": 0],
                ["id": "credit", "label": "Monthly", "observedAt": "2026-12-09T08:02:00+08:00",
                 "resetsAt": "2026-12-09T00:10:00Z", "remaining": 12.5, "limit": 100, "unit": "credits"]
            ],
            "dailyUsage": [
                ["date": "2026-12-09", "requests": 0],
                ["date": "2026-12-08", "totalTokens": 65_000]
            ]
        ])
        XCTAssertTrue(report.sessions.isEmpty)
        XCTAssertEqual(report.quotaWindows.first?.remainingRatio, 0)
        XCTAssertEqual(report.quotaWindows.last?.remainingRatio, 0.125)
        XCTAssertEqual(report.quotaWindows.last?.unit, "credits")
        XCTAssertTrue(report.quotaWindows[0].isCurrent(at: now))
        XCTAssertFalse(report.quotaWindows[0].isCurrent(at: now.addingTimeInterval(12 * 3_600 + 1)))
        XCTAssertFalse(report.quotaWindows[1].isCurrent(at: now.addingTimeInterval(7 * 60)))
        XCTAssertEqual(report.usage(for: now, timeZone: .gmt)?.requests, 0)
        XCTAssertNil(report.usage(for: now, timeZone: .gmt)?.totalTokens)
        XCTAssertEqual(report.usage(for: now, timeZone: TimeZone(secondsFromGMT: -8 * 3_600)!)?.totalTokens, 65_000)
    }

    func testSessionExpiresWithoutClaimingItCompletedAndDoesNotTriggerBuiltInTaskState() throws {
        let report = try decode([
            "sessions": [
                ["id": "one", "phase": "running", "updatedAt": "2026-12-09T00:02:50.500Z", "activity": "thinking"],
                ["id": "two", "phase": "waitingForApproval", "updatedAt": reported]
            ]
        ])
        XCTAssertTrue(report.quotaWindows.isEmpty)
        XCTAssertTrue(report.dailyUsage.isEmpty)
        XCTAssertEqual(report.activeSessions(at: now).count, 2)
        let live = progress(for: report, at: now)
        XCTAssertEqual(live.sourceHeadline, "Example Agent")
        XCTAssertEqual(live.totalActiveCount, 2)
        XCTAssertEqual(live.activeTaskState?.phase, .waitingForApproval)
        XCTAssertNil(live.statusSummary.activeTaskState)
        XCTAssertEqual(live.latestActivityKind, .thinking)
        let afterRunningTimeout = now.addingTimeInterval(91)
        XCTAssertEqual(report.sessions.first(where: { $0.id == "one" })?.phase(at: afterRunningTimeout), .quiet)
        XCTAssertEqual(progress(for: report, at: afterRunningTimeout).totalActiveCount, 1)
        XCTAssertFalse(progress(for: report, at: now.addingTimeInterval(301)).isActive)
    }

    func testRejectsUnknownVersionFutureTimeDuplicateDateAndInvalidQuota() throws {
        let invalid: [[String: Any]] = [
            ["schemaVersion": 2],
            ["agentId": "../example"],
            ["updatedAt": "2026-12-10T00:03:00Z"],
            ["dailyUsage": [["date": "2026-02-31", "requests": 1]]],
            ["dailyUsage": [["date": "2026-12-09", "requests": -1]]],
            ["dailyUsage": [["date": "2026-12-09", "requests": 1], ["date": "2026-12-09", "requests": 2]]],
            ["quotaWindows": [["id": "day", "label": "Day", "observedAt": reported, "remainingPercent": 105]]],
            ["quotaWindows": [["id": "day", "label": "Day", "observedAt": reported, "remaining": 0, "limit": 0, "unit": "credits"]]]
        ]
        for fields in invalid {
            XCTAssertThrowsError(try decode(fields), "\(fields)")
        }
    }

    func testReaderDiscoversMultipleSourcesIgnoresSymlinksAndReplacesDailyTotals() async throws {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let example = directory.appendingPathComponent("example.json")
        let another = directory.appendingPathComponent("another.json")
        let invalid = directory.appendingPathComponent("wrong-id.json")
        let linked = directory.appendingPathComponent("linked.json")
        let nested = directory.appendingPathComponent("nested", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try data().write(to: example, options: .atomic)
        try data(["agentId": "another", "displayName": "Another Agent"]).write(to: another)
        try data().write(to: invalid)
        try data(["agentId": "linked"]).write(to: nested.appendingPathComponent("linked.json"))
        try FileManager.default.createSymbolicLink(at: linked, withDestinationURL: nested.appendingPathComponent("linked.json"))

        let reader = AgentBridgeReader(rootURL: directory)
        try Data(#"{"schemaVersion":1,"pools":[]}"#.utf8)
            .write(to: directory.appendingPathComponent("antigravity-account-quota.json"))
        let initial = try await reader.refresh(now: now)
        XCTAssertEqual(initial.reports.map(\.id), ["another", "example"])
        XCTAssertEqual(initial.rejectedAgentIDs, ["linked", "wrong-id"])

        try data(["dailyUsage": [["date": "2026-12-09", "totalTokens": 100]]]).write(to: example, options: .atomic)
        let changed = try await reader.refresh(now: now)
        let replay = try await reader.refresh(now: now)
        XCTAssertEqual(changed, replay)
        XCTAssertEqual(changed.reports.last?.dailyUsage.first?.totalTokens, 100)
        try FileManager.default.removeItem(at: example)
        let afterRemoval = try await reader.refresh(now: now)
        XCTAssertEqual(afterRemoval.reports.map(\.id), ["another"])
    }

    func testBuiltInIdentityRemainsStringCompatibleAndThirdPartyIDsAreScoped() throws {
        let original = try JSONDecoder().decode(DevTaskSource.self, from: Data(#""claudeCode""#.utf8))
        XCTAssertEqual(original, .claudeCode)
        XCTAssertEqual(String(data: try JSONEncoder().encode(original), encoding: .utf8), #""claudeCode""#)
        let thirdParty = DevTaskSource.thirdParty(id: "codex", name: "Third-party Codex adapter")
        XCTAssertNotEqual(thirdParty, .codex)
        let decoded = try JSONDecoder().decode(DevTaskSource.self, from: JSONEncoder().encode(thirdParty))
        XCTAssertEqual(decoded.rawValue, "external/codex")
        XCTAssertEqual(decoded.displayName, thirdParty.displayName)
        XCTAssertNil(GitHubCardSource(devTaskSource: thirdParty))
    }

    private func progress(for report: AgentBridgeReport, at date: Date) -> DevLiveProgressSnapshot {
        DevLiveProgressSnapshot.make(
            codexSnapshot: nil, codexConnected: false, antigravitySnapshot: nil, antigravityConnected: false,
            thirdPartySessions: report.sessions, now: date
        )
    }

    private func data(_ fields: [String: Any] = [:]) throws -> Data {
        let base: [String: Any] = [
            "schemaVersion": 1, "agentId": "example", "displayName": "Example Agent", "updatedAt": reported
        ]
        return try JSONSerialization.data(withJSONObject: base.merging(fields) { _, new in new })
    }

    private func decode(_ fields: [String: Any]) throws -> AgentBridgeReport {
        try AgentBridgeReport.decode(data(fields), expectedID: "example", now: now)
    }
}
