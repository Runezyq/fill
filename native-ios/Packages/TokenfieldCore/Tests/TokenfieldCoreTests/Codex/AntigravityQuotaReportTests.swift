import Foundation
import XCTest
@testable import TokenfieldCore

final class AntigravityQuotaReportTests: XCTestCase, @unchecked Sendable {
    typealias Report = AntigravityQuotaReport
    typealias Window = AntigravityQuotaWindow
    typealias Account = AntigravityAccountQuotaSnapshot
    typealias Bridge = AntigravityQuotaBridgeSnapshot

    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private func window(_ remaining: Double, _ time: Date, reset: TimeInterval? = 900) -> Window {
        Window(remainingPercent: remaining, usedPercent: 100 - remaining,
               resetsAt: reset.map { time.addingTimeInterval($0) }, observedAt: time)
    }

    private func complete(_ time: Date, gemini: Double = 0.8) -> Account {
        Account(schemaVersion: 1, updatedAt: time, pools: [
            .init(id: "3p", fiveHour: window(100, time, reset: nil), weekly: window(90.2, time)),
            .init(id: "gemini", fiveHour: window(52.7, time), weekly: window(gemini, time, reset: 25.388))
        ])
    }

    private var good: Report { .init(account: complete(now), bridge: nil, now: now) }

    func testObservedWeeklyRolloverWaitsForConfirmationWithoutRefillingSiblings() throws {
        let start = try XCTUnwrap(AntigravityLogReader.parseTimestamp("2026-12-20T01:20:07.612Z"))
        let due = try XCTUnwrap(AntigravityLogReader.parseTimestamp("2026-12-20T09:20:33+08:00"))
        let next = try XCTUnwrap(AntigravityLogReader.parseTimestamp("2026-12-20T01:21:07.446Z"))
        let before = Report(account: complete(start), bridge: nil, now: start)
        XCTAssertEqual(before.pools.map(\.family), [.gemini, .thirdParty])
        XCTAssertEqual(before.pools[0].weekly.current?.remaining, 0.8)
        XCTAssertEqual(before.pools[0].weekly.current?.resetsAt, due)
        XCTAssertNil(before.pools[1].fiveHour.current?.resetsAt)
        XCTAssertEqual(before.pools[1].fiveHour.current?.remaining, 100)
        for tick in [due, next.addingTimeInterval(-0.001)] {
            let pending = before.at(tick)
            XCTAssertNil(pending.pools[0].weekly.current)
            XCTAssertEqual(pending.pools[0].weekly.sample?.remaining, 0.8)
            XCTAssertEqual(pending.pools[0].weekly.issue, .resetDue)
            XCTAssertEqual(pending.pools[0].fiveHour.current?.remaining, 52.7)
            XCTAssertEqual(pending.pools[1].weekly.current?.remaining, 90.2)
            XCTAssertNil(pending.account?.pools.first?.weekly)
        }
        let after = Report(account: complete(next, gemini: 100), bridge: nil, previous: before.at(due), now: next)
        XCTAssertEqual(after.pools[0].weekly.current?.remaining, 100)
        XCTAssertTrue(after.problems.isEmpty)
    }

    func testCountDownIsRelativeToAbsoluteTargetAndNeverRoundsUpAQuota() {
        for (seconds, label): (Double, String?) in [
            (-0.01, nil), (0, nil), (0.01, "00:00:01"), (59.9, "00:01:00"),
            (18000, "05:00:00"), (86400, "1 天 00:00:00"), (604799, "6 天 23:59:59"),
            (9 * 86400, nil)
        ] {
            XCTAssertEqual(Report.countdown(until: now.addingTimeInterval(seconds), at: now), label)
        }
        XCTAssertEqual(Report.percent(0.8), "0.8%")
        XCTAssertEqual(Report.percent(0.0001), "<0.01%")
        XCTAssertEqual(Report.percent(99.999), ">99.99%")
        XCTAssertEqual(Report.percent(0), "0%")
        XCTAssertEqual(Report.percent(100), "100%")
        XCTAssertEqual(Report.percent(.nan), "未上报")
    }

