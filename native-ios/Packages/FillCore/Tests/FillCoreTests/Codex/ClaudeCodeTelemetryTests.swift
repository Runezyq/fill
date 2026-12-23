import Foundation
import XCTest
@testable import FillCore

final class ClaudeCodeTelemetryTests: XCTestCase {
    func testCacheInvalidatesWhenSessionFileIsReplacedWithSameSizeAndModificationDate() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("claude-replacement-\(UUID().uuidString)", isDirectory: true)
        let projectDir = root.appendingPathComponent("projects/test-project", isDirectory: true)
        let fm = FileManager.default
        try fm.createDirectory(at: projectDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let timestamp = ISO8601DateFormatter().string(from: now)
        let running = #"{"type":"assistant","sessionId":"replacement","timestamp":"\#(timestamp)","message":{"stop_reason":"tool_use","content":[]}}"# + "\n"
        let completed = running.replacingOccurrences(of: "tool_use", with: "end_turn")
        XCTAssertEqual(running.utf8.count, completed.utf8.count)

        let file = projectDir.appendingPathComponent("replacement.jsonl")
        try running.write(to: file, atomically: true, encoding: .utf8)
        try fm.setAttributes([.modificationDate: now], ofItemAtPath: file.path)
        let originalAttributes = try fm.attributesOfItem(atPath: file.path)
        let reader = ClaudeCodeLogReader(rootURL: root)
        let initial = try await reader.refresh(now: now)
        XCTAssertEqual(initial.sessions.first?.phase(at: now), .running)
        let unchanged = try await reader.refresh(now: now)
        XCTAssertEqual(unchanged.sessions, initial.sessions)

        // Create the replacement before removing the old file so its inode cannot be reused.
        let replacement = root.appendingPathComponent("replacement.jsonl")
        try completed.write(to: replacement, atomically: true, encoding: .utf8)
        try fm.setAttributes([.modificationDate: now], ofItemAtPath: replacement.path)
        try fm.removeItem(at: file)
        try fm.moveItem(at: replacement, to: file)
        let replacedAttributes = try fm.attributesOfItem(atPath: file.path)
        XCTAssertEqual(originalAttributes[.size] as? NSNumber, replacedAttributes[.size] as? NSNumber)
        XCTAssertEqual(originalAttributes[.modificationDate] as? Date, replacedAttributes[.modificationDate] as? Date)
        let originalID = try XCTUnwrap(originalAttributes[.systemFileNumber] as? NSNumber)
        let replacedID = try XCTUnwrap(replacedAttributes[.systemFileNumber] as? NSNumber)
        XCTAssertNotEqual(originalID, replacedID)

        let refreshed = try await reader.refresh(now: now)
        XCTAssertEqual(refreshed.sessions.count, 1)
        XCTAssertEqual(refreshed.warnings, 0)
        XCTAssertEqual(refreshed.sessions.first?.phase(at: now), .completed)
        let summaries = try await reader.readSessionSummaries(now: now)
        XCTAssertEqual(summaries.first?.phase(at: now), .completed)
    }

