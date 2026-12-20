import XCTest
@testable import TokenfieldCore

final class Pro28EnginesTests: XCTestCase {
    func testQuotaHeatmapComputesIntensityPeakHourAndCapHits() {
        let cal = DateCodec.gregorianCalendar(.current)
        let now = cal.date(from: DateComponents(year: 2026, month: 11, day: 27, hour: 21, minute: 0))!
        let resetAt = now.addingTimeInterval(3600)

        let obs: [CodexQuotaObservation] = [
            CodexQuotaObservation(scopeID: "s1", kind: .primary, reportedAt: now.addingTimeInterval(-3600), remainingPercent: 90, durationMinutes: 300, resetsAt: resetAt),
            CodexQuotaObservation(scopeID: "s1", kind: .primary, reportedAt: now.addingTimeInterval(-1800), remainingPercent: 40, durationMinutes: 300, resetsAt: resetAt),
            CodexQuotaObservation(scopeID: "s1", kind: .primary, reportedAt: now.addingTimeInterval(-600), remainingPercent: 2, durationMinutes: 300, resetsAt: resetAt)
        ]
        let oldUsage = Usage(
            id: 1,
            accountId: 1,
            day: "2026-10-15",
            count: 6,
            intensity: .agent,
            hitLimit: true
        )

        let summary = QuotaHeatmapEngine.build(observations: obs, usages: [oldUsage], weeks: 12, now: now, calendar: cal)
        XCTAssertEqual(summary.cells.count, 84)
        XCTAssertGreaterThanOrEqual(summary.activeDaysCount, 2)
        XCTAssertEqual(summary.totalCapHits, 2) // 1 from obs <=5% + 1 from usage hitLimit
        XCTAssertNotNil(summary.peakHourLabel)
    }

    func testAutomationHookEngineMatchesTriggerCooldownAndShortcutURL() throws {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        let rule = AutomationHookRule(
            id: "r1",
            name: "Done Sound",
            enabled: true,
            trigger: .taskCompleted,
            actionKind: .appleShortcut,
            targetValue: "AI 完成提醒",
            cooldownSeconds: 60
        )
        let event = SentinelAlertEvent(
            dedupeKey: "done-1",
            kind: .longTaskFinished,
            title: "[Codex] 长任务已完成",
            body: "耗时 5 分钟",
            sourceName: "Codex",
            occurredAt: now
        )
        var fired: [String: Date] = [:]

        let exec1 = TaskAutomationEngine.evaluate(events: [event], rules: [rule], lastFiredByRule: &fired, now: now)
        XCTAssertEqual(exec1.count, 1)

        // Within cooldown: suppressed
        let exec2 = TaskAutomationEngine.evaluate(events: [event], rules: [rule], lastFiredByRule: &fired, now: now.addingTimeInterval(30))
        XCTAssertTrue(exec2.isEmpty)

        // After cooldown: fires again
        let exec3 = TaskAutomationEngine.evaluate(events: [event], rules: [rule], lastFiredByRule: &fired, now: now.addingTimeInterval(70))
        XCTAssertEqual(exec3.count, 1)

        let url = try XCTUnwrap(TaskAutomationEngine.shortcutURL(name: "AI 完成提醒", inputText: "完成"))
        XCTAssertEqual(url.scheme, "shortcuts")
        XCTAssertEqual(url.host, "run-shortcut")
    }

    func testCustomAgentPluginJSONRoundTripAndMetadataScanner() throws {
        let fm = FileManager.default
        let tempHome = fm.temporaryDirectory.appendingPathComponent("tokenfield-plugin-test-\(UUID().uuidString)", isDirectory: true)
        defer { try? fm.removeItem(at: tempHome) }

        let toolDir = tempHome.appendingPathComponent(".mytool/logs", isDirectory: true)
        try fm.createDirectory(at: toolDir, withIntermediateDirectories: true)
        try "metadata-test".write(to: toolDir.appendingPathComponent("session.jsonl"), atomically: true, encoding: .utf8)

        let spec = CustomAgentPluginSpec(id: "p1", name: "MyCLI", directoryPath: ".mytool/logs", fileExtensions: ["jsonl"], activeWindowSeconds: 60)
        let json = try XCTUnwrap(CustomAgentPluginSpec.exportJSON([spec]))
        let decoded = try XCTUnwrap(CustomAgentPluginSpec.importJSON(json))
        XCTAssertEqual(decoded.first?.name, "MyCLI")

        let status = CustomAgentPluginScanner.scan(spec: spec, homeDirectory: tempHome, now: Date())
        XCTAssertTrue(status.exists)
        XCTAssertTrue(status.isLive)
        XCTAssertEqual(status.matchedFilesCount, 1)
    }

    func testOfflineProLicenseKeyGeneratorAndValidator() throws {
        let lifetimeKey = try XCTUnwrap(ProLicenseKeyValidator.generate(tier: .proLifetime2x, payload: "A7K9"))
        XCTAssertEqual(ProLicenseKeyValidator.validate(lifetimeKey), .success(.proLifetime2x))
        XCTAssertTrue(ProLicenseKeyValidator.maskedHint(for: lifetimeKey).contains("TFPRO-L-****-"))

        let yearlyKey = try XCTUnwrap(ProLicenseKeyValidator.generate(tier: .proYearly, payload: "2026"))
        XCTAssertEqual(ProLicenseKeyValidator.validate(yearlyKey), .success(.proYearly))

        // Corrupted checksum must fail cleanly
        let tampered = String(lifetimeKey.dropLast()) + (lifetimeKey.last == "A" ? "B" : "A")
        XCTAssertEqual(ProLicenseKeyValidator.validate(tampered), .failure(.checksumMismatch))
        XCTAssertEqual(ProLicenseKeyValidator.validate("INVALID-KEY"), .failure(.invalidFormat))
    }
}
