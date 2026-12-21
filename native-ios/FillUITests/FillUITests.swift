import XCTest

final class FillUITests: XCTestCase {
    @MainActor
    func testAccountCancellationSaveEditAndRelaunch() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--skip-onboarding", "--reset-ui-data"]
        app.launch()
        let add = app.buttons["home.add-account"]
        XCTAssertTrue(add.waitForExistence(timeout: 15))
        add.tap()
        let name = app.textFields["account.name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Cancelled Account")
        app.buttons["editor.cancel"].tap()
        XCTAssertFalse(app.staticTexts["Cancelled Account"].exists)

        app.buttons["home.add-account"].tap()
        let field = app.textFields["account.name"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.press(forDuration: 1.2)
        if app.menuItems["Select All"].exists { app.menuItems["Select All"].tap() }
        else if app.menuItems["全选"].exists { app.menuItems["全选"].tap() }
        let current = field.value as? String ?? ""
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: current.count) + "Native Test")
        let next = app.buttons["account.next"].exists ? app.buttons["account.next"] : app.buttons["account.keyboard-next"]
        XCTAssertTrue(next.exists)
        next.tap()
        app.buttons["editor.save"].tap()
        let ticket = app.buttons["ledger.ticket"].firstMatch
        XCTAssertTrue(ticket.waitForExistence(timeout: 8))
        XCTAssertTrue(ticket.label.contains("Native Test"))
        for id in ["home.log.chat", "home.log.write", "home.log.code", "home.log.agent", "home.undo-usage"] {
            XCTAssertFalse(app.buttons[id].exists)
        }
        ticket.tap()
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "Native Test")
        app.buttons["editor.cancel"].tap()
        app.terminate()
        app.launchArguments = ["--ui-testing", "--skip-onboarding"]
        app.launch()
        XCTAssertTrue(ticket.waitForExistence(timeout: 10))
        XCTAssertTrue(ticket.label.contains("Native Test"))
        XCTAssertFalse(app.buttons["home.undo-usage"].exists)
    }

    @MainActor
    func testCodexLogoCanChangeAndSurvivesRelaunch() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--skip-onboarding", "--reset-ui-data"]
        app.launch()
        let settings = app.buttons["设置"]
        XCTAssertTrue(settings.waitForExistence(timeout: 12))
        settings.tap()
        let picker = app.segmentedControls["settings.codex.logo.app"].firstMatch
        let gpt = picker.buttons["GPT"]
        let classic = picker.buttons["旧版 Codex"]
        XCTAssertTrue(picker.waitForExistence(timeout: 8))
        guard gpt.waitForExistence(timeout: 4) else { return XCTFail("Missing GPT segment") }
        if !gpt.isHittable { app.swipeUp() }
        gpt.tap()
        XCTAssertTrue(gpt.wait(for: \.isSelected, toEqual: true, timeout: 3))
        app.terminate()
        app.launchArguments = ["--ui-testing", "--skip-onboarding"]
        app.launch()
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        settings.tap()
        XCTAssertTrue(picker.waitForExistence(timeout: 8))
        XCTAssertTrue(gpt.wait(for: \.isSelected, toEqual: true, timeout: 4))
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "Fill iPhone Codex Logo"
        shot.lifetime = .keepAlways
        add(shot)
        XCTAssertTrue(classic.waitForExistence(timeout: 4))
        if !classic.isHittable { app.swipeUp() }
        classic.tap()
        XCTAssertTrue(classic.wait(for: \.isSelected, toEqual: true, timeout: 3))
    }

    @MainActor
    func testNativeTabsAndSettings() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--skip-onboarding", "--reset-ui-data"]
        app.launch()
        let report = app.tabBars.buttons["月报"]
        XCTAssertTrue(report.waitForExistence(timeout: 12))
        XCTAssertFalse(app.tabBars.buttons["分析"].exists)
        report.tap()
        XCTAssertFalse(app.buttons["比价"].exists)
        XCTAssertTrue(app.buttons["report.share"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["report.share"].isEnabled)
        app.buttons["设置"].tap()
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 5))
        let backup = app.descendants(matching: .any)["settings.backup-center"].firstMatch
        for _ in 0..<6 {
            if backup.exists && backup.isHittable { break }
            app.swipeUp()
        }
        XCTAssertTrue(backup.isHittable)
        backup.tap()
        let export = app.buttons["backup.export-current"]
        XCTAssertTrue(export.waitForExistence(timeout: 5))
        XCTAssertTrue(export.isHittable)
        XCTAssertTrue(app.buttons["backup.import"].exists)
    }

    @MainActor
    func testExpiryCompletionCanBeReopened() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--skip-onboarding", "--reset-ui-data"]
        app.launch()
        let add = app.buttons["home.add-expiry"]
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        add.tap()
        XCTAssertTrue(app.textFields["expiry.title"].waitForExistence(timeout: 5))
        app.buttons["editor.cancel"].tap()
        XCTAssertFalse(app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "home.event.expiry-")).firstMatch.exists)

        add.tap()
        app.buttons["editor.save"].tap()
        let event = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH %@", "home.event.expiry-")).firstMatch
        XCTAssertTrue(event.waitForExistence(timeout: 5))
        event.tap()
        let done = app.switches["expiry.done"]
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        let nativeDone = done.switches.firstMatch
        (nativeDone.exists ? nativeDone : done).tap()
        XCTAssertEqual(done.value as? String, "1")
        app.buttons["editor.save"].tap()
        XCTAssertFalse(event.exists)
        app.swipeUp()
        let completed = app.buttons["已完成到期项（1）"]
        XCTAssertTrue(completed.waitForExistence(timeout: 5))
        completed.tap()
        app.buttons["完全重置券"].tap()
        XCTAssertTrue(done.waitForExistence(timeout: 5))
        XCTAssertEqual(done.value as? String, "1")
        (nativeDone.exists ? nativeDone : done).tap()
        XCTAssertEqual(done.value as? String, "0")
        app.buttons["editor.save"].tap()
        XCTAssertTrue(event.waitForExistence(timeout: 5))
        app.terminate()
        app.launchArguments = ["--ui-testing", "--skip-onboarding"]
        app.launch()
        XCTAssertTrue(event.waitForExistence(timeout: 10))
    }
}
