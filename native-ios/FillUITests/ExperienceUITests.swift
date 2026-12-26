import XCTest

final class ExperienceUITests: XCTestCase {
    #if targetEnvironment(simulator)
    @MainActor
    func testQuotaNotificationOpensFromBackgroundAndColdLaunch() {
        let app = XCUIApplication()
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let banner = springboard.staticTexts["额度通知验收"]
        let allow = NSPredicate(format: "label IN %@", ["Allow", "允许", "允許"])
        let systemAllowance = springboard.alerts.buttons.matching(allow).firstMatch
        let appAllowance = app.alerts.buttons.matching(allow).firstMatch
        app.launchArguments = ["--ui-testing", "--skip-onboarding", "--schedule-quota-test-notification"]

        for coldLaunch in [false, true] {
            app.launch()
            XCTAssertTrue(app.buttons["home.add-account"].waitForExistence(timeout: 10))
            if systemAllowance.waitForExistence(timeout: 2) { systemAllowance.tap() }
            else if appAllowance.exists { appAllowance.tap() }
            XCUIDevice.shared.press(.home)
            if coldLaunch { app.terminate() }
            guard banner.waitForExistence(timeout: 24) else {
                XCTFail("The scheduled local notification must reach SpringBoard.")
                return
            }
            banner.tap()
            let quota = app.descendants(matching: .any)["mobile-usage"].firstMatch
            guard quota.waitForExistence(timeout: 10) else {
                XCTFail("Tapping the quota notification must open the quota screen (cold launch: \(coldLaunch)).")
                return
            }
            XCTAssertEqual(app.state, .runningForeground)
        }
    }

    @MainActor
    func testQuotaPageShowsSeparateWindowsAndGatewayAmounts() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--skip-onboarding", "--quota-layout-fixture"]
        app.launch()
        let homeQuota = app.descendants(matching: .any)["home.quota.five-hour"].firstMatch
        XCTAssertTrue(homeQuota.waitForExistence(timeout: 10))
        XCTAssertTrue(homeQuota.label.contains("1%"))
        let overview = XCTAttachment(screenshot: app.screenshot())
        overview.name = "Fill iPhone overview"
        overview.lifetime = .keepAlways
        add(overview)
        let openQuota = app.buttons["home.codex"]
        XCTAssertTrue(openQuota.isHittable)
        openQuota.tap()

        let quota = app.descendants(matching: .any)["mobile-usage.codex.five-hour"].firstMatch
        let weekly = app.descendants(matching: .any)["mobile-usage.codex.weekly"].firstMatch
        XCTAssertTrue(quota.waitForExistence(timeout: 10))
        XCTAssertTrue(quota.label.contains("1%"))
        XCTAssertFalse(quota.label.contains("100%"))
        XCTAssertTrue(weekly.label.contains("76.5%"))
        XCTAssertEqual(quota.frame.minY, weekly.frame.minY, accuracy: 2, "Default text should keep both windows side by side")

