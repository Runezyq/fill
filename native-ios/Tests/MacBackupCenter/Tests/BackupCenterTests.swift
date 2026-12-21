import XCTest
@testable import MacBackupCenterHarness
@testable import FillCore

@MainActor
final class BackupCenterTests: XCTestCase {
    func testLedgerInspectionSurvivesCancelRestartRestoreAndReturnToOriginal() async throws {
        let f = BackupFixture(automatic: false)
        defer { f.clean() }
        f.seedCurrent()
        await f.center.start(store: f.store)
        let original = try Data(contentsOf: f.file)
        let accounts = [
            Account(id: 31, name: "写作", monthlyCost: 12.30, currency: .cny, renewAt: "2027-01-01T00:30:00Z"),
            Account(id: 32, name: "编程", provider: "gemini", monthlyCost: 6.20, currency: .cny)
        ]
        let statements = ["2026-08", "2026-09", "2026-10"].map {
            MonthlyStatement(month: $0, accounts: accounts, settings: .init())
        }
        let target = try Backup(accounts: accounts, statements: statements).portableEncoded()
        await f.center.preview(data: target, store: f.store)
        let preview = try XCTUnwrap(f.center.restorePreview)
        XCTAssertEqual(preview.review.subscriptionCount, 2)
        XCTAssertEqual(preview.review.fees.first?.monthlyAmount, 18.5)
        XCTAssertEqual(preview.candidate.counts.statements, 3)
        XCTAssertEqual(preview.review.rows.first?.change, .remove)
        XCTAssertEqual(try Data(contentsOf: f.file), original)
        f.center.cancelPreview()
        XCTAssertNil(f.center.restorePreview)
        XCTAssertEqual(try Data(contentsOf: f.file), original)
        await f.center.preview(data: target, store: f.store)
        let reopened = AppStore(fileURL: f.file)
        let center = BackupCenterStore(repository: f.archive, preferences: f.preferences, now: { f.clock.date })
        await center.start(store: reopened)
        XCTAssertNil(center.restorePreview)
        XCTAssertEqual(try Data(contentsOf: f.file), original)
        await center.preview(data: target, store: reopened)
        XCTAssertEqual(center.restorePreview?.review, preview.review)
        let restored = await center.restore(store: reopened)
        XCTAssertTrue(restored)
        XCTAssertEqual(reopened.backup.statements.map(\.month).sorted(), statements.map(\.month))
        XCTAssertEqual(reopened.backup.accounts.map(\.name).sorted(), accounts.map(\.name).sorted())
        let protection = try XCTUnwrap(center.entries.first { $0.reason == .beforeRestore })
        await center.preview(data: target, store: reopened)
        XCTAssertEqual(center.restorePreview?.difference?.hasChanges, false)
        XCTAssertEqual(center.restorePreview?.review.rows.map(\.change), [.keep, .keep])
        let repeated = await center.restore(store: reopened)
        XCTAssertFalse(repeated)
        center.cancelPreview()
        await center.preview(entryID: protection.id, store: reopened)
        let returned = await center.restore(store: reopened)
        XCTAssertTrue(returned)
        XCTAssertEqual(AppStore(fileURL: f.file).backup.accounts.map(\.name), ["Current"])
    }

    func testOldVersionPreviewRechecksAmountsWhenCurrentAccountChanges() async throws {
        let f = BackupFixture(automatic: false)
        defer { f.clean() }
        f.seedCurrent()
        await f.center.start(store: f.store)
        var before = try XCTUnwrap(f.store.backup.accounts.first)
        var incoming = before
        incoming.monthlyCost = 37
        let source = try Backup(version: 1, accounts: [incoming]).encoded()
        await f.center.preview(data: source, store: f.store)
        let id = try XCTUnwrap(f.center.restorePreview?.id)
        before.monthlyCost = 25
        _ = f.store.saveAccount(before)
        let liveBytes = try Data(contentsOf: f.file)
        let stale = await f.center.restore(store: f.store, previewID: id)
        XCTAssertFalse(stale)
        XCTAssertEqual(try Data(contentsOf: f.file), liveBytes)
        await f.center.refreshPreview(store: f.store, previewID: id)
        XCTAssertEqual(f.center.restorePreview?.review.rows.first?.before?.cost, 25)
        XCTAssertEqual(f.center.restorePreview?.review.rows.first?.after?.cost, 37)
    }

