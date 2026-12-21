import CryptoKit
import Foundation

public struct CodexMonitorSnapshot: Equatable, Sendable {
    public let sessions: [CodexSessionSnapshot]
    /// Rollouts eligible for metering, including child tasks without a separate activity entry.
    public let usageSessions: [CodexSessionSnapshot]
    public let quota: CodexQuotaSnapshot?
    public let scannedAt: Date
    public let warnings: Int
    public let bytesRead: Int
    /// The reader's budget or inaccessible rollouts left usage outside the snapshot.
    public let isUsageScanLimited: Bool

    public init(sessions: [CodexSessionSnapshot], quota: CodexQuotaSnapshot?, scannedAt: Date,
                warnings: Int, bytesRead: Int, usageSessions: [CodexSessionSnapshot]? = nil) {
        self.init(sessions: sessions, quota: quota, scannedAt: scannedAt, warnings: warnings,
                  bytesRead: bytesRead, usageSessions: usageSessions, isUsageScanLimited: false)
    }

    public init(sessions: [CodexSessionSnapshot], quota: CodexQuotaSnapshot?, scannedAt: Date,
                warnings: Int, bytesRead: Int, usageSessions: [CodexSessionSnapshot]? = nil, isUsageScanLimited: Bool) {
        self.sessions = sessions
        self.usageSessions = usageSessions ?? sessions
        self.quota = quota
        self.scannedAt = scannedAt
        self.warnings = warnings
        self.bytesRead = bytesRead
        self.isUsageScanLimited = isUsageScanLimited
    }

    public func withoutQuota() -> Self {
        Self(sessions: sessions, quota: nil, scannedAt: scannedAt, warnings: warnings,
             bytesRead: bytesRead, usageSessions: usageSessions, isUsageScanLimited: isUsageScanLimited)
    }
}

public enum CodexLogIssue: Error, LocalizedError {
    case missingSessions
    public var errorDescription: String? { "所选目录里没有 sessions 文件夹。请选择 Codex 数据目录（通常为 ~/.codex），或其中的 sessions 文件夹。" }
}

