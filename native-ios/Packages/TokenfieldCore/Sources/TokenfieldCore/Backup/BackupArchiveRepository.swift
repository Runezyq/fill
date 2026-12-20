import Foundation
import CryptoKit
import Darwin

/// Internal failure seams exercise real files at the durability/removal boundary.
struct BackupArchiveFaults: Sendable {
    var beforeFileSync: @Sendable () throws -> Void = {}
    var beforeDirectorySync: @Sendable () throws -> Void = {}
    var beforeRemoval: @Sendable (URL) throws -> Void = { _ in }
}

/// A single actor serializes archive reads, durable writes and retention.
/// It never reads the ledger itself, except for explicit corrupt-file protection.
public actor BackupArchiveRepository: BackupArchiving {
    private let directory: URL
    private let limits: BackupArchiveLimits
    private let now: @Sendable () -> Date
    private let maximumOriginalBytes = 100 * 1024 * 1024
    private let maximumOriginalCount = 3
    private let excludeFromSystemBackup: Bool
    private let faults: BackupArchiveFaults

    public init(directory: URL, limits: BackupArchiveLimits = BackupArchiveLimits(),
                now: @escaping @Sendable () -> Date = { Date() }, excludeFromSystemBackup: Bool? = nil) {
        self.directory = directory.standardizedFileURL; self.limits = limits; self.now = now
        self.excludeFromSystemBackup = excludeFromSystemBackup ?? Self.defaultBackupExclusion
        faults = BackupArchiveFaults()
    }
    init(directory: URL, limits: BackupArchiveLimits = BackupArchiveLimits(),
         now: @escaping @Sendable () -> Date = { Date() }, faults: BackupArchiveFaults) {
        self.directory = directory.standardizedFileURL; self.limits = limits; self.now = now
        excludeFromSystemBackup = Self.defaultBackupExclusion; self.faults = faults
    }
    private static var defaultBackupExclusion: Bool {
        #if os(iOS)
        true
        #else
        false
        #endif
    }

    public func list() throws -> BackupArchiveListing {
        guard FileManager.default.fileExists(atPath: directory.path) else { return BackupArchiveListing() }
        try checkDirectory(directory)
        try applyBackupExclusion()
        let scan = try scan()
        let entries = try retain(scan: scan, pin: nil)
        // A damaged Originals entry must not hide healthy ordinary snapshots.
        let originals = (try? originalFiles()) ?? (entries: [], unreadable: 1, totalBytes: 0)
        return BackupArchiveListing(entries: entries, unreadableCount: scan.unreadable + originals.unreadable,
                                    protectedOriginals: originals.entries)
    }

    public func create(backup: Backup, reason: BackupArchiveReason) throws -> BackupArchiveCreation {
        let validated = try backup.validated()
        let fingerprint = try BackupFingerprint.value(validated)
        try ensureDirectory(directory)
        let previous = try scan(), current = now()
        let managedBytes = previous.entries.reduce(0) { min(Int.max - $1.bytes, $0) + $1.bytes }
        let available = max(0, limits.maximumTotalBytes - min(limits.maximumTotalBytes, previous.unmanagedBytes))
        guard previous.unmanagedBytes == 0 || managedBytes <= available else { throw BackupArchiveError.capacity }
        if let latest = previous.entries.first(where: { $0.reason == reason }), latest.fingerprint == fingerprint,
           latest.createdAt <= current, current.timeIntervalSince(latest.createdAt) <= limits.retentionInterval {
            try synchronizeExisting(snapshotURL(latest.id))
            let retained = try retain(scan: previous, pin: latest.id)
            guard retained.contains(where: { $0.id == latest.id }) else { throw BackupArchiveError.capacity }
            return BackupArchiveCreation(entry: latest, created: false)
        }
        let id = UUID().uuidString.lowercased()
        let payload = ArchivePayload(schema: 1, id: id, createdAt: current, reason: reason,
                                     backup: validated, fingerprint: fingerprint)
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        let wrapper = ArchiveWrapper(payload: payload, checksum: try checksum(payload))
        let data = try encoder.encode(wrapper)
        guard data.count <= limits.maximumBackupBytes else { throw BackupArchiveError.tooLarge }
        guard data.count <= limits.maximumTotalBytes - min(limits.maximumTotalBytes, previous.unmanagedBytes) else { throw BackupArchiveError.capacity }
        guard previous.unmanagedBytes == 0 || data.count <= available - managedBytes else { throw BackupArchiveError.capacity }
        // Never prune an old backup before its replacement is durable.
        try durableWrite(data, to: snapshotURL(id))
        let entry = entry(payload, bytes: data.count)
        let updated = Scan(entries: sorted(previous.entries + [entry]), unreadable: previous.unreadable,
                           unmanagedBytes: previous.unmanagedBytes)
        let retained = try retain(scan: updated, pin: id)
        guard retained.contains(where: { $0.id == id }) else { throw BackupArchiveError.capacity }
        return BackupArchiveCreation(entry: entry, created: true)
    }

    public func read(id: String) throws -> Backup {
        try checkDirectory(directory)
        return try load(id: validatedID(id)).payload.backup
    }

    public func protectOriginal(file: URL) throws -> BackupProtectedOriginal {
        let raw: Data
        do { raw = try safeRead(file, maximum: maximumOriginalBytes) }
        catch { throw BackupArchiveError.originalUnavailable }
        try ensureDirectory(directory)
        let folder = directory.appendingPathComponent("Originals", isDirectory: true)
        try ensureDirectory(folder)
        let previous = try originalFiles()
        guard previous.entries.count + previous.unreadable < maximumOriginalCount,
              raw.count <= maximumOriginalBytes - min(maximumOriginalBytes, previous.totalBytes) else { throw BackupArchiveError.originalLimit }
        let id = UUID().uuidString.lowercased(), created = now()
        try durableWrite(raw, to: folder.appendingPathComponent("original-\(id).data"))
        return BackupProtectedOriginal(id: id, createdAt: created, bytes: raw.count)
    }

    public func readProtectedOriginal(id: String) throws -> Data {
        try checkDirectory(directory)
        let folder = directory.appendingPathComponent("Originals", isDirectory: true)
        try checkDirectory(folder)
        return try safeRead(folder.appendingPathComponent("original-\(validatedID(id)).data"), maximum: maximumOriginalBytes)
    }
    public func removeProtectedOriginal(id: String) throws {
        // Explicit user action only; originals never enter automatic pruning.
        let checkedID = try validatedID(id)
        _ = try readProtectedOriginal(id: checkedID)
        let file = directory.appendingPathComponent("Originals", isDirectory: true)
            .appendingPathComponent("original-\(checkedID).data")
        try removeRegularFile(file)
    }

    private struct ArchivePayload: Codable {
        let schema: Int
        let id: String
        let createdAt: Date
        let reason: BackupArchiveReason
        let backup: Backup
        let fingerprint: String
    }
    private struct ArchiveWrapper: Codable { let payload: ArchivePayload; let checksum: String }
    private struct Scan {
        let entries: [BackupArchiveEntry]
        let unreadable: Int
        let unmanagedBytes: Int
    }
    private func scan() throws -> Scan {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey]
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: Array(keys), options: [])
        var entries: [BackupArchiveEntry] = [], unreadable = 0, unmanaged = 0
        for url in files {
            if url.lastPathComponent == "Originals" { continue }
            let values = try? url.resourceValues(forKeys: keys)
            do {
                guard values?.isSymbolicLink != true, values?.isRegularFile == true,
                      let id = id(from: url.lastPathComponent, prefix: "backup-", suffix: ".json") else { throw BackupArchiveError.unsafeFile }
                let wrapper = try load(id: id)
                entries.append(entry(wrapper.payload, bytes: values?.fileSize ?? 0))
            } catch {
                unreadable += 1
                let bytes = values?.isSymbolicLink == true ? 0 : max(0, values?.fileSize ?? 0)
                unmanaged = min(Int.max - bytes, unmanaged) + bytes
            }
        }
        return Scan(entries: sorted(entries), unreadable: unreadable, unmanagedBytes: unmanaged)
    }
    private func retain(scan: Scan, pin: String?) throws -> [BackupArchiveEntry] {
        var kept: [BackupArchiveEntry] = []
        // Unknown files can block new writes, never evict known good history.
        var budget = limits.maximumTotalBytes
        let ordered = scan.entries.sorted {
            if $0.id == pin { return $1.id != pin }
            if $1.id == pin { return false }
            return newer($0, $1)
        }
        let cutoff = now().addingTimeInterval(-limits.retentionInterval)
        for entry in ordered {
            if (entry.createdAt >= cutoff || entry.id == pin), kept.count < limits.maximumEntries, entry.bytes <= budget {
                kept.append(entry); budget -= entry.bytes
            } else {
                // Only entries that passed full wrapper, ID and payload checks can be removed.
                guard entry.id != pin else { throw BackupArchiveError.capacity }
                try removeRegularFile(snapshotURL(entry.id))
            }
        }
        return sorted(kept)
    }
    private func load(id: String) throws -> ArchiveWrapper {
        guard !hasPendingPublication(snapshotURL(id)) else { throw BackupArchiveError.corrupt }
        let bytes = try safeRead(snapshotURL(id), maximum: limits.maximumBackupBytes)
        let wrapper = try JSONDecoder().decode(ArchiveWrapper.self, from: bytes)
        let payload = wrapper.payload
        guard payload.schema == 1, payload.id == id, payload.createdAt.timeIntervalSince1970.isFinite,
              try wrapper.checksum == checksum(payload), try payload.fingerprint == BackupFingerprint.value(payload.backup) else {
            throw BackupArchiveError.corrupt
        }
        _ = try payload.backup.validated()
        return wrapper
    }
    private func checksum(_ payload: ArchivePayload) throws -> String {
        let encoder = JSONEncoder(); encoder.outputFormatting = [.sortedKeys]
        return SHA256.hash(data: try encoder.encode(payload)).map { String(format: "%02x", $0) }.joined()
    }
    private func entry(_ payload: ArchivePayload, bytes: Int) -> BackupArchiveEntry {
        BackupArchiveEntry(id: payload.id, createdAt: payload.createdAt, reason: payload.reason, bytes: bytes,
                           counts: BackupCounts(payload.backup), fingerprint: payload.fingerprint)
    }
    private func newer(_ lhs: BackupArchiveEntry, _ rhs: BackupArchiveEntry) -> Bool {
        lhs.createdAt == rhs.createdAt ? lhs.id > rhs.id : lhs.createdAt > rhs.createdAt
    }
    private func sorted(_ entries: [BackupArchiveEntry]) -> [BackupArchiveEntry] { entries.sorted(by: newer) }
    private func snapshotURL(_ id: String) -> URL { directory.appendingPathComponent("backup-\(id).json") }
    private func validatedID(_ value: String) throws -> String {
        guard let uuid = UUID(uuidString: value), uuid.uuidString.lowercased() == value else { throw BackupArchiveError.invalidID }
        return value
    }
    private func id(from filename: String, prefix: String, suffix: String) -> String? {
        guard filename.hasPrefix(prefix), filename.hasSuffix(suffix) else { return nil }
        return try? validatedID(String(filename.dropFirst(prefix.count).dropLast(suffix.count)))
    }
    private func checkDirectory(_ url: URL) throws {
        guard url.isFileURL else { throw BackupArchiveError.unsafeFile }
        let values = try url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        guard values.isDirectory == true, values.isSymbolicLink != true else { throw BackupArchiveError.unsafeFile }
    }
    private func ensureDirectory(_ url: URL) throws {
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
        try checkDirectory(url)
        if url == directory { try applyBackupExclusion() }
    }
    private func safeRead(_ url: URL, maximum: Int) throws -> Data {
        try BackupFileIO.read(url, maximum: maximum)
    }
    private func durableWrite(_ data: Data, to url: URL) throws {
        let descriptor = open(url.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { throw BackupArchiveError.unsafeFile }
        defer { close(descriptor) }
        let name = url.lastPathComponent, marker = ".pending-" + name
        let stage = ".staged-" + UUID().uuidString.lowercased()
        var published = false
        do {
            // Persist the pending marker before publishing a recognizable name.
            try writeNew(Data(), name: marker, directory: descriptor, inject: false)
            try syncDirectory(descriptor, inject: false)
            try writeNew(data, name: stage, directory: descriptor, inject: true)
            guard renameat(descriptor, stage, descriptor, name) == 0 else { throw currentPOSIXError() }
            published = true
            try syncDirectory(descriptor, inject: true)
            guard unlinkat(descriptor, marker, 0) == 0 else { throw currentPOSIXError() }
            try syncDirectory(descriptor, inject: false)
        } catch {
            // Nonrecursive cleanup; an unremovable pending publication stays hidden.
            _ = unlinkat(descriptor, stage, 0)
            if !published || unlinkat(descriptor, name, 0) == 0 { _ = unlinkat(descriptor, marker, 0) }
            _ = fsync(descriptor)
            throw error
        }
    }
    private func writeNew(_ data: Data, name: String, directory: Int32, inject: Bool) throws {
        let descriptor = openat(directory, name, O_WRONLY | O_CREAT | O_EXCL | O_NOFOLLOW | O_CLOEXEC, 0o600)
        guard descriptor >= 0 else { throw currentPOSIXError() }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }
        try handle.write(contentsOf: data)
        if inject { try faults.beforeFileSync() }
        try handle.synchronize()
    }
    private func syncDirectory(_ descriptor: Int32, inject: Bool) throws {
        if inject { try faults.beforeDirectorySync() }
        guard fsync(descriptor) == 0 else { throw currentPOSIXError() }
    }
    private func synchronizeExisting(_ url: URL) throws {
        let descriptor = open(url.path, O_RDONLY | O_NONBLOCK | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { throw BackupArchiveError.unsafeFile }
        defer { close(descriptor) }
        var value = stat()
        guard fstat(descriptor, &value) == 0, value.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else { throw BackupArchiveError.unsafeFile }
        try faults.beforeFileSync()
        guard fsync(descriptor) == 0 else { throw currentPOSIXError() }
        let folder = open(url.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard folder >= 0 else { throw BackupArchiveError.unsafeFile }
        defer { close(folder) }
        try syncDirectory(folder, inject: true)
    }
    private func hasPendingPublication(_ url: URL) -> Bool {
        var info = stat()
        return lstat(url.deletingLastPathComponent().appendingPathComponent(".pending-" + url.lastPathComponent).path, &info) == 0
    }
    private func removeRegularFile(_ url: URL) throws {
        let descriptor = open(url.deletingLastPathComponent().path, O_RDONLY | O_DIRECTORY | O_NOFOLLOW | O_CLOEXEC)
        guard descriptor >= 0 else { throw BackupArchiveError.unsafeFile }
        defer { close(descriptor) }
        var before = stat(), after = stat()
        let name = url.lastPathComponent
        guard fstatat(descriptor, name, &before, AT_SYMLINK_NOFOLLOW) == 0,
              before.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG) else { throw BackupArchiveError.unsafeFile }
        try faults.beforeRemoval(url)
        guard fstatat(descriptor, name, &after, AT_SYMLINK_NOFOLLOW) == 0,
              after.st_mode & mode_t(S_IFMT) == mode_t(S_IFREG), before.st_ino == after.st_ino,
              before.st_dev == after.st_dev else { throw BackupArchiveError.unsafeFile }
        guard unlinkat(descriptor, name, 0) == 0 else { throw currentPOSIXError() }
        try syncDirectory(descriptor, inject: false)
    }
    private func currentPOSIXError() -> POSIXError { POSIXError(POSIXErrorCode(rawValue: errno) ?? .EIO) }
    private func applyBackupExclusion() throws {
        guard excludeFromSystemBackup else { return }
        var url = directory, values = URLResourceValues(); values.isExcludedFromBackup = true
        try url.setResourceValues(values)
        guard try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup == true else { throw BackupArchiveError.unsafeFile }
    }
    private func originalFiles() throws -> (entries: [BackupProtectedOriginal], unreadable: Int, totalBytes: Int) {
        let folder = directory.appendingPathComponent("Originals", isDirectory: true)
        guard FileManager.default.fileExists(atPath: folder.path) else { return ([], 0, 0) }
        try checkDirectory(folder)
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .creationDateKey]
        let files = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: Array(keys), options: [])
        var entries: [BackupProtectedOriginal] = [], unreadable = 0, total = 0
        for url in files {
            let values = try? url.resourceValues(forKeys: keys)
            let bytes = values?.isSymbolicLink == true ? 0 : max(0, values?.fileSize ?? 0)
            total = min(Int.max - bytes, total) + bytes
            guard values?.isRegularFile == true, values?.isSymbolicLink != true, !hasPendingPublication(url), bytes <= maximumOriginalBytes,
                  let id = id(from: url.lastPathComponent, prefix: "original-", suffix: ".data") else { unreadable += 1; continue }
            entries.append(BackupProtectedOriginal(id: id, createdAt: values?.creationDate ?? now(), bytes: bytes))
        }
        return (entries.sorted { $0.createdAt > $1.createdAt }, unreadable, total)
    }
}
