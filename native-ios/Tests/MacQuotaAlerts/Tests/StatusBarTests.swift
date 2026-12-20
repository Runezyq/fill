import AppKit
import XCTest
@testable import TokenfieldCore
@testable import MacQuotaAlertsHarness

@MainActor
final class StatusBarTests: XCTestCase {
    func testCompactMenuPreservesBothFamiliesOnPluginFailureAndDoesNotCallThemCurrent() throws {
        let name = "tokenfield.menu.privacy." + UUID().uuidString
        let defaults = try XCTUnwrap(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let controller = CodexStatusBarController(navigation: CodexNotificationNavigation(),
                                                 preferences: CodexMenuBarPreferences(defaults: defaults))
        let now = Date()
        let account = AntigravityAccountQuotaSnapshot(schemaVersion: 1, updatedAt: now, pools: [
            .init(id: "gemini", fiveHour: .init(remainingPercent: 87, usedPercent: 13),
                  weekly: .init(remainingPercent: 0.8, usedPercent: 99.2)),
            .init(id: "3p", fiveHour: .init(remainingPercent: 100, usedPercent: 0),
                  weekly: .init(remainingPercent: 90.2, usedPercent: 9.8))
        ])
        let current = AntigravityQuotaReport(account: account, bridge: nil, now: now)
        let menu = NSMenu()
        controller.update(snapshot: nil, connected: false, antigravityReport: current.unavailable(.signedOut))
        controller.menuNeedsUpdate(menu)
        let error = menu.items.map(\.title).joined(separator: "\n")
        XCTAssertTrue(error.contains("Gemini"))
        XCTAssertTrue(error.contains("Claude / GPT"))
        XCTAssertTrue(error.contains("上次 0.8%"))
        XCTAssertTrue(error.contains("上次 90.2%"))
        XCTAssertTrue(error.contains("登录已失效"))
        controller.update(snapshot: nil, connected: false, antigravityReport: current)
        controller.menuNeedsUpdate(menu)
        let live = menu.items.map(\.title).joined(separator: "\n")
        XCTAssertFalse(live.contains("登录已失效"))
        XCTAssertFalse(live.contains("上次 0.8%"))
        XCTAssertTrue(live.contains("7 天 0.8%"))
        XCTAssertTrue(live.contains("暂无重置时间"))
    }

    func testExpiredLogKeepsLastReadingAndDoesNotRepeatWaitingCopy() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "tokenfield.menu-bar-stale.\(UUID().uuidString)"))
        let controller = CodexStatusBarController(navigation: CodexNotificationNavigation(),
                                                 preferences: CodexMenuBarPreferences(defaults: defaults))
        let old = Date().addingTimeInterval(-600)
        let quota = CodexQuotaSnapshot(reportedAt: old, limitID: "codex", plan: nil,
            primary: .init(usedPercent: 25, durationMinutes: 300, resetsAt: old.addingTimeInterval(300)),
            secondary: nil)
        controller.update(snapshot: .init(sessions: [], quota: quota, scannedAt: Date(), warnings: 0, bytesRead: 0),
                          connected: true)
        let menu = NSMenu()
        controller.menuNeedsUpdate(menu)
        XCTAssertTrue(menu.items.contains { $0.title.contains("上次 75%") })
        XCTAssertFalse(menu.items.contains { $0.title.contains("等待有效") })
    }

    private func quotaSnapshot(fiveHour: Double = 80, weekly: Double = 40) -> CodexMonitorSnapshot {
        let now = Date()
        return .init(sessions: [], quota: .init(reportedAt: now, limitID: "codex", plan: nil,
            primary: .init(usedPercent: 100 - fiveHour, durationMinutes: 300, resetsAt: now.addingTimeInterval(3600)),
            secondary: .init(usedPercent: 100 - weekly, durationMinutes: 10080, resetsAt: now.addingTimeInterval(86400))),
            scannedAt: now, warnings: 0, bytesRead: 0)
    }
    func testMenuInformationUsesNativePrimaryTextInsteadOfDisabledMenuColor() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "tokenfield.menu-bar-detail.\(UUID().uuidString)"))
        let preferences = CodexMenuBarPreferences(defaults: defaults)
        preferences.mode = .detailed
        let controller = CodexStatusBarController(navigation: CodexNotificationNavigation(), preferences: preferences)
        controller.update(snapshot: quotaSnapshot(), connected: true)
        let menu = NSMenu(); controller.menuNeedsUpdate(menu)
        let header = try XCTUnwrap(menu.items.first)
        let label = try XCTUnwrap(header.view?.subviews.first as? NSTextField)
        XCTAssertEqual(label.textColor, NSColor.labelColor)
        XCTAssertTrue(label.isEnabled)
        XCTAssertTrue(menu.items.contains { $0.title.contains("5 小时") && $0.title.contains("80%") })
        XCTAssertTrue(menu.items.contains { $0.title.contains("周限额") && $0.title.contains("40%") })
        XCTAssertTrue(menu.items.contains { $0.title.contains("重置") })
        XCTAssertTrue(menu.items.contains { $0.title == "打开 Codex 看板" })
        XCTAssertTrue(menu.items.contains { $0.title.contains("上报") })
        XCTAssertFalse(menu.items.contains { $0.title.contains("较低额度") })
    }

    func testCompactMenuKeepsQuotaResetAndTaskButOmitsMetadataAndNavigation() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "tokenfield.menu-bar-compact.\(UUID().uuidString)"))
        let preferences = CodexMenuBarPreferences(defaults: defaults)
        let controller = CodexStatusBarController(navigation: CodexNotificationNavigation(), preferences: preferences)
        controller.update(snapshot: quotaSnapshot(), connected: true)
        let menu = NSMenu(); controller.menuNeedsUpdate(menu)
        let titles = menu.items.map(\.title)

        XCTAssertTrue(titles.contains { $0.contains("5 小时") && $0.contains("剩余 80%") })
        XCTAssertTrue(titles.contains { $0.contains("周限额") && $0.contains("剩余 40%") })
        XCTAssertTrue(titles.contains { $0.contains("重置") })
        XCTAssertTrue(titles.contains("等待任务活动"))
        XCTAssertFalse(titles.contains { $0.contains("上报") })
        XCTAssertFalse(titles.contains { $0.contains("打开 ") || $0.contains("查看") || $0.contains("额度提醒") })
        XCTAssertFalse(titles.contains { $0.contains("202") })
    }

    func testCustomPanelFieldsOnlyShowSelectedSections() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "tokenfield.menu-bar-custom.\(UUID().uuidString)"))
        let preferences = CodexMenuBarPreferences(defaults: defaults)
        preferences.mode = .custom
        for field in CodexMenuBarPreferences.Field.allCases {
            preferences.set(field, visible: field == .fiveHour || field == .task)
        }
        let controller = CodexStatusBarController(navigation: CodexNotificationNavigation(), preferences: preferences)
        controller.update(snapshot: quotaSnapshot(), connected: true)
        let menu = NSMenu(); controller.menuNeedsUpdate(menu)
        let titles = menu.items.map(\.title)
        XCTAssertTrue(titles.contains { $0.contains("5 小时") })
        XCTAssertTrue(titles.contains("等待任务活动"))
        XCTAssertFalse(titles.contains { $0.contains("周限额") || $0.contains("重置") || $0.contains("上报") })
    }
    func testConcentricCompactRingsEncodeEachWindowIndependently() throws {
        func bitmap(_ fiveHour: Double, _ weekly: Double) throws -> NSBitmapImageRep {
            let summary = CodexStatusSummary.make(snapshot: quotaSnapshot(fiveHour: fiveHour, weekly: weekly), connected: true, now: Date())
            let image = CodexStatusBarController.image(summary: summary, animate: false, highContrast: false)
            XCTAssertTrue(image.isTemplate); XCTAssertEqual(image.size, NSSize(width: 22, height: 22))
            return try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation)))
        }
        func region(_ image: NSBitmapImageRep, outer: Bool) -> [CGFloat] {
            var result: [CGFloat] = []
            for y in 0..<image.pixelsHigh { for x in 0..<image.pixelsWide {
                let radius = hypot(Double(x) + 0.5 - 22, Double(y) + 0.5 - 22)
                if outer ? (12...16.5).contains(radius) : (7.4..<12).contains(radius) {
                    result.append(image.colorAt(x: x, y: y)?.alphaComponent ?? 0)
                }
            } }
            return result
        }
        let original = try bitmap(80, 40), hourChanged = try bitmap(20, 40), weekChanged = try bitmap(80, 90)
        XCTAssertFalse(region(original, outer: true) == region(hourChanged, outer: true))
        XCTAssertTrue(region(original, outer: false) == region(hourChanged, outer: false))
        XCTAssertTrue(region(original, outer: true) == region(weekChanged, outer: true))
        XCTAssertFalse(region(original, outer: false) == region(weekChanged, outer: false))
    }
    func testDisconnectedMenuIsHonestAndActionsRemainAvailable() {
        let controller = CodexStatusBarController(navigation: CodexNotificationNavigation())
        controller.preferences.mode = .detailed
        let menu = NSMenu()
        controller.menuNeedsUpdate(menu)
        controller.menuWillOpen(menu)
        let titles = menu.items.map(\.title)
        XCTAssertTrue(titles.contains("本机 Codex 尚未连接"))
        XCTAssertFalse(titles.contains { $0.contains("%") })
        XCTAssertTrue(menu.items.first { $0.title == "打开 Codex 看板" }?.isEnabled == true)
        XCTAssertTrue(menu.items.first { $0.title == "额度提醒…" }?.isEnabled == true)
        XCTAssertTrue(menu.items.first { $0.title == "查看额度趋势" }?.isEnabled == true)
        controller.menuDidClose(menu)
    }

    func testMenuBarPresetsPreserveCustomSelectionAcrossRelaunches() throws {
        let domain = "tokenfield.menu-bar-tests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: domain))
        defer { defaults.removePersistentDomain(forName: domain) }
        let preferences = CodexMenuBarPreferences(defaults: defaults)

        XCTAssertEqual(preferences.mode, .compact)
        XCTAssertEqual(preferences.fields, [.fiveHour, .weekly, .nextReset, .task])
        preferences.mode = .detailed
        XCTAssertEqual(preferences.fields, [.fiveHour, .weekly, .nextReset, .task, .reportedAt, .actions])

        preferences.mode = .custom
        preferences.set(.weekly, visible: true)
        preferences.set(.fiveHour, visible: false)
        preferences.set(.nextReset, visible: false)
        preferences.set(.task, visible: false)
        XCTAssertEqual(preferences.fields, [.weekly])

        preferences.mode = .compact
        let restored = CodexMenuBarPreferences(defaults: defaults)
        XCTAssertEqual(restored.fields, [.fiveHour, .weekly, .nextReset, .task])
        restored.mode = .custom
        XCTAssertEqual(restored.fields, [.weekly])
        let relaunched = CodexMenuBarPreferences(defaults: defaults)
        XCTAssertEqual(relaunched.mode, .custom)
        XCTAssertEqual(relaunched.fields, [.weekly])
    }

    func testMenuDoesNotExposeSessionTitleOrProjectAndCanRouteAlerts() throws {
        let now = Date()
        var accumulator = CodexTelemetryAccumulator(fileID: "fixture")
        let stamp = now.ISO8601Format()
        let lines = [
            "{\"type\":\"session_meta\",\"timestamp\":\"\(stamp)\",\"payload\":{\"id\":\"private-id\",\"cwd\":\"/private/project\"}}",
            "{\"type\":\"event_msg\",\"timestamp\":\"\(stamp)\",\"payload\":{\"type\":\"task_started\"}}"
        ]
        for line in lines { accumulator.consume(line: Data(line.utf8)) }
        let navigation = CodexNotificationNavigation()
        let controller = CodexStatusBarController(navigation: navigation)
        controller.preferences.mode = .detailed
        controller.update(snapshot: .init(sessions: [accumulator.snapshot()], quota: nil,
            scannedAt: now, warnings: 0, bytesRead: 0), connected: true)
        controller.setSystemActivityActive(true)
        let menu = NSMenu()
        controller.menuNeedsUpdate(menu)
        controller.menuWillOpen(menu)
        XCTAssertTrue(menu.items.contains { $0.title == "任务活动中" })
        XCTAssertFalse(menu.items.contains { $0.title.contains("private") || $0.title.contains("/") })
        let action = try XCTUnwrap(menu.items.first { $0.title == "额度提醒…" })
        let target = try XCTUnwrap(action.target as? NSObject)
        _ = target.perform(action.action)
        XCTAssertEqual(navigation.destination, .alerts)
        XCTAssertTrue(navigation.hasPendingRequest)
        let trendAction = try XCTUnwrap(menu.items.first { $0.title == "查看额度趋势" })
        _ = try XCTUnwrap(trendAction.target as? NSObject).perform(trendAction.action)
        XCTAssertEqual(navigation.destination, .trends)
        controller.menuDidClose(menu)
    }

    func testSystemActivityHidesOnlyTaskGlyphAndStatusItemDescription() throws {
        let data = quotaSnapshot()
        let summary = CodexStatusSummary.make(snapshot: data, connected: true, now: data.scannedAt)
        let normalLabel = CodexStatusBarController.statusItemLabel(summary: summary, showsTaskIndicator: true)
        let quotaOnlyLabel = CodexStatusBarController.statusItemLabel(summary: summary, showsTaskIndicator: false)
        XCTAssertEqual(normalLabel, quotaOnlyLabel + "，" + summary.taskDescription)
        XCTAssertTrue(quotaOnlyLabel.contains("5 小时剩余"))
        XCTAssertTrue(quotaOnlyLabel.contains("周限额剩余"))

        func bitmap(showsTask: Bool) throws -> NSBitmapImageRep {
            let image = CodexStatusBarController.image(summary: summary, animate: false,
                highContrast: true, showsTaskIndicator: showsTask)
            return try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation)))
        }
        let before = try bitmap(showsTask: true)
        let after = try bitmap(showsTask: false)
        XCTAssertEqual(before.pixelsWide, after.pixelsWide)
        XCTAssertEqual(before.pixelsHigh, after.pixelsHigh)
        var taskHadInk = false
        var ringsHaveInk = false
        for y in 0..<after.pixelsHigh {
            for x in 0..<after.pixelsWide {
                let alphaBefore = before.colorAt(x: x, y: y)?.alphaComponent ?? 0
                let alphaAfter = after.colorAt(x: x, y: y)?.alphaComponent ?? 0
                if abs(x - after.pixelsWide / 2) <= 8 && abs(y - after.pixelsHigh / 2) <= 8 && alphaBefore != alphaAfter {
                    XCTAssertEqual(alphaAfter, 0)
                    taskHadInk = true
                } else {
                    XCTAssertEqual(alphaBefore, alphaAfter)
                    ringsHaveInk = ringsHaveInk || alphaAfter > 0
                }
            }
        }
        XCTAssertTrue(taskHadInk)
        XCTAssertTrue(ringsHaveInk)
    }

    func testUnknownRingIsTemplateAtNativeMenuBarSize() {
        let summary = CodexStatusSummary.make(snapshot: nil, connected: false, now: Date())
        let image = CodexStatusBarController.image(summary: summary, animate: false, highContrast: false)
        XCTAssertTrue(image.isTemplate)
        XCTAssertEqual(image.size, NSSize(width: 22, height: 22))
        XCTAssertNotNil(image.tiffRepresentation)
    }

    func testRingVisualBoundsMatchCompactMenuBarSymbols() throws {
        let summary = CodexStatusSummary.make(snapshot: nil, connected: false, now: Date())
        let image = CodexStatusBarController.image(summary: summary, animate: false, highContrast: true)
        let bitmap = try XCTUnwrap(NSBitmapImageRep(data: try XCTUnwrap(image.tiffRepresentation)))
        var occupiedX: [Int] = [], occupiedY: [Int] = []
        for y in 0..<bitmap.pixelsHigh {
            for x in 0..<bitmap.pixelsWide where (bitmap.colorAt(x: x, y: y)?.alphaComponent ?? 0) > 0.05 {
                occupiedX.append(x); occupiedY.append(y)
            }
        }
        XCTAssertFalse(occupiedX.isEmpty)
        let width = try XCTUnwrap(occupiedX.max()) - XCTUnwrap(occupiedX.min()) + 1
        let height = try XCTUnwrap(occupiedY.max()) - XCTUnwrap(occupiedY.min()) + 1
        XCTAssertLessThanOrEqual(width, 32, "Visible glyph must fit within 16 pt at 2x")
        XCTAssertLessThanOrEqual(height, 32)
    }
}
