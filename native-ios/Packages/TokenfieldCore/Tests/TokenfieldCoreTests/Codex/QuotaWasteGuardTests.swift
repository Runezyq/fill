import Foundation
import XCTest
@testable import TokenfieldCore

final class QuotaWasteGuardTests: XCTestCase {
    private let base = Date(timeIntervalSince1970: 1_800_000_000)

    func testTriggersDualResetAlertWhenBothWindowsAreCloseAndUnused() {
        let fiveHour = CodexQuotaWindow(usedPercent: 40, durationMinutes: 300, resetsAt: base.addingTimeInterval(45 * 60))
        let weekly = CodexQuotaWindow(usedPercent: 82, durationMinutes: 10_080, resetsAt: base.addingTimeInterval(4 * 3600))

        let alerts = CodexQuotaWasteGuard.evaluate(fiveHour: fiveHour, weekly: weekly, now: base, sentKeys: [])
        XCTAssertEqual(alerts.map(\.kind), [.dualResetApproaching])
        XCTAssertTrue(alerts[0].body.contains("60%"))
        XCTAssertTrue(alerts[0].body.contains("18%"))
    }

    func testTriggersMultiCycleAlertWhenWeeklyNeedsMultipleFiveHourResetsAndTimeIsShort() {
        // 55% weekly remaining -> ceil(55/20) = 3 cycles -> warning horizon = max(24h, 4*5h=20h) = 24h
        let fiveHour = CodexQuotaWindow(usedPercent: 10, durationMinutes: 300, resetsAt: base.addingTimeInterval(4 * 3600))
        let weekly = CodexQuotaWindow(usedPercent: 45, durationMinutes: 10_080, resetsAt: base.addingTimeInterval(18 * 3600))

        let alerts = CodexQuotaWasteGuard.evaluate(fiveHour: fiveHour, weekly: weekly, now: base, sentKeys: [])
        XCTAssertEqual(alerts.map(\.kind), [.weeklyNeedsMultiCycles])
        XCTAssertTrue(alerts[0].body.contains("55%"))
        XCTAssertTrue(alerts[0].body.contains("3 轮"))
    }

    func testDoesNotTriggerWhenWeeklyQuotaIsExhausted() {
        let fiveHour = CodexQuotaWindow(usedPercent: 0, durationMinutes: 300, resetsAt: base.addingTimeInterval(30 * 60))
        let weekly = CodexQuotaWindow(usedPercent: 100, durationMinutes: 10_080, resetsAt: base.addingTimeInterval(2 * 3600))

        let alerts = CodexQuotaWasteGuard.evaluate(fiveHour: fiveHour, weekly: weekly, now: base, sentKeys: [])
        XCTAssertTrue(alerts.isEmpty)
    }

    func testDoesNotTriggerWhenPlentyOfWeeklyTimeRemains() {
        let fiveHour = CodexQuotaWindow(usedPercent: 10, durationMinutes: 300, resetsAt: base.addingTimeInterval(30 * 60))
        let weekly = CodexQuotaWindow(usedPercent: 50, durationMinutes: 10_080, resetsAt: base.addingTimeInterval(4 * 86_400))

        let alerts = CodexQuotaWasteGuard.evaluate(fiveHour: fiveHour, weekly: weekly, now: base, sentKeys: [])
        XCTAssertTrue(alerts.isEmpty)
    }

