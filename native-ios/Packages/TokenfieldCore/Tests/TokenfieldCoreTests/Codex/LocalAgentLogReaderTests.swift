import Foundation
import SQLite3
import XCTest
@testable import TokenfieldCore

final class LocalAgentLogReaderTests: XCTestCase {
    private let now = Date(timeIntervalSince1970: 1_796_808_660) // 2026-12-09T09:31:00Z
    private let recorded = "2026-12-09T09:30:00Z"
    private let fileManager = FileManager.default

    func testQwenReadsLiveRequestsAndAppendsWithoutDuplicateUsage() async throws {
        let root = try temporaryRoot()
        defer { try? fileManager.removeItem(at: root) }
        let file = root.appendingPathComponent("projects/project/chats/session.jsonl")
        let timestamp = Int64(now.timeIntervalSince1970 * 1_000) - 10_000
        let event: [String: Any] = [
            "event.name": "request_lifecycle", "executionId": "execution", "phase": "started", "startedAt": timestamp
        ]
        let lifecycle: [String: Any] = [
            "timestamp": recorded, "sessionId": "qwen-1", "type": "system", "subtype": "ui_telemetry",
            "systemPayload": ["uiEvent": event]
        ]
        let response: [String: Any] = [
            "timestamp": recorded, "sessionId": "qwen-1", "type": "assistant", "uuid": "request-1",
            "usageMetadata": ["promptTokenCount": 70, "cachedContentTokenCount": 30, "candidatesTokenCount": 25, "thoughtsTokenCount": 5],
            "message": ["parts": [["text": "private fixture prompt"]]]
        ]
        try write([lifecycle, response], to: file)
        let reader = LocalAgentLogReader(root: root, kind: .qwenCode)
        let initial = try await reader.refresh(now: now, calendar: utc)
        let report = try XCTUnwrap(initial.report)
        XCTAssertEqual(report.activeSessions(at: now).count, 1)
        XCTAssertEqual(report.dailyUsage.first?.totalTokens, 100)
        XCTAssertEqual(report.dailyUsage.first?.requests, 1)
        XCTAssertEqual(report.sessions.first?.title, "Qwen Code")

        var ended = lifecycle
        var end = event
        end["phase"] = "ended"
        end["endedAt"] = timestamp + 2_000
        ended["systemPayload"] = ["uiEvent": end]
        let handle = try FileHandle(forWritingTo: file)
        defer { try? handle.close() }
        try handle.seekToEnd()
        let finalLine = try line(ended)
        try handle.write(contentsOf: finalLine.prefix(20))
        let partial = try await reader.refresh(now: now, calendar: utc)
        XCTAssertEqual(partial.report?.activeSessions(at: now).count, 1)

        try handle.write(contentsOf: finalLine.dropFirst(20))
        try handle.write(contentsOf: line(response))
        let finished = try await reader.refresh(now: now, calendar: utc)
        XCTAssertEqual(finished.report?.sessions.first?.phase(at: now), .unknown)
        XCTAssertEqual(finished.report?.dailyUsage.first?.totalTokens, 100)
        XCTAssertEqual(finished.report?.dailyUsage.first?.requests, 1)

        var replacement = response
        replacement["uuid"] = "new-request"
        replacement["usageMetadata"] = ["totalTokenCount": 30]
        replacement["ignored"] = String(repeating: "x", count: 4096)
        try handle.truncate(atOffset: 0)
        try handle.seek(toOffset: 0)
        try handle.write(contentsOf: line(replacement))
        let rewritten = try await reader.refresh(now: now, calendar: utc)
        XCTAssertEqual(rewritten.report?.dailyUsage.first?.totalTokens, 30)
        XCTAssertEqual(rewritten.report?.dailyUsage.first?.requests, 1)
    }

    func testWorkBuddyUsesOwnAccountingAndNeverInfersRunningFromRecentWrites() async throws {
        let root = try temporaryRoot()
        defer { try? fileManager.removeItem(at: root) }
        let file = root.appendingPathComponent("projects/project/session.jsonl")
        let row: [String: Any] = [
            "timestamp": recorded, "sessionId": "wb-1", "type": "assistant",
            "message": ["id": "request-1", "usage": ["input_tokens": 1000, "output_tokens": 50, "cache_read_input_tokens": 900]]
        ]
        try write([row, row], to: file)
        let reader = LocalAgentLogReader(root: root, kind: .workBuddy)
        let result = try await reader.refresh(now: now, calendar: utc)
        XCTAssertEqual(result.report?.dailyUsage.first?.totalTokens, 1050)
        XCTAssertEqual(result.report?.dailyUsage.first?.requests, 1)
        XCTAssertEqual(result.report?.sessions.first?.phase(at: now), .unknown)
        XCTAssertEqual(result.report?.activeSessions(at: now).count, 0)
    }

