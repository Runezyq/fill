import XCTest
@testable import TokenfieldCore

final class BackupPreviewTests: XCTestCase {
    func testPortableEncodingFallsBackToCompactBeforeExceedingImportLimit() throws {
        let backup = Backup(accounts: [Account(id: 1, name: "Example", note: String(repeating: "x", count: 400))])
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let compact = try encoder.encode(backup), pretty = try backup.encoded()
        XCTAssertGreaterThan(pretty.count, compact.count)
        let result = try backup.portableEncoded(maximumBytes: compact.count)
        XCTAssertLessThanOrEqual(result.count, compact.count); XCTAssertEqual(try Backup.decode(result), backup)
        XCTAssertThrowsError(try backup.portableEncoded(maximumBytes: compact.count - 1))
        XCTAssertEqual(try BackupRestoreCandidate.verified(backup).backup, backup)
    }
    func testLegacyBackupPreviewCountsMissingUsageWithoutChangingTheInput() throws {
        let data = Data(#"{"app":"ai-quota-keeper","version":1,"exportedAt":"2026-11-08T00:00:00.000Z","accounts":[],"expiries":[],"settings":{"id":"main","usdRate":7.1,"remindHours":24,"handle":""}}"#.utf8)
        let candidate = try BackupRestoreCandidate.decode(data)
        XCTAssertEqual(candidate.counts.accounts, 0)
        XCTAssertEqual(candidate.counts.usage, 0)
        XCTAssertEqual(candidate.counts.statements, 0)
        XCTAssertEqual(candidate.backup.version, 1)
        XCTAssertEqual(candidate.sourceBytes, data.count)
    }

    func testEqualCollectionCountsStillExposeAddedRemovedAndChangedRecords() throws {
        let date = "2026-11-08T00:00:00.000Z"
        let a = Account(id: 1, name: "Before", createdAt: date)
        let b = Account(id: 2, name: "Removed", createdAt: date)
        var renamed = a; renamed.name = "After"
        var current = Backup(accounts: [a, b], expiries: [Expiry(id: 1, accountId: 1, expiresAt: date)],
                             usage: [Usage(id: 1, accountId: 1, day: "2026-11-08", count: 2, intensity: .chat)])
        var restored = Backup(accounts: [renamed, Account(id: 3, name: "Added", createdAt: date)],
                              expiries: [Expiry(id: 2, accountId: 3, expiresAt: date)],
                              usage: [Usage(id: 1, accountId: 1, day: "2026-11-08", count: 5, intensity: .chat)])
        current.settings.handle = "Current"; restored.settings.handle = "Imported"
        let difference = BackupDifference(from: current, to: restored)
        XCTAssertEqual(difference.accounts.added, 1)
        XCTAssertEqual(difference.accounts.removed, 1)
        XCTAssertEqual(difference.accounts.modified, 1)
        XCTAssertEqual(difference.expiries.added, 1)
        XCTAssertEqual(difference.expiries.removed, 1)
        XCTAssertEqual(difference.usage.modified, 1)
        XCTAssertTrue(difference.settingsChanged)
        XCTAssertTrue(difference.hasChanges)
    }

    func testExportTimestampDoesNotCreateAFakeChangeOrBackupFingerprint() throws {
        var first = Backup(exportedAt: "2026-11-07T00:00:00.000Z")
        var second = first; second.exportedAt = "2026-11-08T00:00:00.000Z"
        XCTAssertEqual(try BackupFingerprint.value(first), try BackupFingerprint.value(second))
        XCTAssertFalse(BackupDifference(from: first, to: second).hasChanges)
        first.settings.usdRate = 6.8
        XCTAssertNotEqual(try BackupFingerprint.value(first), try BackupFingerprint.value(second))
    }

    func testInvalidOrOversizedCandidateNeverBecomesAValidEmptyPreview() throws {
        XCTAssertThrowsError(try BackupRestoreCandidate.decode(Data("not-json".utf8)))
        XCTAssertThrowsError(try BackupRestoreCandidate.decode(Data(repeating: 32, count: 20 * 1024 * 1024 + 1)))
        var broken = Backup(); broken.accounts = [Account(id: 0, name: "Invalid")]
        let data = try JSONEncoder().encode(broken)
        XCTAssertThrowsError(try BackupRestoreCandidate.decode(data))
    }

    func testPreviewPreservesMonthlyStatementContents() throws {
        let statement = MonthlyStatement(id: "781bc8f1-483d-4ffa-afd4-e37dcd909940", month: "2026-11", accounts: [], settings: AppSettings())
        let backup = Backup(statements: [statement])
        let candidate = try BackupRestoreCandidate.decode(backup.encoded())
        XCTAssertEqual(candidate.counts.statements, 1)
        XCTAssertEqual(candidate.backup.statements.first?.id, "781bc8f1-483d-4ffa-afd4-e37dcd909940")
        XCTAssertFalse(BackupDifference(from: backup, to: candidate.backup).hasChanges)
    }
}
