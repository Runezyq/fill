import SQLite3
import XCTest
@testable import FillCore

final class AntigravityTelemetryTests: XCTestCase {
    private var tempDir: URL!

    override func setUpWithError() throws {
        tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("FillAgyTests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: tempDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: tempDir)
    }

    func testReadsSummariesDatabaseAndClassifiesPhases() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let dbURL = tempDir.appendingPathComponent("conversation_summaries.db")
        try createFixtureDB(at: dbURL, rows: [
            ("conv-run", "Implement Island", 12, isoSpace(now.addingTimeInterval(-5)), #"["file:///Users/demo/Fill"]"#, "CASCADE_RUN_STATUS_RUNNING", 1, 0),
            ("conv-idle", "Old Refactor", 44, isoSpace(now.addingTimeInterval(-600)), #"["file:///Users/demo/Notes"]"#, "CASCADE_RUN_STATUS_IDLE", 0, 0),
            ("conv-kill", "Aborted Run", 3, isoSpace(now.addingTimeInterval(-20)), "", "CASCADE_RUN_STATUS_RUNNING", 0, 1)
        ])

        let reader = AntigravityLogReader(rootURL: tempDir)
        let snap = try await reader.refresh(now: now)
        XCTAssertEqual(snap.sessions.count, 3)

        let running = try XCTUnwrap(snap.sessions.first { $0.id == "conv-run" })
        XCTAssertEqual(running.phase(at: now), .running)
        XCTAssertEqual(running.workspaceName, "Fill")
        XCTAssertEqual(running.stepCount, 12)

        let idle = try XCTUnwrap(snap.sessions.first { $0.id == "conv-idle" })
        XCTAssertEqual(idle.phase(at: now), .completed)

        let killed = try XCTUnwrap(snap.sessions.first { $0.id == "conv-kill" })
        XCTAssertEqual(killed.phase(at: now), .stopped)
    }

    func testReadsTranscriptMetadataAndDetectsAskQuestionWait() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let logsDir = tempDir
            .appendingPathComponent("brain/conv-ask/.system_generated/logs", isDirectory: true)
        try FileManager.default.createDirectory(at: logsDir, withIntermediateDirectories: true)
        let t1 = now.addingTimeInterval(-15).ISO8601Format()
        let t2 = now.addingTimeInterval(-4).ISO8601Format()
        let lines = [
            #"{"step_index":0,"source":"USER_EXPLICIT","type":"USER_INPUT","status":"DONE","created_at":"\#(t1)","content":"secret prompt"}"#,
            #"{"step_index":1,"source":"MODEL","type":"PLANNER_RESPONSE","status":"DONE","created_at":"\#(t2)","tool_calls":[{"name":"run_command"},{"name":"ask_question"}]}"#
        ].joined(separator: "\n") + "\n"
        try lines.write(to: logsDir.appendingPathComponent("transcript.jsonl"), atomically: true, encoding: .utf8)

        let reader = AntigravityLogReader(rootURL: tempDir)
        let snap = try await reader.refresh(now: now)
        let session = try XCTUnwrap(snap.sessions.first { $0.id == "conv-ask" })
        XCTAssertEqual(session.phase(at: now), .waitingForInput)
        XCTAssertEqual(session.stepCount, 2)
        XCTAssertTrue(session.activities.contains { $0.kind == .command })
    }

    func testCombinedLiveProgressAggregatesCodexAndAntigravity() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var codexAcc = CodexTelemetryAccumulator(fileID: "codex-1")
        codexAcc.consume(line: Data(#"{"type":"event_msg","timestamp":"\#(now.addingTimeInterval(-10).ISO8601Format())","payload":{"type":"task_started"}}"#.utf8))
        let codexSnap = CodexMonitorSnapshot(sessions: [codexAcc.snapshot()], quota: nil, scannedAt: now, warnings: 0, bytesRead: 0)

        let agySession = AntigravitySessionSnapshot(
            id: "agy-1",
            title: "Build UI",
            workspaceName: "Fill",
            stepCount: 8,
            lastActivityAt: now.addingTimeInterval(-3),
            activities: [CodexActivity(timestamp: now.addingTimeInterval(-3), kind: .fileChange)],
            phase: .running
        )
        let agySnap = AntigravityMonitorSnapshot(sessions: [agySession], scannedAt: now, warnings: 0)

        let combined = DevLiveProgressSnapshot.make(
            codexSnapshot: codexSnap,
            codexConnected: true,
            antigravitySnapshot: agySnap,
            antigravityConnected: true,
            now: now
        )
        XCTAssertTrue(combined.isActive)
        XCTAssertEqual(combined.totalActiveCount, 2)
        XCTAssertEqual(combined.codexActiveCount, 1)
        XCTAssertEqual(combined.antigravityActiveCount, 1)
        XCTAssertEqual(combined.activeSources, [.antigravity, .codex])
        XCTAssertEqual(combined.sourceHeadline, "Antigravity · Codex")
        XCTAssertEqual(combined.activityStepLabel, "正在修改文件")

        let state = try XCTUnwrap(combined.activeTaskState)
        XCTAssertEqual(state.taskCount, 2)
        XCTAssertEqual(state.phase, .running)
        let encoded = try JSONEncoder().encode(state)
        let keys = try XCTUnwrap(JSONSerialization.jsonObject(with: encoded) as? [String: Any]).keys
        XCTAssertEqual(Set(keys), Set(["phase", "taskCount"]))
    }

    func testTranscriptExposesSpecificToolStepsInLiveProgress() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let logs = tempDir.appendingPathComponent("brain/conv-tools/.system_generated/logs", isDirectory: true)
        try FileManager.default.createDirectory(at: logs, withIntermediateDirectories: true)
        let names = ["read_file", "search_web", "invoke_subagent"]
        let lines = names.enumerated().map { offset, name in
            let stamp = now.addingTimeInterval(Double(offset - names.count)).ISO8601Format()
            return #"{"type":"PLANNER_RESPONSE","source":"MODEL","status":"DONE","created_at":"\#(stamp)","tool_calls":[{"name":"\#(name)"}]}"#
        }
        try (lines.joined(separator: "\n") + "\n").write(to: logs.appendingPathComponent("transcript.jsonl"), atomically: true, encoding: .utf8)

        let snapshot = try await AntigravityLogReader(rootURL: tempDir).refresh(now: now)
        let progress = DevLiveProgressSnapshot.make(
            codexSnapshot: nil, codexConnected: false,
            antigravitySnapshot: snapshot, antigravityConnected: true, now: now
        )
        XCTAssertEqual(snapshot.sessions.first?.activities.map(\.kind), [.fileLookup, .webSearch, .collaboration])
        XCTAssertEqual(progress.latestActivityKind?.capsuleLabel, "子任务协作")
    }

    func testAccountQuotaFileSupportsIdleStartAndKeepsModelPoolsSeparate() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let root = tempDir.appendingPathComponent("plugin_data/fill-quota", isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        let accountFile = root.appendingPathComponent("account-quota.json")
        let observed = now.ISO8601Format()
        let reset = now.addingTimeInterval(3600).ISO8601Format()
        try """
        {
          "schemaVersion": 1,
          "updatedAt": "\(observed)",
          "pools": [
            {
              "id": "gemini",
              "fiveHour": {"remainingPercent": 100, "usedPercent": 0, "observedAt": "\(observed)", "resetsAt": "\(reset)"},
              "weekly": {"remainingPercent": 50, "usedPercent": 50, "observedAt": "\(observed)"}
            },
            {"id": "3p", "weekly": {"remainingPercent": 75, "usedPercent": 25, "observedAt": "\(observed)"}}
          ]
        }
        """.write(to: accountFile, atomically: true, encoding: .utf8)

        let reader = AntigravityLogReader(rootURL: tempDir)
        let first = try await reader.refresh(now: now)
        XCTAssertTrue(first.sessions.isEmpty)
        XCTAssertEqual(first.quotaBridge?.fiveHour?.remainingPercent, 100)
        XCTAssertEqual(first.quotaBridge?.fiveHour?.resetsAt, now.addingTimeInterval(3600))
        XCTAssertEqual(first.quotaBridge?.weekly?.remainingPercent, 50)
        let accountQuota = try XCTUnwrap(first.accountQuota)
        XCTAssertEqual(accountQuota.updatedAt, now)
        XCTAssertEqual(accountQuota.pools.map(\.id), ["gemini", "3p"])
        XCTAssertEqual(accountQuota.pools.first { $0.id == "3p" }?.weekly?.remainingPercent, 75)
        let targets = await reader.watchTargets()
        XCTAssertTrue(targets.contains(accountFile))

        let previous = now.addingTimeInterval(-600).ISO8601Format()
        try """
        {
          "schemaVersion": 1,
          "source": "plugin-transcripts",
          "updatedAt": "\(previous)",
          "activeModel": "claude-example",
          "todayUsage": {"inputTokens": 100, "outputTokens": 25, "cacheReadTokens": 0, "totalTokens": 125, "requests": 1}
        }
        """.write(to: root.appendingPathComponent("quota-bridge.json"), atomically: true, encoding: .utf8)
        let second = try await reader.refresh(now: now)
        XCTAssertNil(second.quotaBridge?.fiveHour)
        XCTAssertEqual(second.quotaBridge?.weekly?.remainingPercent, 75)
        XCTAssertEqual(second.quotaBridge?.quotaObservedAt, now)
        XCTAssertEqual(second.quotaBridge?.updatedAt, now.addingTimeInterval(-600))
        XCTAssertEqual(second.quotaBridge?.todayUsage?.effectiveTotalTokens, 125)
        XCTAssertEqual(second.accountQuota, accountQuota)
    }

    func testAccountQuotaKeepsAvailablePoolWhenDefaultPoolIsMissing() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let folder = tempDir.appendingPathComponent("plugin_data/fill-quota", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let observed = now.ISO8601Format()
        try """
        {
          "schemaVersion": 1,
          "updatedAt": "\(observed)",
          "pools": [{
            "id": "3p",
            "fiveHour": {"remainingPercent": 100, "usedPercent": 0, "observedAt": "\(observed)"},
            "weekly": {"remainingPercent": 86, "usedPercent": 14, "observedAt": "\(observed)"}
          }]
        }
        """.write(to: folder.appendingPathComponent("account-quota.json"), atomically: true, encoding: .utf8)

        let snapshot = try await AntigravityLogReader(rootURL: tempDir).refresh(now: now)
        let pool = try XCTUnwrap(snapshot.accountQuota?.pools.first)
        XCTAssertEqual(pool.id, "3p")
        XCTAssertEqual(pool.fiveHour?.remainingPercent, 100)
        XCTAssertNil(pool.fiveHour?.resetsAt)
        XCTAssertEqual(pool.weekly?.remainingPercent, 86)
    }

    func testReadsPluginQuotaBridgeAndIncludesWatchTarget() async throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let brainDir = tempDir.appendingPathComponent("brain", isDirectory: true)
        let bridgeDir = tempDir.appendingPathComponent("plugin_data/fill-quota", isDirectory: true)
        try FileManager.default.createDirectory(at: brainDir, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: bridgeDir, withIntermediateDirectories: true)

        let bridgeJSON = """
        {
          "schemaVersion": 1,
          "pluginVersion": "1.0.0",
          "source": "plugin+quota",
          "updatedAt": "\(now.ISO8601Format())",
          "hookEvent": "PostInvocation",
          "activeModel": "gemini-4-neon-high",
          "poolName": "gemini",
          "fiveHour": {
            "remainingPercent": 29.53,
            "usedPercent": 70.47,
            "resetsAt": "\(now.addingTimeInterval(3600).ISO8601Format())",
            "observedAt": "\(now.addingTimeInterval(-60).ISO8601Format())",
            "tokens": 12500000,
            "requests": 92,
            "estimatedCostUSD": 12.4
          },
          "weekly": {
            "remainingPercent": 82.19,
            "usedPercent": 17.81,
            "resetsAt": "\(now.addingTimeInterval(86400 * 5).ISO8601Format())",
            "observedAt": "\(now.addingTimeInterval(-60).ISO8601Format())",
            "tokens": 34183446,
            "requests": 127,
            "estimatedCostUSD": 20.49
          },
          "currentSession": {
            "conversationId": "conv-1",
            "model": "gemini-4-neon-high",
            "inputTokens": 218000,
            "outputTokens": 36000,
            "cacheReadTokens": 2600000,
            "totalTokens": 254000,
            "requests": 18,
            "lastActivityAt": "\(now.ISO8601Format())"
          },
          "todayUsage": {
            "inputTokens": 4300000,
            "outputTokens": 360000,
            "cacheReadTokens": 32000000,
            "totalTokens": 4660000,
            "requests": 140
          }
        }
        """
        let bridgeFile = bridgeDir.appendingPathComponent("quota-bridge.json")
        try bridgeJSON.write(to: bridgeFile, atomically: true, encoding: .utf8)

        let reader = AntigravityLogReader(rootURL: tempDir)
        let targets = await reader.watchTargets()
        XCTAssertTrue(targets.contains { $0.lastPathComponent == "quota-bridge.json" })

        let snap = try await reader.refresh(now: now)
        let bridge = try XCTUnwrap(snap.quotaBridge)
        XCTAssertEqual(bridge.source, "plugin+quota")
        XCTAssertEqual(bridge.activeModel, "gemini-4-neon-high")
        XCTAssertEqual(bridge.fiveHour?.remainingPercent, 29.53)
        XCTAssertEqual(bridge.fiveHour?.usedPercent, 70.47)
        XCTAssertEqual(bridge.fiveHour?.isCurrent(at: now), true)
        XCTAssertEqual(bridge.weekly?.remainingPercent, 82.19)
        XCTAssertEqual(bridge.currentSession?.totalTokens, 254000)
        XCTAssertEqual(bridge.currentSession?.effectiveTotalTokens, 2_854_000)
        XCTAssertEqual(bridge.todayUsage?.requests, 140)
        XCTAssertEqual(bridge.todayUsage?.effectiveTotalTokens, 36_660_000)
        XCTAssertEqual(AntigravityQuotaBridgeSnapshot.formatTokens(4_660_000), "4.7M")
    }

