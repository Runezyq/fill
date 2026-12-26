import AppKit
import XCTest
@testable import FillCore
@testable import MacQuotaAlertsHarness

@MainActor
final class StatusBarTests: XCTestCase {
    func testCompactMenuPreservesBothFamiliesOnPluginFailureAndDoesNotCallThemCurrent() throws {
        let name = "fill.menu.privacy." + UUID().uuidString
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
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "fill.menu-bar-stale.\(UUID().uuidString)"))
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
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "fill.menu-bar-detail.\(UUID().uuidString)"))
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
        XCTAssertTrue(menu.items.contains { $0.title == "打开活动" })
        XCTAssertTrue(menu.items.contains { $0.title.contains("上报") })
        XCTAssertFalse(menu.items.contains { $0.title.contains("较低额度") })
    }

    func testCompactMenuKeepsQuotaResetAndTaskButOmitsMetadataAndNavigation() throws {
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "fill.menu-bar-compact.\(UUID().uuidString)"))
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
        let defaults = try XCTUnwrap(UserDefaults(suiteName: "fill.menu-bar-custom.\(UUID().uuidString)"))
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
    func testFallbackMarkUsesLimitingCurrentWindowAndNeverCarriesQuotaIntoAPI() throws {
        func mark(_ fiveHour: Double, _ weekly: Double, api: Bool = false, age: Double = 0) throws -> Data {
            let sample = quotaSnapshot(fiveHour: fiveHour, weekly: weekly)
            let summary = CodexStatusSummary.make(snapshot: sample, connected: true, now: sample.scannedAt.addingTimeInterval(age))
            let image = CodexStatusBarController.image(summary: summary, usingAPI: api)
            XCTAssertTrue(image.isTemplate)
            XCTAssertEqual(image.size, NSSize(width: 17, height: 17))
            return try XCTUnwrap(image.tiffRepresentation)
        }
        XCTAssertEqual(try mark(20, 80), try mark(80, 20))
        XCTAssertNotEqual(try mark(20, 80), try mark(60, 80))
        XCTAssertNotEqual(try mark(0, 80), try mark(0, 80, api: true))
        XCTAssertEqual(try mark(80, 30, age: 301), try mark(80, 30, api: true))
    }

    func testDisconnectedMenuIsHonestAndActionsRemainAvailable() throws {
        let navigation = CodexNotificationNavigation()
        let controller = CodexStatusBarController(navigation: navigation)
        controller.preferences.mode = .detailed
        let menu = NSMenu()
        controller.menuNeedsUpdate(menu)
        controller.menuWillOpen(menu)
        let titles = menu.items.map(\.title)
        XCTAssertTrue(titles.contains("本机 Codex 尚未连接"))
        XCTAssertFalse(titles.contains { $0.contains("%") })
        let row = try XCTUnwrap(menu.items.first { $0.title == "打开活动" })
        XCTAssertTrue(row.isEnabled)
        let action = try XCTUnwrap(row.action)
        _ = controller.perform(action, with: row)
        XCTAssertEqual(navigation.destination, .activity)
        XCTAssertTrue(navigation.hasPendingRequest)
        XCTAssertTrue(menu.items.first { $0.title == "额度提醒…" }?.isEnabled == true)
        XCTAssertTrue(menu.items.first { $0.title == "查看额度趋势" }?.isEnabled == true)
        controller.menuDidClose(menu)
    }

    func testMenuBarPresetsPreserveCustomSelectionAcrossRelaunches() throws {
        let domain = "fill.menu-bar-tests.\(UUID().uuidString)"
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

    func testActivityOnlyChoicePersistsIndependentlyOfVisibilityAndAutoHide() throws {
        let suite = "fill.test.capsule.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let preferences = DynamicIslandPreferences(defaults: defaults)
        XCTAssertFalse(preferences.activityOnly)
        var changes = 0
        preferences.onChange = { changes += 1 }
        preferences.activityOnly = true
        preferences.activityOnly = true
        XCTAssertEqual(changes, 1)
        XCTAssertTrue(preferences.autoHideWhenIdle)
        preferences.isEnabled = false
        let next = DynamicIslandPreferences(defaults: defaults)
        XCTAssertFalse(next.isEnabled)
        next.isEnabled = true
        XCTAssertTrue(next.activityOnly)
        next.activityOnly = false
        XCTAssertFalse(DynamicIslandPreferences(defaults: defaults).activityOnly)
    }

    func testActivityOnlyKeepsTasksAndApprovalButNoSwitchHintNoticeOrIdleReading() {
        typealias Segment = CapsuleDisplay.Segment
        let activity = Segment(symbolName: "terminal", label: "Codex·命令", brand: .codex)
        let approval = Segment(symbolName: "checkmark", label: "待审批")
        let display = CapsuleDisplay(activityOnly: true)
        for hint in ["⇄ 21:40", "⇄ 切号"] {
            for tasks in [[activity], [activity, approval], []] {
                let items = display.segments(tasks: tasks, fallback: approval, standby: false,
                                             remaining: 17, switchHint: hint, hasNotice: true)
                XCTAssertEqual(items, tasks.isEmpty ? [approval] : tasks)
            }
        }
        let idle = Segment(symbolName: "circle.dotted", label: "待命")
        XCTAssertEqual(display.segments(tasks: [], fallback: idle, standby: true, remaining: 17,
                                        switchHint: "⇄ 21:40", hasNotice: true), [idle])
        XCTAssertFalse(display.keepsNoticeVisible(hasNotice: true))
    }

    func testActivityOnlyNamesTheActionAndGivesAttentionPrecedence() {
        let display = CapsuleDisplay(activityOnly: true)
        let compact = CapsuleDisplay(activityOnly: false)
        XCTAssertEqual(compact.actionLabel(phase: .running, latestKind: .fileChange, isElevation: false), "改码")
        XCTAssertEqual(display.actionLabel(phase: .running, latestKind: .fileChange, isElevation: false), "修改文件")
        XCTAssertEqual(display.actionLabel(phase: .running, latestKind: .fileLookup, isElevation: false), "查阅文件")
        XCTAssertEqual(display.actionLabel(phase: .running, latestKind: .webSearch, isElevation: false), "联网检索")
        XCTAssertEqual(display.actionLabel(phase: .waitingForApproval, latestKind: .fileChange, isElevation: false), "待审批")
        XCTAssertEqual(display.actionLabel(phase: .waitingForInput, latestKind: .command, isElevation: false), "待回复")
        XCTAssertEqual(display.actionLabel(phase: .running, latestKind: .thinking, isElevation: true), "等待授权")
    }

    func testLongCapsuleActionsLeaveRoomForShortLabelsAndTheLastCount() {
        XCTAssertEqual(CapsuleDisplay.labelWidths([65, 36], within: 110), [65, 36])
        XCTAssertEqual(CapsuleDisplay.labelWidths([180, 220, 80, 13], within: 280), [93, 94, 80, 13])
        XCTAssertEqual(CapsuleDisplay.labelWidths([46, 191], within: 120), [46, 74])
        XCTAssertEqual(CapsuleDisplay.labelWidths([70, 100], within: 0), [0, 0])
        XCTAssertEqual(CapsuleDisplay.labelWidths([], within: 0), [])
    }

    func testCapsuleUsesOneArrowOrPlusAndPreservesTheTaskCount() {
        let display = CapsuleDisplay(activityOnly: false)
        let item = CapsuleDisplay.Segment(symbolName: "terminal", label: "Codex·运行")
        for hint in ["⇄ 21:40", "⇄ 切号"] {
            let result = display.segments(tasks: [item], fallback: item, standby: false, remaining: nil,
                                          switchHint: hint, hasNotice: false)
            XCTAssertEqual(result.last?.label, hint)
            XCTAssertNil(result.last?.symbolName)
        }
        for count in [4, 5, 6, 15] {
            for only in [false, true] {
                let result = CapsuleDisplay(activityOnly: only).segments(
                    tasks: Array(repeating: item, count: count), fallback: item, standby: false,
                    remaining: nil, switchHint: "⇄ 切号", hasNotice: true)
                XCTAssertEqual(result.count, 4)
                if count == 4 {
                    XCTAssertEqual(result, Array(repeating: item, count: count))
                } else {
                    XCTAssertEqual(result.last?.label, "+\(count - 3)")
                    XCTAssertNil(result.last?.symbolName)
                }
            }
        }
    }

    func testFullCapsuleRetainsHintsAndQuotaWithAtMostFourSegments() {
        let display = CapsuleDisplay(activityOnly: false)
        let item = CapsuleDisplay.Segment(symbolName: "terminal", label: "运行")
        for count in 0...5 {
            let tasks = Array(repeating: item, count: count)
            let items = display.segments(tasks: tasks, fallback: item, standby: false, remaining: 17,
                                         switchHint: "⇄ 21:40", hasNotice: true)
            XCTAssertEqual(items.count, min(4, max(count, 1) + 2))
            XCTAssertEqual(items.contains { $0.label == "⇄ 21:40" }, count < 4)
            XCTAssertEqual(items.contains { $0.label == "用量提醒" }, count < 3)
        }
        let items = display.segments(tasks: [], fallback: item, standby: true, remaining: 17,
                                     switchHint: "", hasNotice: false)
        XCTAssertEqual(items.map(\.label), ["17%"])
        XCTAssertTrue(items[0].showsVessel)
        XCTAssertTrue(display.keepsNoticeVisible(hasNotice: true))
    }

    func testRetiredModesOnlyRestoreTheCapsuleAndKeepExplicitPreferences() throws {
        let suite = "fill.test.capsule.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let key = "dynamic-island.capsule-mode.v4"
        for oldValue in ["menuBarOnTask", "systemLiveActivity", "menuBarCapsule", "unknown"] {
            defaults.set(oldValue, forKey: key)
            let restored = DynamicIslandPreferences(defaults: defaults)
            XCTAssertTrue(restored.isEnabled)
            XCTAssertEqual(defaults.string(forKey: key), oldValue)
        }
        let current = DynamicIslandPreferences(defaults: defaults)
        var calls = 0
        current.onChange = { calls += 1 }
        current.isEnabled = false
        current.isEnabled = false
        current.autoHideWhenIdle = false
        XCTAssertEqual(calls, 2)
        let relaunched = DynamicIslandPreferences(defaults: defaults)
        XCTAssertFalse(relaunched.isEnabled)
        XCTAssertFalse(relaunched.autoHideWhenIdle)
        XCTAssertEqual(relaunched.idleBehavior, .keepExpanded)

        // Legacy auto-hide=true migrates to compactVessel by default
        let migrateSuite = "fill.test.idle-migrate.\(UUID().uuidString)"
        let migrateDefaults = try XCTUnwrap(UserDefaults(suiteName: migrateSuite))
        defer { migrateDefaults.removePersistentDomain(forName: migrateSuite) }
        migrateDefaults.set(true, forKey: "dynamic-island.auto-hide-when-idle.v1")
        let migrated = DynamicIslandPreferences(defaults: migrateDefaults)
        XCTAssertEqual(migrated.idleBehavior, .compactVessel)
        migrated.idleBehavior = .hide
        XCTAssertEqual(DynamicIslandPreferences(defaults: migrateDefaults).idleBehavior, .hide)
        migrated.idleBehavior = .compactVessel
        XCTAssertEqual(DynamicIslandPreferences(defaults: migrateDefaults).idleBehavior, .compactVessel)
    }

    func testVesselSoundsOnlyPlayOnTransitionsAndDoNotMistakeDisconnectForCompletion() {
        var events = VesselSoundService.Events()
        let now = Date()
        func read(_ phase: CodexStatusSummary.ActiveTaskState.Phase?, done: Bool = false) -> VesselSoundService.Cue? {
            events.next(phase: phase, completed: done, readings: [:], now: now)
        }
        XCTAssertNil(read(.waitingForApproval))
        XCTAssertNil(read(.running))
        XCTAssertEqual(read(.waitingForApproval), .needsAttention)
        XCTAssertNil(read(.waitingForApproval))
        XCTAssertNil(read(.waitingForInput))
        XCTAssertNil(read(nil))
        XCTAssertNil(read(.running))
        XCTAssertEqual(read(nil, done: true), .taskCompleted)
        XCTAssertNil(read(nil, done: true))
    }

    func testRefillRequiresSameWindowAndNewObservationAfterReset() {
        var events = VesselSoundService.Events()
        let reset = Date()
        func read(_ id: String, _ value: Double, _ offset: Double) -> VesselSoundService.Cue? {
            let now = reset.addingTimeInterval(offset)
            return events.next(phase: nil, completed: false,
                readings: [id: .init(remaining: value, observedAt: now, resetsAt: reset)], now: now)
        }
        XCTAssertNil(read("gemini.week", 0, -20))
        XCTAssertNil(read("gemini.5h", 100, -10))
        XCTAssertNil(read("gemini.week", 100, -5))
        XCTAssertNil(read("gemini.week", 10, -1))
        XCTAssertNil(events.next(phase: nil, completed: false, readings: [:], now: reset))
        XCTAssertEqual(read("gemini.week", 100, 1), .quotaRefilled)
        XCTAssertNil(read("gemini.week", 100, 2))
    }

    func testVesselSoundPreferencePersistsWithoutPlaying() throws {
        let suite = "fill.test.sound.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let service = VesselSoundService(defaults: defaults, isDisplayAwake: { false })
        XCTAssertTrue(service.isEnabled)
        service.isEnabled = false
        XCTAssertFalse(VesselSoundService(defaults: defaults, isDisplayAwake: { false }).isEnabled)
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

    func testTaskVisibilityDoesNotHideTheIndividualWindowDescriptions() throws {
        let data = quotaSnapshot()
        let summary = CodexStatusSummary.make(snapshot: data, connected: true, now: data.scannedAt)
        let normalLabel = CodexStatusBarController.statusItemLabel(summary: summary, showsTaskIndicator: true)
        let quotaOnlyLabel = CodexStatusBarController.statusItemLabel(summary: summary, showsTaskIndicator: false)
        XCTAssertEqual(normalLabel, quotaOnlyLabel + "，" + summary.taskDescription)
        XCTAssertTrue(quotaOnlyLabel.contains("5 小时剩余"))
        XCTAssertTrue(quotaOnlyLabel.contains("周限额剩余"))
    }
}