    func testCacheReflectsAppendedCompletionOnSameFile() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("claude-append-\(UUID().uuidString)", isDirectory: true)
        let projectDir = root.appendingPathComponent("projects/test-project", isDirectory: true)
        let fm = FileManager.default
        try fm.createDirectory(at: projectDir, withIntermediateDirectories: true)
        defer { try? fm.removeItem(at: root) }

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let timestamp = ISO8601DateFormatter().string(from: now)
        let running = #"{"type":"assistant","sessionId":"append","timestamp":"\#(timestamp)","message":{"stop_reason":"tool_use","content":[]}}"# + "\n"
        let file = projectDir.appendingPathComponent("append.jsonl")
        try running.write(to: file, atomically: true, encoding: .utf8)
        let originalID = try XCTUnwrap(fm.attributesOfItem(atPath: file.path)[.systemFileNumber] as? NSNumber)
        let reader = ClaudeCodeLogReader(rootURL: root)
        let initial = try await reader.refresh(now: now)
        XCTAssertEqual(initial.sessions.first?.phase(at: now), .running)

        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(running.replacingOccurrences(of: "tool_use", with: "end_turn").utf8))
        try handle.close()
        XCTAssertEqual(originalID, try fm.attributesOfItem(atPath: file.path)[.systemFileNumber] as? NSNumber)
        let refreshed = try await reader.refresh(now: now)
        XCTAssertEqual(refreshed.sessions.first?.phase(at: now), .completed)
        let unchanged = try await reader.refresh(now: now)
        XCTAssertEqual(unchanged.sessions, refreshed.sessions)
    }

    func testParsesClaudeCodeToolCallsPrivacySafelyAndDetectsRunning() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("claude-telemetry-\(UUID().uuidString)", isDirectory: true)
        let projectDir = root
            .appendingPathComponent("projects", isDirectory: true)
            .appendingPathComponent("-Users-dev-Desktop-Fill", isDirectory: true)
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let iso = ISO8601DateFormatter()
        let t1 = iso.string(from: now.addingTimeInterval(-20))
        let t2 = iso.string(from: now.addingTimeInterval(-10))
        let t3 = iso.string(from: now.addingTimeInterval(-3))

        let lines = [
            #"{"type":"custom-title","sessionId":"sess-1","customTitle":"Refactor Watcher"}"#,
            #"{"type":"user","sessionId":"sess-1","cwd":"/Users/dev/Desktop/Fill","timestamp":"\#(t1)","message":{"role":"user","content":"SUPER_SECRET_USER_PROMPT"}}"#,
            #"{"type":"assistant","sessionId":"sess-1","cwd":"/Users/dev/Desktop/Fill","requestedModel":"claude-opus-4-6","timestamp":"\#(t2)","message":{"role":"assistant","stop_reason":"tool_use","content":[{"type":"tool_use","id":"tu-1","name":"Bash","input":{"command":"echo SECRET_TOKEN","description":"Run Swift unit tests"}}]}}"#,
            #"{"type":"user","sessionId":"sess-1","timestamp":"\#(t2)","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"tu-1","content":"SECRET_OUTPUT"}]}}"#,
            #"{"type":"assistant","sessionId":"sess-1","cwd":"/Users/dev/Desktop/Fill","requestedModel":"claude-opus-4-6","timestamp":"\#(t3)","message":{"role":"assistant","stop_reason":"tool_use","content":[{"type":"tool_use","id":"tu-2","name":"Edit","input":{"file_path":"/Users/dev/Desktop/Fill/Live.swift","old_string":"SECRET_CODE"}}]}}"#
        ].joined(separator: "\n") + "\n"

        let file = projectDir.appendingPathComponent("sess-1.jsonl")
        try lines.write(to: file, atomically: true, encoding: .utf8)

        let reader = ClaudeCodeLogReader(rootURL: root)
        let snapshot = try await reader.refresh(now: now)

        XCTAssertEqual(snapshot.sessions.count, 1)
        let session = try XCTUnwrap(snapshot.sessions.first)
        XCTAssertEqual(session.id, "sess-1")
        XCTAssertEqual(session.title, "Refactor Watcher")
        XCTAssertEqual(session.workspaceName, "Fill")
        XCTAssertEqual(session.model, "claude-opus-4-6")
        XCTAssertEqual(session.startedAt, now.addingTimeInterval(-20))
        XCTAssertEqual(session.phase(at: now), .running)
        // After 121s with no new writes, running transitions cleanly to quiet
        XCTAssertEqual(session.phase(at: now.addingTimeInterval(125)), .quiet)

        let last = try XCTUnwrap(session.activities.last)
        XCTAssertEqual(last.kind, .fileChange)
        XCTAssertEqual(last.module, "Claude Code · Edit")
        XCTAssertEqual(last.detail, "正在修改 Live.swift")

        // Ensure zero prompts, raw shell commands, or tool outputs leaked into telemetry
        let encoded = String(data: try JSONEncoder().encode(session), encoding: .utf8) ?? ""
        XCTAssertFalse(encoded.contains("SUPER_SECRET_USER_PROMPT"))
        XCTAssertFalse(encoded.contains("SECRET_TOKEN"))
        XCTAssertFalse(encoded.contains("SECRET_OUTPUT"))
        XCTAssertFalse(encoded.contains("SECRET_CODE"))
    }

    func testDetectsWaitingForInputAndEndTurnCompletion() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("claude-input-\(UUID().uuidString)", isDirectory: true)
        let projectDir = root
            .appendingPathComponent("projects", isDirectory: true)
            .appendingPathComponent("-Users-dev-MyApp", isDirectory: true)
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let iso = ISO8601DateFormatter()
        let t1 = iso.string(from: now.addingTimeInterval(-8))
        let t2 = iso.string(from: now.addingTimeInterval(-2))

        let askLine = #"{"type":"assistant","sessionId":"sess-ask","cwd":"/Users/dev/MyApp","timestamp":"\#(t1)","message":{"role":"assistant","stop_reason":"tool_use","content":[{"type":"tool_use","id":"ask-1","name":"AskUserQuestion","input":{}}]}}"# + "\n"
        let file = projectDir.appendingPathComponent("sess-ask.jsonl")
        try askLine.write(to: file, atomically: true, encoding: .utf8)

        let reader = ClaudeCodeLogReader(rootURL: root)
        let waiting = try await reader.refresh(now: now)
        XCTAssertEqual(waiting.sessions.first?.phase(at: now), .waitingForInput)

        // Append user answer + assistant end_turn completion
        let doneLines = [
            #"{"type":"user","sessionId":"sess-ask","timestamp":"\#(t2)","message":{"role":"user","content":[{"type":"tool_result","tool_use_id":"ask-1","content":"ok"}]}}"#,
            #"{"type":"assistant","sessionId":"sess-ask","timestamp":"\#(t2)","message":{"role":"assistant","stop_reason":"end_turn","content":[{"type":"text","text":"Done"}]}}"#
        ].joined(separator: "\n") + "\n"
        let handle = try FileHandle(forWritingTo: file)
        try handle.seekToEnd()
        try handle.write(contentsOf: Data(doneLines.utf8))
        try handle.close()

        let finished = try await reader.refresh(now: now)
        XCTAssertEqual(finished.sessions.first?.phase(at: now), .completed)
    }

    func testClaudeCodeTurnStartResetsOnNewUserMessage() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("claude-turn-reset-\(UUID().uuidString)", isDirectory: true)
        let projectDir = root
            .appendingPathComponent("projects", isDirectory: true)
            .appendingPathComponent("-Users-dev-Fill", isDirectory: true)
        try FileManager.default.createDirectory(at: projectDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let iso = ISO8601DateFormatter()
        let firstMsg = iso.string(from: now.addingTimeInterval(-3600))
        let secondMsg = iso.string(from: now.addingTimeInterval(-12))
        let toolTs = iso.string(from: now.addingTimeInterval(-4))

        let lines = [
            #"{"type":"user","sessionId":"s-reset","cwd":"/Users/dev/Fill","timestamp":"\#(firstMsg)","message":{"role":"user","content":"old turn"}}"#,
            #"{"type":"assistant","sessionId":"s-reset","timestamp":"\#(firstMsg)","message":{"role":"assistant","stop_reason":"end_turn","content":[{"type":"text","text":"done"}]}}"#,
            #"{"type":"user","sessionId":"s-reset","cwd":"/Users/dev/Fill","timestamp":"\#(secondMsg)","message":{"role":"user","content":"new turn"}}"#,
            #"{"type":"assistant","sessionId":"s-reset","timestamp":"\#(toolTs)","message":{"role":"assistant","stop_reason":"tool_use","content":[{"type":"tool_use","id":"t2","name":"Read","input":{"file_path":"/tmp/A.swift"}}]}}"#
        ].joined(separator: "\n") + "\n"

        try lines.write(to: projectDir.appendingPathComponent("s-reset.jsonl"), atomically: true, encoding: .utf8)
        let reader = ClaudeCodeLogReader(rootURL: root)
        let snap = try await reader.refresh(now: now)
        let session = try XCTUnwrap(snap.sessions.first)
        XCTAssertEqual(session.startedAt, now.addingTimeInterval(-12))
        XCTAssertEqual(session.phase(at: now), .running)
    }

    func testDevLiveProgressAggregatesClaudeCodeSource() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let act = CodexActivity(
            timestamp: now.addingTimeInterval(-2),
            kind: .command,
            module: "Claude Code · Bash",
            detail: "Run integration checks"
        )
        let claudeSession = ClaudeCodeSessionSnapshot(
            id: "c1",
            title: "Fill",
            workspaceName: "Fill",
            model: "claude-opus-4-6",
            stepCount: 3,
            lastActivityAt: now.addingTimeInterval(-2),
            activities: [act],
            phase: .running
        )
        let claudeSnap = ClaudeCodeMonitorSnapshot(sessions: [claudeSession], scannedAt: now, warnings: 0)

        let progress = DevLiveProgressSnapshot.make(
            codexSnapshot: nil,
            codexConnected: false,
            antigravitySnapshot: nil,
            antigravityConnected: false,
            claudeCodeSnapshot: claudeSnap,
            claudeCodeConnected: true,
            now: now
        )

        XCTAssertTrue(progress.isActive)
        XCTAssertEqual(progress.claudeCodeActiveCount, 1)
        XCTAssertEqual(progress.totalActiveCount, 1)
        XCTAssertEqual(progress.activeSources, [.claudeCode])
        XCTAssertEqual(progress.sourceHeadline, "Claude Code")
        XCTAssertEqual(progress.latestActivityModule, "Claude Code · Bash")
        XCTAssertEqual(progress.latestActivityDetail, "Run integration checks")
    }

    func testClaudeCodeDailyTokenScanDeduplicatesStreamingLinesAndIncludesSubagents() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("claude-daily-tokens-\(UUID().uuidString)", isDirectory: true)
        let projectDir = root
            .appendingPathComponent("projects/-Users-dev-App", isDirectory: true)
        let subagentDir = projectDir
            .appendingPathComponent("sess-main/subagents", isDirectory: true)
        try FileManager.default.createDirectory(at: subagentDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let iso = ISO8601DateFormatter()
        let ts = iso.string(from: now)
        let expectedDay = DateCodec.day(now, calendar: DateCodec.gregorianCalendar(.current))

        // Three streaming chunks sharing the same message.id must count only once (highest/final usage).
        let mainLines = [
            #"{"type":"assistant","sessionId":"sess-main","cwd":"/a/Fill","requestId":"req-1","timestamp":"\#(ts)","message":{"id":"msg_dup_1","model":"claude-sonnet-4-5","usage":{"input_tokens":1000,"cache_creation_input_tokens":2000,"cache_read_input_tokens":50000,"output_tokens":120},"content":[{"type":"thinking","thinking":"secret"}]}}"#,
            #"{"type":"assistant","sessionId":"sess-main","cwd":"/a/Fill","requestId":"req-1","timestamp":"\#(ts)","message":{"id":"msg_dup_1","model":"claude-sonnet-4-5","usage":{"input_tokens":1000,"cache_creation_input_tokens":2000,"cache_read_input_tokens":50000,"output_tokens":450},"content":[{"type":"text","text":"secret"}]}}"#,
            #"{"type":"assistant","sessionId":"sess-main","cwd":"/a/Fill","requestId":"req-1","timestamp":"\#(ts)","message":{"id":"msg_dup_1","model":"claude-sonnet-4-5","usage":{"input_tokens":1000,"cache_creation_input_tokens":2000,"cache_read_input_tokens":50000,"output_tokens":450},"content":[{"type":"tool_use","id":"tu-1","name":"Read","input":{}}]}}"#
        ].joined(separator: "\n") + "\n"
        try mainLines.write(to: projectDir.appendingPathComponent("sess-main.jsonl"), atomically: true, encoding: .utf8)

        let subLine = #"{"type":"assistant","sessionId":"sess-sub","cwd":"/b/Fill","requestId":"req-2","timestamp":"\#(ts)","message":{"id":"msg_sub_1","model":"claude-sonnet-4-5","usage":{"input_tokens":500,"cache_creation_input_tokens":0,"cache_read_input_tokens":10000,"output_tokens":200},"content":[{"type":"text","text":"ok"}]}}"# + "\n"
        try subLine.write(to: subagentDir.appendingPathComponent("agent-1.jsonl"), atomically: true, encoding: .utf8)

        let reader = ClaudeCodeLogReader(rootURL: root)
        let snapshot = try await reader.refresh(now: now)
        XCTAssertEqual(snapshot.projectUsage["/a/Fill"]?.first?.effectiveTotalTokens, 53_450)
        XCTAssertEqual(snapshot.projectUsage["/b/Fill"]?.first?.effectiveTotalTokens, 10_700)
        XCTAssertEqual(snapshot.dailyTokenUsage.count, 1)
        let dayUsage = try XCTUnwrap(snapshot.dailyTokenUsage.first)
        XCTAssertEqual(dayUsage.date, expectedDay)
        XCTAssertEqual(dayUsage.model, "claude-sonnet-4-5")
        XCTAssertEqual(dayUsage.requests, 2)
        XCTAssertEqual(dayUsage.inputTokens, 1_500)
        XCTAssertEqual(dayUsage.cacheCreationTokens, 2_000)
        XCTAssertEqual(dayUsage.cacheReadTokens, 60_000)
        XCTAssertEqual(dayUsage.outputTokens, 650)
        XCTAssertEqual(dayUsage.effectiveTotalTokens, 64_150)
    }

    func testGeminiCLIDailyTokenScanParsesMessagesAndCachesCleanly() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("gemini-daily-tokens-\(UUID().uuidString)", isDirectory: true)
        let chatsDir = root
            .appendingPathComponent("tmp/proj-hash-1/chats", isDirectory: true)
        try FileManager.default.createDirectory(at: chatsDir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let iso = ISO8601DateFormatter()
        let ts = iso.string(from: now)
        let expectedDay = DateCodec.day(now, calendar: DateCodec.gregorianCalendar(.current))

        let sessionJSON = """
        {
          "sessionId": "gem-1",
          "startTime": "\(ts)",
          "lastUpdated": "\(ts)",
          "messages": [
            { "type": "user", "timestamp": "\(ts)", "content": "SECRET_PROMPT" },
            {
              "type": "gemini",
              "timestamp": "\(ts)",
              "model": "gemini-2.5-pro",
              "content": "SECRET_REPLY",
              "tokens": { "input": 13060, "output": 200, "cached": 8000, "thoughts": 65, "tool": 5, "total": 13330 }
            },
            {
              "type": "gemini",
              "timestamp": "\(ts)",
              "model": "gemini-2.5-pro",
              "tokens": { "input": 2000, "output": 100, "cached": 1000, "thoughts": 0, "tool": 0, "total": 2100 }
            }
          ]
        }
        """
        try sessionJSON.write(to: chatsDir.appendingPathComponent("session-2026-12-07.json"), atomically: true, encoding: .utf8)

        let reader = GeminiCLILogReader(rootURL: root)
        let snap1 = try await reader.refresh(now: now)
        XCTAssertEqual(snap1.dailyTokenUsage.count, 1)
        let dayUsage = try XCTUnwrap(snap1.dailyTokenUsage.first)
        XCTAssertEqual(dayUsage.date, expectedDay)
        XCTAssertEqual(dayUsage.model, "gemini-2.5-pro")
        XCTAssertEqual(dayUsage.requests, 2)
        XCTAssertEqual(dayUsage.inputTokens, 15_060)
        XCTAssertEqual(dayUsage.cachedTokens, 9_000)
        XCTAssertEqual(dayUsage.outputTokens, 300)
        XCTAssertEqual(dayUsage.thoughtsTokens, 65)
        XCTAssertEqual(dayUsage.toolTokens, 5)
        XCTAssertEqual(dayUsage.effectiveTotalTokens, 15_430)

        let snap2 = try await reader.refresh(now: now)
        XCTAssertEqual(snap2.dailyTokenUsage, snap1.dailyTokenUsage)
    }

    func testFormatElapsedDurationProducesConciseChineseLabels() {
        let base = Date(timeIntervalSince1970: 1_800_000_000)
        XCTAssertEqual(
            AgentSessionSummary.formatElapsedDuration(from: base, to: base.addingTimeInterval(42)),
            "已运行 42 秒"
        )
        XCTAssertEqual(
            AgentSessionSummary.formatElapsedDuration(from: base, to: base.addingTimeInterval(15 * 60 + 8)),
            "已运行 15 分 8 秒"
        )
        XCTAssertEqual(
            AgentSessionSummary.formatElapsedDuration(from: base, to: base.addingTimeInterval(2 * 3600 + 18 * 60)),
            "已运行 2 小时 18 分"
        )
        XCTAssertEqual(
            AgentSessionSummary.formatElapsedDuration(from: base, to: base.addingTimeInterval(27 * 3600)),
            "已运行 1 天 3 小时"
        )
    }
}
