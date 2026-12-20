import XCTest
@testable import TokenfieldCore

final class CodexLogReaderTests: XCTestCase {
    private func quotaLine(at date: Date, used: Int) -> String {
        let stamp = ISO8601DateFormatter().string(from: date)
        return "{\"timestamp\":\"\(stamp)\",\"type\":\"event_msg\",\"payload\":{\"type\":\"token_count\",\"rate_limits\":{\"limit_id\":\"codex\",\"primary\":{\"used_percent\":\(used),\"window_minutes\":300,\"resets_at\":2000003600}}}}\n"
    }

    private func tokenLine(at date: Date, total: Int, last: Int? = nil) -> String {
        let stamp = ISO8601DateFormatter().string(from: date)
        let latest = last.map { #"{"input_tokens":\#($0),"cached_input_tokens":0,"output_tokens":0,"total_tokens":\#($0)}"# } ?? "null"
        return #"{"timestamp":"\#(stamp)","type":"event_msg","payload":{"type":"token_count","info":{"total_token_usage":{"input_tokens":\#(total),"cached_input_tokens":0,"output_tokens":0,"total_tokens":\#(total)},"last_token_usage":\#(latest)},"rate_limits":null}}"# + "\n"
    }
    func testFutureQuotaCannotPoisonLaterValidReportsInTheSameJSONLSession() async throws {
        let root = try folder(), url = file(root)
        try Data((header + quotaLine(at: now.addingTimeInterval(86400), used: 1) + quotaLine(at: now, used: 82)).utf8).write(to: url)
        let reader = CodexLogReader(rootURL: root)
        let first = try await reader.refresh(now: now)
        XCTAssertEqual(first.quota?.reportedAt, now)
        XCTAssertEqual(first.quota?.primary?.usedPercent, 82)
        try append(Data(quotaLine(at: now.addingTimeInterval(1), used: 85).utf8), to: url)
        let later = try await reader.refresh(now: now.addingTimeInterval(1))
        XCTAssertEqual(later.quota?.primary?.usedPercent, 85)
    }
    func testFutureQuotaInAnotherSessionCannotHideAValidSession() async throws {
        let root = try folder()
        try Data((header + quotaLine(at: now.addingTimeInterval(86400), used: 1)).utf8).write(to: file(root, "future"))
        try Data((header.replacingOccurrences(of: "one", with: "valid") + quotaLine(at: now, used: 82)).utf8).write(to: file(root, "valid"))
        let result = try await CodexLogReader(rootURL: root).refresh(now: now)
        XCTAssertEqual(result.quota?.reportedAt, now)
        XCTAssertEqual(result.quota?.primary?.usedPercent, 82)
        XCTAssertNil(result.sessions.first(where: { $0.id == "one" })?.quota)
    }
    private func folder() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: root.appendingPathComponent("sessions/2033/05/18"), withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        return root
    }
    private func file(_ root: URL, _ id: String = "one") -> URL { root.appendingPathComponent("sessions/2033/05/18/rollout-\(id).jsonl") }
    private func append(_ data: Data, to url: URL) throws {
        let handle = try FileHandle(forWritingTo: url)
        defer { try? handle.close() }
        try handle.seekToEnd(); try handle.write(contentsOf: data)
    }
    private let header = #"{"type":"session_meta","payload":{"id":"one","cwd":"/tmp/project"}}"# + "\n"
    private let start = #"{"timestamp":"2033-05-18T03:33:20Z","type":"event_msg","payload":{"type":"task_started","turn_id":"t1"}}"# + "\n"
    private let finish = #"{"timestamp":"2033-05-18T03:33:21Z","type":"event_msg","payload":{"type":"task_complete","turn_id":"t1"}}"# + "\n"
    private let now = Date(timeIntervalSince1970: 2_000_000_002)

