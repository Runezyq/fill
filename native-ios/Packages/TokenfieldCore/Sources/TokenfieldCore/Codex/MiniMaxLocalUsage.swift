import Darwin
import Foundation
import SQLite3

/// Consumes only MiniMax's persisted token counters and turn state. SQLite operates on
/// a disposable copy, so it can replay WAL without writing even a sidecar at the source.
struct MiniMaxLocalUsage {
    struct FileStamp: Equatable {
        let inode: UInt64
        let bytes: Int64
        let modifiedSeconds: Int
        let modifiedNanoseconds: Int

        var mtime: (Int, Int) { (modifiedSeconds, modifiedNanoseconds) }
    }

    private struct Input: Equatable {
        let url: URL
        let database: FileStamp
        let wal: FileStamp?
        let since: Date
        let includeUsage: Bool
    }

    private var cache: (Input, LocalAgentRecords)?

    static func fileStamp(at url: URL) -> FileStamp? {
        var info = stat()
        guard lstat(url.path, &info) == 0, info.st_mode & S_IFMT == S_IFREG else { return nil }
        return FileStamp(inode: info.st_ino, bytes: info.st_size, modifiedSeconds: info.st_mtimespec.tv_sec,
                         modifiedNanoseconds: info.st_mtimespec.tv_nsec)
    }