    func testDeduplicatesAlertsOncePerWeeklyCycleAndAllowsNextCycle() {
        let fiveHour = CodexQuotaWindow(usedPercent: 30, durationMinutes: 300, resetsAt: base.addingTimeInterval(40 * 60))
        let weekly = CodexQuotaWindow(usedPercent: 40, durationMinutes: 10_080, resetsAt: base.addingTimeInterval(3 * 3600))

        let first = CodexQuotaWasteGuard.evaluate(fiveHour: fiveHour, weekly: weekly, now: base, sentKeys: [])
        XCTAssertEqual(first.count, 2)

        let sent = Set(first.map(\.dedupeKey))
        // Slight reset timestamp jitter (+120s) within the same weekly cycle must remain deduplicated
        let jitteredWeekly = CodexQuotaWindow(usedPercent: 40, durationMinutes: 10_080, resetsAt: base.addingTimeInterval(3 * 3600 + 120))
        let second = CodexQuotaWasteGuard.evaluate(fiveHour: fiveHour, weekly: jitteredWeekly, now: base, sentKeys: sent)
        XCTAssertTrue(second.isEmpty)

        // Next week's reset window must be allowed to notify again
        let nextWeekNow = base.addingTimeInterval(7 * 86_400)
        let nextFive = CodexQuotaWindow(usedPercent: 30, durationMinutes: 300, resetsAt: nextWeekNow.addingTimeInterval(40 * 60))
        let nextWeekly = CodexQuotaWindow(usedPercent: 40, durationMinutes: 10_080, resetsAt: nextWeekNow.addingTimeInterval(3 * 3600))
        let third = CodexQuotaWasteGuard.evaluate(fiveHour: nextFive, weekly: nextWeekly, now: nextWeekNow, sentKeys: sent)
        XCTAssertEqual(third.count, 2)
    }

    func testEvaluateFromStatusSummaryTriggersAndDeduplicates() {
        let usage = SharedUsageSummary(
            codex: .init(remaining: 55, resetsAt: base.addingTimeInterval(40 * 60), observedAt: base.addingTimeInterval(-30)),
            codexWeekly: .init(remaining: 48, resetsAt: base.addingTimeInterval(4 * 3600), observedAt: base.addingTimeInterval(-30))
        )
        let summary = CodexStatusSummary.make(snapshot: nil, connected: true, accountUsage: usage, now: base)
        let first = CodexQuotaWasteGuard.evaluate(summary: summary, now: base, sentKeys: [])
        XCTAssertEqual(Set(first.map(\.kind)), [.dualResetApproaching, .weeklyNeedsMultiCycles])

        let second = CodexQuotaWasteGuard.evaluate(summary: summary, now: base, sentKeys: Set(first.map(\.dedupeKey)))
        XCTAssertTrue(second.isEmpty)
    }

    func testAntigravityLogReaderCacheReflectsAppendedTurn() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("agy-cache-\(UUID().uuidString)", isDirectory: true)
        let logDir = root
            .appendingPathComponent("brain", isDirectory: true)
            .appendingPathComponent("conv-cache-1", isDirectory: true)
            .appendingPathComponent(".system_generated", isDirectory: true)
            .appendingPathComponent("logs", isDirectory: true)
        try FileManager.default.createDirectory(at: logDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let iso = ISO8601DateFormatter()
        let t1 = iso.string(from: now.addingTimeInterval(-60))
        let t2 = iso.string(from: now.addingTimeInterval(-5))

        let logFile = logDir.appendingPathComponent("transcript.jsonl")
        let initial = #"{"step_index":0,"source":"USER_EXPLICIT","type":"USER_INPUT","status":"DONE","created_at":"\#(t1)"}"# + "\n"
        try initial.write(to: logFile, atomically: true, encoding: .utf8)

        let reader = AntigravityLogReader(rootURL: root)
        let first = try await reader.refresh(now: now)
        let second = try await reader.refresh(now: now)
        XCTAssertEqual(first.sessions.first?.startedAt, now.addingTimeInterval(-60))
        XCTAssertEqual(first.sessions, second.sessions)

        let appended = #"{"step_index":1,"source":"USER_EXPLICIT","type":"USER_INPUT","status":"DONE","created_at":"\#(t2)"}"# + "\n"
        let handle = try FileHandle(forWritingTo: logFile)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(appended.utf8))
        try handle.close()

        let third = try await reader.refresh(now: now)
        XCTAssertEqual(third.sessions.first?.startedAt, now.addingTimeInterval(-5))
    }
}
