import XCTest
@testable import TokenfieldCore

final class ProBetaAndAdaptersTests: XCTestCase {
    func testAccountSupportsDualFiveHourAndWeeklyResetAnchors() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let fiveAnchor = now.addingTimeInterval(3 * 3600)
        let weekAnchor = now.addingTimeInterval(4 * 86400)

        let account = Account(
            id: 10,
            name: "Antigravity (Gemini)",
            provider: "gemini",
            resetKind: .hours,
            resetHours: 5,
            resetAnchor: DateCodec.iso(fiveAnchor),
            weeklyResetAnchor: DateCodec.iso(weekAnchor)
        )

        let next5 = try XCTUnwrap(Schedule.nextReset(account, now: now))
        let next7 = try XCTUnwrap(Schedule.nextWeeklyReset(account, now: now))
        XCTAssertEqual(next5.timeIntervalSince(now), 3 * 3600, accuracy: 2)
        XCTAssertEqual(next7.timeIntervalSince(now), 4 * 86400, accuracy: 2)

        // Verify AI prompt parser extracts BOTH 5h reset_anchor and 7d weekly_reset_anchor
        let raw = """
        TOKENFIELD_SUBSCRIPTION
        service: Antigravity Pro
        provider: gemini
        cost: 2900
        currency: JPY
        reset_cycle: hours
        reset_hours: 5
        reset_anchor: 2027-01-16T02:00:00+08:00
        weekly_reset_anchor: 2027-01-20T09:00:00+08:00
        """
        let parsed = try XCTUnwrap(AISubscriptionPromptParser.parse(raw, now: now))
        XCTAssertEqual(parsed.currency, .jpy)
        XCTAssertEqual(parsed.resetKind, .hours)
        XCTAssertNotNil(parsed.resetAnchor)
        XCTAssertNotNil(parsed.weeklyResetAnchor)
    }

    func testGeminiCLIAndCursorReadOnlyLogReaders() async throws {
        let fm = FileManager.default
        let tempRoot = fm.temporaryDirectory.appendingPathComponent("tokenfield-ext-readers-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempRoot) }

        // Synthetic Gemini CLI structure: tmp/<workspace>/chats/session-1.json
        let geminiChats = tempRoot.appendingPathComponent("gemini/tmp/demo-proj/chats", isDirectory: true)
        try fm.createDirectory(at: geminiChats, withIntermediateDirectories: true)
        let geminiPayload = """
        {"startTime":"2026-11-26T10:00:00Z","messages":[{"type":"gemini","toolCalls":[{"name":"run_shell_command"}]}]}
        """
        try geminiPayload.write(to: geminiChats.appendingPathComponent("session-1.json"), atomically: true, encoding: .utf8)

        let geminiReader = GeminiCLILogReader(rootURL: tempRoot.appendingPathComponent("gemini", isDirectory: true))
        let geminiSnap = try await geminiReader.refresh()
        XCTAssertEqual(geminiSnap.source, .geminiCLI)
        XCTAssertEqual(geminiSnap.sessions.count, 1)
        XCTAssertEqual(geminiSnap.sessions[0].activities.first?.kind, .command)

        // Synthetic Cursor structure: workspaceStorage/<hash>/workspace.json + state.vscdb
        let cursorFolder = tempRoot.appendingPathComponent("cursor/workspaceStorage/abc123", isDirectory: true)
        try fm.createDirectory(at: cursorFolder, withIntermediateDirectories: true)
        try "{\"folder\":\"file:///Users/dev/Tokenfield\"}".write(to: cursorFolder.appendingPathComponent("workspace.json"), atomically: true, encoding: .utf8)
        try Data("sqlite-stub".utf8).write(to: cursorFolder.appendingPathComponent("state.vscdb"))

        let cursorReader = CursorWorkspaceLogReader(rootURL: tempRoot.appendingPathComponent("cursor", isDirectory: true))
        let cursorSnap = try await cursorReader.refresh()
        XCTAssertEqual(cursorSnap.source, .cursor)
        XCTAssertEqual(cursorSnap.sessions.count, 1)
        XCTAssertEqual(cursorSnap.sessions[0].title, "Tokenfield")
    }

    func testSubscriptionROIAuditDetectsIdleAndComputesYearlySavings() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let settings = AppSettings(usdRate: 7.2, jpyRate: 0.05, displayCurrency: .cny)

        let activeCodex = Account(
            id: 1,
            name: "ChatGPT Plus",
            provider: "chatgpt",
            billing: .subscription,
            monthlyCost: 20,
            currency: .usd,
            createdAt: DateCodec.iso(now.addingTimeInterval(-60 * 86400))
        )
        let idleSub = Account(
            id: 2,
            name: "Unused AI Tool",
            provider: "custom",
            billing: .subscription,
            monthlyCost: 2000,
            currency: .jpy,
            createdAt: DateCodec.iso(now.addingTimeInterval(-45 * 86400))
        )

        let live: [String: SubscriptionActivitySignal] = [
            "codex": SubscriptionActivitySignal(sessionsLast30Days: 40, estimatedHoursLast30Days: 24, lastActiveAt: now.addingTimeInterval(-3600))
        ]

        let report = SubscriptionROIAuditEngine.audit(
            accounts: [activeCodex, idleSub],
            usages: [],
            settings: settings,
            liveSignalsByProvider: live,
            now: now
        )

        XCTAssertEqual(report.underusedCount, 1)
        XCTAssertEqual(report.items.first?.id, 2)
        XCTAssertEqual(report.items.first?.verdict, .underused)
        // 2000 JPY * 0.05 = 100 CNY/mo -> 1200 CNY/yr
        XCTAssertEqual(report.potentialMonthlySavings, 100, accuracy: 0.01)
        XCTAssertEqual(report.potentialYearlySavings, 1200, accuracy: 0.01)

        let codexRow = report.items.first { $0.id == 1 }
        XCTAssertEqual(codexRow?.verdict, .greatValue)
    }

    func testWorkDigestGeneratesSanitizedMarkdownAndFiltersByPeriod() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let recent = WorkDigestSessionInput(
            source: .antigravity,
            title: "Build 2.5 Beta",
            startedAt: now.addingTimeInterval(-1800),
            lastActivityAt: now.addingTimeInterval(-300),
            modules: ["MCP · agy-dart_fast", "代码编辑"],
            activityCount: 10
        )
        let old = WorkDigestSessionInput(
            source: .codex,
            title: "Old Sprint",
            startedAt: now.addingTimeInterval(-5 * 86400),
            lastActivityAt: now.addingTimeInterval(-5 * 86400 + 600),
            modules: ["终端命令"],
            activityCount: 4
        )

        let daily = WorkDigestExportEngine.generate(sessions: [recent, old], period: .daily, now: now)
        XCTAssertEqual(daily.totalSessions, 1)
        XCTAssertTrue(daily.markdown.contains("Build 2.5 Beta"))
        XCTAssertFalse(daily.markdown.contains("Old Sprint"))
        XCTAssertTrue(daily.markdown.contains("MCP · agy-dart_fast"))

        let weekly = WorkDigestExportEngine.generate(sessions: [recent, old], period: .weekly, now: now)
        XCTAssertEqual(weekly.totalSessions, 2)
        XCTAssertEqual(weekly.sourceBreakdown.count, 2)
    }

    func testDistributionReadinessSummary() {
        let local = AppDistributionReadiness(version: "2.5.0", build: "45", isDeveloperIDSigned: false, sparkleFeedConfigured: false)
        XCTAssertTrue(local.channelSummary.contains("arm64"))

        let signed = AppDistributionReadiness(version: "2.5.0", build: "45", isDeveloperIDSigned: true, sparkleFeedConfigured: true)
        XCTAssertTrue(signed.channelSummary.contains("自动更新已就绪"))
    }

    func testRemoteLiveActivityPayloadRoundTripAndStaleness() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let usage = SharedUsageSummary(
            codex: .init(remaining: 72, resetsAt: now.addingTimeInterval(3600), observedAt: now),
            codexWeekly: .init(remaining: 84, resetsAt: now.addingTimeInterval(5 * 86400), observedAt: now)
        )
        let progress = DevLiveProgressSnapshot.make(
            codexSnapshot: nil,
            codexConnected: true,
            antigravitySnapshot: nil,
            antigravityConnected: false,
            accountUsage: usage,
            now: now
        )
        let payload = RemoteLiveActivityPayload.from(progress: progress, turnStartedAt: now.addingTimeInterval(-90), now: now)
        XCTAssertEqual(payload.schemaVersion, 1)
        XCTAssertEqual(payload.codexFiveHourPercent, 72)
        XCTAssertEqual(payload.codexWeeklyPercent, 84)
        XCTAssertNil(payload.turnStartedAt) // idle hides turnStartedAt

        let data = try JSONEncoder().encode(payload)
        let decoded = try JSONDecoder().decode(RemoteLiveActivityPayload.self, from: data)
        XCTAssertEqual(decoded, payload)
        XCTAssertFalse(decoded.isStale(at: now.addingTimeInterval(120)))
        XCTAssertTrue(decoded.isStale(at: now.addingTimeInterval(400)))
    }
}