    mutating func read(at url: URL, since: Date, includeUsage: Bool) throws -> LocalAgentRecords {
        let walURL = URL(fileURLWithPath: url.path + "-wal")
        guard let source = Self.fileStamp(at: url) else { throw CocoaError(.fileReadNoSuchFile) }
        let wal = Self.fileStamp(at: walURL)
        let input = Input(url: url, database: source, wal: wal, since: since, includeUsage: includeUsage)
        if let (previous, records) = cache, previous == input { return records }
        let maxBytes: Int64 = 256 * 1_024 * 1_024
        guard source.bytes > 0, source.bytes <= maxBytes, (wal?.bytes ?? 0) <= maxBytes else {
            throw CocoaError(.fileReadCorruptFile)
        }

        let manager = FileManager.default
        let scratch = manager.temporaryDirectory.appendingPathComponent("tokenfield-mcode-\(UUID().uuidString)")
        try manager.createDirectory(at: scratch, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
        defer { try? manager.removeItem(at: scratch) }
        let target = scratch.appendingPathComponent("snapshot.sqlite")
        try manager.copyItem(at: url, to: target)
        guard Self.fileStamp(at: target)?.bytes == source.bytes else { throw CocoaError(.fileReadCorruptFile) }
        if let wal, wal.bytes > 0 {
            let sidecar = URL(fileURLWithPath: target.path + "-wal")
            try manager.copyItem(at: walURL, to: sidecar)
            guard Self.fileStamp(at: sidecar)?.bytes == wal.bytes else { throw CocoaError(.fileReadCorruptFile) }
        }
        guard Self.fileStamp(at: url) == source, Self.fileStamp(at: walURL) == wal else {
            if let (previous, records) = cache, previous.url == url, previous.includeUsage == includeUsage, previous.since == since {
                return records
            }
            throw CocoaError(.fileReadCorruptFile)
        }
        let records = try Self.loadSnapshot(target, since: since, includeUsage: includeUsage)
        cache = (input, records)
        return records
    }

    private static func loadSnapshot(_ url: URL, since: Date, includeUsage: Bool) throws -> LocalAgentRecords {
        var connection: OpaquePointer?
        defer { if let connection { sqlite3_close(connection) } }
        guard sqlite3_open_v2(url.path, &connection, SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOMUTEX, nil) == SQLITE_OK,
              let connection else { throw CocoaError(.fileReadCorruptFile) }
        sqlite3_exec(connection, "PRAGMA trusted_schema=OFF; PRAGMA query_only=ON;", nil, nil, nil)
        let cut = Int64(since.timeIntervalSince1970 * 1_000)
        var records = LocalAgentRecords()

        if includeUsage {
            let messages = """
                SELECT session_id, msg_id, created_at_ms,
                       json_extract(data_json, '$.usage.input_tokens'),
                       json_extract(data_json, '$.usage.output_tokens'),
                       json_extract(data_json, '$.usage.cache_read'),
                       json_extract(data_json, '$.usage.cache_write')
                FROM local_runtime_message_rows
                WHERE created_at_ms >= ?1
                  AND CASE WHEN json_valid(data_json) THEN json_type(data_json, '$.usage') = 'object' ELSE 0 END
                ORDER BY created_at_ms DESC LIMIT 250000
                """
            let ledger = """
                SELECT session_id, CAST(id AS TEXT), ts, input_tokens, output_tokens, cache_read_tokens, cache_write_tokens
                FROM local_runtime_token_usage WHERE ts >= ?1 ORDER BY ts DESC LIMIT 250000
                """
            for sql in [messages, ledger] {
                try query(connection, sql, cut: cut) { row in
                    guard let sessionID = text(row, 0), let requestID = text(row, 1),
                          let date = date(row, 2) else { return }
                    let counts = (3...6).compactMap { column -> Int64? in
                        guard sqlite3_column_type(row, Int32(column)) == SQLITE_INTEGER else { return nil }
                        let count = sqlite3_column_int64(row, Int32(column))
                        return count >= 0 ? count : nil
                    }
                    guard !counts.isEmpty else { return }
                    let total = counts.reduce(Int64(0)) { $0 + min(Int64.max - $0, $1) }
                    records.addUsage(requestID: requestID, sessionID: sessionID, date: date, tokens: total)
                }
                if records.hasUsage { break }
            }
        }

        let turns = """
            SELECT t.session_id, t.turn_id, t.status, t.accepted_at_ms, t.completed_at_ms, l.expires_at_ms
            FROM local_runtime_turn_ingress t
            LEFT JOIN local_runtime_session_locks l ON l.session_id = t.session_id
            WHERE t.accepted_at_ms >= ?1 OR t.completed_at_ms >= ?1
            ORDER BY t.accepted_at_ms DESC LIMIT 200
            """
        try query(connection, turns, cut: cut) { row in
            guard let sessionID = text(row, 0), let turnID = text(row, 1),
                  let started = date(row, 3) else { return }
            let completed = date(row, 4)
            let expires = date(row, 5)
            let phase: CodexTaskPhase
            switch text(row, 2) {
            case "accepted" where expires != nil: phase = .running
            case "completed": phase = .completed
            case "aborted", "failed": phase = .stopped
            default: phase = .unknown
            }
            records.setLifecycle(sessionID: sessionID, id: turnID, date: completed ?? started,
                                 startedAt: started, phase: phase, expiresAt: phase == .running ? expires : nil)
        }
        return records
    }

    private static func query(
        _ connection: OpaquePointer, _ sql: String, cut: Int64, readRow: (OpaquePointer) -> Void
    ) throws {
        var statement: OpaquePointer?
        // Different supported runtime generations may have either usage table and no turn table.
        guard sqlite3_prepare_v2(connection, sql, -1, &statement, nil) == SQLITE_OK, let statement else { return }
        defer { sqlite3_finalize(statement) }
        sqlite3_bind_int64(statement, 1, cut)
        var step = sqlite3_step(statement)
        while step == SQLITE_ROW {
            try Task.checkCancellation()
            readRow(statement)
            step = sqlite3_step(statement)
        }
        guard step == SQLITE_DONE else { throw CocoaError(.fileReadCorruptFile) }
    }

    private static func text(_ row: OpaquePointer, _ column: Int32) -> String? {
        guard sqlite3_column_bytes(row, column) > 0, sqlite3_column_bytes(row, column) <= 256,
              let bytes = sqlite3_column_text(row, column) else { return nil }
        return String(cString: bytes)
    }

    private static func date(_ row: OpaquePointer, _ column: Int32) -> Date? {
        let milliseconds = sqlite3_column_int64(row, column)
        return milliseconds > 0 ? Date(timeIntervalSince1970: Double(milliseconds) / 1_000) : nil
    }
}