    func testLateResultOrSameTimeContradictionDoesNotReplaceLastSuccess() {
        let late = Report(account: complete(now.addingTimeInterval(-5), gemini: 100), bridge: nil, previous: good, now: now)
        XCTAssertEqual(late.problems, [.newerSample])
        XCTAssertEqual(late.samples, good.samples)
        let conflict = Report(account: complete(now, gemini: 87), bridge: nil, previous: good, now: now)
        XCTAssertEqual(conflict.pools[0].weekly.issue, .conflict)
        XCTAssertEqual(conflict.pools[0].weekly.sample?.remaining, 0.8)
        XCTAssertNotNil(conflict.pools[1].weekly.current)
        let future = Report(account: complete(now.addingTimeInterval(1)), bridge: nil, previous: good, now: now)
        XCTAssertEqual(future.problems, [.future])
        XCTAssertEqual(future.samples, good.samples)
    }

    func testConflictingDuplicateOnlyRetiresThatWindow() {
        let account = Account(schemaVersion: 1, updatedAt: now, pools: complete(now).pools + [
            .init(id: "claude-gpt", fiveHour: nil, weekly: window(20, now))
        ])
        let report = Report(account: account, bridge: nil, now: now)
        XCTAssertEqual(report.pools[1].weekly.issue, .conflict)
        XCTAssertNil(report.pools[1].weekly.sample)
        XCTAssertEqual(report.pools[1].fiveHour.current?.remaining, 100)
        XCTAssertEqual(report.pools[0].weekly.current?.remaining, 0.8)
    }

    func testUnknownOrConflictingBridgeNeverBecomesAGuessedActivePool() {
        for (model, name) in [("custom", "unknown"), ("GPT-5", "gemini"), ("gemini-claude", "")] {
            let bridge = Bridge(source: "hook", updatedAt: now, activeModel: model, poolName: name, weekly: window(17, now))
            let report = Report(account: nil, bridge: bridge, now: now)
            XCTAssertTrue(report.samples.isEmpty)
            XCTAssertEqual(report.problems, [.unclassified])
            XCTAssertNil(report.activeFamily)
        }
        for (model, family) in [("Claude Opus", Report.Family.thirdParty), ("gpt-5", .thirdParty), ("Gemini 4", .gemini)] {
            let bridge = Bridge(source: "hook", updatedAt: now, activeModel: model, weekly: window(12, now))
            let report = Report(account: nil, bridge: bridge, now: now)
            XCTAssertEqual(report.activeFamily, family)
            XCTAssertEqual(report.samples.count, 1)
            XCTAssertEqual(report.pools.first { $0.family == family }?.weekly.current?.remaining, 12)
            XCTAssertNil(report.pools.first { $0.family != family }?.weekly.sample)
        }
    }

    func testSwitchAndStaleBridgeSuppressAssociationAndReadings() {
        let bridge = Bridge(source: "hook", updatedAt: now, activeModel: "Claude")
        let report = Report(account: complete(now), bridge: bridge, now: now)
        XCTAssertEqual(report.activeFamily, .thirdParty)
        let later = now.addingTimeInterval(601)
        XCTAssertNil(report.at(later).activeFamily)
        XCTAssertTrue(report.at(later, since: later).samples.isEmpty)
        XCTAssertEqual(report.at(later, since: later).problems, [.switched])
        let newer = Report(account: complete(later), bridge: bridge, now: later)
        XCTAssertNil(newer.activeFamily)
        XCTAssertEqual(newer.samples.count, 4)
        let one = Account(schemaVersion: 1, updatedAt: now, pools: [complete(now).pools[0]])
        XCTAssertNil(AntigravityLiveQuota(account: one, bridge: nil, now: now).activePoolID)
        let partial = Report(account: complete(now.addingTimeInterval(30)), bridge: bridge, now: now.addingTimeInterval(30))
        XCTAssertNil(partial.at(now.addingTimeInterval(30), since: now.addingTimeInterval(1)).activeFamily)
    }

