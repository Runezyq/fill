import XCTest
@testable import TokenfieldCore

final class CodexTelemetryTests: XCTestCase {
    private func usage(input: Int64, cached: Int64, output: Int64) -> String {
        #"{"input_tokens":\#(input),"cached_input_tokens":\#(cached),"output_tokens":\#(output),"total_tokens":\#(input + output)}"#
    }

    private func usageLine(at time: String, total: String? = nil, last: String? = nil) -> Data {
        Data(#"{"timestamp":"\#(time)","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":\#(total ?? "null"),"last_token_usage":\#(last ?? "null")},"rate_limits":null}}"#.utf8)
    }

    func testDailyDeltasFollowLocalMidnightAndTheModelOfEachReport() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = try XCTUnwrap(TimeZone(secondsFromGMT: 19_800))
        var log = CodexTelemetryAccumulator(fileID: "daily", calendar: calendar)
        let utc = ISO8601DateFormatter()
        let first = "2033-05-18T18:29:59Z", midnight = "2033-05-18T18:30:00Z"
        let later = "2033-05-18T18:30:10Z"
        log.consume(line: Data(#"{"timestamp":"2033-05-18T18:29:58Z","type":"turn_context","payload":{"model":"model-a"}}"#.utf8))
        log.consume(line: usageLine(at: first, total: usage(input: 1_000, cached: 250, output: 80)))
        log.consume(line: usageLine(at: midnight, total: usage(input: 1_070, cached: 270, output: 100)))
        log.consume(line: Data(#"{"timestamp":"2033-05-18T18:30:01Z","type":"turn_context","payload":{"model":"model-b"}}"#.utf8))
        log.consume(line: usageLine(at: later, total: usage(input: 1_500, cached: 280, output: 120)))
        log.consume(line: usageLine(at: "2033-05-18T18:30:11Z", total: usage(input: 1_500, cached: 280, output: 120)))

        let previousDay = calendar.startOfDay(for: try XCTUnwrap(utc.date(from: first)))
        let nextDay = try XCTUnwrap(utc.date(from: midnight))
        XCTAssertEqual(log.snapshot().dailyUsage, [
            .init(day: nextDay, input: 430, cachedInput: 10, output: 20, total: 450, model: "model-b"),
            .init(day: nextDay, input: 70, cachedInput: 20, output: 20, total: 90, model: "model-a"),
            .init(day: previousDay, input: 1_000, cachedInput: 250, output: 80, total: 1_080, model: "model-a")
        ])
        XCTAssertFalse(log.snapshot().isDailyUsagePartial)
        XCTAssertNil(log.snapshot().quota)
    }

    func testLastOnlyRecordsAndLaterCumulativeReportsCountEachRequestOnce() {
        var log = CodexTelemetryAccumulator(fileID: "last-only")
        let first = usageLine(at: "2033-05-18T03:33:20Z", last: usage(input: 100, cached: 10, output: 10))
        log.consume(line: first)
        log.consume(line: first)
        log.consume(line: usageLine(at: "2033-05-18T03:33:21Z", last: usage(input: 50, cached: 8, output: 4)))
        XCTAssertEqual(log.snapshot().tokens?.total, 164)
        XCTAssertEqual(log.snapshot().dailyUsage.first?.total, 164)

        log.consume(line: usageLine(at: "2033-05-18T03:33:22Z", total: usage(input: 150, cached: 18, output: 14)))
        XCTAssertEqual(log.snapshot().dailyUsage.first?.total, 164)
        log.consume(line: usageLine(at: "2033-05-18T03:33:23Z", total: usage(input: 200, cached: 30, output: 30)))
        log.consume(line: usageLine(at: "2033-05-18T03:33:24Z", total: usage(input: 150, cached: 18, output: 14)))
        XCTAssertEqual(log.snapshot().dailyUsage.first?.total, 230)
        XCTAssertEqual(log.snapshot().dailyUsage.first?.cachedInput, 30)
        XCTAssertEqual(log.snapshot().tokens?.total, 230)
    }

    func testNewResponseRecordsReplaceOverlappingCountersAndKeepOlderTurns() {
        var log = CodexTelemetryAccumulator(fileID: "response-test")
        log.consume(line: event("session_meta", #"{"id":"api-test","model_provider":"test-relay"}"#))
        log.consume(line: event("event_msg", #"{"type":"task_started","turn_id":"first"}"#))
        log.consume(line: usageLine(at: "2033-05-18T03:33:21Z", total: usage(input: 100, cached: 5, output: 10)))
        log.consume(line: event("event_msg", #"{"type":"task_complete","turn_id":"first"}"#, seconds: 2))
        log.consume(line: event("event_msg", #"{"type":"turn_started","turn_id":"second"}"#, seconds: 3))
        log.consume(line: usageLine(at: "2033-05-18T03:33:24Z", total: usage(input: 130, cached: 5, output: 15)))

        let response = #"{"thread_id":"api-test","response_id":"resp_1","model":"routed-model","usage":\#(usage(input: 30, cached: 0, output: 5)),"thread_token_usage":\#(usage(input: 130, cached: 5, output: 15))}"#
        log.consume(line: event("token_usage_record", response, seconds: 4))
        log.consume(line: event("token_usage_record", response, seconds: 5))
        log.consume(line: event("token_usage_record", response.replacingOccurrences(of: "api-test", with: "different-thread")
            .replacingOccurrences(of: "resp_1", with: "resp_child"), seconds: 5))
        log.consume(line: usageLine(at: "2033-05-18T03:33:25Z", total: usage(input: 130, cached: 5, output: 15)))
        log.consume(line: event("event_msg", #"{"type":"turn_complete","turn_id":"second"}"#, seconds: 6))

        let snapshot = log.snapshot()
        XCTAssertEqual(snapshot.dailyUsage.map(\.total).sorted(), [35, 110])
        XCTAssertEqual(snapshot.dailyUsage.first(where: { $0.model == "routed-model" })?.total, 35)
        XCTAssertEqual(snapshot.tokens?.total, 145)
        XCTAssertEqual(snapshot.phase(at: now.addingTimeInterval(7)), .completed)
    }

    func testAPIActivityAndQuotaRemainIndependentAndMetadataDoesNotKeepAccountID() throws {
        var log = CodexTelemetryAccumulator(fileID: "api-test")
        let oldLimit = #"{"type":"token_count","rate_limits":{"limit_id":"codex","primary":{"used_percent":88,"window_minutes":300,"resets_at":2000000060}}}"#
        log.consume(line: event("event_msg", oldLimit))
        XCTAssertNotNil(log.snapshot().quota)
        log.consume(line: event("session_meta", #"{"model_provider":"relay","account_scoped":true,"creator_account_id":"PRIVATE_ACCOUNT_ID","base_instructions":"PRIVATE_INSTRUCTIONS"}"#))
        log.consume(line: event("event_msg", #"{"type":"turn_started","turn_id":"turn"}"#, seconds: 1))
        log.consume(line: event("event_msg", #"{"type":"agent_reasoning","text":"PRIVATE_REASONING"}"#, seconds: 2))
        log.consume(line: event("response_item", #"{"type":"message","role":"assistant","content":[{"text":"PRIVATE_MESSAGE"}]}"#, seconds: 3))
        log.consume(line: event("event_msg", oldLimit, seconds: 4))
        let active = log.snapshot()
        XCTAssertEqual(active.modelProvider, "relay")
        XCTAssertEqual(active.isAccountScoped, true)
        XCTAssertEqual(active.hasSubscriptionIdentity, true)
        XCTAssertNil(active.quota)
        XCTAssertEqual(active.phase(at: now.addingTimeInterval(4)), .running)
        XCTAssertEqual(active.activities.map(\.kind), [.started, .thinking, .message])
        XCTAssertEqual(active.lastActivityAt, now.addingTimeInterval(3))

        log.consume(line: event("event_msg", #"{"type":"turn_completed","turn_id":"turn","status":"interrupted"}"#, seconds: 5))
        XCTAssertEqual(log.snapshot().phase(at: now.addingTimeInterval(6)), .stopped)
        let encoded = try JSONEncoder().encode(active)
        XCTAssertEqual(try JSONDecoder().decode(CodexSessionSnapshot.self, from: encoded), active)
        let serialized = String(decoding: encoded, as: UTF8.self)
        for value in ["PRIVATE_ACCOUNT_ID", "PRIVATE_INSTRUCTIONS", "PRIVATE_REASONING", "PRIVATE_MESSAGE"] {
            XCTAssertFalse(serialized.contains(value))
        }
    }

    func testOlderSnapshotsDecodeWithUnknownProviderAndEmptyDailyUsage() throws {
        let encoded = Data(#"{"id":"old","title":"Saved session","recordedPhase":"completed","activities":[]}"#.utf8)
        let old = try JSONDecoder().decode(CodexSessionSnapshot.self, from: encoded)
        XCTAssertNil(old.modelProvider)
        XCTAssertNil(old.isAccountScoped)
        XCTAssertNil(old.hasSubscriptionIdentity)
        XCTAssertEqual(old.dailyUsage, [])
        XCTAssertFalse(old.isDailyUsagePartial)
        XCTAssertEqual(old.phase(at: now), .completed)
    }

    func testUsageWithoutCompleteBreakdownCanStillReportTokenTotals() throws {
        var log = CodexTelemetryAccumulator(fileID: "missing-cache")
        log.consume(line: usageLine(at: "2033-05-18T03:33:20Z", total: #"{"input_tokens":100,"output_tokens":20,"total_tokens":120}"#))
        let row = try XCTUnwrap(log.snapshot().dailyUsage.first)
        XCTAssertEqual(row.total, 120)
        XCTAssertTrue(row.isPartial)
        XCTAssertFalse(row.hasCompleteBreakdown)
        let withoutBreakdown = Data(#"{"day":0,"input":100,"cachedInput":0,"output":20,"total":120,"isPartial":true}"#.utf8)
        XCTAssertFalse(try JSONDecoder().decode(CodexDailyUsage.self, from: withoutBreakdown).hasCompleteBreakdown)
    }

    func testOutOfRangeAndPartialTokenCountsStayBounded() {
        var log = CodexTelemetryAccumulator(fileID: "bounded")
        log.consume(line: usageLine(at: "2033-05-18T03:33:20Z", last: #"{"total_tokens":9223372036854775807}"#))
        log.consume(line: usageLine(at: "2033-05-18T03:33:21Z", last: #"{"total_tokens":1}"#))
        log.consume(line: usageLine(at: "2033-05-18T03:33:22Z", last: #"{"input_tokens":true,"output_tokens":-5,"total_tokens":0.5}"#))
        XCTAssertEqual(log.snapshot().dailyUsage.first?.total, Int64.max)
        XCTAssertEqual(log.snapshot().dailyUsage.first?.isPartial, true)
        XCTAssertEqual(log.snapshot().tokens?.total, Int64.max)
    }

    func testExhaustedWindowSurvivesAbsentResetInSessionLog() throws {
        var log = CodexTelemetryAccumulator(fileID: "fixture")
        log.consume(line: event("event_msg", #"{"type":"token_count","rate_limits":{"limit_id":"codex","primary":{"used_percent":10,"window_minutes":300,"resets_at":2000000060},"secondary":{"used_percent":100,"window_minutes":10080}}}"#))
        let quota = try XCTUnwrap(log.snapshot().quota)
        let weekly = try XCTUnwrap(quota.secondary)
        XCTAssertEqual(weekly.usedPercent, 100)
        XCTAssertNil(weekly.resetsAt)
        let decision = QuotaUsabilityResolver.resolve(CodexWorkspaceQuota(report: quota, now: now).usabilityReadings(at: now), at: now)
        XCTAssertEqual(decision.exhausted, [.weekly])
        XCTAssertTrue(decision.resets.isEmpty)
    }

    func testReplayedTurnStartCannotForgetResolvedWaitOrReopenKnownCompletedTurn() {
        for start in [#"{"type":"task_started"}"#, #"{"type":"task_started","turn_id":"one"}"#] {
            var log = CodexTelemetryAccumulator(fileID: "fixture")
            let call = event("response_item", #"{"type":"function_call","name":"request_user_input","call_id":"q"}"#, seconds: 1)
            log.consume(line: event("event_msg", start))
            log.consume(line: call)
            log.consume(line: event("response_item", #"{"type":"function_call_output","call_id":"q"}"#, seconds: 2))
            log.consume(line: event("event_msg", start))
            log.consume(line: call)
            XCTAssertEqual(log.snapshot().phase(at: now.addingTimeInterval(3)), .running)
        }
        var log = CodexTelemetryAccumulator(fileID: "fixture")
        log.consume(line: event("event_msg", #"{"type":"task_complete","turn_id":"one"}"#, seconds: 3))
        log.consume(line: event("event_msg", #"{"type":"task_started","turn_id":"one"}"#, seconds: 4))
        XCTAssertEqual(log.snapshot().phase(at: now.addingTimeInterval(4)), .completed)
        log.consume(line: event("event_msg", #"{"type":"task_started","turn_id":"two"}"#, seconds: 5))
        log.consume(line: event("response_item", #"{"type":"function_call","name":"request_user_input","call_id":"new"}"#, seconds: 6))
        XCTAssertEqual(log.snapshot().phase(at: now.addingTimeInterval(7)), .waitingForInput)
    }
    func testResolvedRequestReplayAndOutputBeforeCallNeverRecreateAWait() {
        for outputFirst in [false, true] {
            var log = CodexTelemetryAccumulator(fileID: "fixture")
            log.consume(line: event("event_msg", #"{"type":"task_started"}"#))
            let call = event("response_item", #"{"type":"function_call","name":"request_user_input","call_id":"q"}"#, seconds: 1)
            let output = event("response_item", #"{"type":"function_call_output","call_id":"q"}"#, seconds: 2)
            if !outputFirst { log.consume(line: call) }
            log.consume(line: output); log.consume(line: call)
            XCTAssertEqual(log.snapshot().phase(at: now.addingTimeInterval(3)), .running)
        }
    }
    func testTerminalTurnCannotBeReopenedByLateReasoningAndFutureLifecycleIsIgnored() {
        var log = CodexTelemetryAccumulator(fileID: "fixture")
        log.consume(line: event("event_msg", #"{"type":"task_started"}"#), observedAt: now)
        log.consume(line: event("event_msg", #"{"type":"task_complete"}"#, seconds: 1), observedAt: now.addingTimeInterval(1))
        log.consume(line: event("response_item", #"{"type":"reasoning"}"#, seconds: 2), observedAt: now.addingTimeInterval(2))
        log.consume(line: event("response_item", #"{"type":"function_call","name":"request_permissions","call_id":"late"}"#, seconds: 3), observedAt: now.addingTimeInterval(3))
        XCTAssertEqual(log.snapshot().phase(at: now.addingTimeInterval(4)), .completed)
        log.consume(line: event("event_msg", #"{"type":"task_started"}"#, seconds: 1_000), observedAt: now.addingTimeInterval(4))
        log.consume(line: event("event_msg", #"{"type":"task_started"}"#, seconds: 5), observedAt: now.addingTimeInterval(5))
        log.consume(line: event("response_item", #"{"type":"function_call","name":"request_user_input","call_id":"new"}"#, seconds: 6), observedAt: now.addingTimeInterval(6))
        XCTAssertEqual(log.snapshot().phase(at: now.addingTimeInterval(7)), .waitingForInput)
    }
    func testLateCompletedToolItemCannotReopenTerminalTurn() {
        var log = CodexTelemetryAccumulator(fileID: "fixture")
        log.consume(line: event("event_msg", #"{"type":"task_complete"}"#))
        log.consume(line: event("event_msg", #"{"type":"item_completed","item":{"type":"McpToolCall"}}"#, seconds: 1))
        log.consume(line: event("response_item", #"{"type":"function_call","name":"request_user_input","call_id":"late"}"#, seconds: 2))
        XCTAssertEqual(log.snapshot().phase(at: now.addingTimeInterval(3)), .completed)
    }
    func testRestartedReaderWithTerminalSuffixDoesNotInventApproval() async throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let folder = root.appendingPathComponent("sessions/2033/05/18")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let rows = [event("session_meta", #"{"id":"fixture"}"#), event("event_msg", #"{"type":"task_complete"}"#),
                    event("response_item", #"{"type":"reasoning"}"#, seconds: 1),
                    event("response_item", #"{"type":"function_call","name":"request_permissions","call_id":"late"}"#, seconds: 2)]
        var data = Data(); for row in rows { data.append(row); data.append(10) }
        try data.write(to: folder.appendingPathComponent("rollout-fixture.jsonl"))
        let snapshot = try await CodexLogReader(rootURL: root).refresh(now: now.addingTimeInterval(3))
        XCTAssertEqual(snapshot.sessions.first?.phase(at: now.addingTimeInterval(3)), .completed)
    }
    private let now = Date(timeIntervalSince1970: 2_000_000_000)

    private func event(_ type: String, _ payload: String, seconds: Int = 0) -> Data {
        let time = ISO8601DateFormatter().string(from: now.addingTimeInterval(Double(seconds)))
        return Data("{\"timestamp\":\"\(time)\",\"type\":\"\(type)\",\"payload\":\(payload)}".utf8)
    }

    func testDistinctProgressUsesStructuredToolAndEventMetadata() throws {
        let entries: [(String, String, CodexActivity.Kind, String)] = [
            ("response_item", #"{"type":"function_call","name":"functions.update_plan","arguments":"SECRET"}"#, .planning, "制定计划"),
            ("event_msg", #"{"type":"item_completed","item":{"type":"CommandExecution","status":"completed","parsed_cmd":[{"type":"read","path":"SECRET"}]}}"#, .fileLookup, "查阅文件"),
            ("event_msg", #"{"type":"item_completed","item":{"type":"Extension","kind":"web.search","query":"SECRET"}}"#, .webSearch, "联网检索"),
            ("event_msg", #"{"type":"item_completed","item":{"type":"ImageView","path":"SECRET"}}"#, .viewingImage, "查看图片"),
            ("response_item", #"{"type":"function_call","name":"collaboration.spawn_agent","arguments":"SECRET"}"#, .collaboration, "子任务协作"),
            ("response_item", #"{"type":"custom_tool_call","name":"sleep","namespace":"clock","input":"SECRET"}"#, .waitingForTool, "等待工具"),
            ("event_msg", #"{"type":"item_completed","item":{"type":"CommandExecution","status":"failed","aggregated_output":"SECRET"}}"#, .toolFailed, "工具失败")
        ]
        var log = CodexTelemetryAccumulator(fileID: "fixture")
        log.consume(line: event("event_msg", #"{"type":"task_started"}"#))
        for (index, entry) in entries.enumerated() {
            log.consume(line: event(entry.0, entry.1, seconds: index + 1))
            let snapshot = log.snapshot()
            XCTAssertEqual(snapshot.activities.last?.kind, entry.2)
            XCTAssertEqual(snapshot.activities.last?.kind.capsuleLabel, entry.3)
            XCTAssertEqual(snapshot.phase(at: now.addingTimeInterval(Double(index + 1))), .running)
            XCTAssertFalse(String(decoding: try JSONEncoder().encode(snapshot), as: UTF8.self).contains("SECRET"))
        }
    }

    func testSameReasoningItemFromBothStreamsOnlyAppearsOnce() {
        var log = CodexTelemetryAccumulator(fileID: "fixture")
        log.consume(line: event("event_msg", #"{"type":"task_started"}"#))
        log.consume(line: event("event_msg", #"{"type":"item_completed","item":{"type":"Reasoning","id":"reason-1"}}"#, seconds: 1))
        log.consume(line: event("response_item", #"{"type":"reasoning","id":"reason-1"}"#, seconds: 2))
        log.consume(line: event("response_item", #"{"type":"reasoning","id":"reason-2"}"#, seconds: 3))
        XCTAssertEqual(log.snapshot().activities.filter { $0.kind == .thinking }.map(\.timestamp), [
            now.addingTimeInterval(1), now.addingTimeInterval(3)
        ])
    }

    func testRealQuotaWindowIsIndependentOfTokensAndExpiresToUnknown() {
        var log = CodexTelemetryAccumulator(fileID: "fixture")
        log.consume(line: event("event_msg", #"{"type":"token_count","info":{"total_token_usage":{"input_tokens":1200,"cached_input_tokens":1000,"output_tokens":80,"reasoning_output_tokens":20,"total_tokens":1280}},"rate_limits":{"limit_id":"codex","primary":{"used_percent":90,"window_minutes":300,"resets_at":2000000060},"secondary":{"used_percent":14,"window_minutes":10080,"resets_at":2000003600},"plan_type":"plus"}}"#))
        let snapshot = log.snapshot()
        XCTAssertEqual(snapshot.tokens?.total, 1280)
        XCTAssertEqual(snapshot.tokens?.cachedInput, 1000)
        XCTAssertEqual(snapshot.quota?.primary?.remainingPercent(at: now), 10)
        XCTAssertEqual(snapshot.quota?.secondary?.remainingPercent(at: now), 86)
        XCTAssertNil(snapshot.quota?.primary?.remainingPercent(at: now.addingTimeInterval(60)))
        XCTAssertEqual(snapshot.quota?.reportedAt, now)
    }

    func testUnknownInvalidAndNullDataNeverBecomeZeroQuota() {
        var log = CodexTelemetryAccumulator(fileID: "fixture")
        log.consume(line: event("event_msg", #"{"type":"token_count","info":null,"rate_limits":null}"#))
        XCTAssertNil(log.snapshot().tokens)
        XCTAssertNil(log.snapshot().quota)
        log.consume(line: event("event_msg", #"{"type":"token_count","info":{"total_token_usage":{"input_tokens":-1}},"rate_limits":{"primary":{"used_percent":101,"window_minutes":300,"resets_at":2000000060}}}"#))
        XCTAssertNil(log.snapshot().quota)
        XCTAssertNil(log.snapshot().tokens?.input)
    }

    func testOldTurnCompletionCannotFinishNewTurnAndQuietIsNotCompletion() {
        var log = CodexTelemetryAccumulator(fileID: "fixture")
        log.consume(line: event("event_msg", #"{"type":"task_started","turn_id":"first"}"#))
        log.consume(line: event("event_msg", #"{"type":"task_started","turn_id":"second"}"#, seconds: 5))
        log.consume(line: event("event_msg", #"{"type":"task_complete","turn_id":"first"}"#, seconds: 6))
        XCTAssertEqual(log.snapshot().phase(at: now.addingTimeInterval(10)), .running)
        XCTAssertEqual(log.snapshot().phase(at: now.addingTimeInterval(200)), .quiet)
        log.consume(line: event("event_msg", #"{"type":"task_complete","turn_id":"second"}"#, seconds: 210))
        log.consume(line: event("event_msg", #"{"type":"token_count","info":null,"rate_limits":null}"#, seconds: 211))
        XCTAssertEqual(log.snapshot().phase(at: now.addingTimeInterval(212)), .completed)
    }

    func testMalformedAndFutureEventsDoNotPreventLaterActivity() {
        var log = CodexTelemetryAccumulator(fileID: "fixture")
        log.consume(line: Data("{broken".utf8))
        log.consume(line: event("future_record", #"{"new_field":"ignored"}"#))
        log.consume(line: event("event_msg", #"{"type":"task_started","turn_id":"live"}"#, seconds: 1))
        log.consume(line: event("event_msg", #"{"type":"turn_aborted","turn_id":"live"}"#, seconds: 2))
        XCTAssertEqual(log.snapshot().phase(at: now.addingTimeInterval(3)), .stopped)
        XCTAssertEqual(log.malformedLineCount, 1)
    }

    func testMetadataAndActivityNeverRetainPromptReasoningOrCommandOutput() throws {
        var log = CodexTelemetryAccumulator(fileID: "fixture")
        log.consume(line: event("session_meta", #"{"id":"safe-id","cwd":"/tmp/project","originator":"Codex Desktop","base_instructions":"PRIVATE_PROMPT"}"#))
        log.consume(line: event("event_msg", #"{"type":"item_completed","item":{"type":"CommandExecution","id":"cmd","command":"SECRET_COMMAND","aggregated_output":"PRIVATE_OUTPUT","status":"completed","exit_code":0}}"#, seconds: 1))
        log.consume(line: event("response_item", #"{"type":"reasoning","summary":[{"text":"PRIVATE_REASONING"}]}"#, seconds: 2))
        let snapshot = log.snapshot(title: "Project task")
        XCTAssertEqual(snapshot.id, "safe-id")
        XCTAssertEqual(snapshot.title, "Project task")
        XCTAssertEqual(snapshot.activities.first?.kind, .command)
        let encoded = String(decoding: try JSONEncoder().encode(snapshot), as: UTF8.self)
        for secret in ["PRIVATE_PROMPT", "SECRET_COMMAND", "PRIVATE_OUTPUT", "PRIVATE_REASONING"] {
            XCTAssertFalse(encoded.contains(secret))
        }
    }

    func testTokenOnlyUpdateDoesNotEraseLastKnownQuota() {
        var log = CodexTelemetryAccumulator(fileID: "fixture")
        log.consume(line: event("event_msg", #"{"type":"token_count","rate_limits":{"primary":{"used_percent":0,"window_minutes":300,"resets_at":2000000060}}}"#))
        log.consume(line: event("event_msg", #"{"type":"token_count","info":{"total_token_usage":{"total_tokens":999}},"rate_limits":null}"#, seconds: 1))
        XCTAssertEqual(log.snapshot().quota?.primary?.remainingPercent(at: now), 100)
        XCTAssertEqual(log.snapshot().quota?.reportedAt, now)
        XCTAssertEqual(log.snapshot().tokens?.total, 999)
    }

    func testOtherLimitBucketCannotOverwriteCodexQuota() {
        var log = CodexTelemetryAccumulator(fileID: "fixture")
        log.consume(line: event("event_msg", #"{"type":"token_count","rate_limits":{"limit_id":"codex","primary":{"used_percent":90,"window_minutes":300,"resets_at":2000000060}}}"#))
        log.consume(line: event("event_msg", #"{"type":"token_count","rate_limits":{"limit_id":"codex_other","primary":{"used_percent":10,"window_minutes":60,"resets_at":2000000060}}}"#, seconds: 1))
        XCTAssertEqual(log.snapshot().quota?.limitID, "codex")
        XCTAssertEqual(log.snapshot().quota?.primary?.usedPercent, 90)
        XCTAssertEqual(log.snapshot().quota?.reportedAt, now)
    }

    func testBlockingInputWaitsUntilItsMatchingOutputWithoutRetainingQuestions() throws {
        var log = CodexTelemetryAccumulator(fileID: "fixture")
        log.consume(line: event("event_msg", #"{"type":"task_started","turn_id":"one"}"#))
        log.consume(line: event("response_item", #"{"type":"function_call","name":"functions.request_user_input","call_id":"input-1","arguments":"PRIVATE_QUESTION"}"#, seconds: 1))
        XCTAssertEqual(log.snapshot().phase(at: now.addingTimeInterval(100)), .waitingForInput)
        log.consume(line: event("response_item", #"{"type":"function_call_output","call_id":"other","output":"PRIVATE_OUTPUT"}"#, seconds: 2))
        XCTAssertEqual(log.snapshot().phase(at: now.addingTimeInterval(3)), .waitingForInput)
        log.consume(line: event("response_item", #"{"type":"function_call_output","call_id":"input-1","output":"PRIVATE_REPLY"}"#, seconds: 4))
        XCTAssertEqual(log.snapshot().phase(at: now.addingTimeInterval(5)), .running)
        let encoded = String(decoding: try JSONEncoder().encode(log.snapshot()), as: UTF8.self)
        for value in ["PRIVATE_QUESTION", "PRIVATE_OUTPUT", "PRIVATE_REPLY", "input-1"] { XCTAssertFalse(encoded.contains(value)) }
    }
    func testExplicitPermissionWaitIsClearedByNewTurnAndCompletion() {
        var log = CodexTelemetryAccumulator(fileID: "fixture")
        log.consume(line: event("event_msg", #"{"type":"task_started","turn_id":"one"}"#))
        log.consume(line: event("response_item", #"{"type":"function_call","name":"request_permissions","call_id":"permission"}"#, seconds: 1))
        XCTAssertEqual(log.snapshot().phase(at: now.addingTimeInterval(2)), .waitingForApproval)
        log.consume(line: event("event_msg", #"{"type":"task_started","turn_id":"two"}"#, seconds: 3))
        XCTAssertEqual(log.snapshot().phase(at: now.addingTimeInterval(4)), .running)
        log.consume(line: event("response_item", #"{"type":"function_call_output","call_id":"permission"}"#, seconds: 4))
        log.consume(line: event("event_msg", #"{"type":"task_complete","turn_id":"two"}"#, seconds: 5))
        log.consume(line: event("response_item", #"{"type":"function_call","name":"request_permissions","call_id":"late"}"#, seconds: 1))
        XCTAssertEqual(log.snapshot().phase(at: now.addingTimeInterval(6)), .completed)
    }
    func testAsyncQuestionsAndShellEscalationAreNotGuessedToBeWaiting() {
        var log = CodexTelemetryAccumulator(fileID: "fixture")
        log.consume(line: event("event_msg", #"{"type":"task_started"}"#))
        log.consume(line: event("response_item", #"{"type":"function_call","name":"functions.request_user_input_async","call_id":"async"}"#, seconds: 1))
        log.consume(line: event("response_item", #"{"type":"function_call","name":"functions.exec_command","call_id":"shell","arguments":"require_escalated"}"#, seconds: 2))
        XCTAssertEqual(log.snapshot().phase(at: now.addingTimeInterval(3)), .running)
    }
    func testParallelWaitsResolveIndividuallyAndAbortedTurnClearsAll() {
        var log = CodexTelemetryAccumulator(fileID: "fixture")
        log.consume(line: event("event_msg", #"{"type":"task_started"}"#))
        log.consume(line: event("response_item", #"{"type":"function_call","name":"request_user_input","call_id":"q"}"#, seconds: 1))
        log.consume(line: event("response_item", #"{"type":"function_call","name":"request_permissions","call_id":"p"}"#, seconds: 2))
        XCTAssertEqual(log.snapshot().phase(at: now.addingTimeInterval(3)), .waitingForApproval)
        log.consume(line: event("response_item", #"{"type":"function_call_output","call_id":"p"}"#, seconds: 4))
        XCTAssertEqual(log.snapshot().phase(at: now.addingTimeInterval(5)), .waitingForInput)
        log.consume(line: event("event_msg", #"{"type":"turn_aborted"}"#, seconds: 6))
        log.consume(line: event("response_item", #"{"type":"function_call_output","call_id":"q"}"#, seconds: 7))
        XCTAssertEqual(log.snapshot().phase(at: now.addingTimeInterval(8)), .stopped)
    }
    func testLateBlockingCallCannotReviveTerminalTurnAndFutureCallCannotHideCurrentActivity() {
        var log = CodexTelemetryAccumulator(fileID: "fixture")
        log.consume(line: event("event_msg", #"{"type":"task_started"}"#), observedAt: now)
        log.consume(line: event("response_item", #"{"type":"function_call","name":"request_user_input","call_id":"future"}"#, seconds: 500), observedAt: now)
        XCTAssertEqual(log.snapshot().lastActivityAt, now)
        log.consume(line: event("event_msg", #"{"type":"task_complete"}"#, seconds: 1))
        log.consume(line: event("response_item", #"{"type":"function_call","name":"request_permissions","call_id":"late"}"#, seconds: 2))
        XCTAssertEqual(log.snapshot().phase(at: now.addingTimeInterval(3)), .completed)
    }
}
