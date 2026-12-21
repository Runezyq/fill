import XCTest
import FillCore
@testable import Fill

final class AppStoreTests: XCTestCase {
    private func temporaryFile() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory.appendingPathComponent("data.json")
    }

    @MainActor func testFreshInstallDoesNotWriteOrReplaceUserCurrency() throws {
        let file = try temporaryFile()
        let store = AppStore(fileURL: file)
        let pref = UserDefaults.standard.string(forKey: "appLanguage") ?? "system"
        let initial = SystemLocaleDefaults.defaultCurrency(forLanguagePreference: pref)
        XCTAssertEqual(store.settings.displayCurrency, initial == .jpy ? .cny : initial)
        XCTAssertEqual(store.settings.useCustomDisplayCurrency, initial == .jpy)
        XCTAssertEqual(store.revision, 0)
        XCTAssertFalse(FileManager.default.fileExists(atPath: file.path))
        let chosen: Currency = initial == .usd ? .cny : .usd
        XCTAssertTrue(store.setDisplayCurrency(chosen))
        XCTAssertEqual(store.revision, 1)
        let reloaded = AppStore(fileURL: file)
        XCTAssertEqual(reloaded.settings.displayCurrency, chosen)
        XCTAssertEqual(reloaded.revision, 0)
    }

    @MainActor func testSaveAndReloadPublishOnlyPersistedData() throws {
        let file = try temporaryFile()
        let store = AppStore(fileURL: file)
        var account = Account.blank()
        account.name = "Persisted account"
        XCTAssertTrue(store.saveAccount(account))
        XCTAssertEqual(store.revision, 1)
        XCTAssertGreaterThan(store.accounts[0].id, 0)
        var updated = try XCTUnwrap(store.accounts.first)
        updated.monthlyCost = 29
        XCTAssertTrue(store.saveAccount(updated))
        let reloaded = AppStore(fileURL: file)
        XCTAssertEqual(reloaded.backup, store.backup)
        XCTAssertEqual(reloaded.accounts.first?.monthlyCost, 29)
        XCTAssertTrue(reloaded.usage.isEmpty)
    }

    @MainActor func testFailedWriteDoesNotPublishOrIncrementRevision() throws {
        let file = try temporaryFile()
        let store = AppStore(fileURL: file)
        // A directory at the destination deterministically makes atomic replacement fail.
        try FileManager.default.createDirectory(at: file, withIntermediateDirectories: false)
        XCTAssertFalse(store.saveAccount(Account.blank()))
        XCTAssertTrue(store.accounts.isEmpty)
        XCTAssertEqual(store.revision, 0)
        XCTAssertNotNil(store.errorMessage)
        XCTAssertTrue((try file.resourceValues(forKeys: [.isDirectoryKey])).isDirectory == true)
    }

    @MainActor func testCorruptStartupFileStaysIntactUntilValidImport() throws {
        let file = try temporaryFile()
        let damaged = Data("{unfinished".utf8)
        try damaged.write(to: file)
        let store = AppStore(fileURL: file)
        XCTAssertNotNil(store.errorMessage)
        XCTAssertFalse(store.saveAccount(Account.blank()))
        XCTAssertThrowsError(try store.exportData(), "Unreadable data must not export an empty fallback as a valid backup")
        XCTAssertEqual(try Data(contentsOf: file), damaged)
        XCTAssertFalse(store.importData(Data("{}".utf8)))
        XCTAssertEqual(try Data(contentsOf: file), damaged)
        var valid = Backup()
        valid.saveAccount(Account.blank())
        valid.usage = [Usage(id: 1, accountId: valid.accounts[0].id, day: "2026-12-02", count: 3, intensity: .chat)]
        XCTAssertTrue(store.importData(try valid.encoded()))
        XCTAssertEqual(store.accounts.count, 1)
        let reopened = AppStore(fileURL: file)
        XCTAssertEqual(reopened.usage.first?.count, 3)
        XCTAssertEqual(reopened.usage.first?.accountId, reopened.accounts.first?.id)
    }

    @MainActor func testInvalidSettingsLeaveMemoryAndFileUnchanged() throws {
        let file = try temporaryFile()
        let store = AppStore(fileURL: file)
        XCTAssertTrue(store.saveAccount(Account.blank()))
        let before = try Data(contentsOf: file)
        let revision = store.revision
        var invalid = store.settings
        invalid.usdRate = -1
        XCTAssertFalse(store.updateSettings(invalid))
        XCTAssertEqual(store.settings.usdRate, 7.1)
        XCTAssertEqual(store.revision, revision)
        XCTAssertEqual(try Data(contentsOf: file), before)
    }
}