    func testMiniMaxReadsNativeSQLiteAndLeavesTheDatabaseAndWALUntouched() async throws {
        let root = try temporaryRoot()
        defer { try? fileManager.removeItem(at: root) }
        let db = root.appendingPathComponent("v2/sqlite/runtime-state.sqlite")
        try fileManager.createDirectory(at: db.deletingLastPathComponent(), withIntermediateDirectories: true)
        let database = try openDatabase(db)
        defer { sqlite3_close(database) }
        let start = Int64((now.timeIntervalSince1970 - 15) * 1_000)
        let expiry = start + 60_000
        try execute(database, """
            PRAGMA journal_mode=WAL;
            CREATE TABLE local_runtime_token_usage (id INTEGER PRIMARY KEY, session_id TEXT, ts INTEGER,
              input_tokens INTEGER, output_tokens INTEGER, cache_read_tokens INTEGER, cache_write_tokens INTEGER);
            INSERT INTO local_runtime_token_usage VALUES (1, 'mm-1', \(start), 95, 20, 80, 5);
            CREATE TABLE local_runtime_turn_ingress (turn_id TEXT, session_id TEXT, status TEXT,
              accepted_at_ms INTEGER, completed_at_ms INTEGER);
            CREATE TABLE local_runtime_session_locks (session_id TEXT, expires_at_ms INTEGER);
            INSERT INTO local_runtime_turn_ingress VALUES ('turn-1', 'mm-1', 'accepted', \(start), NULL);
            INSERT INTO local_runtime_session_locks VALUES ('mm-1', \(expiry));
            """)
        let vendorFiles = [db] + ["-wal", "-shm"].map { URL(fileURLWithPath: db.path + $0) }
        let before = try vendorFiles.map { try Data(contentsOf: $0) }
        let reader = LocalAgentLogReader(root: root, kind: .miniMaxCode)
        let initial = try await reader.refresh(now: now, calendar: utc)
        XCTAssertEqual(initial.report?.dailyUsage.first?.totalTokens, 200)
        XCTAssertEqual(initial.report?.activeSessions(at: now).count, 1)
        XCTAssertEqual(try vendorFiles.map { try Data(contentsOf: $0) }, before)

        let expired = try await reader.refresh(now: now.addingTimeInterval(61), calendar: utc)
        XCTAssertEqual(expired.report?.activeSessions(at: now.addingTimeInterval(61)).count, 0)
    }

    func testMiniMaxTranscriptTakesPrecedenceOverItsDatabaseCopy() async throws {
        let root = try temporaryRoot()
        defer { try? fileManager.removeItem(at: root) }
        let file = root.appendingPathComponent("v2/sessions/2026/12/09/09-30-00-session_bW0tMQ/messages.jsonl")
        let row: [String: Any] = [
            "message_id": "mm-r1",
            "message": ["role": "assistant", "timestamp": Int64(now.timeIntervalSince1970 * 1_000),
                        "usage": ["input": 20, "output": 14, "cacheRead": 100, "cacheWrite": 3, "totalTokens": 137]]
        ]
        try write([row, row], to: file)
        let db = root.appendingPathComponent("v2/sqlite/runtime-state.sqlite")
        try fileManager.createDirectory(at: db.deletingLastPathComponent(), withIntermediateDirectories: true)
        let database = try openDatabase(db)
        defer { sqlite3_close(database) }
        let timestamp = Int64(now.timeIntervalSince1970 * 1_000)
        try execute(database, """
            CREATE TABLE local_runtime_token_usage (id INTEGER PRIMARY KEY, session_id TEXT, ts INTEGER,
              input_tokens INTEGER, output_tokens INTEGER, cache_read_tokens INTEGER, cache_write_tokens INTEGER);
            INSERT INTO local_runtime_token_usage VALUES (1, 'mm-1', \(timestamp), 20, 14, 100, 3);
            """)
        let reader = LocalAgentLogReader(root: root, kind: .miniMaxCode)
        let result = try await reader.refresh(now: now, calendar: utc)
        XCTAssertEqual(result.report?.dailyUsage.first?.totalTokens, 137)
        XCTAssertEqual(result.report?.dailyUsage.first?.requests, 1)
        XCTAssertEqual(result.report?.sessions.first?.id, LocalAgentLogReader.id(for: "mm-1"))
    }

    func testUnrelatedFilesAndLinkedWorkspacesAreIgnored() async throws {
        let root = try temporaryRoot()
        let outside = try temporaryRoot()
        defer {
            try? fileManager.removeItem(at: root)
            try? fileManager.removeItem(at: outside)
        }
        let record: [String: Any] = [
            "type": "assistant", "uuid": "test", "timestamp": recorded, "usageMetadata": ["totalTokenCount": 100]
        ]
        try write([record], to: root.appendingPathComponent("logs/diagnostic.jsonl"))
        try write([record], to: outside.appendingPathComponent("chats/session.jsonl"))
        let projects = root.appendingPathComponent("projects")
        try fileManager.createDirectory(at: projects, withIntermediateDirectories: true)
        try fileManager.createSymbolicLink(at: projects.appendingPathComponent("unrelated"), withDestinationURL: outside)
        let reader = LocalAgentLogReader(root: root, kind: .qwenCode)
        let result = try await reader.refresh(now: now, calendar: utc)
        XCTAssertNil(result.report)
    }

    private var utc: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        return calendar
    }

    private func temporaryRoot() throws -> URL {
        let root = fileManager.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        return root
    }

    private func write(_ rows: [[String: Any]], to file: URL) throws {
        try fileManager.createDirectory(at: file.deletingLastPathComponent(), withIntermediateDirectories: true)
        try rows.reduce(into: Data()) { try $0.append(line($1)) }.write(to: file)
    }

    private func line(_ entry: [String: Any]) throws -> Data {
        var data = try JSONSerialization.data(withJSONObject: entry)
        data.append(10)
        return data
    }

    private func openDatabase(_ url: URL) throws -> OpaquePointer {
        var database: OpaquePointer?
        let result = sqlite3_open(url.path, &database)
        XCTAssertEqual(result, SQLITE_OK)
        return try XCTUnwrap(database)
    }

    private func execute(_ database: OpaquePointer, _ sql: String) throws {
        guard sqlite3_exec(database, sql, nil, nil, nil) == SQLITE_OK else { throw CocoaError(.fileWriteUnknown) }
    }
}
