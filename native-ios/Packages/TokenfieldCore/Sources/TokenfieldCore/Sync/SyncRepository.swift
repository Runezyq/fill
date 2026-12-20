import Foundation
import Darwin

/// Local-only recognition of the exact candidate last restored into new journal IDs.
public struct SyncRestorationReceipt: Codable, Equatable, Sendable {
    public let candidateFingerprint: String
    public let materializedFingerprint: String
    var isValid: Bool {
        [candidateFingerprint, materializedFingerprint].allSatisfy {
            $0.utf8.count == 64 && $0.allSatisfy { "0123456789abcdef".contains($0) }
        }
    }
}
public struct SyncLoadedState: Sendable {
    public let document: SyncDocument
    public let restoration: SyncRestorationReceipt?
}
/// Validated, encoded and staged before the final short atomic commit.
public final class PreparedSyncWrite: Sendable {
    public let document: SyncDocument
    public let backup: Backup
    public let restoration: SyncRestorationReceipt?
    fileprivate let stagedFile: URL
    fileprivate let destination: URL
    fileprivate init(document: SyncDocument, backup: Backup, restoration: SyncRestorationReceipt?, stagedFile: URL, destination: URL) {
        self.document = document; self.backup = backup; self.restoration = restoration
        self.stagedFile = stagedFile; self.destination = destination
    }
    deinit { _ = unlink(stagedFile.path) }
}

/// One atomic file commits the visible data and its event journal together.
/// The top level retains the website Backup schema; old readers ignore `_sync`.
public struct SyncRepository: Sendable {
    public let fileURL: URL
    public init(fileURL: URL) { self.fileURL = fileURL }

    public func load(deviceID: String) throws -> SyncDocument {
        try loadState(deviceID: deviceID).document
    }
    public func loadState(deviceID: String) throws -> SyncLoadedState {
        guard FileManager.default.fileExists(atPath: fileURL.path) else {
            return try SyncLoadedState(document: SyncDocument(backup: Backup(), deviceID: deviceID), restoration: nil)
        }
        let data = try Data(contentsOf: fileURL)
        let archive = try JSONDecoder().decode(Archive.self, from: data)
        let document = try archive.document ?? SyncDocument(backup: archive.backup, deviceID: deviceID)
        // Validate all journal entries even when loaded from disk.
        var checked = try SyncDocument(backup: Backup(), deviceID: deviceID)
        try checked.merge(document.operations)
        try checked.restoreJournalID(document.journalID)
        if let owner = document.cloudAccountID { try checked.bindCloudAccount(owner) }
        if archive.document != nil, try checked.materialized() != archive.backup { throw SyncError.invalid }
        return SyncLoadedState(document: checked, restoration: archive.restoration)
    }

    public func save(_ document: SyncDocument) throws {
        try commitPrepared(prepare(document))
    }
    public func prepare(_ document: SyncDocument, restoredFingerprint: String? = nil) throws -> PreparedSyncWrite {
        let backup = try document.materialized()
        let receipt = try restoredFingerprint.map {
            SyncRestorationReceipt(candidateFingerprint: $0, materializedFingerprint: try BackupFingerprint.value(backup))
        }
        if let receipt, !receipt.isValid { throw SyncError.invalid }
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let data = try encoder.encode(Archive(backup: backup, document: document, restoration: receipt))
        try FileManager.default.createDirectory(at: fileURL.deletingLastPathComponent(), withIntermediateDirectories: true)
        let staged = fileURL.deletingLastPathComponent().appendingPathComponent(".tokenfield-restore-" + UUID().uuidString.lowercased() + ".tmp")
        do {
            try data.write(to: staged, options: .withoutOverwriting)
            let handle = try FileHandle(forWritingTo: staged)
            defer { try? handle.close() }
            try handle.synchronize()
            return PreparedSyncWrite(document: document, backup: backup, restoration: receipt, stagedFile: staged, destination: fileURL)
        } catch { _ = unlink(staged.path); throw error }
    }
    public func commitPrepared(_ prepared: PreparedSyncWrite) throws {
        guard prepared.destination.standardizedFileURL == fileURL.standardizedFileURL else { throw SyncError.invalid }
        // No validation/serialization or await after the caller's revision check.
        // A successful rename is the sole commit point; no later throwing operation.
        guard rename(prepared.stagedFile.path, fileURL.path) == 0 else {
            throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO)
        }
    }

    private struct Archive: Codable {
        let backup: Backup
        let document: SyncDocument?
        let restoration: SyncRestorationReceipt?
        private enum CodingKeys: String, CodingKey { case document = "_sync", restoration = "_restoration" }
        init(backup: Backup, document: SyncDocument?, restoration: SyncRestorationReceipt?) {
            self.backup = backup; self.document = document; self.restoration = restoration
        }
        init(from decoder: Decoder) throws {
            backup = try Backup(from: decoder).validated()
            let container = try decoder.container(keyedBy: CodingKeys.self)
            document = try container.decodeIfPresent(SyncDocument.self, forKey: .document)
            let receipt = try? container.decode(SyncRestorationReceipt.self, forKey: .restoration)
            restoration = receipt?.isValid == true ? receipt : nil
        }
        func encode(to encoder: Encoder) throws {
            try backup.encode(to: encoder)
            var container = encoder.container(keyedBy: CodingKeys.self)
            try container.encodeIfPresent(document, forKey: .document)
            try container.encodeIfPresent(restoration, forKey: .restoration)
        }
    }
}