        let wallet = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "20.50 USD")).firstMatch
        let budget = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "¥14.00 / ¥100")).firstMatch
        XCTAssertTrue(wallet.exists)
        XCTAssertTrue(budget.exists)
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "Fill iPhone quota dashboard"
        screenshot.lifetime = .keepAlways
        add(screenshot)

        let spending = app.buttons["mobile-usage.spending"].firstMatch
        XCTAssertTrue(spending.isHittable)
        XCTAssertLessThan(spending.frame.maxY, app.tabBars.firstMatch.exists
                          ? app.tabBars.firstMatch.frame.minY : app.frame.maxY - 70)
        spending.tap()
        XCTAssertTrue(app.navigationBars["扣费复盘"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["spending.deepseek"].firstMatch.exists)
        XCTAssertTrue(app.descendants(matching: .any)["spending.claude"].firstMatch.exists)
        XCTAssertTrue(app.staticTexts["每日明细"].exists)
        let review = XCTAttachment(screenshot: app.screenshot())
        review.name = "Fill iPhone spending review"
        review.lifetime = .keepAlways
        add(review)
    }

    @MainActor
    func testWeeklyExhaustionDoesNotPromoteTheShortWindowOrMislabelItsReading() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--skip-onboarding", "--quota-layout-fixture", "--quota-fixture-exhausted"]
        app.launch()
        let weekly = app.descendants(matching: .any)["home.quota.weekly"].firstMatch
        XCTAssertTrue(weekly.waitForExistence(timeout: 10))
        XCTAssertTrue(weekly.label.contains("0%"))
        let short = app.descendants(matching: .any)["home.quota.five-hour"].firstMatch
        XCTAssertTrue(short.label.contains("等待周额度重置"))
        XCTAssertFalse(short.label.contains("%"))
        app.buttons["home.codex"].tap()
        let detail = app.descendants(matching: .any)["mobile-usage.codex.five-hour"].firstMatch
        XCTAssertTrue(detail.waitForExistence(timeout: 5))
        XCTAssertTrue(detail.label.contains("等待周额度重置"))
        XCTAssertFalse(detail.label.contains("%"))
    }

    @MainActor
    func testExpiredReadingDoesNotBecomeFreshOnSync() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--skip-onboarding", "--quota-layout-fixture", "--quota-fixture-expired"]
        app.launch()
        let short = app.descendants(matching: .any)["home.quota.five-hour"].firstMatch
        XCTAssertTrue(short.waitForExistence(timeout: 10))
        XCTAssertTrue(short.label.contains("待更新"))
        XCTAssertFalse(short.label.contains("1%"))
        XCTAssertTrue(app.descendants(matching: .any)["home.quota.weekly"].firstMatch.label.contains("76.5%"))
    }
    #endif

    @MainActor
    func testSwipeDismissingWelcomeIsRememberedAfterRelaunch() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--reset-ui-data", "--reset-onboarding"]
        app.launch()
        let skip = app.buttons["welcome.skip"]
        XCTAssertTrue(skip.waitForExistence(timeout: 10))
        let start = skip.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.95))
        start.press(forDuration: 0.05, thenDragTo: end)
        let dismissed = XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == false"), object: skip)
        XCTAssertEqual(XCTWaiter.wait(for: [dismissed], timeout: 5), .completed)
        guard !skip.exists else { return }
        app.terminate()
        app.launchArguments = ["--ui-testing"]
        app.launch()
        XCTAssertTrue(app.buttons["home.add-account"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["welcome.skip"].exists, "An intentional swipe dismissal must be remembered too.")
    }

    @MainActor
    func testWelcomeCanBeSkippedAndReopenedWithoutRepeatingOnRelaunch() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--reset-ui-data", "--reset-onboarding"]
        app.launch()
        let skip = app.buttons["welcome.skip"]
        XCTAssertTrue(skip.waitForExistence(timeout: 12), "First launch should explain the app and allow skipping.")
        guard skip.exists else { return }
        skip.tap()
        XCTAssertTrue(app.buttons["home.add-account"].waitForExistence(timeout: 5))
        app.terminate()
        app.launchArguments = ["--ui-testing"]
        app.launch()
        XCTAssertTrue(app.buttons["home.add-account"].waitForExistence(timeout: 10))
        XCTAssertFalse(app.buttons["welcome.skip"].exists)
        app.buttons["设置"].tap()
        XCTAssertFalse(app.buttons["settings.guide"].exists)
        let privacy = app.descendants(matching: .any)["settings.privacyDisclaimer"].firstMatch
        XCTAssertTrue(privacy.waitForExistence(timeout: 5))
        privacy.tap()
        XCTAssertTrue(app.descendants(matching: .any).containing(NSPredicate(format: "label CONTAINS %@", "本机记录")).firstMatch.exists)
        XCTAssertTrue(app.descendants(matching: .any).containing(NSPredicate(format: "label CONTAINS %@", "只读监测与估算说明")).firstMatch.exists)
    }

    @MainActor
    func testNewServiceHasProgressiveSetupAndDraftSurvivesRotationAndBack() throws {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-testing", "--reset-ui-data", "--skip-onboarding"]
        app.launch()
        app.buttons["home.add-account"].tap()
        let field = app.textFields["account.name"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5)).withOffset(CGVector(dx: -1, dy: 0)).tap()
        let existing = field.value as? String ?? ""
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: existing.count) + "Duo Draft")
        XCTAssertEqual(field.value as? String, "Duo Draft")
        let next = app.buttons["account.next"].exists ? app.buttons["account.next"] : app.buttons["account.keyboard-next"]
        XCTAssertTrue(next.exists, "New accounts should use a short, progressive setup.")
        guard next.exists else { return }
        XCTAssertTrue(next.isHittable)
        XCTAssertTrue(next.frame.width.isFinite && next.frame.width > 0)
        XCTAssertTrue(next.frame.height.isFinite && next.frame.height > 0)
        let keyboard = app.keyboards.firstMatch
        if keyboard.exists && keyboard.frame.minY > 0 {
            XCTAssertLessThanOrEqual(next.frame.maxY, keyboard.frame.minY + 1)
        }
        let controls = XCTAttachment(screenshot: app.screenshot())
        controls.name = "添加服务 · 输入与操作栏"
        controls.lifetime = .keepAlways
        add(controls)
        next.tap()
        XCTAssertTrue(app.buttons["editor.save"].waitForExistence(timeout: 5))
        XCUIDevice.shared.orientation = .landscapeLeft
        XCTAssertTrue(app.buttons["editor.save"].waitForExistence(timeout: 5))
        app.buttons["account.back"].tap()
        XCTAssertEqual(app.textFields["account.name"].value as? String, "Duo Draft")
        app.buttons["editor.cancel"].tap()
        XCTAssertFalse(app.staticTexts["Duo Draft"].exists)
        XCUIDevice.shared.orientation = .portrait
    }
}
