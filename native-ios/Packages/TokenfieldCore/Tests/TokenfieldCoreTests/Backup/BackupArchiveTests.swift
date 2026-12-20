import XCTest
import Darwin
@testable import TokenfieldCore

final class BackupArchiveTests: XCTestCase {
    func testHiddenUnmanagedFilesAlsoBlockWritesInsteadOfExceedingCapacity() async throws {
        let directory = try folder(), current = now
        let archive = BackupArchiveRepository(directory: directory, limits: .init(maximumTotalBytes: 4_000), now: { current })
        let old = try await archive.create(backup: backup("Old"), reason: .manual)
        let file = directory.appendingPathComponent("backup-\(old.entry.id).json"), bytes = try Data(contentsOf: file)
        try Data(repeating: 42, count: 4_000).write(to: directory.appendingPathComponent(".staged-leftover"))
        do { _ = try await archive.create(backup: backup("New"), reason: .manual); XCTFail("Hidden partial writes consume real storage too") } catch { }
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        let listing = try await archive.list()
        XCTAssertGreaterThan(listing.unreadableCount, 0)
    }
    func testSynchronizationFailureNeverPublishesOrDisplacesGoodHistory() async throws {
        for failDirectory in [false, true] {
            let directory = try folder(), current = now
            let limits = BackupArchiveLimits(maximumEntries: 1)
            let old = try await BackupArchiveRepository(directory: directory, limits: limits, now: { current }).create(backup: backup("Old"), reason: .manual)
            let file = directory.appendingPathComponent("backup-\(old.entry.id).json"), bytes = try Data(contentsOf: file)
            let faults = BackupArchiveFaults(beforeFileSync: { if !failDirectory { throw CocoaError(.fileWriteUnknown) } },
                                            beforeDirectorySync: { if failDirectory { throw CocoaError(.fileWriteUnknown) } })
            let broken = BackupArchiveRepository(directory: directory, limits: limits, now: { current.addingTimeInterval(1) }, faults: faults)
            do { _ = try await broken.create(backup: backup("New"), reason: .manual); XCTFail("Injected synchronization failure") } catch { }
            let listing = try await broken.list()
            XCTAssertEqual(listing.entries.map(\.id), [old.entry.id])
            let reopened = try await BackupArchiveRepository(directory: directory, limits: limits, now: { current.addingTimeInterval(2) }).list()
            XCTAssertEqual(reopened.entries.map(\.id), [old.entry.id]); XCTAssertEqual(try Data(contentsOf: file), bytes)
        }
    }
    func testRetentionNeverRecursivelyDeletesADirectorySubstitutedAfterValidation() async throws {
        let directory = try folder(), outside = try folder(), current = now
        let saved = try await BackupArchiveRepository(directory: directory, now: { current }).create(backup: backup(), reason: .manual)
        let original = directory.appendingPathComponent("backup-\(saved.entry.id).json")
        let retained = outside.appendingPathComponent("retained.json"), sentinel = original.appendingPathComponent("keep.txt")
        let faults = BackupArchiveFaults(beforeRemoval: { path in
            guard path == original else { return }
            try FileManager.default.moveItem(at: original, to: retained)
            try FileManager.default.createDirectory(at: original, withIntermediateDirectories: false)
            try Data("keep".utf8).write(to: sentinel)
        })
        let archive = BackupArchiveRepository(directory: directory, now: { current.addingTimeInterval(40 * 86400) }, faults: faults)
        do { _ = try await archive.list() } catch { }
        XCTAssertEqual(try String(contentsOf: sentinel), "keep"); XCTAssertTrue(FileManager.default.fileExists(atPath: retained.path))
    }
    func testExistingArchiveCanBeExcludedFromSystemBackupWithoutChangingLedger() async throws {
        let directory = try folder()
        let archive = BackupArchiveRepository(directory: directory, excludeFromSystemBackup: true)
        _ = try await archive.list()
        XCTAssertEqual(try directory.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup, true)
    }
    func testUnmanagedPressurePreservesValidHistoryAndRefusesUnsafeDedupProtection() async throws {
        let directory = try folder(), current = now
        let archive = BackupArchiveRepository(directory: directory, limits: .init(maximumTotalBytes: 4_000), now: { current })
        let old = try await archive.create(backup: backup(), reason: .beforeRestore)
        let file = directory.appendingPathComponent("backup-\(old.entry.id).json")
        let bytes = try Data(contentsOf: file)
        try Data(repeating: 42, count: 4_000).write(to: directory.appendingPathComponent("unknown.bin"))
        do { _ = try await archive.create(backup: backup(), reason: .beforeRestore); XCTFail("Unknown capacity pressure must stop protection") } catch { }
        XCTAssertEqual(try Data(contentsOf: file), bytes)
        let listing = try await archive.list()
        XCTAssertEqual(listing.entries.map(\.id), [old.entry.id])
        XCTAssertEqual(try Data(contentsOf: file), bytes)
    }
    func testMalformedOriginalsCannotHideHealthyHistory() async throws {
        for link in [false, true] {
            let directory = try folder(), outside = try folder(), current = now
            let archive = BackupArchiveRepository(directory: directory, now: { current })
            let old = try await archive.create(backup: backup(), reason: .manual)
            let originals = directory.appendingPathComponent("Originals")
            if link { try FileManager.default.createSymbolicLink(at: originals, withDestinationURL: outside) }
            else { try Data("preserve".utf8).write(to: originals) }
            let listing = try await archive.list()
            XCTAssertEqual(listing.entries.map(\.id), [old.entry.id]); XCTAssertGreaterThan(listing.unreadableCount, 0)
            XCTAssertTrue(FileManager.default.fileExists(atPath: originals.path))
        }
    }
    func testNamedPipeImportIsRejectedWithoutWaitingForAWriter() throws {
        let pipe = try folder().appendingPathComponent("selected.json")
        XCTAssertEqual(mkfifo(pipe.path, 0o600), 0)
        DispatchQueue.global().asyncAfter(deadline: .now() + 0.5) {
            let writer = open(pipe.path, O_RDWR | O_NONBLOCK)
            if writer >= 0 { close(writer) }
        }
        let start = Date()
        XCTAssertThrowsError(try BackupRestoreCandidate.read(fileURL: pipe))
        XCTAssertLessThan(Date().timeIntervalSince(start), 0.35, "A FIFO must fail before open waits for a writer")
    }
    private let now = Date(timeIntervalSince1970: 1_794_096_000)
    private func folder() throws -> URL {
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("TokenfieldArchiveTests-" + UUID().uuidString)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: directory) }
        return directory
    }
    private func backup(_ name: String = "Sample") -> Backup {
        Backup(exportedAt: "2026-11-08T00:00:00.000Z", accounts: [Account(id: 1, name: name, createdAt: "2026-11-08T00:00:00.000Z")])
    }

    func testCreateReadAndRestartPreservePortableDataWithoutPrivateJournal() async throws {
        let directory = try folder(), current = now
        let archive = BackupArchiveRepository(directory: directory, now: { current })
        let result = try await archive.create(backup: backup(), reason: .manual)
        XCTAssertTrue(result.created)
        XCTAssertEqual(result.entry.counts.accounts, 1)
        let restored = try await BackupArchiveRepository(directory: directory, now: { current }).read(id: result.entry.id)
        XCTAssertEqual(restored.accounts.first?.name, "Sample")
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        let data = try Data(contentsOf: XCTUnwrap(files.first))
        XCTAssertFalse(String(decoding: data, as: UTF8.self).contains("_sync"))
        let listing = try await archive.list()
        XCTAssertEqual(listing.entries.count, 1)
    }

    func testDuplicateReasonAndContentReuseExistingSnapshotButProtectionIsSeparate() async throws {
        let current = now, archive = BackupArchiveRepository(directory: try folder(), now: { current })
        let first = try await archive.create(backup: backup(), reason: .manual)
        var repeated = backup(); repeated.exportedAt = "2026-11-09T00:00:00.000Z"
        let same = try await archive.create(backup: repeated, reason: .manual)
        XCTAssertFalse(same.created); XCTAssertEqual(same.entry.id, first.entry.id)
        let protection = try await archive.create(backup: backup(), reason: .beforeRestore)
        XCTAssertTrue(protection.created); XCTAssertNotEqual(protection.entry.id, first.entry.id)
    }

    func testRetentionKeepsNewestRealBackupsAndNeverDeletesUnknownFiles() async throws {
        let directory = try folder(), current = now
        let limits = BackupArchiveLimits(maximumEntries: 3)
        for index in 0..<5 {
            let at = current.addingTimeInterval(Double(index))
            _ = try await BackupArchiveRepository(directory: directory, limits: limits, now: { at }).create(backup: backup("Sample \(index)"), reason: .manual)
        }
        let unknown = directory.appendingPathComponent("user-notes.txt"); try Data("keep".utf8).write(to: unknown)
        let listing = try await BackupArchiveRepository(directory: directory, limits: limits, now: { current.addingTimeInterval(10) }).list()
        XCTAssertEqual(listing.entries.count, 3)
        let reader = BackupArchiveRepository(directory: directory)
        var names: [String] = []
        for entry in listing.entries { names.append(try await reader.read(id: entry.id).accounts[0].name) }
        XCTAssertEqual(names, ["Sample 4", "Sample 3", "Sample 2"])
        XCTAssertEqual(try String(contentsOf: unknown), "keep")
    }

    func testExpiredSnapshotsAreRemovedOnNextCheckEvenWithoutNewData() async throws {
        let directory = try folder(), current = now
        _ = try await BackupArchiveRepository(directory: directory, now: { current }).create(backup: backup(), reason: .automatic)
        let later = current.addingTimeInterval(30 * 86400 + 1)
        let listing = try await BackupArchiveRepository(directory: directory, now: { later }).list()
        XCTAssertTrue(listing.entries.isEmpty)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: directory.path).isEmpty)
    }

    func testCorruptWrapperAndSymlinkCannotBeReadPrunedOrFollowed() async throws {
        let directory = try folder(), outside = try folder(), current = now
        let good = try await BackupArchiveRepository(directory: outside, now: { current }).create(backup: backup("Outside"), reason: .manual)
        let source = outside.appendingPathComponent("backup-\(good.entry.id).json")
        try FileManager.default.createSymbolicLink(at: directory.appendingPathComponent(source.lastPathComponent), withDestinationURL: source)
        let corrupt = directory.appendingPathComponent("backup-00000000-0000-4000-8000-000000000001.json")
        try Data("bad-wrapper".utf8).write(to: corrupt)
        let archive = BackupArchiveRepository(directory: directory, now: { current.addingTimeInterval(40 * 86400) })
        let listing = try await archive.list()
        XCTAssertTrue(listing.entries.isEmpty); XCTAssertEqual(listing.unreadableCount, 2)
        do { _ = try await archive.read(id: good.entry.id); XCTFail("A symlink is never a local archive") } catch { }
        do { _ = try await archive.read(id: "../../outside"); XCTFail("Invalid IDs may not become paths") } catch { }
        XCTAssertTrue(FileManager.default.fileExists(atPath: corrupt.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
    }

    func testPayloadTamperingFailsEvenWhenJSONStillDecodes() async throws {
        let directory = try folder(), current = now
        let archive = BackupArchiveRepository(directory: directory, now: { current })
        let saved = try await archive.create(backup: backup(), reason: .manual)
        let file = directory.appendingPathComponent("backup-\(saved.entry.id).json")
        let text = try String(contentsOf: file).replacingOccurrences(of: "Sample", with: "Changed")
        try Data(text.utf8).write(to: file)
        do { _ = try await archive.read(id: saved.entry.id); XCTFail("Unverified altered payload cannot be restored") } catch { }
        let listing = try await archive.list()
        XCTAssertTrue(listing.entries.isEmpty)
        XCTAssertTrue(FileManager.default.fileExists(atPath: file.path))
    }

    func testWriteFailurePreservesOldBackupsInsteadOfPruningFirst() async throws {
        let directory = try folder(), current = now
        let archive = BackupArchiveRepository(directory: directory, limits: BackupArchiveLimits(maximumEntries: 1), now: { current })
        let old = try await archive.create(backup: backup("Old"), reason: .manual)
        try FileManager.default.setAttributes([.posixPermissions: 0o500], ofItemAtPath: directory.path)
        defer { try? FileManager.default.setAttributes([.posixPermissions: 0o700], ofItemAtPath: directory.path) }
        do { _ = try await archive.create(backup: backup("New"), reason: .manual); XCTFail("The new archive should fail to write") } catch { }
        let stillOld = try await archive.read(id: old.entry.id)
        XCTAssertEqual(stillOld.accounts[0].name, "Old")
    }

    func testByteBudgetKeepsTheNewestSnapshotUnderActualFileSizes() async throws {
        let directory = try folder(), current = now
        let limits = BackupArchiveLimits(maximumTotalBytes: 3_000)
        for index in 0..<10 {
            let at = current.addingTimeInterval(Double(index))
            _ = try await BackupArchiveRepository(directory: directory, limits: limits, now: { at }).create(backup: backup("Value \(index)"), reason: .manual)
        }
        let archive = BackupArchiveRepository(directory: directory, limits: limits, now: { current.addingTimeInterval(11) })
        let listing = try await archive.list()
        XCTAssertLessThanOrEqual(listing.entries.reduce(0) { $0 + $1.bytes }, 3_000)
        XCTAssertFalse(listing.entries.isEmpty)
        let newest = try await archive.read(id: XCTUnwrap(listing.entries.first).id)
        XCTAssertEqual(newest.accounts[0].name, "Value 9")
    }

    func testUnreadableOriginalIsProtectedByteForByteWithABoundedCopyCount() async throws {
        let directory = try folder(), input = try folder().appendingPathComponent("data.json"), current = now
        let archive = BackupArchiveRepository(directory: directory, now: { current })
        let raw = Data("unreadable-original-private-journal".utf8); try raw.write(to: input)
        let protection = try await archive.protectOriginal(file: input)
        let protected = try await archive.readProtectedOriginal(id: protection.id)
        XCTAssertEqual(protected, raw)
        _ = try await archive.protectOriginal(file: input)
        _ = try await archive.protectOriginal(file: input)
        do { _ = try await archive.protectOriginal(file: input); XCTFail("Do not silently delete the original protection copies") } catch { }
        XCTAssertEqual(try Data(contentsOf: input), raw)
        let listing = try await archive.list()
        XCTAssertEqual(listing.protectedOriginals.count, 3)
    }
    func testExplicitOriginalRemovalFreesOneSlotWithoutTouchingLedgerOrOtherBackups() async throws {
        let directory = try folder(), input = try folder().appendingPathComponent("data.json")
        try Data("original-example".utf8).write(to: input)
        let archive = BackupArchiveRepository(directory: directory)
        let one = try await archive.protectOriginal(file: input)
        _ = try await archive.protectOriginal(file: input); _ = try await archive.protectOriginal(file: input)
        let valid = try await archive.create(backup: backup(), reason: .manual)
        try await archive.removeProtectedOriginal(id: one.id)
        _ = try await archive.protectOriginal(file: input)
        let listing = try await archive.list()
        XCTAssertEqual(listing.protectedOriginals.count, 3)
        XCTAssertFalse(listing.protectedOriginals.contains { $0.id == one.id })
        let stillValid = try await archive.read(id: valid.entry.id)
        XCTAssertEqual(stillValid.accounts[0].name, "Sample")
        XCTAssertEqual(try String(contentsOf: input), "original-example")
        do { try await archive.removeProtectedOriginal(id: "../../data.json"); XCTFail("Only a listed UUID original may be removed") } catch { }
    }
}