    func testDelayedSheetActionsCannotOperateOnAnotherCandidate() async throws {
        let f = BackupFixture(automatic: false); defer { f.clean() }
        f.seedCurrent(); await f.center.start(store: f.store)
        await f.center.preview(data: f.importedData(), store: f.store)
        let oldID = try XCTUnwrap(f.center.restorePreview?.id)
        f.center.cancelPreview(previewID: oldID)
        await f.center.preview(data: f.importedData(), store: f.store, sourceName: "Second")
        let newID = try XCTUnwrap(f.center.restorePreview?.id), before = try Data(contentsOf: f.file)
        let restored = await f.center.restore(store: f.store, previewID: oldID)
        XCTAssertFalse(restored); XCTAssertEqual(try Data(contentsOf: f.file), before)
        f.center.cancelPreview(previewID: oldID); await f.center.refreshPreview(store: f.store, previewID: oldID)
        XCTAssertEqual(f.center.restorePreview?.id, newID); XCTAssertTrue(f.center.entries.isEmpty)
    }
    func testCompactHistoryNearSizeLimitCanBePreviewedAndExportedForReimport() async throws {
        let f = BackupFixture(automatic: false); defer { f.clean() }
        f.seedCurrent(); await f.center.start(store: f.store)
        var backup = Backup(exportedAt: "2026-11-07T00:00:00.000Z", accounts: [Account(id: 1, name: "Large", createdAt: "2026-11-07T00:00:00.000Z")])
        backup.usage = (1...1_000).map { Usage(id: $0, accountId: 1, day: "2026-11-07", count: 1, intensity: .chat) }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let baseSize = try encoder.encode(backup).count
        backup.accounts[0].note = String(repeating: "x", count: BackupRestoreCandidate.maximumBytes - baseSize - 2048)
        XCTAssertGreaterThan(try backup.encoded().count, BackupRestoreCandidate.maximumBytes)
        let saved = try await f.archive.create(backup: backup, reason: .manual)
        await f.center.preview(entryID: saved.entry.id, store: f.store)
        XCTAssertNotNil(f.center.restorePreview)
        let exported = try await f.center.export(entryID: saved.entry.id)
        XCTAssertLessThanOrEqual(exported.count, BackupRestoreCandidate.maximumBytes)
        XCTAssertEqual(try BackupRestoreCandidate.decode(exported).counts.usage, 1_000)
    }
    func testLargeRestorePreparationLetsMainActorRespondAndRejectsLaterEdits() async throws {
        let f = BackupFixture(automatic: false); defer { f.clean() }
        f.seedCurrent()
        var backup = try Backup.decode(f.importedData())
        backup.usage = (1...10_000).map { Usage(id: $0, accountId: 42, day: "2026-11-07", count: 1, intensity: .chat) }
        let state = RestorePulseState()
        let pulse = Task { @MainActor in
            while !state.finished { state.ticks += 1; try? await Task.sleep(for: .milliseconds(5)) }
        }
        let prepared = try await f.store.prepareRestore(backup, expectedRevision: f.store.revision)
        state.finished = true; await pulse.value
        XCTAssertGreaterThan(state.ticks, 0, "The MainActor must respond while validation, journal creation and staging run")
        var settings = f.store.settings; settings.handle = "new edit"; _ = f.store.updateSettings(settings)
        XCTAssertThrowsError(try f.store.commitPreparedRestore(prepared))
        XCTAssertEqual(f.store.accounts.first?.name, "Current")
        XCTAssertEqual(f.store.settings.handle, "new edit")
    }