    func testHistoryNeverSendsBudgetNoticesAndSurvivesRoundTripWithoutSessionDetails() throws {
        let bridge = Bridge(source: "sensitive-source", updatedAt: now, activeModel: "gemini-secret")
        let fresh = Report(account: complete(now), bridge: bridge, now: now)
        func notices(_ report: Report) -> [SharedUsageNotice] {
            SharedUsageNotice.evaluate(spend: nil, antigravity: AntigravityLiveQuota(report: report, now: now),
                      weeklyThreshold: 80, now: now)
        }
        XCTAssertEqual(notices(fresh).count, 1)
        let data = try JSONEncoder().encode(fresh)
        let bytes = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(bytes.contains("secret"))
        XCTAssertFalse(bytes.contains("sensitive-source"))
        let prior = try JSONDecoder().decode(Report.self, from: data)
        for reason: Report.Issue in [.missing, .invalid, .timeout, .offline, .rateLimited, .unreadable, .signedOut] {
            let failed = Report(account: nil, bridge: bridge, previous: prior, issue: reason, now: now)
            XCTAssertEqual(failed.problems, [reason])
            XCTAssertEqual(failed.samples, fresh.samples)
            XCTAssertTrue(notices(failed).isEmpty)
            XCTAssertNil(failed.account)
        }
    }

    func testZeroIsRealUntilExpiryAndOldPositivesAreUnavailable() {
        let zero = Report(account: complete(now, gemini: 0), bridge: nil, now: now)
        XCTAssertEqual(zero.pools[0].weekly.current?.remaining, 0)
        XCTAssertEqual(zero.at(now.addingTimeInterval(26)).pools[0].weekly.issue, .resetDue)
        XCTAssertTrue(zero.at(now.addingTimeInterval(180)).pools[1].weekly.current != nil)
        let stale = zero.at(now.addingTimeInterval(181))
        XCTAssertEqual(stale.pools[1].weekly.issue, .stale)
        XCTAssertEqual(stale.pools[1].fiveHour.issue, .stale)
        XCTAssertEqual(stale.samples.count, 4)
        XCTAssertNil(stale.account)
    }

    func testCalendarUsesExactLabelsWithoutPresentingFailedReadingsAsLiveOrRecommendingThem() {
        func timeline(_ report: Report) -> AvailabilityTimelineSnapshot {
            AvailabilityTimelineEngine.build(codexQuota: .init(now: now), codexConnected: false,
                antigravityConnected: true, claudeCodeConnected: false, accounts: [],
                antigravityReport: report, visibleSources: [.antigravity], now: now)
        }
        let active = timeline(good)
        XCTAssertEqual(active.tools.map(\.weeklyLabel), ["0.8%", "90.2%"])
        XCTAssertEqual(active.recommendedTool?.id, "antigravity-3p")
        let failed = timeline(good.unavailable(.timeout))
        XCTAssertEqual(failed.tools.map(\.weeklyLabel), ["上次 0.8%", "上次 90.2%"])
        XCTAssertTrue(failed.tools.allSatisfy { $0.level == .untracked && $0.summaryLine == Report.Issue.timeout.message })
        XCTAssertTrue(failed.milestones.isEmpty)
        XCTAssertNil(failed.recommendedTool)
    }

    private func fixture(_ folder: URL, time: Date, value: Int = 91) throws -> URL {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appendingPathComponent("account-quota.json")
        let stamp = time.ISO8601Format()
        let text = """
        {"schemaVersion":1,"updatedAt":"\(stamp)","pools":[
          {"id":"gemini","fiveHour":{"remainingPercent":\(value),"usedPercent":\(100-value)},
            "weekly":{"remainingPercent":12,"usedPercent":88}},
          {"id":"3p","fiveHour":{"remainingPercent":78,"usedPercent":22},
            "weekly":{"remainingPercent":12,"usedPercent":88}}]}
        """
        try Data(text.utf8).write(to: file, options: .atomic)
        return file
    }

