import Foundation
import XCTest
@testable import TokenfieldCore

final class DeepSeekHarnessLocalReaderTests: XCTestCase {
    private let fileManager = FileManager.default
    private let calendar: Calendar = {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = TimeZone(identifier: "Asia/Taipei")!
        return calendar
    }()

    private lazy var now: Date = calendar.date(
        from: DateComponents(year: 2026, month: 12, day: 13, hour: 10, minute: 45)
    )!

    func testReadsPlaintextProjectionAndSplitsDailyTokens() async throws {
        let root = try temporaryRoot()
        defer { try? fileManager.removeItem(at: root) }

        try write(
            record: snapshot(
                openTurn: true, boundaryKind: "start", openStep: true,
                createdAt: now.addingTimeInterval(-3_600), lastMessage: now.addingTimeInterval(-5),
                days: ["2026-12-13": bucket(tokens: 1_250_000, requests: 12, input: 50_000, cached: 1_150_000, output: 50_000)]
            ),
            named: "session-alpha", root: root
        )
        try write(
            record: snapshot(
                openTurn: false, boundaryKind: "end", openStep: false,
                createdAt: now.addingTimeInterval(-7_200), lastMessage: now.addingTimeInterval(-600),
                days: ["2026-12-13": bucket(tokens: 750_000, requests: 8, input: 30_000, cached: 700_000, output: 20_000)]
            ),
            named: "session-beta", root: root
        )

        let reader = LocalAgentLogReader(root: root, kind: .deepSeekHarness)
        let result = try await reader.refresh(now: now, calendar: calendar)
        let report = try XCTUnwrap(result.report)

        XCTAssertEqual(report.displayName, "DeepSeek Harness")
        XCTAssertEqual(report.sessions.count, 2)
        XCTAssertEqual(report.activeSessions(at: now).count, 1)
        XCTAssertEqual(Set(report.sessions.map(\.id)), ["session-alpha", "session-beta"])
        XCTAssertTrue(report.sessions.allSatisfy { $0.title == "DeepSeek Harness" })
        XCTAssertFalse(report.sessions.contains { $0.title.contains("PRIVATE") })

        let running = try XCTUnwrap(report.sessions.first { $0.id == "session-alpha" })
        XCTAssertEqual(running.phase(at: now), .running)
        XCTAssertEqual(running.startedAt, now.addingTimeInterval(-3_600))
        let ended = try XCTUnwrap(report.sessions.first { $0.id == "session-beta" })
        XCTAssertEqual(ended.phase(at: now), .completed)

        let today = try XCTUnwrap(report.dailyUsage.first)
        XCTAssertEqual(today.date, "2026-12-13")
        XCTAssertEqual(today.totalTokens, 2_000_000)
        XCTAssertEqual(today.requests, 20)
        XCTAssertEqual(today.inputTokens, 80_000)
        XCTAssertEqual(today.cachedTokens, 1_850_000)
        XCTAssertEqual(today.outputTokens, 70_000)
        XCTAssertEqual(today.model, "deepseek-flash")
        XCTAssertTrue(report.quotaWindows.isEmpty)
    }

    func testStaleOpenTurnIsNotReportedAsRunning() async throws {
        let root = try temporaryRoot()
        defer { try? fileManager.removeItem(at: root) }
        try write(
            record: snapshot(
                openTurn: true, boundaryKind: "start", openStep: true,
                createdAt: now.addingTimeInterval(-900), lastMessage: now.addingTimeInterval(-600)
            ),
            named: "session-stale", root: root
        )

        let reader = LocalAgentLogReader(root: root, kind: .deepSeekHarness)
        let report = try await readReport(reader)
        XCTAssertEqual(report.activeSessions(at: now).count, 0)
        XCTAssertEqual(report.sessions.first?.phase(at: now), .quiet)
    }