    func testGuardianReviewUpdatesTheParentAndNeverAddsAnActiveSession() async throws {
        let root = try folder()
        let review = file(root, "review")
        let metadata = #"{"type":"session_meta","payload":{"id":"review","thread_source":"guardian_review","parent_thread_id":"one"}}"# + "\n"
        let reviewing = start.replacingOccurrences(of: "03:33:20", with: "03:33:21")
        let reviewed = finish.replacingOccurrences(of: "03:33:21", with: "03:33:22")
        try Data((header + start).utf8).write(to: file(root))
        try Data((metadata + reviewing).utf8).write(to: review)
        let orphan = #"{"type":"session_meta","payload":{"id":"orphan","source":{"subagent":{"other":"guardian"}}}}"# + "\n"
        try Data((orphan + start).utf8).write(to: file(root, "orphan"))

        let reader = CodexLogReader(rootURL: root)
        let reviewingSnapshot = try await reader.refresh(now: now)
        let progress = DevLiveProgressSnapshot.make(
            codexSnapshot: reviewingSnapshot, codexConnected: true,
            antigravitySnapshot: nil, antigravityConnected: false, now: now
        )
        XCTAssertEqual(reviewingSnapshot.sessions.map(\.id), ["one"])
        XCTAssertEqual(progress.totalActiveCount, 1)
        XCTAssertEqual(progress.latestActivityKind?.capsuleLabel, "自动审批")
        XCTAssertEqual(progress.activityStepLabel, "正在自动审核授权请求")
        XCTAssertEqual(reviewingSnapshot.sessions.first?.startedAt, now.addingTimeInterval(-2))

        try append(Data(reviewed.utf8), to: review)
        let afterReview = try await reader.refresh(now: now.addingTimeInterval(1))
        XCTAssertEqual(afterReview.sessions.map(\.id), ["one"])
        XCTAssertEqual(afterReview.sessions.first?.phase(at: now), .running)
        XCTAssertEqual(afterReview.sessions.first?.activities.last?.kind, .started)
    }

    func testOlderGuardianReviewCannotOverrideLaterParentActivityOrACompletedTurn() async throws {
        let root = try folder()
        let main = file(root)
        let laterActivity = #"{"timestamp":"2033-05-18T03:33:22Z","type":"response_item","payload":{"type":"reasoning"}}"# + "\n"
        try Data((header + start + laterActivity).utf8).write(to: main)
        let review = #"{"type":"session_meta","payload":{"id":"review","source":{"subagent":{"other":"guardian"}},"parent_thread_id":"one"}}"# + "\n"
        let reviewActivity = start.replacingOccurrences(of: "03:33:20", with: "03:33:21") +
            quotaLine(at: now.addingTimeInterval(1), used: 60)
        try Data((review + reviewActivity).utf8).write(to: file(root, "review"))

        let reader = CodexLogReader(rootURL: root)
        let active = try await reader.refresh(now: now.addingTimeInterval(1))
        XCTAssertEqual(active.sessions.first?.activities.last?.kind, .thinking)
        let completed = finish.replacingOccurrences(of: "03:33:21", with: "03:33:24")
        try append(Data(completed.utf8), to: main)
        let done = try await reader.refresh(now: now.addingTimeInterval(2))
        XCTAssertEqual(done.sessions.first?.activities.last?.kind, .completed)
        XCTAssertEqual(done.sessions.first?.phase(at: now), .completed)
    }

    func testDuplicateRolloutsKeepNewestProgressAndLatestQuotaWithoutMergingByTitle() async throws {
        let root = try folder()
        try Data((header + start + finish).utf8).write(to: file(root))
        try Data((header + start + quotaLine(at: now, used: 65)).utf8).write(to: file(root, "duplicate"))
        try Data((header.replacingOccurrences(of: "\"one\"", with: "\"two\"") + start).utf8).write(to: file(root, "two"))
        let result = try await CodexLogReader(rootURL: root).refresh(now: now)
        XCTAssertEqual(result.sessions.map(\.id), ["one", "two"])
        XCTAssertEqual(Set(result.sessions.map(\.title)), ["project"])
        XCTAssertEqual(result.sessions.first?.phase(at: now), .completed)
        XCTAssertEqual(result.sessions.last?.phase(at: now), .running)
        XCTAssertEqual(result.quota?.primary?.usedPercent, 65)
    }

    func testReviewLogsDoNotUseUpTheVisibleSessionLimit() async throws {
        let root = try folder()
        let main = file(root)
        try Data((header + start).utf8).write(to: main)
        try FileManager.default.setAttributes([.modificationDate: Date(timeIntervalSince1970: 1)], ofItemAtPath: main.path)
        for index in 0...30 {
            let review = #"{"type":"session_meta","payload":{"id":"review-\#(index)","thread_source":"guardian_review"}}"# + "\n"
            try Data((review + start).utf8).write(to: file(root, "review-\(index)"))
        }
        let result = try await CodexLogReader(rootURL: root).refresh(now: now)
        XCTAssertEqual(result.sessions.map(\.id), ["one"])
    }