    func testFolderMergeRebasesAfterLocalEditAndSkipsReplay() async throws {
        let f = BackupFixture(automatic: false); defer { f.clean() }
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
        let f = BackupFixture(automatic: false); defer { f.clean() }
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
    func testCapacityPressureAfterPreviewCannotDeleteProtectionOrReplaceLedger() async throws {
        let f = BackupFixture(automatic: false); defer { f.clean() }
        f.seedCurrent(); await f.center.start(store: f.store)
        let protection = try await f.archive.create(backup: f.store.backup, reason: .beforeRestore)
        let path = f.archiveDirectory.appendingPathComponent("backup-\(protection.entry.id).json")
        let backupBytes = try Data(contentsOf: path), before = try Data(contentsOf: f.file)
        await f.center.preview(data: f.importedData(), store: f.store)
        let unknown = f.archiveDirectory.appendingPathComponent("unknown.bin")
        XCTAssertTrue(FileManager.default.createFile(atPath: unknown.path, contents: nil))
        let handle = try FileHandle(forWritingTo: unknown); try handle.truncate(atOffset: 100 * 1024 * 1024); try handle.close()
        let restored = await f.center.restore(store: f.store)
        XCTAssertFalse(restored); XCTAssertEqual(try Data(contentsOf: f.file), before)
        XCTAssertEqual(try Data(contentsOf: path), backupBytes)
    }
    func testImmediatelyReopeningRestoredCandidateDoesNotInventChangesEvenAfterRestart() async throws {
        let f = BackupFixture(automatic: false); defer { f.clean() }
        f.seedCurrent(); await f.center.start(store: f.store)
        let input = f.importedData()
        await f.center.preview(data: input, store: f.store); let first = await f.center.restore(store: f.store)
        XCTAssertTrue(first)
        await f.center.preview(data: input, store: f.store)
        XCTAssertEqual(f.center.restorePreview?.difference?.hasChanges, false)
        let reopened = AppStore(fileURL: f.file)
        let center = BackupCenterStore(repository: f.archive, preferences: f.preferences, now: { f.clock.date })
        await center.start(store: reopened); await center.preview(data: input, store: reopened)
        XCTAssertEqual(center.restorePreview?.difference?.hasChanges, false)
        center.cancelPreview(); _ = reopened.updateSettings(reopened.settings)
        await center.preview(data: input, store: reopened)
        XCTAssertEqual(center.restorePreview?.difference?.hasChanges, false, "A no-op save is not a real edit")
        var settings = reopened.settings; settings.handle = "real edit"; _ = reopened.updateSettings(settings)
        center.cancelPreview(); await center.preview(data: input, store: reopened)
        XCTAssertEqual(center.restorePreview?.difference?.hasChanges, true)
    }
    func testSelectedFileIsReadWithASizeLimitBeforeShowingItsPreview() async throws {
        let f = BackupFixture(automatic: false); defer { f.clean() }
        f.seedCurrent(); await f.center.start(store: f.store)
        let input = f.root.appendingPathComponent("import.json")
        try f.importedData().write(to: input)
        await f.center.preview(fileURL: input, store: f.store)
        XCTAssertEqual(f.center.restorePreview?.candidate.backup.accounts.first?.name, "Imported")
        f.center.cancelPreview()
        try Data(repeating: 32, count: 20 * 1024 * 1024 + 1).write(to: input)
        await f.center.preview(fileURL: input, store: f.store)
        XCTAssertNil(f.center.restorePreview); XCTAssertNotNil(f.center.lastIssue)
        XCTAssertEqual(f.store.accounts[0].name, "Current")
    }
    func testAutomaticBackupsCaptureFirstDataAndChangedDataAfterADay() async throws {
        let f = BackupFixture(); defer { f.clean() }
        f.seedCurrent(); await f.center.start(store: f.store)
        XCTAssertTrue(f.center.automaticEnabled)
        XCTAssertEqual(f.center.entries.count, 1)
        let first = try await f.archive.read(id: XCTUnwrap(f.center.entries.first).id)
        XCTAssertEqual(first.accounts.first?.name, "Current")
        XCTAssertTrue(first.exportedAt.hasPrefix("2026-11-08"), "The archive must use capture time, not the journal's epoch")
        var account = f.store.accounts[0]; account.name = "Changed"; XCTAssertTrue(f.store.saveAccount(account))
        f.clock.advance(3600); await f.center.observe(store: f.store)
        XCTAssertEqual(f.center.entries.count, 1)
        f.clock.advance(24 * 3600); await f.center.observe(store: f.store)
        XCTAssertEqual(f.center.entries.count, 2)
        let latest = try await f.archive.read(id: XCTUnwrap(f.center.entries.first).id)
        XCTAssertEqual(latest.accounts.first?.name, "Changed")
        f.clock.advance(24 * 3600); await f.center.observe(store: f.store)
        XCTAssertEqual(f.center.entries.count, 2, "Unchanged content does not need another daily copy")
    }
    func testDisabledAutomaticBackupMakesNoArchiveButManualBackupStillWorksAndDeduplicates() async throws {
        let f = BackupFixture(automatic: false); defer { f.clean() }
        f.seedCurrent(); await f.center.start(store: f.store); await f.center.observe(store: f.store)
        XCTAssertFalse(FileManager.default.fileExists(atPath: f.archiveDirectory.path))
        _ = await f.center.createManual(store: f.store); _ = await f.center.createManual(store: f.store)
        XCTAssertEqual(f.center.entries.count, 1)
        XCTAssertEqual(f.center.entries.first?.reason, .manual)
    }
    func testPreviewAndCancelNeverWriteOrReplaceTheCurrentLedger() async throws {
        let f = BackupFixture(automatic: false); defer { f.clean() }
        f.seedCurrent(); await f.center.start(store: f.store)
        let before = try Data(contentsOf: f.file), revision = f.store.revision
        await f.center.preview(data: f.importedData(), store: f.store)
        XCTAssertNotNil(f.center.restorePreview)
        XCTAssertEqual(f.center.restorePreview?.candidate.counts.accounts, 1)
        XCTAssertTrue(f.center.restorePreview?.difference?.hasChanges == true)
        f.center.cancelPreview()
        XCTAssertNil(f.center.restorePreview)
        XCTAssertEqual(f.store.revision, revision)
        XCTAssertEqual(try Data(contentsOf: f.file), before)
        XCTAssertTrue(f.center.entries.isEmpty)
    }
    func testPortableLedgerAcrossApplicationContainers() async throws {
        let source = BackupFixture(automatic: false)
        let destination = BackupFixture(automatic: false)
        defer { source.clean(); destination.clean() }

        let account = Account(id: 42, name: "Sample", createdAt: "2026-10-01T00:00:00.000Z")
        let expiry = Expiry(id: 4, title: "Renewal", accountId: 42, expiresAt: "2026-11-01T00:00:00.000Z")
        let event = Usage(id: 3, accountId: 42, day: "2026-10-10", count: 2, intensity: .agent, hitLimit: true)
        var settings = AppSettings()
        settings.handle = "Sample"
        let statement = MonthlyStatement(month: "2026-10", accounts: [account], settings: settings)
        let ledger = Backup(accounts: [account], expiries: [expiry], usage: [event],
                            settings: settings, statements: [statement])
        try ledger.encoded().write(to: source.file)
        let original = try Data(contentsOf: source.file)
        let transfer = source.root.appendingPathComponent("export.json")
        try source.store.exportData().write(to: transfer)

        destination.seedCurrent()
        await destination.center.start(store: destination.store)
        let journal = destination.store.syncJournalID
        let before = try Data(contentsOf: destination.file)
        await destination.center.preview(fileURL: transfer, store: destination.store)
        XCTAssertEqual(try Data(contentsOf: destination.file), before)
        let previewID = try XCTUnwrap(destination.center.restorePreview?.id)
        let restored = await destination.center.restore(store: destination.store, previewID: previewID)
        XCTAssertTrue(restored)
        let reopened = AppStore(fileURL: destination.file)
        XCTAssertEqual(reopened.syncJournalID, journal)
        let exported = try Backup.decode(reopened.exportData())
        // Restore seeds fresh identities so old sync tombstones cannot delete new data.
        // Only the IDs are allowed to change. Both live references must follow the account.
        let newID = try XCTUnwrap(exported.accounts.first?.id)
        XCTAssertNotEqual(newID, account.id)
        var expected = ledger
        expected.accounts[0].id = newID
        expected.expiries[0].id = try XCTUnwrap(exported.expiries.first?.id)
        expected.expiries[0].accountId = newID
        expected.usage[0].id = try XCTUnwrap(exported.usage.first?.id)
        expected.usage[0].accountId = newID
        expected.statements[0].id = try XCTUnwrap(exported.statements.first?.id)
        XCTAssertNotEqual(expected.statements[0].id, statement.id)
        XCTAssertEqual(try BackupFingerprint.value(exported), try BackupFingerprint.value(expected))
        XCTAssertEqual(try BackupFingerprint.value(exported), try BackupFingerprint.value(reopened.backup))
        let protection = try XCTUnwrap(destination.center.entries.first { $0.reason == .beforeRestore })
        let previous = try await destination.archive.read(id: protection.id)
        XCTAssertEqual(previous.accounts.map(\.name), ["Current"])
        XCTAssertEqual(try Data(contentsOf: source.file), original)
    }

    func testRestoreProtectsCurrentDataAndKeepsJournalOwnershipAcrossReload() async throws {
        let f = BackupFixture(automatic: false); defer { f.clean() }
        f.seedCurrent(); await f.center.start(store: f.store)
        let journal = f.store.syncJournalID
        await f.center.preview(data: f.importedData(), store: f.store)
        let restored = await f.center.restore(store: f.store)
        XCTAssertTrue(restored)
        XCTAssertEqual(f.store.accounts.map(\.name), ["Imported"])
        XCTAssertEqual(f.store.syncJournalID, journal)
        XCTAssertEqual(AppStore(fileURL: f.file).accounts.map(\.name), ["Imported"])
        let protective = try XCTUnwrap(f.center.entries.first(where: { $0.reason == .beforeRestore }))
        let original = try await f.archive.read(id: protective.id)
        XCTAssertEqual(original.accounts.map(\.name), ["Current"])
        XCTAssertNil(f.center.restorePreview)
        XCTAssertEqual(f.center.lastRestoreRevision, f.store.revision)
    }
    func testStalePreviewCannotReplaceNewEditsOrCreateAProtectionSnapshot() async throws {
        let f = BackupFixture(automatic: false); defer { f.clean() }
        f.seedCurrent(); await f.center.start(store: f.store)
        await f.center.preview(data: f.importedData(), store: f.store)
        var settings = f.store.settings; settings.handle = "Edited after preview"; _ = f.store.updateSettings(settings)
        let restored = await f.center.restore(store: f.store)
        XCTAssertFalse(restored)
        XCTAssertEqual(f.store.settings.handle, "Edited after preview")
        XCTAssertTrue(f.center.entries.isEmpty)
        XCTAssertNotNil(f.center.lastIssue)
        await f.center.refreshPreview(store: f.store)
        XCTAssertEqual(f.center.restorePreview?.baselineRevision, f.store.revision)
    }
    func testEditDuringSuspendedProtectionWriteSurvivesAndRestoreStops() async throws {
        let f = BackupFixture(automatic: false); defer { f.clean() }
        f.seedCurrent(); await f.center.start(store: f.store)
        await f.center.preview(data: f.importedData(), store: f.store)
        await f.archive.setPauseProtection(true)
        let operation = Task { await f.center.restore(store: f.store) }
        await f.archive.waitForProtection()
        var settings = f.store.settings; settings.handle = "Concurrent edit"; _ = f.store.updateSettings(settings)
        await f.archive.resumeProtection()
        let restored = await operation.value
        XCTAssertFalse(restored)
        XCTAssertEqual(f.store.accounts.map(\.name), ["Current"])
        XCTAssertEqual(f.store.settings.handle, "Concurrent edit")
        XCTAssertNil(f.center.lastRestoreRevision)
        let copies = try await f.archive.list()
        XCTAssertEqual(copies.entries.count, 1, "A completed protective copy is retained even when the actual restore becomes stale")
    }
    func testFailedProtectionLeavesCurrentLedgerUntouchedAndAllowsExplicitRetry() async throws {
        let f = BackupFixture(automatic: false); defer { f.clean() }
        f.seedCurrent(); await f.center.start(store: f.store)
        let before = try Data(contentsOf: f.file)
        await f.center.preview(data: f.importedData(), store: f.store)
        await f.archive.setFailProtection(true)
        let first = await f.center.restore(store: f.store)
        XCTAssertFalse(first); XCTAssertEqual(try Data(contentsOf: f.file), before)
        XCTAssertNotNil(f.center.restorePreview)
        await f.archive.setFailProtection(false)
        let retry = await f.center.restore(store: f.store)
        XCTAssertTrue(retry); XCTAssertEqual(f.store.accounts.map(\.name), ["Imported"])
    }
    func testCorruptCurrentDataIsNotAnEmptyBackupAndOriginalBytesAreProtected() async throws {
        let f = BackupFixture(automatic: true); defer { f.clean() }
        let raw = Data("unreadable-current-journal-example".utf8); try raw.write(to: f.file)
        let store = AppStore(fileURL: f.file)
        XCTAssertFalse(store.canSynchronize)
        await f.center.start(store: store)
        XCTAssertTrue(f.center.entries.isEmpty)
        await f.center.preview(data: f.importedData(), store: store)
        XCTAssertNil(f.center.restorePreview?.difference)
        let restored = await f.center.restore(store: store)
        XCTAssertTrue(restored)
        XCTAssertTrue(store.canSynchronize); XCTAssertNil(store.errorMessage)
        let copies = try await f.archive.list()
        let original = try await f.archive.readProtectedOriginal(id: XCTUnwrap(copies.protectedOriginals.first).id)
        XCTAssertEqual(original, raw)
        XCTAssertEqual(AppStore(fileURL: f.file).accounts.map(\.name), ["Imported"])
    }
    func testCorruptCurrentDataCannotBeOverwrittenIfOriginalProtectionFails() async throws {
        let f = BackupFixture(automatic: false); defer { f.clean() }
        let raw = Data("keep-this-broken-file".utf8); try raw.write(to: f.file)
        let store = AppStore(fileURL: f.file); await f.center.start(store: store)
        await f.center.preview(data: f.importedData(), store: store)
        await f.archive.setFailOriginal(true)
        let restored = await f.center.restore(store: store)
        XCTAssertFalse(restored)
        XCTAssertEqual(try Data(contentsOf: f.file), raw)
        XCTAssertFalse(store.canSynchronize)
    }
    func testInvalidImportDoesNotCreateAPreviewOrAValidEmptyBackup() async throws {
        let f = BackupFixture(automatic: false); defer { f.clean() }
        f.seedCurrent(); await f.center.start(store: f.store)
        await f.center.preview(data: Data("invalid-import".utf8), store: f.store)
        XCTAssertNil(f.center.restorePreview)
        XCTAssertNotNil(f.center.lastIssue)
        XCTAssertEqual(f.store.accounts.map(\.name), ["Current"])
        XCTAssertTrue(f.center.entries.isEmpty)
    }
    func testEqualDataNeedsNoRestoreOrProtectiveCopy() async throws {
        let f = BackupFixture(automatic: false); defer { f.clean() }
        f.seedCurrent(); await f.center.start(store: f.store)
        await f.center.preview(data: try f.store.exportData(), store: f.store)
        XCTAssertFalse(f.center.restorePreview?.difference?.hasChanges ?? true)
        let revision = f.store.revision, restored = await f.center.restore(store: f.store)
        XCTAssertFalse(restored); XCTAssertEqual(f.store.revision, revision)
        XCTAssertTrue(f.center.entries.isEmpty)
    }
    func testAutomaticPreferencePersistsAndTurningOnCapturesCurrentData() async throws {
        let f = BackupFixture(automatic: false); defer { f.clean() }
        f.seedCurrent(); await f.center.start(store: f.store)
        await f.center.setAutomaticEnabled(true, store: f.store)
        XCTAssertEqual(f.center.entries.count, 1)
        await f.center.setAutomaticEnabled(false, store: f.store)
        let second = BackupCenterStore(repository: f.archive, preferences: f.preferences, now: { f.clock.date })
        XCTAssertFalse(second.automaticEnabled)
    }
    func testLedgerWriteFailureAfterProtectionKeepsBothOldDataAndProtectiveCopy() async throws {
        let f = BackupFixture(automatic: false); defer { f.clean() }
        f.seedCurrent(); await f.center.start(store: f.store); _ = await f.center.createManual(store: f.store)
        await f.center.preview(data: f.importedData(), store: f.store)
        let before = try Data(contentsOf: f.file)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: f.root.path)
        let restored = await f.center.restore(store: f.store)
        try FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: f.root.path)
        XCTAssertFalse(restored)
        XCTAssertEqual(try Data(contentsOf: f.file), before)
        XCTAssertEqual(f.store.accounts.map(\.name), ["Current"])
        let copies = try await f.archive.list()
        XCTAssertTrue(copies.entries.contains { $0.reason == .beforeRestore })
    }
}