    func testActiveQuestionMapsToWaitingForInput() async throws {
        let root = try temporaryRoot()
        defer { try? fileManager.removeItem(at: root) }
        try write(
            record: snapshot(
                openTurn: true, boundaryKind: "start", openStep: true,
                createdAt: now.addingTimeInterval(-300), lastMessage: now.addingTimeInterval(-5),
                activeQuestions: 1
            ),
            named: "session-question", root: root
        )

        let reader = LocalAgentLogReader(root: root, kind: .deepSeekHarness)
        let report = try await readReport(reader)
        XCTAssertEqual(report.sessions.first?.phase(at: now), .waitingForInput)
        XCTAssertEqual(report.activeSessions(at: now).count, 1)
    }

    func testSnapshotRewriteReplacesDailyUsageInsteadOfDoubling() async throws {
        let root = try temporaryRoot()
        defer { try? fileManager.removeItem(at: root) }
        let first = snapshot(
            openTurn: false, boundaryKind: "end", openStep: false,
            createdAt: now.addingTimeInterval(-3_600), lastMessage: now.addingTimeInterval(-60),
            days: ["2026-12-13": bucket(tokens: 1_000_000, requests: 10, input: 10_000, cached: 980_000, output: 10_000)]
        )
        try write(record: first, named: "session-alpha", root: root)
        let reader = LocalAgentLogReader(root: root, kind: .deepSeekHarness)
        let firstReport = try await readReport(reader)
        XCTAssertEqual(firstReport.dailyUsage.first?.totalTokens, 1_000_000)

        var grown = first
        grown["rows"] = rows(
            openTurn: false, boundaryKind: "end", openStep: false,
            lastMessage: now.addingTimeInterval(-30), activeQuestions: 0,
            days: ["2026-12-13": bucket(tokens: 1_500_000, requests: 12, input: 20_000, cached: 1_460_000, output: 20_000)]
        )
        try write(record: grown, named: "session-alpha", root: root)
        let secondReport = try await readReport(reader)
        XCTAssertEqual(secondReport.dailyUsage.first?.totalTokens, 1_500_000)
        XCTAssertEqual(secondReport.dailyUsage.first?.requests, 12)
        XCTAssertEqual(secondReport.dailyUsage.first?.inputTokens, 20_000)
    }

