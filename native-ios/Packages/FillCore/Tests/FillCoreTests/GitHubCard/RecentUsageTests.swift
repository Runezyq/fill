import Foundation
import XCTest
@testable import FillCore

final class RecentUsageTests: XCTestCase {
    private var utc: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        return cal
    }
    private func at(_ time: String) -> Date {
        ISO8601DateFormatter().date(from: "2026-12-\(time)Z")!
    }
    private let day = "2026-12-20"
    private func sample(_ n: Int64, _ usd: Double? = nil, on date: String = "2026-12-20") -> GitHubCardDailyRecord {
        .init(date: date, codex: n, sourceEstimates: usd.map { ["codex": .init(usd: $0, pricedTokens: n)] } ?? [:])
    }

    func testSameDayFirstLaunchDoesNotInventFiveHoursFromDailyTotals() {
        var history = RecentUsage()
        let result = history.observe([sample(100, 4)], at: at("20T12:15:00"), calendar: utc)
        XCTAssertTrue(result.five.trend(calendar: utc).sources.isEmpty)
        XCTAssertTrue(result.five.partial)
        XCTAssertEqual(result.day.trend(calendar: utc).total, 100)
        XCTAssertEqual(result.day.trend(calendar: utc).estimate.usd, 4)
    }

    func testBothWindowsAcrossMidnightAndReopen() throws {
        var history = RecentUsage()
        let yesterday = "2026-12-19"
        _ = history.observe([sample(120, 1, on: yesterday)], at: at("19T02:00:00"), calendar: utc)
        _ = history.observe([sample(240, 3, on: yesterday)], at: at("19T21:00:00"), calendar: utc)
        let encoded = try PropertyListEncoder().encode(history)
        var restored = try PropertyListDecoder().decode(RecentUsage.self, from: encoded)
        let result = restored.observe([sample(300, 4, on: yesterday), sample(140, 4)], at: at("20T02:00:00"), calendar: utc)
        XCTAssertEqual(result.five.trend(calendar: utc).total, 200)
        XCTAssertEqual(result.five.trend(calendar: utc).estimate.usd, 5)
        XCTAssertEqual(result.day.trend(calendar: utc).total, 320)
        XCTAssertEqual(result.day.trend(calendar: utc).estimate.usd, 7)
        XCTAssertFalse(result.five.partial)
        XCTAssertFalse(result.day.partial)
    }

    func testColdStartDoesNotEraseBaselineForSourceThatHasNotFinishedRefreshing() throws {
        var h = RecentUsage()
        _ = h.observe([sample(300)], at: at("20T09:00:00"), calendar: utc)
        let interim = h.observe([.init(date: day, cursor: 800)], at: at("20T10:00:00"), calendar: utc)
        XCTAssertEqual(interim.day.trend(calendar: utc).sources.map(\.id), ["cursor"])
        let resumed = h.observe([sample(450)], at: at("20T14:00:00"), calendar: utc)
        XCTAssertEqual(resumed.five.trend(calendar: utc).total, 150)
        XCTAssertEqual(resumed.day.trend(calendar: utc).sources.count, 1)
    }

    func testCounterDropAndTimeReversalDoNotLeakAcrossAccounts() {
        var h = RecentUsage()
        _ = h.observe([sample(90, 1)], at: at("20T07:42:00"), calendar: utc)
        _ = h.observe([sample(240, 3)], at: at("20T08:00:00"), calendar: utc)
        let reset = h.observe([sample(110, 4)], at: at("20T09:00:00"), calendar: utc)
        XCTAssertTrue(reset.five.trend(calendar: utc).sources.isEmpty)
        XCTAssertEqual(h.observe([sample(160)], at: at("20T10:00:00"), calendar: utc).five.trend(calendar: utc).total, 50)
        let reversed = h.observe([sample(180, 7)], at: at("20T09:59:00"), calendar: utc)
        XCTAssertNil(reversed.five.trend(calendar: utc).estimate.usd)
        XCTAssertEqual(reversed.five.trend(calendar: utc).total, 0)
    }

    func testPartialIntervalExcludesUncertainChunkAndNeverAllocatesByDuration() {
        var h = RecentUsage()
        _ = h.observe([sample(10, 1)], at: at("20T08:00:00"), calendar: utc)
        _ = h.observe([sample(1000, 8)], at: at("20T10:00:00"), calendar: utc)
        let r = h.observe([sample(1200, 9)], at: at("20T14:00:00"), calendar: utc)
        XCTAssertEqual(r.five.trend(calendar: utc).total, 200)
        XCTAssertEqual(r.five.trend(calendar: utc).estimate.usd, 1)
        XCTAssertTrue(r.five.partial)
    }

    func testPriceCorrectionIsNotNewUsage() {
        var h = RecentUsage()
        _ = h.observe([sample(100, 1)], at: at("20T07:00:00"), calendar: utc)
        _ = h.observe([sample(140, 2)], at: at("20T08:30:00"), calendar: utc)
        let r = h.observe([sample(140, 6)], at: at("20T12:00:00"), calendar: utc)
        XCTAssertEqual(r.five.trend(calendar: utc).total, 40)
        XCTAssertNil(r.five.trend(calendar: utc).estimate.usd)
        XCTAssertEqual(r.day.trend(calendar: utc).estimate.usd, 6)
    }

    func testMissingPriceAndFilteringNeverMoveSiblingUsage() throws {
        var h = RecentUsage()
        _ = h.observe([.init(date: day, codex: 20, cursor: 100, thirdParty: ["test": 999])], at: at("20T08:00:00"), calendar: utc)
        let r = h.observe([.init(date: day, codex: 120, cursor: 230, thirdParty: ["test": 1000])], at: at("20T13:00:00"), calendar: utc)
        let all = r.five.trend(calendar: utc)
        XCTAssertEqual(all.total, 231)
        XCTAssertEqual(all.sources.count, 3)
        XCTAssertNil(all.estimate.usd)
        XCTAssertTrue(all.rankedSources(for: .apiValue).isEmpty)
        let one = r.five.trend(filter: "codex", calendar: utc)
        XCTAssertEqual(one.total, 100)
        XCTAssertEqual(one.sources, all.sources)
        var history = UsageCloudLayout.History()
        for span in [5, 24, 7, 30, 90] {
            let size = CGSize(width: 404, height: 258)
            let before = history.layout(all.rankedSources(for: .tokens), by: .tokens, days: span, in: size)
            let after = history.layout(one.rankedSources(for: .tokens), by: .tokens, days: span, in: size)
            XCTAssertEqual(before, after)
        }
    }

    func testFreshBridgeAndStaleOrFutureBridgeRejectDayPriceSubstitution() {
        let now = at("20T18:00:00")
        func result(_ age: TimeInterval) -> RecentUsage.Pair {
            var history = RecentUsage()
            let bridge = AntigravityQuotaBridgeSnapshot(source: "fixture", updatedAt: now.addingTimeInterval(-age),
                window5hUsage: .init(inputTokens: 600, outputTokens: 300, totalTokens: 900, requests: 5))
            let agy = AntigravityMonitorSnapshot(sessions: [], scannedAt: now, warnings: 0, quotaBridge: bridge)
            return history.observe(.init(antigravitySnapshot: agy), at: now, calendar: utc)
        }
        let valid = result(21)
        XCTAssertEqual(valid.five.trend(calendar: utc).total, 900)
        XCTAssertNil(valid.five.trend(calendar: utc).estimate.usd)
        XCTAssertEqual(valid.five.bridgeAt, now.addingTimeInterval(-21))
        XCTAssertGreaterThanOrEqual(valid.day.trend(calendar: utc).total, 900)
        for age in [-5, AntigravityQuotaReport.freshness + 1] {
            XCTAssertTrue(result(age).five.trend(calendar: utc).sources.isEmpty)
        }
    }

    func testWholeCodexSessionAndSampleOverlapDoNotDoubleCountOrPersistMetadata() throws {
        var h = RecentUsage()
        func session(_ id: String, _ start: String, _ n: Int) -> CodexSessionSnapshot {
            var acc = CodexTelemetryAccumulator(fileID: id, calendar: utc)
            acc.consume(line: Data(#"{"type":"session_meta","timestamp":"2026-12-20T\#(start)Z","payload":{"id":"\#(id)","model_provider":"fixture"}}"#.utf8))
            acc.consume(line: Data(#"{"type":"token_usage_record","timestamp":"2026-12-20T13:01:00Z","payload":{"response_id":"response","model":"gpt-5.2","usage":{"total_tokens":\#(n),"input_tokens":\#(n),"cached_input_tokens":0,"output_tokens":0}}}"#.utf8))
            return acc.snapshot()
        }
        let now = at("20T14:00:00")
        let snapshot = CodexMonitorSnapshot(sessions: [session("private-marker-A","10:00:00",50), session("private-marker-B","03:00:00",150)],
            quota: nil, scannedAt: now, warnings: 0, bytesRead: 0)
        let input = GitHubCardAggregationInput(codexSnapshot: snapshot)
        let first = h.observe(input, at: now, calendar: utc)
        XCTAssertEqual(first.five.trend(calendar: utc).total, 50)
        XCTAssertEqual(first.day.trend(calendar: utc).total, 200)
        XCTAssertGreaterThan(first.five.trend(calendar: utc).estimate.usd ?? 0, 0)
        let next = h.observe(input, at: now.addingTimeInterval(60), calendar: utc)
        XCTAssertEqual(next.five.trend(calendar: utc).total, 50)
        XCTAssertFalse(String(decoding: try JSONEncoder().encode(h), as: UTF8.self).contains("private-marker"))
    }

    func testRealElapsedHoursAndZoneChanges() throws {
        var cal = utc
        cal.timeZone = try XCTUnwrap(TimeZone(identifier: "America/New_York"))
        for clock in ["2026-03-08T09:30:00Z", "2026-11-01T09:30:00Z"] {
            var h = RecentUsage()
            let now = try XCTUnwrap(ISO8601DateFormatter().date(from: clock))
            let result = h.observe([GitHubCardDailyRecord](), at: now, calendar: cal)
            XCTAssertEqual(now.timeIntervalSince(result.five.from), 18_000)
            XCTAssertEqual(now.timeIntervalSince(result.day.from), 86_400)
        }
        var h = RecentUsage()
        _ = h.observe([sample(100)], at: at("20T12:00:00"), calendar: utc)
        let moved = h.observe([sample(190)], at: at("20T15:00:00"), calendar: cal)
        XCTAssertTrue(moved.five.trend(calendar: cal).sources.isEmpty)
    }

    func testIdleUpdatesAreCompactAndDoNotInventUsage() throws {
        var h = RecentUsage()
        let now = at("20T10:00:00")
        for minute in 0...500 {
            _ = h.observe([sample(100, 1)], at: now.addingTimeInterval(Double(minute) * 60), calendar: utc)
        }
        XCTAssertLessThan(try JSONEncoder().encode(h).count, 2048)
        let r = h.observe([sample(110, 2)], at: now.addingTimeInterval(501 * 60), calendar: utc)
        XCTAssertEqual(r.five.trend(calendar: utc).total, 10)
        XCTAssertEqual(r.five.trend(calendar: utc).estimate.usd, 1)
        XCTAssertFalse(r.five.partial)
    }
}
