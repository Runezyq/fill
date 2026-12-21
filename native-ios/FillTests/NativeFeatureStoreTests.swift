import XCTest
import FillCore
@testable import Fill

final class NativeFeatureStoreTests: XCTestCase {
    @MainActor func testExchangeRateUpdatePreservesOtherSettingsAndSavedStatements() throws {
        let store = AppStore(fileURL: try file())
        var settings = store.settings
        settings.handle = "Fixture"; settings.remindHours = 12
        XCTAssertTrue(store.updateSettings(settings))
        let statement = MonthlyStatement(month: "2026-10", accounts: store.accounts, settings: store.settings)
        XCTAssertTrue(store.saveStatement(statement))
        XCTAssertTrue(store.applyExchangeRate(6.6713))
        XCTAssertEqual(store.settings.usdRate, 6.6713)
        XCTAssertEqual(store.settings.handle, "Fixture")
        XCTAssertEqual(store.settings.remindHours, 12)
        XCTAssertEqual(store.statements.first, statement)
        let before = store.backup
        XCTAssertFalse(store.applyExchangeRate(-1))
        XCTAssertEqual(store.backup, before)
    }
    private func file() throws -> URL {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        return folder.appendingPathComponent("data.json")
    }
    @MainActor func testLegacyCountsAndStatementsSurviveImportAndEdits() throws {
        let path = try file()
        let store = AppStore(fileURL: path)
        let service = Account(id: 37, name: "Frozen", monthlyCost: 20, modelId: "legacy-model")
        let entries = [Usage(id: 3, accountId: service.id, day: "2026-10-09", count: 10, intensity: .code)]
        let legacy = Backup(accounts: [service], usage: entries)
        XCTAssertTrue(store.importData(try legacy.encoded()))
        let reloaded = AppStore(fileURL: path)
        let id = try XCTUnwrap(reloaded.accounts.first?.id)
        XCTAssertEqual(reloaded.usage.first?.accountId, id)
        XCTAssertEqual(reloaded.usage.first?.count, 10)
        let statement = MonthlyStatement(month: "2026-10", accounts: reloaded.accounts, settings: reloaded.settings)
        XCTAssertTrue(reloaded.saveStatement(statement))
        var edited = reloaded.accounts[0]; edited.monthlyCost = 99
        XCTAssertTrue(reloaded.saveAccount(edited))
        let editedStore = AppStore(fileURL: path)
        XCTAssertEqual(editedStore.accounts.first?.modelId, service.modelId)
        XCTAssertEqual(editedStore.usage, reloaded.usage)
        XCTAssertEqual(editedStore.usage.first?.count, 10)
        XCTAssertTrue(editedStore.deleteAccount(id: id))
        let restored = AppStore(fileURL: path)
        XCTAssertEqual(restored.statements.first?.accounts.first?.monthlyCost, 20)
        XCTAssertTrue(restored.accounts.isEmpty)
        let imported = AppStore(fileURL: try file())
        XCTAssertTrue(imported.importData(try restored.exportData()))
        XCTAssertEqual(imported.statements.first?.month, "2026-10")
        XCTAssertEqual(imported.statements.first?.accounts.first?.name, "Frozen")
    }
    @MainActor func testFailedEditAndSnapshotWriteDoNotPublish() throws {
        let path = try file()
        let store = AppStore(fileURL: path)
        XCTAssertTrue(store.saveAccount(Account()))
        var updated = try XCTUnwrap(store.accounts.first)
        updated.monthlyCost = 79
        let before = store.backup, revision = store.revision
        try FileManager.default.removeItem(at: path)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false)
        XCTAssertFalse(store.saveAccount(updated))
        XCTAssertFalse(store.saveStatement(MonthlyStatement(month: "2026-10", accounts: store.accounts, settings: store.settings)))
        XCTAssertEqual(store.backup, before)
        XCTAssertEqual(store.revision, revision)
    }

    @MainActor func testMobileSummaryCountsOnlySubscriptionFees() throws {
        let subscriptions = [Account(id: 3, billing: .subscription, monthlyCost: 10, currency: .usd),
                             Account(id: 4, billing: .subscription, monthlyCost: 9, currency: .cny)]
        let prepaid = Account(id: 1, billing: .balance, monthlyCost: 36, currency: .cny, balance: 19.42)
        var backup = Backup(accounts: subscriptions + [prepaid], settings: AppSettings(usdRate: 7.1))
        backup.usage = [.init(id: 1, accountId: 3, day: "2026-12-01", count: Int.max, intensity: .code)]
        let fees = SpendPresentation.subscriptions(in: backup)
        XCTAssertEqual(fees.total, 80)
        XCTAssertEqual(fees.slices.map(\.id), [3, 4])
        XCTAssertEqual(SpendPresentation(backup: backup).total, 116)
        backup.accounts = [prepaid]
        XCTAssertEqual(SpendPresentation.subscriptions(in: backup).total, 0)
    }

    @MainActor func testFailedCatalogWriteRetainsPublishedCatalog() throws {
        let path = try file()
        let service = PricingCatalogService(directory: path.deletingLastPathComponent())
        var changed = service.catalog
        changed.plans[0].price += 1
        let prior = service.catalog
        let directory = path.deletingLastPathComponent().appendingPathComponent("pricing-catalog.json")
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: false)
        XCTAssertThrowsError(try service.importData(changed.encoded()))
        XCTAssertEqual(service.catalog, prior)
    }

    @MainActor func testCorruptCatalogRemainsIntactAndValidImportReloads() throws {
        let path = try file()
        let catalogFile = path.deletingLastPathComponent().appendingPathComponent("pricing-catalog.json")
        let broken = Data("{invalid".utf8)
        try broken.write(to: catalogFile)
        let service = PricingCatalogService(directory: path.deletingLastPathComponent())
        XCTAssertEqual(service.catalog, .bundled)
        XCTAssertNotNil(service.errorMessage)
        XCTAssertEqual(try Data(contentsOf: catalogFile), broken)
        var changed = service.catalog
        changed.plans[0].price += 1
        try service.importData(changed.encoded())
        XCTAssertEqual(PricingCatalogService(directory: path.deletingLastPathComponent()).catalog, changed)
    }
}