    func testMalformedSnapshotIsSkippedWithoutStoppingTheRead() async throws {
        let root = try temporaryRoot()
        defer { try? fileManager.removeItem(at: root) }
        let directory = root.appendingPathComponent("会话状态/storages/session_projcache/sessions", isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        try Data("{\"record\":".utf8).write(to: directory.appendingPathComponent("broken.json"))
        try fileManager.setAttributes([.modificationDate: now], ofItemAtPath: directory.appendingPathComponent("broken.json").path)

        let reader = LocalAgentLogReader(root: root, kind: .deepSeekHarness)
        let result = try await reader.refresh(now: now, calendar: calendar)
        XCTAssertNil(result.report)
        XCTAssertEqual(result.skippedFiles, 1)
    }

    func testMissingProjectionDirectoryReturnsAnEmptySnapshot() async throws {
        let root = try temporaryRoot()
        defer { try? fileManager.removeItem(at: root) }
        let reader = LocalAgentLogReader(root: root, kind: .deepSeekHarness)
        let result = try await reader.refresh(now: now, calendar: calendar)
        XCTAssertNil(result.report)
        XCTAssertEqual(result.skippedFiles, 0)
    }

    func testAcceptsTheHomeDirectoryStoragesLayout() async throws {
        let root = try temporaryRoot()
        defer { try? fileManager.removeItem(at: root) }
        let directory = root.appendingPathComponent("storages/session_projcache/sessions", isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent("session-home.json")
        let data = try JSONSerialization.data(withJSONObject: [
            "version": 7,
            "record": snapshot(
                openTurn: false, boundaryKind: "end", openStep: false,
                createdAt: now.addingTimeInterval(-600), lastMessage: now.addingTimeInterval(-60),
                days: ["2026-12-13": bucket(tokens: 42_000, requests: 1, input: 2_000, cached: 39_000, output: 1_000)]
            )
        ])
        try data.write(to: file)
        try fileManager.setAttributes([.modificationDate: now], ofItemAtPath: file.path)

        let reader = LocalAgentLogReader(root: root, kind: .deepSeekHarness)
        let report = try await readReport(reader)
        XCTAssertEqual(report.dailyUsage.first?.totalTokens, 42_000)
    }

    // MARK: - Fixtures

    private func readReport(_ reader: LocalAgentLogReader) async throws -> AgentBridgeReport {
        let snapshot = try await reader.refresh(now: now, calendar: calendar)
        return try XCTUnwrap(snapshot.report)
    }

    private func snapshot(
        openTurn: Bool, boundaryKind: String, openStep: Bool,
        createdAt: Date, lastMessage: Date, activeQuestions: Int = 0,
        days: [String: [String: Any]] = [:]
    ) -> [String: Any] {
        [
            "identity": [
                "formatVersion": 4,
                "createdAt": milliseconds(createdAt),
                "cwd": "/Users/example/PrivateWorkspace",
                "isSeeded": false,
                "inheritedEventCount": 0
            ],
            "rows": rows(
                openTurn: openTurn, boundaryKind: boundaryKind, openStep: openStep,
                lastMessage: lastMessage, activeQuestions: activeQuestions, days: days
            )
        ]
    }

    private func rows(
        openTurn: Bool, boundaryKind: String, openStep: Bool,
        lastMessage: Date, activeQuestions: Int, days: [String: [String: Any]]
    ) -> [String: Any] {
        [
            "turnBoundary": [
                "ver": 2, "seq": 30,
                "val": [
                    "openTurnStartSeq": openTurn ? (4 as Any) : NSNull(),
                    "lastStepStartSeq": 30,
                    "lastStepBoundary": ["kind": boundaryKind, "seq": 30],
                    "lastTurn": 1
                ]
            ],
            "sessionStats": [
                "ver": 1, "seq": 30,
                "val": [
                    "turns": 1, "steps": 3,
                    "openStep": openStep
                        ? (["turn": 1, "step": 3, "startTime": milliseconds(lastMessage), "firstTokenTime": NSNull()] as Any)
                        : NSNull(),
                    "pendingCalls": [:]
                ]
            ],
            "approvalState": ["ver": 1, "seq": 30, "val": ["policy": "ask", "turnOpen": openTurn]],
            "userQuestions": [
                "ver": 2, "seq": 30,
                "val": [
                    "inheritedEventCount": 0, "timed": true,
                    "questions": [
                        "active": activeQuestions > 0 ? [["id": "question-1"]] : [],
                        "settled": []
                    ]
                ]
            ],
            "timeContext": ["ver": 3, "seq": 30, "val": ["lastMessageTime": milliseconds(lastMessage)]],
            "contextActivity": ["ver": 7, "seq": 30, "val": ["days": days]],
            "title": ["ver": 1, "seq": 30, "val": "PRIVATE PROMPT"],
            "turnOutline": [
                "ver": 2, "seq": 30,
                "val": ["turns": [["turn": 1, "prompt": "PRIVATE PROMPT", "response": "PRIVATE RESPONSE"]]]
            ]
        ]
    }

    private func bucket(tokens: Int64, requests: Int64, input: Int64, cached: Int64, output: Int64) -> [String: Any] {
        [
            "tokens": tokens,
            "requests": requests,
            "cost": [
                "deepseek-account": [
                    "deepseek-flash": [
                        "off": [
                            "uncached": input,
                            "cacheRead": cached,
                            "cacheWrite": 0,
                            "output": output
                        ]
                    ]
                ]
            ]
        ]
    }

    private func milliseconds(_ date: Date) -> Int64 {
        Int64((date.timeIntervalSince1970 * 1_000).rounded())
    }

    private func write(record: [String: Any], named: String, root: URL) throws {
        let directory = root.appendingPathComponent("会话状态/storages/session_projcache/sessions", isDirectory: true)
        try fileManager.createDirectory(at: directory, withIntermediateDirectories: true)
        let file = directory.appendingPathComponent(named + ".json")
        let data = try JSONSerialization.data(withJSONObject: ["version": 7, "record": record])
        try data.write(to: file)
        try fileManager.setAttributes([.modificationDate: now], ofItemAtPath: file.path)
    }

    private func temporaryRoot() throws -> URL {
        let root = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }
}