    func testSameSizeAndMtimeRewritesStillRereadAndInvalidCellRetainsOnlyItsHistory() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let folder = base.appendingPathComponent("plugin_data/tokenfield-quota")
        let reader = AntigravityLogReader(rootURL: base)
        let file = try fixture(folder, time: now, value: 81)
        try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: file.path)
        let first = try await reader.refresh(now: now)
        _ = try fixture(folder, time: now.addingTimeInterval(1), value: 71)
        try FileManager.default.setAttributes([.modificationDate: now], ofItemAtPath: file.path)
        let second = try await reader.refresh(now: now.addingTimeInterval(1))
        XCTAssertEqual(first.quotaReport.pools[0].fiveHour.current?.remaining, 81)
        XCTAssertEqual(second.quotaReport.pools[0].fiveHour.current?.remaining, 71)
        _ = try fixture(folder, time: now.addingTimeInterval(2), value: 72)
        let text = try String(contentsOf: file, encoding: .utf8)
        for invalid in [#""broken""#, "102", "-1", "91"] {
            let bad = text.replacingOccurrences(of: #""remainingPercent":78"#, with: #""remainingPercent":"# + invalid)
            try Data(bad.utf8).write(to: file)
            let partial = try await reader.refresh(now: now.addingTimeInterval(2))
            XCTAssertEqual(partial.quotaReport.pools[0].fiveHour.current?.remaining, 72)
            XCTAssertEqual(partial.quotaReport.pools[1].fiveHour.issue, .invalid)
            XCTAssertEqual(partial.quotaReport.pools[1].fiveHour.sample?.remaining, 78)
            XCTAssertEqual(partial.quotaReport.pools[1].weekly.current?.remaining, 12)
            XCTAssertNil(partial.accountQuota?.pools.last?.fiveHour)
        }
    }

    func testStatusMarkerSuppressesOldSuccessOnColdLaunchAndRecoversOnlyWithNewerReadout() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let folder = base.appendingPathComponent("plugin_data/tokenfield-quota")
        let file = try fixture(folder, time: now)
        let status = folder.appendingPathComponent("account-quota-status.json")
        let stamp = now.addingTimeInterval(5).ISO8601Format()
        let payload = #"{"schemaVersion":1,"reason":"signedOut","attemptedAt":"\#(stamp)"}"#
        try Data(payload.utf8).write(to: status)
        let reader = AntigravityLogReader(rootURL: base)
        let failed = try await reader.refresh(now: now.addingTimeInterval(5))
        XCTAssertEqual(failed.quotaReport.problems, [.signedOut])
        XCTAssertEqual(failed.quotaReport.samples.count, 4)
        XCTAssertNil(failed.accountQuota)
        _ = try fixture(folder, time: now.addingTimeInterval(6), value: 83)
        let newer = try await reader.refresh(now: now.addingTimeInterval(6))
        XCTAssertTrue(newer.quotaReport.problems.isEmpty)
        XCTAssertEqual(newer.quotaReport.pools.first?.fiveHour.current?.remaining, 83)
        try FileManager.default.removeItem(at: status)
        try FileManager.default.removeItem(at: file)
        let next = try await AntigravityLogReader(rootURL: base, previousQuota: newer.quotaReport)
            .refresh(now: now.addingTimeInterval(7))
        XCTAssertEqual(next.quotaReport.samples, newer.quotaReport.samples)
        XCTAssertEqual(next.quotaReport.problems, [.missing])
        XCTAssertNil(next.accountQuota)
    }

    func testEmptyTruncatedOversizedAndLinkedFilesDoNotDestroyHistory() async throws {
        let base = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: base) }
        let manager = FileManager.default
        let folder = base.appendingPathComponent("plugin_data/tokenfield-quota")
        let file = try fixture(folder, time: now)
        let reader = AntigravityLogReader(rootURL: base)
        let ok = try await reader.refresh(now: now)
        for (payload, reason): (Data, Report.Issue) in [
            (Data(), .empty), (Data("{".utf8), .invalid), (Data(repeating: 32, count: 2 * 1024 * 1024 + 1), .invalid)
        ] {
            try payload.write(to: file)
            let snapshot = try await reader.refresh(now: now)
            XCTAssertEqual(snapshot.quotaReport.samples, ok.quotaReport.samples)
            XCTAssertEqual(snapshot.quotaReport.problems, [reason])
        }
        try manager.removeItem(at: file)
        let other = try fixture(base, time: now.addingTimeInterval(10), value: 22)
        try manager.createSymbolicLink(at: file, withDestinationURL: other)
        let link = try await reader.refresh(now: now.addingTimeInterval(11))
        XCTAssertEqual(link.quotaReport.problems, [.unreadable])
        XCTAssertEqual(link.quotaReport.samples, ok.quotaReport.samples)
    }
}