    func testAppendAndSplitUTF8AreReadOnlyAndNotDuplicatedOnRefresh() async throws {
        let root = try folder(), url = file(root)
        try Data((header + start).utf8).write(to: url)
        try Data((#"{"id":"one","thread_name":"真实任务标题","updated_at":"2033-05-18T03:33:20Z"}"# + "\n").utf8).write(to: root.appendingPathComponent("session_index.jsonl"))
        let reader = CodexLogReader(rootURL: root)
        let first = try await reader.refresh(now: now)
        XCTAssertEqual(first.sessions.first?.title, "真实任务标题")
        XCTAssertEqual(first.sessions.first?.phase(at: now), .running)
        let model = Data((#"{"timestamp":"2033-05-18T03:33:20Z","type":"turn_context","payload":{"model":"模型甲"}}"# + "\n").utf8)
        let split = model.firstIndex(of: 0xE6) ?? model.count / 2
        try append(model.prefix(split + 1), to: url)
        _ = try await reader.refresh(now: now)
        try append(model.dropFirst(split + 1) + Data(finish.utf8), to: url)
        let original = try Data(contentsOf: url)
        let second = try await reader.refresh(now: now)
        XCTAssertEqual(second.sessions.first?.model, "模型甲")
        XCTAssertEqual(second.sessions.first?.phase(at: now), .completed)
        let repeated = try await reader.refresh(now: now)
        XCTAssertEqual(repeated.sessions, second.sessions)
        XCTAssertLessThanOrEqual(repeated.bytesRead, 512, "Unchanged logs must not be reread in full.")
        XCTAssertEqual(try Data(contentsOf: url), original)
    }

    func testPartialFinalLineIsConsumedOnlyAfterNewline() async throws {
        let root = try folder(), url = file(root)
        try Data((header + start + String(finish.dropLast())).utf8).write(to: url)
        let reader = CodexLogReader(rootURL: root)
        let first = try await reader.refresh(now: now)
        XCTAssertEqual(first.sessions.first?.phase(at: now), .running)
        try append(Data("\n".utf8), to: url)
        let second = try await reader.refresh(now: now)
        XCTAssertEqual(second.sessions.first?.phase(at: now), .completed)
    }

    func testTruncateAndAtomicReplacementResetOldSessionState() async throws {
        let root = try folder(), url = file(root)
        try Data((header + start + finish).utf8).write(to: url)
        let reader = CodexLogReader(rootURL: root)
        _ = try await reader.refresh(now: now)
        try Data((header + start).utf8).write(to: url)
        let truncated = try await reader.refresh(now: now)
        XCTAssertEqual(truncated.sessions.first?.phase(at: now), .running)
        let replacement = header.replacingOccurrences(of: "one", with: "replacement") + start + finish
        try Data(replacement.utf8).write(to: url, options: .atomic)
        let changed = try await reader.refresh(now: now)
        XCTAssertEqual(changed.sessions.map(\.id), ["replacement"])
        XCTAssertEqual(changed.sessions.first?.phase(at: now), .completed)
    }

    func testSymlinkOutsideSelectedDirectoryIsNeverRead() async throws {
        let root = try folder(), outside = try folder()
        try Data((header + start).utf8).write(to: file(outside))
        try FileManager.default.createSymbolicLink(at: file(root), withDestinationURL: file(outside))
        let result = try await CodexLogReader(rootURL: root).refresh(now: now)
        XCTAssertTrue(result.sessions.isEmpty)
    }

    func testLargeLogUsesBoundedTailAndRecoversAfterOversizedLine() async throws {
        let root = try folder(), url = file(root)
        let apiHeader = #"{"type":"session_meta","payload":{"id":"one","model_provider":"sample-relay","account_scoped":true,"creator_account_id":"PRIVATE_ACCOUNT"}}"# + "\n"
        var data = Data(apiHeader.utf8)
        data.append(Data(tokenLine(at: now.addingTimeInterval(-2), total: 500).utf8))
        data.append(Data(repeating: 65, count: 3_000_000)); data.append(10)
        data.append(Data(start.utf8))
        data.append(Data(tokenLine(at: now, total: 575, last: 75).utf8))
        try data.write(to: url)
        let result = try await CodexLogReader(rootURL: root).refresh(now: now)
        let session = try XCTUnwrap(result.sessions.first)
        XCTAssertEqual(session.id, "one")
        XCTAssertEqual(session.phase(at: now), .running)
        XCTAssertEqual(session.modelProvider, "sample-relay")
        XCTAssertEqual(session.hasSubscriptionIdentity, true)
        XCTAssertEqual(session.tokens?.total, 575)
        XCTAssertEqual(session.dailyUsage.first?.total, 75)
        XCTAssertEqual(session.dailyUsage.first?.isPartial, true)
        XCTAssertEqual(session.dailyUsage.first?.hasCompleteBreakdown, true)
        XCTAssertTrue(session.isDailyUsagePartial)
        XCTAssertLessThan(result.bytesRead, 800_000)
    }

    func testTailWithoutLastUsageStartsAtTheFirstRetainedCheckpoint() async throws {
        let root = try folder(), url = file(root)
        var data = Data(header.utf8)
        data.append(Data(repeating: 65, count: 150_000)); data.append(10)
        data.append(Data((start + tokenLine(at: now.addingTimeInterval(-1), total: 2_000)).utf8))
        try data.write(to: url)
        let reader = CodexLogReader(rootURL: root)
        let baseline = try await reader.refresh(now: now)
        XCTAssertEqual(baseline.usageSessions.first?.dailyUsage, [])
        XCTAssertEqual(baseline.usageSessions.first?.isDailyUsagePartial, true)
        try append(Data(tokenLine(at: now, total: 2_130).utf8), to: url)
        let result = try await reader.refresh(now: now)
        XCTAssertEqual(result.usageSessions.first?.dailyUsage.first?.total, 130)
        XCTAssertEqual(result.usageSessions.first?.dailyUsage.first?.isPartial, true)
    }

    func testTruncationFollowedByRegrowthWithTheSameHeaderDropsOldUsage() async throws {
        let root = try folder(), url = file(root)
        let metadata = #"{"type":"session_meta","payload":{"id":"one","base_instructions":"\#(String(repeating: "x", count: 300))"}}"# + "\n"
        try Data((metadata + start + tokenLine(at: now, total: 850)).utf8).write(to: url)
        let reader = CodexLogReader(rootURL: root)
        let initial = try await reader.refresh(now: now)
        XCTAssertEqual(initial.usageSessions.first?.dailyUsage.first?.total, 850)

        let handle = try FileHandle(forWritingTo: url)
        try handle.truncate(atOffset: 0)
        try handle.write(contentsOf: Data((metadata + start + tokenLine(at: now, total: 35) + finish).utf8))
        try handle.close()
        let rewritten = try await reader.refresh(now: now)
        XCTAssertEqual(rewritten.usageSessions.first?.dailyUsage.first?.total, 35)
        XCTAssertEqual(rewritten.sessions.first?.phase(at: now), .completed)
    }

    func testChildUsageRetainsItsProviderWithoutCreatingAnotherActiveTask() async throws {
        let root = try folder()
        let apiMeta = #"{"type":"session_meta","payload":{"id":"api","model_provider":"sample-relay"}}"# + "\n"
        try Data((apiMeta + start + tokenLine(at: now, total: 130) + quotaLine(at: now, used: 1)).utf8).write(to: file(root, "api"))
        let subscriptionMeta = #"{"type":"session_meta","payload":{"id":"account","model_provider":"openai","creator_account_id":"TEST_ACCOUNT"}}"# + "\n"
        try Data((subscriptionMeta + start + quotaLine(at: now.addingTimeInterval(-1), used: 70)).utf8).write(to: file(root, "account"))
        let childMeta = #"{"type":"session_meta","payload":{"id":"child","source":{"subagent":{"thread_spawn":{"parent_thread_id":"api","depth":1}}},"model_provider":"sample-relay"}}"# + "\n"
        try Data((childMeta + start + tokenLine(at: now, total: 45)).utf8).write(to: file(root, "child"))
        let daemonMeta = #"{"type":"session_meta","payload":{"id":"daemon","source":{"internal":"memory_consolidation"},"model_provider":"openai"}}"# + "\n"
        try Data((daemonMeta + start + tokenLine(at: now, total: 999) + quotaLine(at: now, used: 2)).utf8).write(to: file(root, "daemon"))
        let reader = CodexLogReader(rootURL: root)
        let snapshot = try await reader.refresh(now: now)

        XCTAssertEqual(Set(snapshot.sessions.map(\.id)), ["api", "account"])
        XCTAssertTrue(snapshot.sessions.allSatisfy { $0.phase(at: now) == .running })
        XCTAssertEqual(Set(snapshot.usageSessions.map(\.id)), ["api", "account", "child"])
        XCTAssertEqual(snapshot.usageSessions.filter { $0.modelProvider == "sample-relay" }.flatMap(\.dailyUsage).map(\.total).sorted(), [45, 130])
        XCTAssertEqual(snapshot.quota?.primary?.usedPercent, 70)
        XCTAssertNil(snapshot.sessions.first(where: { $0.id == "api" })?.quota)
        XCTAssertNil(snapshot.withoutQuota().quota)
        XCTAssertEqual(snapshot.withoutQuota().sessions, snapshot.sessions)
        XCTAssertEqual(snapshot.withoutQuota().usageSessions, snapshot.usageSessions)
    }

    func testCustomRolloutCannotInheritSubscriptionQuotaFromAnOlderCopyOfTheSameThread() async throws {
        let root = try folder()
        try Data((header + start + quotaLine(at: now, used: 70)).utf8).write(to: file(root, "old"))
        let meta = #"{"type":"session_meta","payload":{"id":"one","model_provider":"sample-relay"}}"# + "\n"
        try Data((meta + start + finish + tokenLine(at: now, total: 75)).utf8).write(to: file(root, "new"))
        let result = try await CodexLogReader(rootURL: root).refresh(now: now)
        XCTAssertEqual(result.sessions.count, 1)
        XCTAssertEqual(result.sessions.first?.modelProvider, "sample-relay")
        XCTAssertEqual(result.usageSessions.first?.dailyUsage.first?.total, 75)
        XCTAssertNil(result.quota)
    }

    func testNewSessionsAreDiscoveredAndDeletedFilesDisappear() async throws {
        let root = try folder()
        let reader = CodexLogReader(rootURL: root)
        let empty = try await reader.refresh(now: now)
        XCTAssertTrue(empty.sessions.isEmpty)
        try Data((header + start).utf8).write(to: file(root))
        let discovered = try await reader.refresh(now: now.addingTimeInterval(6))
        XCTAssertEqual(discovered.sessions.count, 1)
        try FileManager.default.removeItem(at: file(root))
        let removed = try await reader.refresh(now: now.addingTimeInterval(12))
        XCTAssertTrue(removed.sessions.isEmpty)
    }

    func testShortMetadataDoesNotForceFullHeadAndTailBudgets() async throws {
        let root = try folder(), url = file(root)
        var data = Data(header.utf8)
        data.append(Data(repeating: 65, count: 500_000)); data.append(10)
        data.append(Data(start.utf8))
        try data.write(to: url)
        let result = try await CodexLogReader(rootURL: root).refresh(now: now)
        XCTAssertEqual(result.sessions.first?.phase(at: now), .running)
        XCTAssertLessThan(result.bytesRead, 200_000, "Initial work should depend on the recent tail and actual metadata length, not the entire log.")
    }

    func testRevokedDirectoryAccessIsAnErrorInsteadOfHealthyEmptyData() async throws {
        let root = try folder(), sessions = root.appendingPathComponent("sessions")
        try Data((header + start).utf8).write(to: file(root))
        let reader = CodexLogReader(rootURL: root)
        _ = try await reader.refresh(now: now)
        try FileManager.default.setAttributes([.posixPermissions: 0], ofItemAtPath: sessions.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: sessions.path) }
        do {
            _ = try await reader.refresh(now: now.addingTimeInterval(6))
            XCTFail("An unreadable sessions directory must not be reported as a connected empty account.")
        } catch { XCTAssertTrue(error is CocoaError) }
    }
}