    func testScansAllHistoricalTranscriptsForDailyTokensIncludingCacheReads() async throws {
        let cal = DateCodec.gregorianCalendar(.current)
        let day1 = cal.date(from: DateComponents(year: 2026, month: 12, day: 1, hour: 12, minute: 0))!
        let day2 = cal.date(from: DateComponents(year: 2026, month: 12, day: 6, hour: 15, minute: 30))!

        let conv1 = tempDir.appendingPathComponent("brain/conv-old/.system_generated/logs", isDirectory: true)
        let conv2 = tempDir.appendingPathComponent("brain/conv-new/.system_generated/logs", isDirectory: true)
        try FileManager.default.createDirectory(at: conv1, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: conv2, withIntermediateDirectories: true)

        let line1 = #"{"type":"PLANNER_RESPONSE","source":"MODEL","status":"DONE","model":"gemini-4-neon-high","input_tokens":10000,"cache_read_tokens":90000,"output_tokens":5000,"created_at":"\#(day1.ISO8601Format())"}"# + "\n"
        let line2 = #"{"type":"PLANNER_RESPONSE","source":"MODEL","status":"DONE","model":"gemini-4-neon-high","input_tokens":20000,"cache_read_tokens":180000,"output_tokens":10000,"created_at":"\#(day2.ISO8601Format())"}"# + "\n"
        try line1.write(to: conv1.appendingPathComponent("transcript.jsonl"), atomically: true, encoding: .utf8)
        try line2.write(to: conv2.appendingPathComponent("transcript.jsonl"), atomically: true, encoding: .utf8)

        try createFixtureDB(at: tempDir.appendingPathComponent("conversation_summaries.db"), rows: [
            ("conv-old", "One", 1, isoSpace(day1), #"["file:///a/Fill%20App"]"#, "IDLE", 0, 0),
            ("conv-new", "Two", 1, isoSpace(day2), #"["file:///a/Fill","file:///b/Fill"]"#, "IDLE", 0, 0)
        ])
        let reader = AntigravityLogReader(rootURL: tempDir)
        let snap = try await reader.refresh(now: day2)
        XCTAssertEqual(snap.projectUsage["/a/Fill App"]?.first?.effectiveTotalTokens, 105_000)
        XCTAssertEqual(snap.projectUsage[""]?.first?.effectiveTotalTokens, 210_000)
        XCTAssertEqual(snap.dailyTokenUsage.count, 2)
        XCTAssertEqual(snap.dailyTokenUsage[0].date, "2026-12-01")
        XCTAssertEqual(snap.dailyTokenUsage[0].effectiveTotalTokens, 105_000)
        XCTAssertEqual(snap.dailyTokenUsage[1].date, "2026-12-06")
        XCTAssertEqual(snap.dailyTokenUsage[1].effectiveTotalTokens, 210_000)
        XCTAssertEqual(snap.dailyTokenUsage[1].cacheReadTokens, 180_000)
    }

    private func isoSpace(_ date: Date) -> String {
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        return formatter.string(from: date).replacingOccurrences(of: "T", with: " ").replacingOccurrences(of: "Z", with: "+00:00")
    }

    private func createFixtureDB(
        at url: URL,
        rows: [(String, String, Int, String, String, String, Int, Int)]
    ) throws {
        var db: OpaquePointer?
        XCTAssertEqual(sqlite3_open(url.path, &db), SQLITE_OK)
        defer { sqlite3_close(db) }
        let createSQL = """
        CREATE TABLE conversation_summaries (
            conversation_id TEXT PRIMARY KEY,
            title TEXT NOT NULL DEFAULT "",
            step_count INTEGER NOT NULL DEFAULT 0,
            last_modified_time DATETIME NOT NULL,
            workspace_uris TEXT NOT NULL,
            status TEXT NOT NULL DEFAULT "",
            not_fully_idle NUMERIC NOT NULL DEFAULT 0,
            killed NUMERIC NOT NULL DEFAULT 0
        );
        """
        XCTAssertEqual(sqlite3_exec(db, createSQL, nil, nil, nil), SQLITE_OK)
        let insertSQL = """
        INSERT INTO conversation_summaries
        (conversation_id, title, step_count, last_modified_time, workspace_uris, status, not_fully_idle, killed)
        VALUES (?, ?, ?, ?, ?, ?, ?, ?);
        """
        for row in rows {
            var stmt: OpaquePointer?
            XCTAssertEqual(sqlite3_prepare_v2(db, insertSQL, -1, &stmt, nil), SQLITE_OK)
            defer { sqlite3_finalize(stmt) }
            sqlite3_bind_text(stmt, 1, (row.0 as NSString).utf8String, -1, nil)
            sqlite3_bind_text(stmt, 2, (row.1 as NSString).utf8String, -1, nil)
            sqlite3_bind_int(stmt, 3, Int32(row.2))
            sqlite3_bind_text(stmt, 4, (row.3 as NSString).utf8String, -1, nil)
            sqlite3_bind_text(stmt, 5, (row.4 as NSString).utf8String, -1, nil)
            sqlite3_bind_text(stmt, 6, (row.5 as NSString).utf8String, -1, nil)
            sqlite3_bind_int(stmt, 7, Int32(row.6))
            sqlite3_bind_int(stmt, 8, Int32(row.7))
            XCTAssertEqual(sqlite3_step(stmt), SQLITE_DONE)
        }
    }

    func testParseTimestampRejectsGoZeroAndEpochDates() {
        XCTAssertNil(AntigravityLogReader.parseTimestamp("0001-01-01T00:00:00Z"))
        XCTAssertNil(AntigravityLogReader.parseTimestamp("0001-01-01 00:00:00"))
        XCTAssertNil(AntigravityLogReader.parseTimestamp("1970-01-01T00:00:00Z"))
        XCTAssertNotNil(AntigravityLogReader.parseTimestamp("2026-12-13T04:36:52.123Z"))
    }
}
