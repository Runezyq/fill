import CryptoKit
import Darwin
import Foundation

public enum LocalAgentKind: String, CaseIterable, Identifiable, Sendable {
    case qwenCode = "qwen-code"
    case miniMaxCode = "minimax-code"
    case workBuddy = "workbuddy"
    case deepSeekHarness = "deepseek-harness"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .qwenCode: return "Qwen Code"
        case .miniMaxCode: return "MiniMax Code"
        case .workBuddy: return "WorkBuddy"
        case .deepSeekHarness: return "DeepSeek Harness"
        }
    }

    public var defaultDirectory: String {
        switch self {
        case .qwenCode: return ".qwen"
        case .miniMaxCode: return ".minimax"
        case .workBuddy: return ".workbuddy"
        case .deepSeekHarness: return "Library/Mobile Documents/com~apple~CloudDocs/DeepSeek Harness"
        }
    }

    public var source: DevTaskSource { .thirdParty(id: rawValue, name: displayName) }
}

/// Reads only known transcript paths in the authorized Agent directory. All offsets and
/// parsed records stay in memory, and source files are never opened for writing.
public actor LocalAgentLogReader {
    public struct Snapshot: Equatable, Sendable {
        public let report: AgentBridgeReport?
        public let skippedFiles: Int
    }

    private struct Transcript {
        let url: URL
        let modifiedAt: Date
    }

    private struct FileState {
        let inode: UInt64
        let size: UInt64
        let modifiedAt: Date
        let lineEnd: UInt64
        let anchor: SHA256.Digest
        let discardingLongLine: Bool
        let records: LocalAgentRecords
        let trailing: LocalAgentRecords
    }

    private static let maxTranscriptSize = 128 * 1_024 * 1_024
    private static let maxLineSize = 8 * 1_024 * 1_024
    private let root: URL
    private let kind: LocalAgentKind
    private struct HarnessSnapshotState {
        let size: UInt64
        let modifiedAt: Date
        let records: LocalAgentRecords
    }

    private static let maxHarnessSnapshotSize: UInt64 = 4 * 1_024 * 1_024

    private var files: [URL: FileState] = [:]
    private var targets: [URL] = []
    private var miniMaxDatabase = MiniMaxLocalUsage()
    private var harnessSnapshots: [URL: HarnessSnapshotState] = [:]

    public init(root: URL, kind: LocalAgentKind) {
        self.root = root.standardizedFileURL
        self.kind = kind
    }

    public func watchTargets() -> [URL] { targets }

    public func refresh(now: Date = Date(), calendar: Calendar = .current) throws -> Snapshot {
        let today = calendar.startOfDay(for: now)
        let since = calendar.date(byAdding: .day, value: -89, to: today) ?? today
        if kind == .deepSeekHarness {
            return try refreshHarnessSnapshots(since: since, now: now, calendar: calendar)
        }
        let directories = try transcriptDirectories(since: since, calendar: calendar)
        var transcripts: [Transcript] = []
        for directory in directories {
            try Task.checkCancellation()
            for url in entries(in: directory) where url.pathExtension == "jsonl" {
                if kind == .miniMaxCode, url.lastPathComponent != "messages.jsonl" { continue }
                guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey]),
                      info.isRegularFile == true, info.isSymbolicLink != true,
                      let modified = info.contentModificationDate, modified >= since else { continue }
                transcripts.append(Transcript(url: url, modifiedAt: modified))
            }
        }
        // Watching recent leaves detects appends and replacements. The monitor's periodic scan
        // also discovers newly created workspace and day directories.
        transcripts.sort { ($0.modifiedAt, $0.url.path) > ($1.modifiedAt, $1.url.path) }
        let recent = transcripts.prefix(5).map(\.url)
        let marker = root.appendingPathComponent(kind == .miniMaxCode ? "v2" : "projects", isDirectory: true)
        targets = [root, marker] + recent + recent.map { $0.deletingLastPathComponent() }
        var skipped = 0
        var combined = LocalAgentRecords()
        let scanned = Set(transcripts.map(\.url))
        files = files.filter { scanned.contains($0.key) }
        for transcript in transcripts {
            try Task.checkCancellation()
            do {
                let file = try readTranscript(transcript.url)
                files[transcript.url] = file
                combined.merge(file.records)
                combined.merge(file.trailing)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                skipped += 1
            }
        }

        if kind == .miniMaxCode, let database = miniMaxDatabaseURL() {
            targets.append(database)
            targets.append(URL(fileURLWithPath: database.path + "-wal"))
            do {
                let disk = try miniMaxDatabase.read(at: database, since: since, includeUsage: !combined.hasUsage)
                // These sources often contain the same model requests. Use one accounting source.
                combined.merge(disk, includeUsage: !combined.hasUsage)
            } catch {
                if !combined.hasUsage { skipped += 1 }
            }
        }
        let report = combined.report(kind: kind, since: since, now: now, timeZone: calendar.timeZone)
        return Snapshot(report: report, skippedFiles: skipped)
    }

    private func transcriptDirectories(since: Date, calendar: Calendar) throws -> [URL] {
        // Opening the explicitly selected directory must succeed even when it has no history.
        _ = try FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        switch kind {
        case .qwenCode, .workBuddy:
            if kind == .qwenCode, root.lastPathComponent == "chats" { return [root] }
            let projects = root.lastPathComponent == "projects" ? root : root.appendingPathComponent("projects", isDirectory: true)
            let workspaces = directories(in: projects)
            if kind == .qwenCode {
                return workspaces.map { $0.appendingPathComponent("chats", isDirectory: true) }.filter(isDirectory)
            }
            return workspaces
        case .miniMaxCode:
            let v2 = root.lastPathComponent == "v2" ? root : root.appendingPathComponent("v2", isDirectory: true)
            guard root.lastPathComponent == "sessions" || isDirectory(v2) else { return [] }
            let sessions = root.lastPathComponent == "sessions" ? root : v2.appendingPathComponent("sessions", isDirectory: true)
            // Runtime versions can choose UTC or local day folders; the usage timestamps
            // are filtered again after reading.
            let cutoff = yyyyMMdd(since.addingTimeInterval(-86_400), timeZone: calendar.timeZone)
            var result: [URL] = []
            for year in datedDirectories(in: sessions, digits: 4) where year.lastPathComponent >= String(cutoff.prefix(4)) {
                for month in datedDirectories(in: year, digits: 2) {
                    for day in datedDirectories(in: month, digits: 2) {
                        let stamp = [year, month, day].map(\.lastPathComponent).joined(separator: "-")
                        if stamp >= cutoff { result.append(contentsOf: directories(in: day)) }
                    }
                }
            }
            return result
        case .deepSeekHarness:
            return []
        }
    }

    /// DeepSeek Harness keeps a plaintext projection cache per session while its canonical
    /// event log is zstd-compressed. Read only the projection files and never the event log.
    private func refreshHarnessSnapshots(since: Date, now: Date, calendar: Calendar) throws -> Snapshot {
        guard let directory = harnessSessionsDirectory() else {
            targets = [root]
            return Snapshot(report: nil, skippedFiles: 0)
        }
        var candidates: [(url: URL, size: UInt64, modifiedAt: Date)] = []
        for url in entries(in: directory) where url.pathExtension == "json" {
            try Task.checkCancellation()
            guard let info = try? url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey, .contentModificationDateKey]),
                  info.isRegularFile == true, info.isSymbolicLink != true,
                  let size = info.fileSize, size > 0, UInt64(size) <= Self.maxHarnessSnapshotSize,
                  let modified = info.contentModificationDate, modified >= since else { continue }
            candidates.append((url, UInt64(size), modified))
        }
        candidates.sort { ($0.modifiedAt, $0.url.path) > ($1.modifiedAt, $1.url.path) }
        let recent = candidates.prefix(8).map(\.url)
        targets = [directory.deletingLastPathComponent(), directory] + recent

        var skipped = 0
        var combined = LocalAgentRecords()
        let scanned = Set(candidates.map(\.url))
        harnessSnapshots = harnessSnapshots.filter { scanned.contains($0.key) }
        for candidate in candidates {
            try Task.checkCancellation()
            if let cached = harnessSnapshots[candidate.url],
               cached.size == candidate.size, cached.modifiedAt == candidate.modifiedAt {
                combined.merge(cached.records)
                continue
            }
            do {
                let data = try Data(contentsOf: candidate.url, options: [.mappedIfSafe])
                guard UInt64(data.count) <= Self.maxHarnessSnapshotSize else { throw CocoaError(.fileReadCorruptFile) }
                var records = LocalAgentRecords()
                let sessionID = candidate.url.deletingPathExtension().lastPathComponent
                try records.ingestDeepSeekHarnessSnapshot(
                    data, sessionID: sessionID, fallbackDate: candidate.modifiedAt,
                    now: now, calendar: calendar
                )
                harnessSnapshots[candidate.url] = HarnessSnapshotState(
                    size: candidate.size, modifiedAt: candidate.modifiedAt, records: records
                )
                combined.merge(records)
            } catch is CancellationError {
                throw CancellationError()
            } catch {
                skipped += 1
            }
        }
        let report = combined.report(kind: kind, since: since, now: now, timeZone: calendar.timeZone)
        return Snapshot(report: report, skippedFiles: skipped)
    }

    private func harnessSessionsDirectory() -> URL? {
        if root.lastPathComponent == "sessions", isDirectory(root) { return root }
        let candidates = [
            root.appendingPathComponent("会话状态/storages/session_projcache/sessions", isDirectory: true),
            root.appendingPathComponent("storages/session_projcache/sessions", isDirectory: true),
            root.appendingPathComponent("session_projcache/sessions", isDirectory: true),
            root.appendingPathComponent("sessions", isDirectory: true)
        ]
        return candidates.first(where: isDirectory)
    }

    private func miniMaxDatabaseURL() -> URL? {
        let v2 = root.lastPathComponent == "v2" ? root : root.appendingPathComponent("v2", isDirectory: true)
        guard isDirectory(v2) else { return nil }
        let sqlite = v2.appendingPathComponent("sqlite", isDirectory: true)
        let chats = v2.appendingPathComponent("chats", isDirectory: true)
        let candidates = [(sqlite, "runtime-state.sqlite"), (chats, "local-runtime.sqlite")]
        return candidates.compactMap { directory, name -> (URL, MiniMaxLocalUsage.FileStamp)? in
            guard isDirectory(directory) else { return nil }
            let url = directory.appendingPathComponent(name)
            guard let database = MiniMaxLocalUsage.fileStamp(at: url) else { return nil }
            let wal = MiniMaxLocalUsage.fileStamp(at: URL(fileURLWithPath: url.path + "-wal"))
            return (url, [database, wal].compactMap { $0 }.max { $0.mtime < $1.mtime } ?? database)
        }.max { $0.1.mtime < $1.1.mtime }?.0
    }

    private func entries(in directory: URL) -> [URL] {
        guard isDirectory(directory) else { return [] }
        return (try? FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])) ?? []
    }

    private func directories(in directory: URL) -> [URL] {
        entries(in: directory).filter(isDirectory)
    }

    private func isDirectory(_ url: URL) -> Bool {
        let values = try? url.resourceValues(forKeys: [.isDirectoryKey, .isSymbolicLinkKey])
        return values?.isDirectory == true && values?.isSymbolicLink != true
    }

    private func datedDirectories(in directory: URL, digits: Int) -> [URL] {
        directories(in: directory).filter {
            let bytes = $0.lastPathComponent.utf8
            return bytes.count == digits && bytes.allSatisfy { (48...57).contains($0) }
        }
    }

    private func readTranscript(_ url: URL) throws -> FileState {
        let descriptor = url.withUnsafeFileSystemRepresentation { path in
            path.map { open($0, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK) } ?? -1
        }
        guard descriptor >= 0 else { throw CocoaError(.fileReadNoPermission) }
        let handle = FileHandle(fileDescriptor: descriptor, closeOnDealloc: true)
        defer { try? handle.close() }

        var info = stat()
        guard fstat(descriptor, &info) == 0, info.st_mode & S_IFMT == S_IFREG,
              (0...Int64(Self.maxTranscriptSize)).contains(info.st_size) else { throw CocoaError(.fileReadCorruptFile) }
        let size = UInt64(info.st_size)
        let modified = Date(timeIntervalSince1970: Double(info.st_mtimespec.tv_sec) + Double(info.st_mtimespec.tv_nsec) / 1e9)
        let previous = files[url]
        if let previous, previous.inode == info.st_ino, previous.size == size, previous.modifiedAt == modified {
            return previous
        }
        let base: FileState?
        if let previous, previous.inode == info.st_ino, previous.size < size,
           try Self.anchor(in: handle, endingAt: previous.lineEnd) == previous.anchor {
            base = previous
        } else {
            // Rewrites, truncation and atomic replacements may have changed old rows.
            base = nil
        }
        let offset = base?.lineEnd ?? 0
        try handle.seek(toOffset: offset)
        var records = base?.records ?? LocalAgentRecords()
        var buffer = Data()
        var unread = size - offset
        var lineEnd = offset
        var discardingLongLine = base?.discardingLongLine ?? false
        let fallback = (kind == .miniMaxCode ? Self.miniMaxSessionID(at: url) : nil) ?? Self.id(for: url.path)
        while unread > 0 {
            try Task.checkCancellation()
            guard let data = try handle.read(upToCount: Int(min(unread, 64 * 1_024))), !data.isEmpty else { break }
            unread -= UInt64(data.count)
            buffer.append(data)
            var consumed = 0
            for line in buffer.split(separator: 10, omittingEmptySubsequences: false).dropLast() {
                if !discardingLongLine, line.count <= Self.maxLineSize {
                    records.ingest(Data(line), kind: kind, fallbackSessionID: fallback)
                }
                consumed += line.count + 1
                discardingLongLine = false
            }
            if consumed > 0 {
                buffer.removeFirst(consumed)
                lineEnd += UInt64(consumed)
            }
            if buffer.count > Self.maxLineSize || discardingLongLine {
                lineEnd += UInt64(buffer.count)
                buffer.removeAll(keepingCapacity: false)
                discardingLongLine = true
            }
        }
        // An unfinished JSON object will be read again after the producer writes its LF.
        // A complete last record without LF is projected for this refresh as well.
        var trailing = LocalAgentRecords()
        if !discardingLongLine, !buffer.isEmpty {
            trailing.ingest(buffer, kind: kind, fallbackSessionID: fallback)
        }
        return FileState(inode: info.st_ino, size: size - unread, modifiedAt: modified, lineEnd: lineEnd,
                         anchor: try Self.anchor(in: handle, endingAt: lineEnd), discardingLongLine: discardingLongLine,
                         records: records, trailing: trailing)
    }

    private static func anchor(in handle: FileHandle, endingAt offset: UInt64) throws -> SHA256.Digest {
        let length = min(256, offset)
        try handle.seek(toOffset: offset - length)
        return SHA256.hash(data: try handle.read(upToCount: Int(length)) ?? Data())
    }

    static func id(for input: String) -> String {
        SHA256.hash(data: Data(input.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
    }

    private static func miniMaxSessionID(at url: URL) -> String? {
        let directory = url.deletingLastPathComponent().lastPathComponent
        guard let marker = directory.range(of: "-session_", options: .backwards) else { return nil }
        var encoded = String(directory[marker.upperBound...]).replacingOccurrences(of: "-", with: "+")
            .replacingOccurrences(of: "_", with: "/")
        guard (1...345).contains(encoded.count) else { return nil }
        encoded += String(repeating: "=", count: (4 - encoded.count % 4) % 4)
        guard let data = Data(base64Encoded: encoded), let id = String(data: data, encoding: .utf8) else { return nil }
        return id
    }
}

func yyyyMMdd(_ date: Date, timeZone: TimeZone) -> String {
    Date.ISO8601FormatStyle(timeZone: timeZone).year().month().day().dateSeparator(.dash).format(date)
}