/// Bounded, passive reader. No authentication files or transcript text are retained.
public actor CodexLogReader: AgentTelemetryProvider {
    public nonisolated let source: DevTaskSource = .codex
    private struct Fingerprint: Equatable {
        let count: Int
        let digest: SHA256.Digest
    }

    private struct Cursor {
        var accumulator: CodexTelemetryAccumulator
        var offset: UInt64 = 0
        var observedThrough: UInt64 = 0
        let inode: UInt64
        let identity: Fingerprint
        var checkpoint: Fingerprint?
        var droppingLine = false
        var oversizedLines = 0
        var hasUnreadBytes = false
    }
    private let root: URL
    private let sessionsRoot: URL
    private let calendar: Calendar
    private var cursors: [URL: Cursor] = [:]
    private var files: [URL] = []
    private var lastDiscovery: Date?
    private var titles: [String: String] = [:]
    private var indexModified: Date?
    private var discoveryWarnings = 0
    private var isUsageScanLimited = false
    private let sessionLimit = 30
    private let maximumLine = 1_048_576
    private let initialTail = 131_072
    private let incrementalLimit = 1_048_576

    public init(rootURL: URL, calendar: Calendar = .current) {
        root = rootURL.standardizedFileURL.resolvingSymlinksInPath()
        sessionsRoot = root.lastPathComponent == "sessions" ? root : root.appendingPathComponent("sessions", isDirectory: true)
        self.calendar = calendar
    }

    public func readSessionSummaries(now: Date) async throws -> [AgentSessionSummary] {
        try refresh(now: now).sessions.map(\.agentSummary)
    }

    /// Returns sessions root, current date hierarchy, session index, and recent rollout logs for kqueue watching.
    public func watchTargets() -> [URL] {
        var targets: [URL] = [sessionsRoot]
        let manager = FileManager.default
        let indexURL = root.appendingPathComponent("session_index.jsonl")
        if root.lastPathComponent != "sessions", manager.fileExists(atPath: indexURL.path), !isLink(indexURL), allowed(indexURL) {
            targets.append(indexURL)
        }
        // Watch today's YYYY / MM / DD hierarchy (local & UTC) so brand-new rollouts fire kqueue immediately.
        let now = Date()
        for tz in [TimeZone.current, TimeZone(secondsFromGMT: 0)!] {
            var cal = Calendar(identifier: .gregorian)
            cal.timeZone = tz
            let c = cal.dateComponents([.year, .month, .day], from: now)
            if let y = c.year, let m = c.month, let d = c.day {
                let yURL = sessionsRoot.appendingPathComponent(String(format: "%04d", y), isDirectory: true)
                let mURL = yURL.appendingPathComponent(String(format: "%02d", m), isDirectory: true)
                let dURL = mURL.appendingPathComponent(String(format: "%02d", d), isDirectory: true)
                for folder in [yURL, mURL, dURL] where manager.fileExists(atPath: folder.path) && !isLink(folder) && allowed(folder) {
                    targets.append(folder)
                }
            }
        }
        let recentSessions = files.lazy.filter { self.cursors[$0]?.accumulator.role == .task }.prefix(4)
        let recentChildren = files.lazy.filter { self.cursors[$0]?.accumulator.role == .child }.prefix(2)
        let recentReviews = files.lazy.filter { self.cursors[$0]?.accumulator.isGuardianReview == true }.prefix(2)
        for file in Array(recentSessions) + recentChildren + recentReviews {
            targets.append(file.deletingLastPathComponent())
            targets.append(file)
        }
        return targets
    }

    public func refresh(now requestedNow: Date? = nil) throws -> CodexMonitorSnapshot {
        try Task.checkCancellation()
        let now = requestedNow ?? Date()
        let manager = FileManager.default
        var directory: ObjCBool = false
        guard manager.fileExists(atPath: sessionsRoot.path, isDirectory: &directory), directory.boolValue,
              allowed(sessionsRoot) else { throw CodexLogIssue.missingSessions }
        var bytesRead = 0
        if lastDiscovery == nil || abs(now.timeIntervalSince(lastDiscovery!)) >= 5 {
            files = try discover()
            lastDiscovery = now
            bytesRead += readTitles()
        }
        var inaccessible = 0
        var visible: [String: CodexSessionSnapshot] = [:]
        var metered: [String: CodexSessionSnapshot] = [:]
        var reviews: [String: CodexSessionSnapshot] = [:]
        var quotas: [String: CodexQuotaSnapshot] = [:]
        var readFiles: Set<URL> = []
        for url in files {
            try Task.checkCancellation()
            do {
                guard allowed(url), !isLink(url), manager.fileExists(atPath: url.path) else {
                    cursors.removeValue(forKey: url); continue
                }
                bytesRead += try read(url, observedAt: requestedNow)
                guard let log = cursors[url]?.accumulator else { continue }
                readFiles.insert(url)
                let session = log.snapshot(title: titles[log.id])
                if log.role == .task, let report = session.quota, report.reportedAt <= (requestedNow ?? Date()),
                   report.reportedAt > (quotas[session.id]?.reportedAt ?? .distantPast) {
                    quotas[session.id] = report
                }
                switch log.role {
                case .guardian:
                    if let parentID = log.guardianParentID, session.phase(at: now) == .running,
                       (session.lastActivityAt ?? .distantPast) > (reviews[parentID]?.lastActivityAt ?? .distantPast) {
                        reviews[parentID] = session
                    }
                case .task:
                    if visible[session.id].map({ isNewerProgress(session, than: $0) }) ?? true {
                        visible[session.id] = session
                    }
                    fallthrough
                case .child:
                    if metered[session.id].map({ hasNewerUsage(session, than: $0) }) ?? true {
                        metered[session.id] = session
                    }
                case .background:
                    break
                }
            } catch is CancellationError { throw CancellationError() }
            catch { cursors.removeValue(forKey: url); inaccessible += 1 }
        }
        cursors = cursors.filter { readFiles.contains($0.key) }
        if inaccessible > 0 && cursors.isEmpty { throw CocoaError(.fileReadNoPermission) }
        let sessions = visible.values.map { session in reviews[session.id].map(session.withGuardianReview) ?? session }
            .sorted(by: Self.latestFirst).prefix(sessionLimit)
        let usageSessions = metered.values.map { session in
            if let active = visible[session.id], active.modelProvider != session.modelProvider { return active }
            return session
        }.sorted(by: Self.latestFirst)
        let quota = quotas.filter { id, _ in
            (visible[id] ?? metered[id])?.canReportSubscriptionQuota ?? true
        }.values.max { $0.reportedAt < $1.reportedAt }
        let warnings = discoveryWarnings + inaccessible + cursors.values.reduce(0) { $0 + $1.oversizedLines + $1.accumulator.malformedLineCount }
        let hasUnscannedUsage = isUsageScanLimited || discoveryWarnings > 0 || inaccessible > 0
            || cursors.values.contains(where: \.hasUnreadBytes)
        return CodexMonitorSnapshot(sessions: Array(sessions), quota: quota, scannedAt: now, warnings: warnings,
                                    bytesRead: bytesRead, usageSessions: usageSessions,
                                    isUsageScanLimited: hasUnscannedUsage)
    }

    private static func latestFirst(_ session: CodexSessionSnapshot, _ other: CodexSessionSnapshot) -> Bool {
        (session.lastActivityAt ?? .distantPast, session.id) > (other.lastActivityAt ?? .distantPast, other.id)
    }

    private func isNewerProgress(_ session: CodexSessionSnapshot, than other: CodexSessionSnapshot) -> Bool {
        let date = session.activities.last?.timestamp ?? session.lastActivityAt ?? session.startedAt ?? .distantPast
        let otherDate = other.activities.last?.timestamp ?? other.lastActivityAt ?? other.startedAt ?? .distantPast
        return date > otherDate
    }

    private func hasNewerUsage(_ session: CodexSessionSnapshot, than other: CodexSessionSnapshot) -> Bool {
        let day = session.dailyUsage.first?.day ?? .distantPast
        let otherDay = other.dailyUsage.first?.day ?? .distantPast
        if day != otherDay { return day > otherDay }
        if session.isDailyUsagePartial != other.isDailyUsagePartial { return !session.isDailyUsagePartial }
        if session.lastActivityAt != other.lastActivityAt { return Self.latestFirst(session, other) }
        return isNewerProgress(session, than: other)
    }

    private func allowed(_ url: URL) -> Bool {
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        return path == root.path || path.hasPrefix(root.path + "/")
    }
    private func isLink(_ url: URL) -> Bool { (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true }

    private func discover() throws -> [URL] {
        // The supported log layout is sessions/YYYY/MM/DD/*.jsonl. Do not walk arbitrary trees.
        var candidates: [(URL, Date)] = []
        let manager = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .isRegularFileKey, .isSymbolicLinkKey, .contentModificationDateKey]
        let rootItems = try manager.contentsOfDirectory(at: sessionsRoot, includingPropertiesForKeys: keys)
        var failures: [Error] = []
        func children(_ folder: URL) -> [URL] {
            if folder == sessionsRoot { return rootItems }
            do { return try manager.contentsOfDirectory(at: folder, includingPropertiesForKeys: keys) }
            catch { failures.append(error); return [] }
        }
        func numericFolders(_ folder: URL, digits: Int) -> [URL] {
            children(folder).filter { url in
                let name = url.lastPathComponent
                return name.count == digits && name.allSatisfy(\.isNumber) && !isLink(url) && allowed(url)
                    && (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) == true
            }.sorted { $0.lastPathComponent > $1.lastPathComponent }
        }
        for year in numericFolders(sessionsRoot, digits: 4).prefix(5) {
            for month in numericFolders(year, digits: 2).prefix(12) {
                for day in numericFolders(month, digits: 2).prefix(31) {
                    for url in children(day) where url.pathExtension == "jsonl" && url.lastPathComponent.hasPrefix("rollout-") {
                        guard !isLink(url), allowed(url),
                              let values = try? url.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey]), values.isRegularFile == true else { continue }
                        candidates.append((url, values.contentModificationDate ?? .distantPast))
                    }
                }
            }
        }
        if candidates.isEmpty, let error = failures.first { throw error }
        discoveryWarnings = failures.count
        // Extra candidates let internal review logs and duplicate rollouts get skipped
        // without displacing the recent user-visible sessions.
        let candidateLimit = sessionLimit * 2
        isUsageScanLimited = candidates.count > candidateLimit
        return candidates.sorted { ($0.1, $0.0.path) > ($1.1, $1.0.path) }
            .prefix(candidateLimit).map(\.0)
    }

    private func readTitles() -> Int {
        guard root.lastPathComponent != "sessions" else { return 0 }
        let url = root.appendingPathComponent("session_index.jsonl")
        guard allowed(url), !isLink(url), let values = try? url.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
              let modified = values.contentModificationDate, modified != indexModified,
              let handle = try? FileHandle(forReadingFrom: url) else { return 0 }
        defer { try? handle.close() }
        let size = values.fileSize ?? 0, start = max(0, size - incrementalLimit)
        try? handle.seek(toOffset: UInt64(start))
        guard let data = try? handle.read(upToCount: incrementalLimit) else { return 0 }
        var next: [String: String] = [:]
        for (index, line) in data.split(separator: 10).enumerated() {
            if start > 0 && index == 0 { continue }
            guard line.count <= maximumLine,
                  let row = try? JSONSerialization.jsonObject(with: Data(line)) as? [String: Any],
                  let id = row["id"] as? String, let title = row["thread_name"] as? String else { continue }
            next[String(id.prefix(160))] = String(title.prefix(160))
        }
        titles = next; indexModified = modified
        return data.count
    }

    private func read(_ url: URL, observedAt now: Date?) throws -> Int {
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        let size = (attributes[.size] as? NSNumber)?.uint64Value ?? 0
        let inode = (attributes[.systemFileNumber] as? NSNumber)?.uint64Value ?? 0
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var readCount = 0
        let old = cursors[url]
        let prefixLength = old?.identity.count ?? min(256, Int(clamping: size))
        let identity = try fingerprint(handle, offset: 0, count: prefixLength, bytesRead: &readCount)
        var next: Cursor
        if let old, old.inode == inode, size >= old.observedThrough, old.identity == identity,
           try matchesCheckpoint(old, handle: handle, bytesRead: &readCount) {
            next = old
        } else {
            let length = min(256, Int(clamping: size))
            let prefix = length == prefixLength ? identity
                : try fingerprint(handle, offset: 0, count: length, bytesRead: &readCount)
            let fileID = url.deletingPathExtension().lastPathComponent
            next = Cursor(accumulator: CodexTelemetryAccumulator(fileID: fileID, calendar: calendar), inode: inode, identity: prefix)
            if size > UInt64(initialTail) {
                try seekToTail(handle, size: size, cursor: &next, observedAt: now ?? Date(), bytesRead: &readCount)
            }
        }
        if size > next.observedThrough {
            let start = next.offset
            // One extra byte lets a line of exactly maximumLine bytes be completed by its newline.
            let count = min(incrementalLimit + 1, Int(clamping: size - start))
            try handle.seek(toOffset: start)
            let data = try handle.read(upToCount: count) ?? Data()
            readCount += data.count
            ingest(data, into: &next, observedAt: now ?? Date())
            next.observedThrough = start + UInt64(data.count)
            if next.observedThrough > UInt64(next.identity.count) {
                let length = min(256, Int(clamping: next.observedThrough))
                next.checkpoint = try fingerprint(handle, offset: next.observedThrough - UInt64(length),
                                                  count: length, bytesRead: &readCount)
            }
        }
        next.hasUnreadBytes = next.observedThrough < size
        cursors[url] = next
        return readCount
    }

    private func fingerprint(_ handle: FileHandle, offset: UInt64, count: Int, bytesRead: inout Int) throws -> Fingerprint {
        try handle.seek(toOffset: offset)
        let data = try handle.read(upToCount: count) ?? Data()
        bytesRead += data.count
        return Fingerprint(count: data.count, digest: SHA256.hash(data: data))
    }

    private func matchesCheckpoint(_ cursor: Cursor, handle: FileHandle, bytesRead: inout Int) throws -> Bool {
        guard let checkpoint = cursor.checkpoint else { return true }
        return try fingerprint(handle, offset: cursor.observedThrough - UInt64(checkpoint.count),
                               count: checkpoint.count, bytesRead: &bytesRead) == checkpoint
    }

    private func seekToTail(_ handle: FileHandle, size: UInt64, cursor: inout Cursor,
                            observedAt now: Date, bytesRead: inout Int) throws {
        try handle.seek(toOffset: 0)
        var header = Data()
        var headerEnd: UInt64 = 0
        while header.count < maximumLine {
            try Task.checkCancellation()
            let chunk = try handle.read(upToCount: min(8192, maximumLine - header.count)) ?? Data()
            bytesRead += chunk.count
            if let newline = chunk.firstIndex(of: 10) {
                header.append(chunk[..<newline])
                if cursor.accumulator.consumeSessionHeader(header, observedAt: now) {
                    headerEnd = UInt64(header.count) + 1
                }
                break
            }
            if chunk.isEmpty { break }
            header.append(chunk)
        }
        let tailStart = size - UInt64(initialTail)
        cursor.offset = max(headerEnd, tailStart)
        if tailStart > headerEnd {
            cursor.accumulator.markUsageGap()
            try handle.seek(toOffset: tailStart - 1)
            let preceding = try handle.read(upToCount: 1)
            bytesRead += preceding?.count ?? 0
            cursor.droppingLine = preceding?.first != 10
        }
    }

    private func ingest(_ data: Data, into cursor: inout Cursor, observedAt now: Date) {
        let segments = data.split(separator: 10, omittingEmptySubsequences: false)
        var consumed = 0
        for (index, segment) in segments.enumerated() {
            let ended = index < segments.count - 1
            if cursor.droppingLine {
                if ended { cursor.droppingLine = false }
            } else if segment.count > maximumLine {
                cursor.oversizedLines += 1
                cursor.accumulator.markUsageGap()
                cursor.droppingLine = !ended
            } else {
                // Only remember the offset of an incomplete record. Its bytes can contain transcript text.
                guard ended else { break }
                cursor.accumulator.consume(line: Data(segment), observedAt: now)
            }
            consumed += segment.count + (ended ? 1 : 0)
        }
        cursor.offset += UInt64(consumed)
    }
}
