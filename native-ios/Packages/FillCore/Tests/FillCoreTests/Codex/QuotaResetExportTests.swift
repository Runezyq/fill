import XCTest
@testable import FillCore

final class QuotaResetExportTests: XCTestCase {
    func testSnapshotEncodesPrivacySafeJSONLiveProgressAndMarkdown() throws {
        let now = Date(timeIntervalSince1970: 1_798_180_000)
        let reset = now.addingTimeInterval(3600 * 4)
        let entry = QuotaResetEntry(
            id: "antigravity:3p:7d",
            agent: "Antigravity",
            pool: "Claude / GPT",
            window: "7d",
            remainingPercent: 0,
            resetsAt: reset,
            now: now
        )
        XCTAssertEqual(entry.status, .exhausted)
        XCTAssertEqual(entry.countdownSeconds, 14_400)

        let liveAgent = LiveAgentProgressEntry(
            id: "codex:sess-1",
            agent: "Codex",
            state: .running,
            taskTitle: "重构 /Users/alice/secret/Fill 界面 alice@example.com",
            stage: "正在修改文件",
            latestDetail: "编辑 /Users/alice/Fill/HomeView.swift",
            workspace: "/Users/alice/dev/Fill",
            model: "gpt-6.2",
            stepCount: 7,
            startedAt: now.addingTimeInterval(-120),
            lastActivityAt: now.addingTimeInterval(-5),
            now: now
        )
        XCTAssertEqual(liveAgent.workspace, "Fill")
        XCTAssertEqual(liveAgent.elapsedSeconds, 120)
        XCTAssertFalse(liveAgent.taskTitle?.contains("/Users/alice") ?? false)
        XCTAssertFalse(liveAgent.taskTitle?.contains("alice@example.com") ?? false)
        XCTAssertFalse(liveAgent.latestDetail?.contains("/Users/alice") ?? false)

        let snap = QuotaResetExportSnapshot(
            updatedAt: now,
            timezone: "Asia/Shanghai",
            agents: [liveAgent],
            resets: [entry]
        )
        XCTAssertEqual(snap.schemaVersion, 2)
        XCTAssertEqual(snap.activeCount, 1)
        XCTAssertEqual(snap.needsAttentionCount, 0)
        XCTAssertTrue(snap.liveSummary.contains("Codex"))
        XCTAssertTrue(snap.liveSummary.contains("Fill"))

        let data = try snap.encodedJSON()
        let decoded = try QuotaResetExportSnapshot.decodeJSON(data)
        XCTAssertEqual(decoded.schemaVersion, 2)
        XCTAssertEqual(decoded.resets.count, 1)
        XCTAssertEqual(decoded.agents.count, 1)
        XCTAssertEqual(decoded.agents.first?.workspace, "Fill")

        let jsonText = String(decoding: data, as: UTF8.self)
        XCTAssertFalse(jsonText.contains("@"))
        XCTAssertFalse(jsonText.contains("/Users/"))

        let tz = TimeZone(identifier: "Asia/Shanghai")!
        let md = snap.markdownSummary(timeZone: tz)
        XCTAssertTrue(md.contains("## 当前 Agent 进度"))
        XCTAssertTrue(md.contains("Antigravity Claude / GPT 7d 额度重置"))
        XCTAssertTrue(md.contains("Codex"))

        let progressText = snap.liveProgressText(timeZone: tz)
        XCTAssertTrue(progressText.contains("正在修改文件"))
        XCTAssertTrue(progressText.contains("[Fill]"))

        let combinedPrompt = QuotaResetActions.liveStatusPrompt(for: snap, timeZone: tz)
        XCTAssertTrue(combinedPrompt.contains("实时进度"))
        XCTAssertTrue(combinedPrompt.contains("额度重置"))
    }

    func testThings3URLAndICSEventAndAgentPrompt() throws {
        let tz = TimeZone(identifier: "Asia/Shanghai")!
        let now = Date(timeIntervalSince1970: 1_798_180_000)
        let reset = now.addingTimeInterval(7200)
        let entry = QuotaResetEntry(
            id: "codex:default:7d",
            agent: "Codex",
            pool: "Default",
            window: "7d",
            remainingPercent: 4,
            resetsAt: reset,
            now: now
        )
        XCTAssertEqual(entry.status, .critical)

        let url = try XCTUnwrap(QuotaResetActions.things3URL(for: entry, timeZone: tz))
        XCTAssertEqual(url.scheme, "things")
        XCTAssertTrue(url.absoluteString.contains("/add?"))
        XCTAssertTrue(url.absoluteString.contains("Codex"))

        let ics = try XCTUnwrap(QuotaResetActions.icsCalendarEvent(for: entry, now: now))
        XCTAssertTrue(ics.contains("BEGIN:VEVENT"))
        XCTAssertTrue(ics.contains("BEGIN:VALARM"))
        XCTAssertTrue(ics.contains("SUMMARY:Codex 7d 额度重置"))

        let prompt = QuotaResetActions.personalAgentPrompt(for: entry, timeZone: tz)
        XCTAssertTrue(prompt.contains("提醒事项"))
        XCTAssertTrue(prompt.contains("Things 3"))
        XCTAssertTrue(prompt.contains("Codex 7d 额度重置"))
    }

    func testPendingRefreshHasNilURLAndPendingStatus() {
        let entry = QuotaResetEntry(
            id: "codex:default:5h",
            agent: "Codex",
            pool: "Default",
            window: "5h",
            remainingPercent: nil,
            resetsAt: nil
        )
        XCTAssertEqual(entry.status, .pendingRefresh)
        XCTAssertNil(QuotaResetActions.things3URL(for: entry))
        XCTAssertNil(QuotaResetActions.icsCalendarEvent(for: entry))
    }
}
