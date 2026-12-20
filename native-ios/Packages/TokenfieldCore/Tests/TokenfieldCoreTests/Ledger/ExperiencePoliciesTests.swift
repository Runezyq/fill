import XCTest
@testable import TokenfieldCore

final class ExperiencePoliciesTests: XCTestCase {
    func testWelcomeDoesNotTreatHistoryExpiryOrPersonalizedSettingsAsNewUser() {
        let history = MonthlyStatement(month: "2026-10", accounts: [], settings: AppSettings())
        let backups = [
            Backup(accounts: [Account(id: 1, name: "Existing")]),
            Backup(expiries: [Expiry(id: 1, title: "Trial")]),
            Backup(statements: [history]),
            Backup(settings: AppSettings(handle: "Existing owner"))
        ]
        for backup in backups {
            XCTAssertFalse(WelcomePolicy.shouldPresent(backup: backup, completed: false))
        }
        XCTAssertTrue(WelcomePolicy.shouldPresent(backup: Backup(), completed: false))
        // Fresh install whose displayCurrency was auto-selected from system locale must still present onboarding.
        XCTAssertTrue(WelcomePolicy.shouldPresent(backup: Backup(settings: AppSettings(displayCurrency: .usd)), completed: false))
        XCTAssertTrue(WelcomePolicy.shouldPresent(backup: Backup(settings: AppSettings(displayCurrency: .jpy)), completed: false))
    }

    func testSystemLocaleDefaultsReadsSystemLanguageAndCurrencyWithFallbacks() {
        let zhCN = SystemLocaleDefaults.resolve(
            preferredLanguages: ["zh-Hans-CN"],
            locale: Locale(identifier: "zh_CN")
        )
        XCTAssertEqual(zhCN.languageCode, "zh-Hans")
        XCTAssertEqual(zhCN.currency, .cny)
        XCTAssertTrue(zhCN.matchedSystemLanguage)
        XCTAssertTrue(zhCN.matchedSystemCurrency)

        let enUS = SystemLocaleDefaults.resolve(
            preferredLanguages: ["en-US"],
            locale: Locale(identifier: "en_US")
        )
        XCTAssertEqual(enUS.languageCode, "en")
        XCTAssertEqual(enUS.currency, .usd)
        XCTAssertTrue(enUS.matchedSystemLanguage)
        XCTAssertTrue(enUS.matchedSystemCurrency)

        let jaJP = SystemLocaleDefaults.resolve(
            preferredLanguages: ["ja-JP"],
            locale: Locale(identifier: "ja_JP")
        )
        XCTAssertEqual(jaJP.languageCode, "en")
        XCTAssertEqual(jaJP.currency, .jpy)
        XCTAssertFalse(jaJP.matchedSystemLanguage)
        XCTAssertTrue(jaJP.matchedSystemCurrency)

        // Unsupported system currencies fall back to CNY for Simplified Chinese and USD for English.
        let zhDE = SystemLocaleDefaults.resolve(
            preferredLanguages: ["zh-Hans-DE"],
            locale: Locale(identifier: "de_DE")
        )
        XCTAssertEqual(zhDE.languageCode, "zh-Hans")
        XCTAssertEqual(zhDE.currency, .cny)
        XCTAssertFalse(zhDE.matchedSystemCurrency)

        let enGB = SystemLocaleDefaults.resolve(
            preferredLanguages: ["en-GB"],
            locale: Locale(identifier: "en_GB")
        )
        XCTAssertEqual(enGB.languageCode, "en")
        XCTAssertEqual(enGB.currency, .usd)
        XCTAssertFalse(enGB.matchedSystemCurrency)

        // Missing/POSIX locale falls back cleanly to Simplified Chinese + CNY.
        let emptyLocale = SystemLocaleDefaults.resolve(
            preferredLanguages: [],
            locale: Locale(identifier: "en_US_POSIX")
        )
        XCTAssertEqual(emptyLocale.languageCode, "en")
        XCTAssertEqual(emptyLocale.currency, .usd)

        let blankFallback = SystemLocaleDefaults.resolve(
            preferredLanguages: [],
            locale: Locale(identifier: "")
        )
        XCTAssertEqual(blankFallback.languageCode, "zh-Hans")
        XCTAssertEqual(blankFallback.currency, .cny)
    }
    func testWelcomeDoesNotCompeteWithLoadFailureOrRepeatAfterCompletion() {
        XCTAssertFalse(WelcomePolicy.shouldPresent(backup: Backup(), completed: false, hasLoadError: true))
        XCTAssertFalse(WelcomePolicy.shouldPresent(backup: Backup(), completed: true))
    }
    func testExplicitImportReplacesDirtyFormAndClearsDirtyState() {
        var editing = SettingsEditSession()
        editing.receive(AppSettings(usdRate: 7.1))
        editing.draft.usdRate = 9
        editing.draft.handle = "Unsaved"
        let imported = AppSettings(usdRate: 6.8, remindHours: 12, handle: "Imported")
        editing.acceptReplacement(imported)
        XCTAssertEqual(editing.draft, imported)
        XCTAssertFalse(editing.hasChanges)
        // Further ordinary refreshes must follow the new imported baseline.
        let next = AppSettings(usdRate: 6.9, handle: "Later")
        editing.receive(next)
        XCTAssertEqual(editing.draft, next)
    }
    func testBackgroundRefreshKeepsDirtyDraftButUpdatesCleanForm() {
        var editing = SettingsEditSession()
        editing.receive(AppSettings(usdRate: 7.1))
        editing.receive(AppSettings(usdRate: 7.2))
        XCTAssertEqual(editing.draft.usdRate, 7.2)
        editing.draft.usdRate = 8
        editing.receive(AppSettings(usdRate: 6.5))
        XCTAssertEqual(editing.draft.usdRate, 8)
        XCTAssertTrue(editing.hasChanges)
    }
}
