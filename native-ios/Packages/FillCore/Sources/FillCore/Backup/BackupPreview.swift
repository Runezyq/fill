import Foundation
import CryptoKit
import Darwin

public struct BackupCounts: Codable, Equatable, Sendable {
    public let accounts: Int, expiries: Int, usage: Int, statements: Int
    public init(_ backup: Backup) {
        accounts = backup.accounts.count; expiries = backup.expiries.count
        usage = backup.usage.count; statements = backup.statements.count
    }
}

public struct BackupDifference: Equatable, Sendable {
    public struct Changes: Equatable, Sendable {
        public let added: Int, removed: Int, modified: Int
        public var hasChanges: Bool { added > 0 || removed > 0 || modified > 0 }
    }
    public let accounts: Changes, expiries: Changes, usage: Changes, statements: Changes
    public let settingsChanged: Bool
    public var hasChanges: Bool {
        accounts.hasChanges || expiries.hasChanges || usage.hasChanges || statements.hasChanges || settingsChanged
    }
    public init(from current: Backup, to restored: Backup) {
        accounts = Self.changes(current.accounts, restored.accounts, id: \.id)
        expiries = Self.changes(current.expiries, restored.expiries, id: \.id)
        usage = Self.changes(current.usage, restored.usage, id: \.id)
        statements = Self.changes(current.statements, restored.statements, id: \.id)
        settingsChanged = current.settings != restored.settings
    }
    private static func changes<Value: Equatable, ID: Hashable>(_ before: [Value], _ after: [Value], id: KeyPath<Value, ID>) -> Changes {
        // Callers supply validated Backups, whose record IDs are unique.
        let old = Dictionary(before.map { ($0[keyPath: id], $0) }, uniquingKeysWith: { first, _ in first })
        let new = Dictionary(after.map { ($0[keyPath: id], $0) }, uniquingKeysWith: { first, _ in first })
        return Changes(added: new.keys.filter { old[$0] == nil }.count,
                       removed: old.keys.filter { new[$0] == nil }.count,
                       modified: new.keys.filter { old[$0] != nil && old[$0] != new[$0] }.count)
    }
}

public enum BackupFingerprint {
    public static func value(_ backup: Backup) throws -> String {
        var canonical = try backup.validated()
        canonical.version = 2
        canonical.exportedAt = "1970-01-01T00:00:00.000Z"
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return SHA256.hash(data: try encoder.encode(canonical)).map { String(format: "%02x", $0) }.joined()
    }
}

extension Backup {
    /// A portable export must also be accepted by the bounded importer.
    public func portableEncoded(maximumBytes: Int = BackupRestoreCandidate.maximumBytes) throws -> Data {
        let checked = try validated()
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let compact = try encoder.encode(checked)
        guard compact.count <= maximumBytes else { throw BackupArchiveError.tooLarge }
        encoder.outputFormatting.insert(.prettyPrinted)
        let readable = try encoder.encode(checked)
        return readable.count <= maximumBytes ? readable : compact
    }
}

public struct BackupRestoreCandidate: Equatable, Sendable {
    public static let maximumBytes = 20 * 1024 * 1024
    public let backup: Backup
    public let counts: BackupCounts
    public let sourceBytes: Int
    public let fingerprint: String

    public static func decode(_ data: Data) throws -> Self {
        guard data.count <= maximumBytes else { throw BackupArchiveError.tooLarge }
        let backup = try Backup.decode(data)
        return Self(backup: backup, counts: BackupCounts(backup), sourceBytes: data.count,
                    fingerprint: try BackupFingerprint.value(backup))
    }
    public static func read(fileURL: URL) throws -> Self {
        try decode(BackupFileIO.read(fileURL, maximum: maximumBytes))
    }
    public static func verified(_ backup: Backup) throws -> Self {
        let checked = try backup.validated()
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let bytes = try encoder.encode(checked).count
        guard bytes <= maximumBytes else { throw BackupArchiveError.tooLarge }
        return Self(backup: checked, counts: BackupCounts(checked), sourceBytes: bytes,
                    fingerprint: try BackupFingerprint.value(checked))
    }
}

enum BackupFileIO {
    static func read(_ url: URL, maximum: Int) throws -> Data {
        guard url.isFileURL else { throw BackupArchiveError.unsafeFile }
        let descriptor = open(url.path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { throw BackupArchiveError.unsafeFile }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        var metadata = stat()
        guard fstat(descriptor, &metadata) == 0, metadata.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG),
              metadata.st_size >= 0 else { throw BackupArchiveError.unsafeFile }
        guard metadata.st_size <= maximum else { throw BackupArchiveError.tooLarge }
        let data = try handle.read(upToCount: Int(metadata.st_size) + 1) ?? Data()
        guard data.count <= maximum, data.count == Int(metadata.st_size) else { throw BackupArchiveError.corrupt }
        return data
    }
}

public enum BackupArchiveError: Error, LocalizedError, Equatable, Sendable {
    case tooLarge, invalidID, corrupt, unsafeFile, capacity, originalUnavailable, originalLimit
    public var errorDescription: String? {
        switch self {
        case .tooLarge: return "备份超过 20 MB，请选择 盏 · Fill JSON 备份。"
        case .invalidID, .corrupt: return "这份备份无法校验，原文件已保留。"
        case .unsafeFile: return "这个文件不是可安全读取的本机备份，已保留原文件。"
        case .capacity: return "本机备份空间不足，原有备份已保留。"
        case .originalUnavailable: return "无法保留当前原始文件，已停止恢复。"
        case .originalLimit: return "原始文件保护空间已满，请先导出并移除不需要的原始副本，再尝试恢复。"
        }
    }
}
