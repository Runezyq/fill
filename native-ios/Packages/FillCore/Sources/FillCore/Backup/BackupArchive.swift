import Foundation

public enum BackupArchiveReason: String, Codable, Sendable {
    case automatic, manual, beforeRestore
}

public struct BackupArchiveLimits: Sendable {
    public let maximumEntries: Int
    public let retentionInterval: TimeInterval
    public let maximumTotalBytes: Int
    public let maximumBackupBytes: Int
    public init(maximumEntries: Int = 20, retentionInterval: TimeInterval = 30 * 86400,
                maximumTotalBytes: Int = 100 * 1024 * 1024, maximumBackupBytes: Int = 20 * 1024 * 1024) {
        self.maximumEntries = max(1, maximumEntries)
        self.retentionInterval = max(1, retentionInterval)
        self.maximumTotalBytes = max(1, maximumTotalBytes)
        self.maximumBackupBytes = max(1, min(BackupRestoreCandidate.maximumBytes, maximumBackupBytes))
    }
}

public struct BackupArchiveEntry: Identifiable, Equatable, Sendable {
    public let id: String
    public let createdAt: Date
    public let reason: BackupArchiveReason
    public let bytes: Int
    public let counts: BackupCounts
    public let fingerprint: String
}

public struct BackupProtectedOriginal: Identifiable, Equatable, Sendable {
    public let id: String
    public let createdAt: Date
    public let bytes: Int
}

public struct BackupArchiveCreation: Equatable, Sendable {
    public let entry: BackupArchiveEntry
    public let created: Bool
}

public struct BackupArchiveListing: Equatable, Sendable {
    public let entries: [BackupArchiveEntry]
    public let unreadableCount: Int
    public let protectedOriginals: [BackupProtectedOriginal]
    public init(entries: [BackupArchiveEntry] = [], unreadableCount: Int = 0, protectedOriginals: [BackupProtectedOriginal] = []) {
        self.entries = entries; self.unreadableCount = unreadableCount; self.protectedOriginals = protectedOriginals
    }
}

public protocol BackupArchiving: Sendable {
    func list() async throws -> BackupArchiveListing
    func create(backup: Backup, reason: BackupArchiveReason) async throws -> BackupArchiveCreation
    func read(id: String) async throws -> Backup
    func protectOriginal(file: URL) async throws -> BackupProtectedOriginal
    func readProtectedOriginal(id: String) async throws -> Data
    func removeProtectedOriginal(id: String) async throws
}
