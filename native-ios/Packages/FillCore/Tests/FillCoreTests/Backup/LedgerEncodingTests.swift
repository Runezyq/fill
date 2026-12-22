import XCTest
@testable import FillCore

final class LedgerEncodingTests: XCTestCase {
    func testPortableEncodingFallsBackToCompactBeforeExceedingLimit() throws {
        let backup = Backup(accounts: [Account(id: 1, name: "Example", note: String(repeating: "x", count: 400))])
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let compact = try encoder.encode(backup), pretty = try backup.encoded()
        XCTAssertGreaterThan(pretty.count, compact.count)
        let result = try backup.portableEncoded(maximumBytes: compact.count)
        XCTAssertLessThanOrEqual(result.count, compact.count); XCTAssertEqual(try Backup.decode(result), backup)
        XCTAssertThrowsError(try backup.portableEncoded(maximumBytes: compact.count - 1))
    }

    func testLegacyLedgerIsStillReadable() throws {
        let data = Data(#"{"app":"ai-quota-keeper","version":1,"exportedAt":"2026-11-08T00:00:00.000Z","accounts":[],"expiries":[],"settings":{"id":"main","usdRate":7.1,"remindHours":24,"handle":""}}"#.utf8)
        let value = try Backup.decode(data)
        XCTAssertEqual(value.version, 1)
        XCTAssertTrue(value.accounts.isEmpty)
    }

    func testExportTimestampDoesNotCreateAFakeChangeOrBackupFingerprint() throws {
        var first = Backup(exportedAt: "2026-11-07T00:00:00.000Z")
        var second = first; second.exportedAt = "2026-11-08T00:00:00.000Z"
        XCTAssertEqual(try BackupFingerprint.value(first), try BackupFingerprint.value(second))
        first.settings.usdRate = 6.8
        XCTAssertNotEqual(try BackupFingerprint.value(first), try BackupFingerprint.value(second))
    }

    func testInvalidLedgerDoesNotBecomeAnEmptyLedger() throws {
        XCTAssertThrowsError(try Backup.decode(Data("not-json".utf8)))
        var broken = Backup()
        broken.accounts = [Account(id: 0, name: "Invalid")]
        let data = try JSONEncoder().encode(broken)
        XCTAssertThrowsError(try Backup.decode(data))
    }

    func testAccountSwitchPreservesMonthlyStatements() throws {
        let statement = MonthlyStatement(id: "781bc8f1-483d-4ffa-afd4-e37dcd909940", month: "2026-11", accounts: [], settings: AppSettings())
        let value = Backup(statements: [statement])
        XCTAssertEqual(try Backup.decode(value.portableEncoded()), value)
    }
}