@MainActor private final class RestorePulseState {
    var ticks = 0
    var finished = false
}
private final class BackupClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value = Date(timeIntervalSince1970: 1_794_139_200) // 2026-11-08 12:00 UTC
    var date: Date { lock.withLock { value } }
    func advance(_ seconds: TimeInterval) { lock.withLock { value.addTimeInterval(seconds) } }
}
@MainActor private final class BackupFixture {
    let root = FileManager.default.temporaryDirectory.appendingPathComponent("FillBackupServiceTests-" + UUID().uuidString)
    var file: URL { root.appendingPathComponent("data.json") }
    var archiveDirectory: URL { root.appendingPathComponent("Backups-v1") }
    let suite = "FillBackupTests-" + UUID().uuidString
    let preferences: UserDefaults
    let clock = BackupClock()
    lazy var store = AppStore(fileURL: file)
    lazy var archive = ControlledArchive(directory: archiveDirectory, now: { [clock] in clock.date })
    lazy var center: BackupCenterStore = {
        let clock = clock
        return BackupCenterStore(repository: archive, preferences: preferences, now: { clock.date })
    }()
    init(automatic: Bool? = nil) {
        preferences = UserDefaults(suiteName: suite)!
        if let automatic { preferences.set(automatic, forKey: "backup-center.automatic.v1") }
        try! FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
    }
    func seedCurrent() { _ = store.saveAccount(Account(name: "Current", createdAt: "2026-11-08T00:00:00.000Z")) }
    func importedData() -> Data {
        try! Backup(exportedAt: "2026-11-07T00:00:00.000Z", accounts: [Account(id: 42, name: "Imported", createdAt: "2026-11-07T00:00:00.000Z")]).encoded()
    }
    func clean() {
        try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: root.path)
        try? FileManager.default.removeItem(at: root)
        preferences.removePersistentDomain(forName: suite)
    }
}
private actor ControlledArchive: BackupArchiving {
    let real: BackupArchiveRepository
    var pauseProtection = false, failProtection = false, failOriginal = false
    private var protection: CheckedContinuation<Void, Never>?
    private var waiters: [CheckedContinuation<Void, Never>] = []
    init(directory: URL, now: @escaping @Sendable () -> Date) { real = BackupArchiveRepository(directory: directory, now: now) }
    func setPauseProtection(_ value: Bool) { pauseProtection = value }
    func setFailProtection(_ value: Bool) { failProtection = value }
    func setFailOriginal(_ value: Bool) { failOriginal = value }
    func list() async throws -> BackupArchiveListing { try await real.list() }
    func read(id: String) async throws -> Backup { try await real.read(id: id) }
    func readProtectedOriginal(id: String) async throws -> Data { try await real.readProtectedOriginal(id: id) }
    func removeProtectedOriginal(id: String) async throws { try await real.removeProtectedOriginal(id: id) }
    func protectOriginal(file: URL) async throws -> BackupProtectedOriginal {
        if failOriginal { throw CocoaError(.fileWriteUnknown) }
        return try await real.protectOriginal(file: file)
    }
    func create(backup: Backup, reason: BackupArchiveReason) async throws -> BackupArchiveCreation {
        if reason == .beforeRestore {
            if pauseProtection { await withCheckedContinuation { protection = $0; waiters.forEach { $0.resume() }; waiters = [] } }
            if failProtection { throw CocoaError(.fileWriteUnknown) }
        }
        return try await real.create(backup: backup, reason: reason)
    }
    func waitForProtection() async { if protection != nil { return }; await withCheckedContinuation { waiters.append($0) } }
    func resumeProtection() { pauseProtection = false; protection?.resume(); protection = nil }
}
