#if os(macOS)
import Foundation
import FillCore
import Darwin

protocol CodexQuotaHistoryPersistence: Sendable {
    func load() async throws -> Data?
    func save(_ data: Data, backupExisting: Bool) async throws
}

/// All file access runs on this actor, separate from first-window construction.
actor CodexQuotaHistoryFilePersistence: CodexQuotaHistoryPersistence {
    private let url: URL
    private let maximumBytes = 6 * 1024 * 1024
    init(url: URL = FillStorage.current.directory.appendingPathComponent("CodexQuotaHistory-v1.json")) { self.url = url }
    func load() throws -> Data? {
        guard FileManager.default.fileExists(atPath: url.path) else { return nil }
        guard try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0 <= maximumBytes else { throw CocoaError(.fileReadCorruptFile) }
        return try Data(contentsOf: url)
    }
    func save(_ data: Data, backupExisting: Bool) throws {
        guard data.count <= maximumBytes else { throw CocoaError(.fileWriteOutOfSpace) }
        let folder = url.deletingLastPathComponent()
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        if backupExisting, FileManager.default.fileExists(atPath: url.path) {
            let backup = folder.appendingPathComponent(url.lastPathComponent + ".backup-" + UUID().uuidString)
            try FileManager.default.copyItem(at: url, to: backup)
        }
        try data.write(to: url, options: .atomic)
        let file = try FileHandle(forWritingTo: url)
        do { try file.synchronize(); try file.close() }
        catch { try? file.close(); throw error }
        let descriptor = open(folder.path, O_RDONLY | O_DIRECTORY)
        guard descriptor >= 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
        defer { close(descriptor) }
        guard fsync(descriptor) == 0 else { throw POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    }
}
#endif
