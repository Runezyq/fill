import XCTest
@testable import TokenfieldCore

final class ProAlphaEnginesTests: XCTestCase {
    private func makeUsage(fiveRemaining: Double?, fiveReset: Date?, weekRemaining: Double?, weekReset: Date?, now: Date) -> SharedUsageSummary {
        SharedUsageSummary(
            codex: fiveRemaining.map { .init(remaining: $0, resetsAt: fiveReset, observedAt: now) },
            codexWeekly: weekRemaining.map { .init(remaining: $0, resetsAt: weekReset, observedAt: now) }
        )
    }

    private func makeSummary(fiveRemaining: Double?, fiveReset: Date?, weekRemaining: Double?, weekReset: Date?, now: Date) -> CodexStatusSummary {
        let usage = makeUsage(fiveRemaining: fiveRemaining, fiveReset: fiveReset,
                              weekRemaining: weekRemaining, weekReset: weekReset, now: now)
        return CodexStatusSummary.make(snapshot: nil, connected: true, accountUsage: usage, now: now)
    }

    func testEntitlementFreeVsPreviewVsPaid() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)

        let freeState = ProEntitlementState(tier: .free, localPreviewUnlocked: false)
        XCTAssertFalse(freeState.isProActive(at: now))
        XCTAssertFalse(freeState.canUse(.remoteSentinelPush, at: now))
        XCTAssertEqual(freeState.statusBadge(at: now), "免费版")

        let previewState = ProEntitlementState(tier: .free, localPreviewUnlocked: true)
        XCTAssertTrue(previewState.isProActive(at: now))
        XCTAssertTrue(previewState.canUse(.availabilityCalendar, at: now))
        XCTAssertEqual(previewState.statusBadge(at: now), "Pro 体验中")

        let expired = ProEntitlementState(tier: .proYearly, localPreviewUnlocked: false, expiresAt: now.addingTimeInterval(-60))
        XCTAssertFalse(expired.isProActive(at: now))

        let lifetime = ProEntitlementState(tier: .proLifetime2x, localPreviewUnlocked: false, expiresAt: nil)
        XCTAssertTrue(lifetime.isProActive(at: now))
        XCTAssertEqual(lifetime.statusBadge(at: now), "Pro 2.x 买断")
    }

    func testRemoteSentinelStuckApprovalThresholdAndDedupe() {
        let t0 = Date(timeIntervalSince1970: 1_800_000_000)
        var state = SentinelTrackerState()
        let cfg = SentinelRuleConfig(
            enabled: true,
            channelKind: .bark,
            webhookURL: "https://api.day.app/testkey/",
            stuckApprovalSeconds: 45,
            notifyTaskCompleted: false,
            notifyQuotaRecovered: false
        )
        let session = SentinelSessionInput(
            id: "codex-s1",
            sourceName: "Codex",
            title: "Refactor auth",
            phase: .waitingForApproval,
            startedAt: t0.addingTimeInterval(-120),
            lastActivityAt: t0
        )
        let emptySummary = makeSummary(fiveRemaining: nil, fiveReset: nil, weekRemaining: nil, weekReset: nil, now: t0)

        // At t0 + 20s (< 45s): should NOT fire
        let e1 = RemoteSentinelEngine.evaluate(sessions: [session], statusSummary: emptySummary, config: cfg, state: &state, now: t0.addingTimeInterval(20))
        XCTAssertTrue(e1.isEmpty)

        // At t0 + 50s (>= 45s): fires ONCE
        let e2 = RemoteSentinelEngine.evaluate(sessions: [session], statusSummary: emptySummary, config: cfg, state: &state, now: t0.addingTimeInterval(50))
        XCTAssertEqual(e2.count, 1)
        XCTAssertEqual(e2[0].kind, .stuckApproval)

        // At t0 + 90s (same waiting episode): deduped, should NOT fire again
        let e3 = RemoteSentinelEngine.evaluate(sessions: [session], statusSummary: emptySummary, config: cfg, state: &state, now: t0.addingTimeInterval(90))
        XCTAssertTrue(e3.isEmpty)
    }

    func testRemoteSentinelQuotaRecoveryRespectsWeeklyExhaustedGate() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        var state = SentinelTrackerState()
        let cfg = SentinelRuleConfig(
            enabled: true,
            channelKind: .feishu,
            webhookURL: "https://open.feishu.cn/open-apis/bot/v2/hook/abc",
            notifyQuotaRecovered: true
        )

        let blocked = makeSummary(
            fiveRemaining: 100, fiveReset: now.addingTimeInterval(3600),
            weekRemaining: 0, weekReset: now.addingTimeInterval(7200),
            now: now
        )
        let e1 = RemoteSentinelEngine.evaluate(sessions: [], statusSummary: blocked, config: cfg, state: &state, now: now)
        XCTAssertTrue(e1.isEmpty)
        XCTAssertTrue(state.wasQuotaBlocked)

        // Still blocked on 7d even though 5h is 100%: must NOT fire recovery
        let e2 = RemoteSentinelEngine.evaluate(sessions: [], statusSummary: blocked, config: cfg, state: &state, now: now.addingTimeInterval(600))
        XCTAssertTrue(e2.isEmpty)

        // Now 7d resets to 100% -> fires recovery once
        let recoveredAt = now.addingTimeInterval(7300)
        let recovered = makeSummary(
            fiveRemaining: 100, fiveReset: recoveredAt.addingTimeInterval(18000),
            weekRemaining: 100, weekReset: recoveredAt.addingTimeInterval(604800),
            now: recoveredAt
        )
        let e3 = RemoteSentinelEngine.evaluate(sessions: [], statusSummary: recovered, config: cfg, state: &state, now: recoveredAt)
        XCTAssertEqual(e3.count, 1)
        XCTAssertEqual(e3[0].kind, .quotaRecovered)
    }

    func testRemoteSentinelPayloadBuildersForChannels() throws {
        let event = RemoteSentinelEngine.testEvent(now: Date(timeIntervalSince1970: 1_800_000_000))

        for kind in SentinelChannelKind.allCases {
            let cfg = SentinelRuleConfig(enabled: true, channelKind: kind, webhookURL: "https://example.com/hook")
            let payload = try XCTUnwrap(RemoteSentinelEngine.buildPayload(event: event, config: cfg))
            let obj = try XCTUnwrap(try JSONSerialization.jsonObject(with: payload.body) as? [String: Any])
            switch kind {
            case .bark:
                XCTAssertEqual(obj["group"] as? String, "Fill")
            case .feishu:
                XCTAssertEqual(obj["msg_type"] as? String, "text")
            case .dingtalk, .wecom:
                XCTAssertEqual(obj["msgtype"] as? String, "text")
            case .customJSON:
                XCTAssertEqual(obj["app"] as? String, "Fill")
            }
        }
    }

    func testAvailabilityTimelineRecommendationAndExhaustedRanking() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let agyAccount = Account(
            id: 1,
            name: "Antigravity Pro",
            provider: "gemini",
            resetKind: .hours,
            resetHours: 5,
            resetAnchor: DateCodec.iso(now.addingTimeInterval(2 * 3600))
        )

        // Case 1: Codex abundant (80% / 90%) -> recommends Codex
        let abundantUsage = makeUsage(
            fiveRemaining: 80, fiveReset: now.addingTimeInterval(3600),
            weekRemaining: 90, weekReset: now.addingTimeInterval(3 * 86400),
            now: now
        )
        let snap1 = AvailabilityTimelineEngine.build(
            codexQuota: .init(accountUsage: abundantUsage, now: now),
            codexConnected: true,
            antigravityConnected: true,
            claudeCodeConnected: false,
            accounts: [agyAccount],
            now: now
        )
        XCTAssertEqual(snap1.recommendedTool?.id, "codex")
        XCTAssertEqual(snap1.milestones.first?.id, "codex-5h")

        // Case 2: Codex 7d exhausted (0%) -> Codex score drops to 0, recommends Antigravity, collapses Codex 5h milestone
        let exhaustedUsage = makeUsage(
            fiveRemaining: 100, fiveReset: now.addingTimeInterval(1800),
            weekRemaining: 0, weekReset: now.addingTimeInterval(48 * 3600),
            now: now
        )
        let snap2 = AvailabilityTimelineEngine.build(
            codexQuota: .init(accountUsage: exhaustedUsage, now: now),
            codexConnected: true,
            antigravityConnected: true,
            claudeCodeConnected: false,
            accounts: [agyAccount],
            now: now
        )
        XCTAssertEqual(snap2.recommendedTool?.id, "antigravity")
        XCTAssertFalse(snap2.milestones.contains { $0.id == "codex-5h" })
        XCTAssertTrue(snap2.milestones.contains { $0.id == "codex-7d" && $0.isRecoveryPoint })
    }

    func testCalendarKeepsDelayedCodexReadingsUntilTheirReset() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let reportedAt = now.addingTimeInterval(-CodexQuotaSnapshot.maximumReportAge - 60)
        let fiveReset = now.addingTimeInterval(3_600)
        let weekReset = now.addingTimeInterval(172_800)
        let report = CodexQuotaSnapshot(
            reportedAt: reportedAt, limitID: "codex", plan: nil,
            primary: .init(usedPercent: 20, durationMinutes: 300, resetsAt: fiveReset),
            secondary: nil
        )
        let quota = CodexWorkspaceQuota(
            report: report,
            accountUsage: .init(codex: .init(remaining: 40, resetsAt: fiveReset, observedAt: reportedAt.addingTimeInterval(-15))),
            syncedUsage: .init(codexWeekly: .init(remaining: 90, resetsAt: weekReset, observedAt: reportedAt)),
            now: now
        )
        let beforeReset = AvailabilityTimelineEngine.build(
            codexQuota: quota, codexConnected: false, antigravityConnected: true,
            claudeCodeConnected: false, accounts: [], now: now
        )
        let codex = try XCTUnwrap(beforeReset.tools.first { $0.id == "codex" })
        XCTAssertEqual(codex.level, .abundant)
        XCTAssertEqual(codex.fiveHourProgress, 0.8)
        XCTAssertEqual(codex.weeklyProgress, 0.9)
        XCTAssertEqual(beforeReset.recommendedTool?.id, "codex")
        XCTAssertEqual(beforeReset.milestones.map(\.resetsAt), [fiveReset, weekReset])

        let atReset = AvailabilityTimelineEngine.build(
            codexQuota: quota, codexConnected: false, antigravityConnected: true,
            claudeCodeConnected: false, accounts: [], now: fiveReset
        )
        XCTAssertNil(atReset.tools.first { $0.id == "codex" }?.fiveHourProgress)
        XCTAssertEqual(atReset.tools.first { $0.id == "codex" }?.weeklyProgress, 0.9)
        XCTAssertEqual(atReset.milestones.map(\.id), ["codex-7d"])
    }

    func testCalendarDropsExpiredQuotaAndStaleReadingsWithoutReset() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let reportedAt = now.addingTimeInterval(-CodexQuotaSnapshot.maximumReportAge - 1)
        let quota = CodexWorkspaceQuota(
            accountUsage: .init(codex: .init(remaining: 99, resetsAt: now, observedAt: reportedAt)),
            syncedUsage: .init(codexWeekly: .init(remaining: 100, resetsAt: nil, observedAt: reportedAt)),
            now: now
        )
        let result = AvailabilityTimelineEngine.build(
            codexQuota: quota, codexConnected: false, antigravityConnected: false,
            claudeCodeConnected: false, accounts: [], now: now
        )
        let codex = try XCTUnwrap(result.tools.first { $0.id == "codex" })
        XCTAssertEqual(codex.level, .untracked)
        XCTAssertNil(codex.fiveHourProgress)
        XCTAssertNil(codex.weeklyProgress)
        XCTAssertNil(result.recommendedTool)
        XCTAssertTrue(result.milestones.isEmpty)
    }
}
