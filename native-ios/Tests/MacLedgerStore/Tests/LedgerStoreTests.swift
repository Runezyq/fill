import XCTest
@testable import MacLedgerStoreHarness
@testable import FillCore

@MainActor
final class LedgerStoreTests: XCTestCase {
    func testFolderMergeRebasesAfterLocalEditAndSkipsReplay() async throws {
        let f = LedgerFixture(); defer { f.clean() }
        f.seedCurrent()
        let remote = try SyncDocument(backup: Backup.decode(f.importedData()), deviceID: "remote")
        var connectionChecks = 0
        let merged = try await f.store.mergeFolderOperations(remote.operations) {
            connectionChecks += 1
            if connectionChecks == 2 {
                var settings = f.store.settings
                settings.handle = "Edited during folder sync"
                XCTAssertTrue(f.store.updateSettings(settings))
            }
            return true
        }
        XCTAssertTrue(merged)
        XCTAssertEqual(f.store.accounts.count, 2)
        XCTAssertEqual(f.store.settings.handle, "Edited during folder sync")
        XCTAssertEqual(AppStore(fileURL: f.file).backup, f.store.backup)

        let revision = f.store.revision
        let replayed = try await f.store.mergeFolderOperations(remote.operations) { true }
        XCTAssertTrue(replayed)
        XCTAssertEqual(f.store.revision, revision)
    }

    func testFolderDisconnectDuringStagingDoesNotCommit() async throws {
        let f = LedgerFixture(); defer { f.clean() }
        f.seedCurrent()
        let before = try Data(contentsOf: f.file)
        let remote = try SyncDocument(backup: Backup.decode(f.importedData()), deviceID: "remote")
        var connected = true
        let merged = try await f.store.mergeFolderOperations(remote.operations) {
            defer { connected = false }
            return connected
        }
        XCTAssertFalse(merged)
        XCTAssertEqual(try Data(contentsOf: f.file), before)
        XCTAssertEqual(f.store.accounts.map(\.name), ["Current"])
    }

    func testStartupAndEditsDoNotTouchPreviousArchives() throws {
        let f = LedgerFixture()
        defer { f.clean() }
        let directory = f.root.appendingPathComponent("Backups-v1")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        let marker = directory.appendingPathComponent("keep.json")
        try f.importedData().write(to: marker)
        let previous = try Data(contentsOf: marker)
        f.seedCurrent()
        let reopened = AppStore(fileURL: f.file)
        XCTAssertEqual(reopened.accounts.map(\.name), ["Current"])
        XCTAssertTrue(reopened.updateSettings(reopened.settings))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: directory.path), ["keep.json"])
        XCTAssertEqual(try Data(contentsOf: marker), previous)
    }

    func testCorruptLedgerCannotBeReplacedByAnEdit() throws {
        let f = LedgerFixture()
        defer { f.clean() }
        let bytes = Data("unreadable ledger".utf8)
        try bytes.write(to: f.file)
        XCTAssertFalse(f.store.canSynchronize)
        XCTAssertFalse(f.store.saveAccount(Account(name: "New")))
        XCTAssertThrowsError(try f.store.exportData())
        XCTAssertEqual(try Data(contentsOf: f.file), bytes)
    }

    func testSaveRefreshAndReopenPreserveJournalAndData() throws {
        let f = LedgerFixture()
        defer { f.clean() }
        f.seedCurrent()
        var settings = f.store.settings
        settings.handle = "sample"
        XCTAssertTrue(f.store.updateSettings(settings))
        let saved = AppStore(fileURL: f.file)
        XCTAssertEqual(saved.backup, f.store.backup)
        XCTAssertEqual(saved.syncJournalID, f.store.syncJournalID)
        XCTAssertEqual(try Backup.decode(saved.exportData()).settings.handle, "sample")
    }
}

@MainActor private final class LedgerFixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("FillLedgerTests-" + UUID().uuidString)
    var file: URL { root.appendingPathComponent("data.json") }
    lazy var store = AppStore(fileURL: file)
    init() { try! FileManager.default.createDirectory(at: root, withIntermediateDirectories: true) }
    func seedCurrent() { _ = store.saveAccount(Account(name: "Current", createdAt: "2026-11-08T00:00:00.000Z")) }
    func importedData() -> Data {
        try! Backup(exportedAt: "2026-11-07T00:00:00.000Z", accounts: [Account(id: 42, name: "Imported", createdAt: "2026-11-07T00:00:00.000Z")]).encoded()
    }
    func clean() { try? FileManager.default.removeItem(at: root) }
}
