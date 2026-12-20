import Foundation
import XCTest
@testable import TokenfieldCore

final class FolderSyncExchangeTests: XCTestCase {
    func testIndependentOfflineChangesMergeAndRepeatedTransfersAreIdempotent() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let first = UUID(), second = UUID()
        let mac = FolderSyncExchange(folder: folder, writer: first)
        let phone = FolderSyncExchange(folder: folder, writer: second)
        var a = try SyncDocument(backup: Backup(), deviceID: first.uuidString)
        var b = try SyncDocument(backup: Backup(), deviceID: second.uuidString)
        try a.recordChange(from: a.materialized(), to: Backup(accounts: [Account(id: 1, name: "Mac")]))
        try b.recordChange(from: b.materialized(), to: Backup(accounts: [Account(id: 1, name: "iPhone")]))
        XCTAssertEqual(try mac.read().peerCount, 0)
        try mac.publish(a.operations)
        try phone.publish(b.operations)
        var observation = try mac.read()
        XCTAssertEqual(observation.peerCount, 1)
        try a.merge(observation.operations)
        try mac.publish(a.operations)
        observation = try phone.read()
        try b.merge(observation.operations)
        try phone.publish(b.operations)
        try b.merge(phone.read().operations)
        XCTAssertEqual(a.operations, b.operations)
        XCTAssertEqual(Set(try b.materialized().accounts.map(\.name)), ["Mac", "iPhone"])
        XCTAssertThrowsError(try phone.publish([]))
        XCTAssertEqual(Set(try mac.read().operations.map(\.id)), Set(a.operations.map(\.id)))
    }

    func testKnownReplicaWithInvalidDataStopsSyncAndUnrelatedFilesAreIgnored() throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let sync = FolderSyncExchange(folder: folder, writer: UUID())
        try Data("unrelated".utf8).write(to: folder.appendingPathComponent("note.txt"))
        XCTAssertTrue(try sync.read().operations.isEmpty)
        let known = folder.appendingPathComponent("tokenfield-journal-v1-\(UUID().uuidString).json")
        try Data("unrecognized".utf8).write(to: known)
        XCTAssertThrowsError(try sync.read()) { error in
            XCTAssertTrue(error is FolderSyncIssue)
        }
        XCTAssertEqual(try String(contentsOf: known, encoding: .utf8), "unrecognized")
    }

    func testMobileUsageHandlesOldReplicasAndOnlySchedulesFreshReportedResetTimes() throws {
        let now = Date(timeIntervalSince1970: 1_794_720_000)
        let format = ISO8601DateFormatter()
        let old = try JSONDecoder().decode(SharedUsageSummary.self,
            from: Data(#"{"gateway":{"month":"2026-11","deepSeek":1,"claude":2,"limit":100,"observedAt":0}}"#.utf8))
        XCTAssertNil(old.gateway?.accounts)
        XCTAssertEqual(old.gateway?.nextMonth, format.date(from: "2026-11-30T16:00:00Z"))
        XCTAssertNil(old.codexWeekly)
        let detail = SharedUsageSummary(gateway: .init(month: "2026-11", deepSeek: 1, claude: 2, limit: 100, observedAt: now,
            accounts: ["claude": .init(wallet: true, balance: 12, remaining: nil, today: 1),
                       "deepseek": .init(wallet: false, balance: nil, remaining: 7, today: 0,
                                          resets: ["1d": now.addingTimeInterval(3600), "7d": now.addingTimeInterval(-50)])]),
            codex: .init(remaining: 55, resetsAt: now.addingTimeInterval(2000), observedAt: now),
            codexWeekly: .init(remaining: 30, resetsAt: now.addingTimeInterval(8600), observedAt: now.addingTimeInterval(-1000)))
        let merged = old.merging(detail, now: now)
        XCTAssertEqual(merged.reportedResets(at: now).map(\.id), ["codex-five-hour", "fan-deepseek-1d"])
        XCTAssertEqual(merged.gateway?.accounts?["claude"]?.balance, 12)
        XCTAssertEqual(try JSONDecoder().decode(SharedUsageSummary.self, from: JSONEncoder().encode(merged)), merged)
    }
}
