import XCTest
@testable import TokenfieldCore

final class QuotaUsabilityResolverTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_800_000_000)
    private typealias Window = QuotaUsabilityResolver.Window

    func testAllTenAvailabilityAndResetCombinations() {
        let cases: [(name: String, five: Double, week: Double, t5: TimeInterval?, t7: TimeInterval?, recovery: Window?)] = [
            ("both available", 80, 30, 3_600, 86_400, nil),
            ("short exhausted", 0, 30, 3_600, 1_800, .fiveHour),
            ("weekly exhausted", 80, 0, 3_600, 86_400, .weekly),
            ("both exhausted, weekly resets last", 0, 0, 3_600, 86_400, .weekly),
            ("both exhausted, short resets last", 0, 0, 3_600, 1_800, .fiveHour),
            ("short exhausted without ETA", 0, 30, nil, 1_800, nil),
            ("weekly exhausted without ETA", 80, 0, 3_600, nil, nil),
            ("both exhausted, short ETA unavailable", 0, 0, nil, 86_400, nil),
            ("both exhausted, weekly ETA unavailable", 0, 0, 3_600, nil, nil),
            ("both exhausted without ETAs", 0, 0, nil, nil, nil)
        ]
        for row in cases {
            let readings = QuotaUsabilityResolver.Readings(fiveHour: reading(row.five, row.t5), weekly: reading(row.week, row.t7))
            let result = QuotaUsabilityResolver.resolve(readings, at: now)
            XCTAssertEqual(result.isTrulyUsable, row.five > 0 && row.week > 0, row.name)
            XCTAssertEqual(result.recovery?.window, row.recovery, row.name)
            if let recovery = row.recovery {
                XCTAssertEqual(result.resets.count, 1, row.name)
                XCTAssertEqual(result.recovery?.at, readings[recovery]?.resetsAt, row.name)
            } else if result.isTrulyUsable {
                XCTAssertEqual(result.resets.count, 2, row.name)
                XCTAssertFalse(result.resets.contains(where: \.isRecovery), row.name)
            } else {
                XCTAssertTrue(result.resets.isEmpty, row.name)
            }
        }
    }

    func testTieUsesWeeklyAndNonFutureOrOutOfRangeDatesStayBlocking() {
        let same = QuotaUsabilityResolver.resolve(.init(fiveHour: reading(0, 1_800), weekly: reading(0, 1_800)), at: now)
        XCTAssertEqual(same.recovery?.window, .weekly)
        for invalid in [-1.0, 0, 9 * 86_400, .infinity] {
            let state = QuotaUsabilityResolver.resolve(.init(fiveHour: reading(0, 1_800), weekly: reading(0, invalid)), at: now)
            XCTAssertEqual(state.exhausted, [.fiveHour, .weekly])
            XCTAssertTrue(state.resets.isEmpty)
        }
    }

    func testUnknownCounterpartDoesNotEstablishRecoveryOrUsability() {
        let blocked = QuotaUsabilityResolver.resolve(.init(fiveHour: reading(0, 1_800)), at: now)
        XCTAssertTrue(blocked.isBlocked)
        XCTAssertTrue(blocked.resets.isEmpty)
        let positive = QuotaUsabilityResolver.resolve(.init(fiveHour: reading(50, 1_800)), at: now)
        XCTAssertFalse(positive.isTrulyUsable)
        XCTAssertNil(positive.recovery)
    }

    func testWeeklyExhaustedWithMissingFiveHourStillEstablishesWeeklyRecovery() {
        let blocked = QuotaUsabilityResolver.resolve(.init(fiveHour: nil, weekly: reading(0, 86_400)), at: now)
        XCTAssertTrue(blocked.isBlocked)
        XCTAssertFalse(blocked.isTrulyUsable)
        XCTAssertEqual(blocked.recovery?.window, .weekly)
        XCTAssertEqual(blocked.recovery?.at, now.addingTimeInterval(86_400))
    }

    func testSharedResetPlanPreservesBlockingWindowWithoutETAAndDistinguishesRoutineReset() {
        let five = SharedUsageSummary.Codex(remaining: 60, resetsAt: now.addingTimeInterval(1_800), observedAt: now)
        let week = SharedUsageSummary.Codex(remaining: 0, resetsAt: nil, observedAt: now)
        XCTAssertTrue(SharedUsageSummary(codex: five, codexWeekly: week).reportedResets(at: now).isEmpty)
        let routine = SharedUsageSummary(codex: five).reportedResets(at: now)
        XCTAssertEqual(routine.map(\.id), ["codex-five-hour"])
        XCTAssertFalse(routine.contains(where: \.isRecovery))
    }

    func testCalendarUsesBothAntigravityPoolsAndDoesNotMixTheirWindows() throws {
        let t5 = now.addingTimeInterval(3_600).timeIntervalSince1970
        let t7 = now.addingTimeInterval(1_800).timeIntervalSince1970
        let updatedAt = now.timeIntervalSince1970
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        let account = try decoder.decode(AntigravityAccountQuotaSnapshot.self, from: Data("""
            {"schemaVersion":1,"updatedAt":\(updatedAt),"pools":[
              {"id":"gemini","fiveHour":{"remainingPercent":35,"usedPercent":65,"resetsAt":\(t5)},
               "weekly":{"remainingPercent":0,"usedPercent":100}},
              {"id":"3p","fiveHour":{"remainingPercent":0,"usedPercent":100,"resetsAt":\(t5)},
               "weekly":{"remainingPercent":0,"usedPercent":100,"resetsAt":\(t7)}}]}
            """.utf8))
        let bridge = AntigravityQuotaBridgeSnapshot(source: "fixture", updatedAt: now, poolName: "gemini",
            fiveHour: .init(remainingPercent: 100, usedPercent: 0, resetsAt: Date(timeIntervalSince1970: t5)),
            weekly: .init(remainingPercent: 99, usedPercent: 1, resetsAt: Date(timeIntervalSince1970: t7)))
        let timeline = AvailabilityTimelineEngine.build(codexQuota: .init(now: now), codexConnected: false,
            antigravityConnected: true, claudeCodeConnected: false, accounts: [],
            antigravityAccountQuota: account, antigravityQuotaBridge: bridge, visibleSources: [.antigravity], now: now)
        let gemini = try XCTUnwrap(timeline.tools.first { $0.id == "antigravity-gemini" })
        XCTAssertEqual(gemini.level, .exhausted)
        XCTAssertEqual(gemini.fiveHourLabel, "待周重置")
        XCTAssertNil(gemini.nextUsefulRecoveryAt)
        XCTAssertEqual(timeline.milestones.map(\.id), ["antigravity-3p-5h"])
        XCTAssertTrue(try XCTUnwrap(timeline.milestones.first).isRecoveryPoint)
    }

    private func reading(_ remaining: Double, _ offset: TimeInterval?) -> QuotaUsabilityResolver.Reading {
        .init(remaining: remaining, resetsAt: offset.map(now.addingTimeInterval), observedAt: now)
    }
}
