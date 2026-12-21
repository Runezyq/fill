import Foundation

/// Privacy-safe read-only session snapshot for additional local AI tools (Gemini CLI & Cursor).
/// Never stores chat prompts, file contents, command arguments, or tool outputs.
public struct ExternalAgentSessionSnapshot: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let source: DevTaskSource
    public let title: String
    public let workspaceName: String?
    public let startedAt: Date?
    public let lastActivityAt: Date?
    public let activities: [CodexActivity]
    private let recordedPhase: CodexTaskPhase

    public init(
        id: String,
        source: DevTaskSource,
        title: String,
        workspaceName: String? = nil,
        startedAt: Date? = nil,
        lastActivityAt: Date? = nil,
        activities: [CodexActivity] = [],
        phase: CodexTaskPhase
    ) {
        self.id = id
        self.source = source
        self.title = title
        self.workspaceName = workspaceName
        self.startedAt = startedAt
        self.lastActivityAt = lastActivityAt
        self.activities = activities
        self.recordedPhase = phase
    }

    public func withRenamedSource(_ newSource: DevTaskSource, oldDisplayName: String, newDisplayName: String) -> Self {
        Self(
            id: id,
            source: newSource,
            title: title == oldDisplayName ? newDisplayName : title,
            workspaceName: workspaceName,
            startedAt: startedAt,
            lastActivityAt: lastActivityAt,
            activities: activities,
            phase: recordedPhase
        )
    }

    public func phase(at now: Date) -> CodexTaskPhase {
        guard let lastActivityAt else { return recordedPhase }
        let age = now.timeIntervalSince(lastActivityAt)
        if source.isThirdParty && age < -30 { return .unknown }
        switch recordedPhase {
        case .running:
            if age <= 90 { return .running }
            return source.isThirdParty ? .quiet : .completed
        case .waitingForApproval, .waitingForInput:
            return age <= 300 ? recordedPhase : .quiet
        case .completed, .stopped, .quiet, .unknown:
            return recordedPhase
        }
    }

    public var scopedID: String {
        source.isThirdParty ? "\(source.rawValue)/\(id)" : "\(source.rawValue)-\(id)"
    }
}

public struct ExternalAgentDailyTokenUsage: Codable, Equatable, Sendable {
    public let date: String
    public let model: String?
    public let inputTokens: Int64
    public let cachedTokens: Int64
    public let outputTokens: Int64
    public let thoughtsTokens: Int64
    public let toolTokens: Int64
    public let totalTokens: Int64
    public let requests: Int
    public let lastActivityAt: Date?

    public init(
        date: String,
        model: String? = nil,
        inputTokens: Int64,
        cachedTokens: Int64 = 0,
        outputTokens: Int64,
        thoughtsTokens: Int64 = 0,
        toolTokens: Int64 = 0,
        totalTokens: Int64 = 0,
        requests: Int,
        lastActivityAt: Date? = nil
    ) {
        self.date = date
        self.model = model
        self.inputTokens = inputTokens
        self.cachedTokens = cachedTokens
        self.outputTokens = outputTokens
        self.thoughtsTokens = thoughtsTokens
        self.toolTokens = toolTokens
        self.totalTokens = totalTokens
        self.requests = requests
        self.lastActivityAt = lastActivityAt
    }

    /// Unified total token volume (Gemini CLI `input` already includes `cached`; `thoughts` & `tool` are counted alongside `output`).
    public var effectiveTotalTokens: Int64 {
        let effectiveInput = max(max(0, inputTokens), max(0, cachedTokens))
        let computed = effectiveInput + max(0, outputTokens) + max(0, thoughtsTokens) + max(0, toolTokens)
        return max(max(0, totalTokens), computed)
    }
}

public struct ExternalAgentMonitorSnapshot: Equatable, Sendable {
    public let source: DevTaskSource
    public let sessions: [ExternalAgentSessionSnapshot]
    public let lastUpdatedAt: Date
    public let dailyTokenUsage: [ExternalAgentDailyTokenUsage]

    public init(
        source: DevTaskSource,
        sessions: [ExternalAgentSessionSnapshot],
        lastUpdatedAt: Date,
        dailyTokenUsage: [ExternalAgentDailyTokenUsage] = []
    ) {
        self.source = source
        self.sessions = sessions
        self.lastUpdatedAt = lastUpdatedAt
        self.dailyTokenUsage = dailyTokenUsage
    }

    public static func empty(source: DevTaskSource, at now: Date = Date()) -> Self {
        Self(source: source, sessions: [], lastUpdatedAt: now, dailyTokenUsage: [])
    }
}

/// Read-only Gemini CLI local log reader (`~/.gemini/tmp`).
/// Scans recent `chats/session-*.json` or `logs.json` metadata with `(size, mtime)` caching so idle CPU/I/O is zero.
public actor GeminiCLILogReader {
    private struct FileFingerprint: Equatable {
        let size: UInt64
        let modifiedAt: Date
    }

    private struct DailyTokenAccum {
        var inputTokens: Int64 = 0
        var cachedTokens: Int64 = 0
        var outputTokens: Int64 = 0
        var thoughtsTokens: Int64 = 0
        var toolTokens: Int64 = 0
        var totalTokens: Int64 = 0
        var requests: Int = 0
        var model: String?
        var lastActivityAt: Date?
    }

    private let rootURL: URL
    private let maxTokenScanBytes: UInt64 = 32 * 1024 * 1024
    private var cache: [String: (fingerprint: FileFingerprint, session: ExternalAgentSessionSnapshot)] = [:]
    private var dailyTokenCache: [String: (fingerprint: FileFingerprint, perDay: [String: DailyTokenAccum])] = [:]

    public init(rootURL: URL) {
        self.rootURL = rootURL
    }

    public func watchTargets() -> [URL] {
        var urls: [URL] = [rootURL]
        let fm = FileManager.default
        let tmpDir = rootURL.lastPathComponent == "tmp" ? rootURL : rootURL.appendingPathComponent("tmp", isDirectory: true)
        if fm.fileExists(atPath: tmpDir.path) {
            urls.append(tmpDir)
            if let children = try? fm.contentsOfDirectory(at: tmpDir, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) {
                let recent = children.sorted { lhs, rhs in
                    let ld = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    let rd = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                    return ld > rd
                }
                for folder in recent.prefix(4) {
                    let chats = folder.appendingPathComponent("chats", isDirectory: true)
                    if fm.fileExists(atPath: chats.path) { urls.append(chats) }
                    else { urls.append(folder) }
                }
            }
        }
        return urls
    }

    public func refresh(now: Date = Date()) throws -> ExternalAgentMonitorSnapshot {
        let fm = FileManager.default
        let tmpDir = rootURL.lastPathComponent == "tmp" ? rootURL : rootURL.appendingPathComponent("tmp", isDirectory: true)
        guard fm.fileExists(atPath: tmpDir.path) else {
            return .empty(source: .geminiCLI, at: now)
        }

        var candidates: [(url: URL, workspace: String, fp: FileFingerprint)] = []
        let projectDirs = (try? fm.contentsOfDirectory(at: tmpDir, includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey], options: [.skipsHiddenFiles])) ?? []

        for dir in projectDirs {
            let wsName = dir.lastPathComponent
            let chatsDir = dir.appendingPathComponent("chats", isDirectory: true)
            if let chatFiles = try? fm.contentsOfDirectory(at: chatsDir, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey], options: [.skipsHiddenFiles]) {
                for file in chatFiles where file.pathExtension == "json" {
                    guard let vals = try? file.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
                          let mtime = vals.contentModificationDate else { continue }
                    candidates.append((file, wsName, FileFingerprint(size: UInt64(vals.fileSize ?? 0), modifiedAt: mtime)))
                }
            }
            let logsFile = dir.appendingPathComponent("logs.json")
            if let vals = try? logsFile.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]),
               let mtime = vals.contentModificationDate {
                candidates.append((logsFile, wsName, FileFingerprint(size: UInt64(vals.fileSize ?? 0), modifiedAt: mtime)))
            }
        }

        candidates.sort { $0.fp.modifiedAt > $1.fp.modifiedAt }
        let topCandidates = Array(candidates.prefix(12))
        var activeKeys = Set<String>()
        var sessions: [ExternalAgentSessionSnapshot] = []

        for item in topCandidates {
            let key = item.url.path
            activeKeys.insert(key)
            if let cached = cache[key], cached.fingerprint == item.fp {
                sessions.append(cached.session)
                continue
            }
            let parsed = parseGeminiSessionFile(url: item.url, workspace: item.workspace, modifiedAt: item.fp.modifiedAt, now: now)
            cache[key] = (item.fp, parsed)
            sessions.append(parsed)
        }

        cache = cache.filter { activeKeys.contains($0.key) }
        sessions.sort { ($0.lastActivityAt ?? .distantPast) > ($1.lastActivityAt ?? .distantPast) }

        let dailyTokenUsage = scanAllGeminiDailyTokens(candidates: Array(candidates.prefix(500)))
        return ExternalAgentMonitorSnapshot(
            source: .geminiCLI,
            sessions: sessions,
            lastUpdatedAt: now,
            dailyTokenUsage: dailyTokenUsage
        )
    }

    private func scanAllGeminiDailyTokens(
        candidates: [(url: URL, workspace: String, fp: FileFingerprint)]
    ) -> [ExternalAgentDailyTokenUsage] {
        let cal = DateCodec.gregorianCalendar(.current)
        var combined: [String: DailyTokenAccum] = [:]
        var activeKeys: Set<String> = []

        for item in candidates {
            guard item.url.pathExtension == "json",
                  item.url.deletingLastPathComponent().lastPathComponent == "chats",
                  item.fp.size > 0, item.fp.size <= maxTokenScanBytes else {
                continue
            }
            let key = item.url.path
            activeKeys.insert(key)
            let perDay: [String: DailyTokenAccum]
            if let cached = dailyTokenCache[key], cached.fingerprint == item.fp {
                perDay = cached.perDay
            } else {
                let parsed = parseGeminiDailyTokens(
                    url: item.url,
                    fallbackDate: item.fp.modifiedAt,
                    calendar: cal
                )
                dailyTokenCache[key] = (item.fp, parsed)
                perDay = parsed
            }

            for (day, bucket) in perDay {
                var acc = combined[day] ?? DailyTokenAccum()
                acc.inputTokens += bucket.inputTokens
                acc.cachedTokens += bucket.cachedTokens
                acc.outputTokens += bucket.outputTokens
                acc.thoughtsTokens += bucket.thoughtsTokens
                acc.toolTokens += bucket.toolTokens
                acc.totalTokens += bucket.totalTokens
                acc.requests += bucket.requests
                if let ts = bucket.lastActivityAt,
                   acc.lastActivityAt == nil || ts >= acc.lastActivityAt! {
                    acc.lastActivityAt = ts
                    if let m = bucket.model, !m.isEmpty { acc.model = m }
                } else if acc.model == nil, let m = bucket.model, !m.isEmpty {
                    acc.model = m
                }
                combined[day] = acc
            }
        }
        dailyTokenCache = dailyTokenCache.filter { activeKeys.contains($0.key) }

        return combined.map { day, acc in
            ExternalAgentDailyTokenUsage(
                date: day,
                model: acc.model,
                inputTokens: acc.inputTokens,
                cachedTokens: acc.cachedTokens,
                outputTokens: acc.outputTokens,
                thoughtsTokens: acc.thoughtsTokens,
                toolTokens: acc.toolTokens,
                totalTokens: acc.totalTokens,
                requests: acc.requests,
                lastActivityAt: acc.lastActivityAt
            )
        }
        .filter { $0.effectiveTotalTokens > 0 }
        .sorted { $0.date < $1.date }
    }

    private func parseGeminiDailyTokens(
        url: URL,
        fallbackDate: Date,
        calendar: Calendar
    ) -> [String: DailyTokenAccum] {
        guard let data = try? Data(contentsOf: url, options: [.mappedIfSafe]),
              UInt64(data.count) <= maxTokenScanBytes,
              let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return [:]
        }

        let sessionStamp = (dict["lastUpdated"] as? String).flatMap(AntigravityLogReader.parseTimestamp)
            ?? (dict["startTime"] as? String).flatMap(AntigravityLogReader.parseTimestamp)
            ?? fallbackDate
        let sessionModel = (dict["model"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)

        var perDay: [String: DailyTokenAccum] = [:]

        func recordTokens(_ tokensObj: [String: Any], stamp: Date, model: String?) {
            let input = Self.nonNegativeInt64(tokensObj["input"] ?? tokensObj["promptTokenCount"])
            let cached = Self.nonNegativeInt64(tokensObj["cached"] ?? tokensObj["cachedContentTokenCount"])
            let output = Self.nonNegativeInt64(tokensObj["output"] ?? tokensObj["candidatesTokenCount"])
            let thoughts = Self.nonNegativeInt64(tokensObj["thoughts"] ?? tokensObj["thoughtsTokenCount"])
            let tool = Self.nonNegativeInt64(tokensObj["tool"] ?? tokensObj["toolUsePromptTokenCount"])
            let rawTotal = Self.nonNegativeInt64(tokensObj["total"] ?? tokensObj["totalTokenCount"])
            let effectiveInput = max(input, cached)
            let total = max(rawTotal, effectiveInput + output + thoughts + tool)
            guard total > 0 else { return }

            let day = DateCodec.day(stamp, calendar: calendar)
            var acc = perDay[day] ?? DailyTokenAccum()
            acc.inputTokens += input
            acc.cachedTokens += cached
            acc.outputTokens += output
            acc.thoughtsTokens += thoughts
            acc.toolTokens += tool
            acc.totalTokens += total
            acc.requests += 1
            if acc.lastActivityAt == nil || stamp >= acc.lastActivityAt! {
                acc.lastActivityAt = stamp
                if let model, !model.isEmpty { acc.model = model }
            } else if acc.model == nil, let model, !model.isEmpty {
                acc.model = model
            }
            perDay[day] = acc
        }

        if let messages = dict["messages"] as? [[String: Any]], !messages.isEmpty {
            var foundMessageTokens = false
            for msg in messages {
                guard let tokensObj = msg["tokens"] as? [String: Any] else { continue }
                foundMessageTokens = true
                let stamp = (msg["timestamp"] as? String).flatMap(AntigravityLogReader.parseTimestamp) ?? sessionStamp
                let rawModel = (msg["model"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
                let model = (rawModel?.isEmpty == false) ? rawModel : sessionModel
                recordTokens(tokensObj, stamp: stamp, model: model)
            }
            if !foundMessageTokens, let topTokens = dict["tokens"] as? [String: Any] {
                recordTokens(topTokens, stamp: sessionStamp, model: sessionModel)
            }
        } else if let topTokens = dict["tokens"] as? [String: Any] {
            recordTokens(topTokens, stamp: sessionStamp, model: sessionModel)
        }

        return perDay
    }

    private static func nonNegativeInt64(_ raw: Any?) -> Int64 {
        if let v = raw as? Int64 { return max(0, v) }
        if let v = raw as? Int { return max(0, Int64(v)) }
        if let v = raw as? Double, v.isFinite { return max(0, Int64(v.rounded())) }
        if let v = raw as? NSNumber { return max(0, v.int64Value) }
        return 0
    }

    private func parseGeminiSessionFile(url: URL, workspace: String, modifiedAt: Date, now: Date) -> ExternalAgentSessionSnapshot {
        let shortWS = workspace.count > 14 ? String(workspace.prefix(14)) : workspace
        let defaultTitle = "Gemini CLI · \(shortWS)"
        var startedAt: Date? = modifiedAt
        var lastKind: CodexActivity.Kind = .message
        var lastModule: String? = "Gemini CLI"
        var lastDetail = "处理终端对话"
        var phase: CodexTaskPhase = now.timeIntervalSince(modifiedAt) <= 45 ? .running : .completed

        if let data = try? Data(contentsOf: url, options: [.mappedIfSafe]),
           data.count <= 2_000_000,
           let raw = try? JSONSerialization.jsonObject(with: data) {
            if let dict = raw as? [String: Any] {
                if let s = dict["startTime"] as? String, let d = DateCodec.date(s) { startedAt = d }
                if let messages = dict["messages"] as? [[String: Any]], let last = messages.last {
                    let typeStr = (last["type"] as? String ?? last["role"] as? String ?? "").lowercased()
                    if let toolCalls = last["toolCalls"] as? [[String: Any]], let lastTool = toolCalls.last {
                        let name = (lastTool["name"] as? String ?? "工具").trimmingCharacters(in: .whitespacesAndNewlines)
                        lastKind = name.localizedCaseInsensitiveContains("shell") || name.localizedCaseInsensitiveContains("command") ? .command : .tool
                        lastModule = "Gemini · \(name)"
                        lastDetail = lastKind == .command ? "执行终端命令" : "调用 \(name)"
                    } else if typeStr == "user" {
                        lastKind = .thinking
                        lastDetail = "正在分析用户指令"
                        if let ts = last["timestamp"] as? String, let d = DateCodec.date(ts) { startedAt = d }
                    } else if typeStr == "gemini" || typeStr == "model" {
                        lastKind = .message
                        lastDetail = "生成回复"
                        if now.timeIntervalSince(modifiedAt) > 25 { phase = .completed }
                    }
                }
            }
        }

        let activity = CodexActivity(
            timestamp: modifiedAt,
            kind: lastKind,
            module: lastModule,
            detail: lastDetail
        )
        return ExternalAgentSessionSnapshot(
            id: url.path,
            source: .geminiCLI,
            title: defaultTitle,
            workspaceName: shortWS,
            startedAt: startedAt,
            lastActivityAt: modifiedAt,
            activities: [activity],
            phase: phase
        )
    }
}

/// Read-only Cursor workspace activity reader (`~/Library/Application Support/Cursor/User/workspaceStorage`).
/// Inspects only `workspace.json` folder basename and `state.vscdb` mtime — zero DB copy, zero source/chat inspection.
public actor CursorWorkspaceLogReader {
    private struct FolderFingerprint: Equatable {
        let modifiedAt: Date
        let size: UInt64
    }

    private let rootURL: URL
    private var nameCache: [String: String] = [:]
    private var sessionCache: [String: (fp: FolderFingerprint, session: ExternalAgentSessionSnapshot)] = [:]

    public init(rootURL: URL) {
        self.rootURL = rootURL
    }

    public func watchTargets() -> [URL] {
        let storageDir = resolveStorageDirectory()
        var urls: [URL] = [storageDir]
        let fm = FileManager.default
        if let dirs = try? fm.contentsOfDirectory(at: storageDir, includingPropertiesForKeys: [.contentModificationDateKey], options: [.skipsHiddenFiles]) {
            let recent = dirs.sorted { lhs, rhs in
                let ld = (try? lhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                let rd = (try? rhs.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast
                return ld > rd
            }
            urls.append(contentsOf: recent.prefix(4))
        }
        return urls
    }

    public func refresh(now: Date = Date()) throws -> ExternalAgentMonitorSnapshot {
        let fm = FileManager.default
        let storageDir = resolveStorageDirectory()
        guard fm.fileExists(atPath: storageDir.path) else {
            return .empty(source: .cursor, at: now)
        }

        let folders = (try? fm.contentsOfDirectory(at: storageDir, includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey], options: [.skipsHiddenFiles])) ?? []
        var candidates: [(folder: URL, fp: FolderFingerprint)] = []

        for folder in folders {
            let dbFile = folder.appendingPathComponent("state.vscdb")
            let walFile = folder.appendingPathComponent("state.vscdb-wal")
            let target = fm.fileExists(atPath: walFile.path) ? walFile : dbFile
            guard let vals = try? target.resourceValues(forKeys: [.contentModificationDateKey, .fileSizeKey]),
                  let mtime = vals.contentModificationDate else { continue }
            candidates.append((folder, FolderFingerprint(modifiedAt: mtime, size: UInt64(vals.fileSize ?? 0))))
        }

        candidates.sort { $0.fp.modifiedAt > $1.fp.modifiedAt }
        let top = Array(candidates.prefix(10))
        var activeKeys = Set<String>()
        var sessions: [ExternalAgentSessionSnapshot] = []

        for item in top {
            let key = item.folder.lastPathComponent
            activeKeys.insert(key)
            if let cached = sessionCache[key], cached.fp == item.fp {
                sessions.append(cached.session)
                continue
            }

            let wsName = workspaceName(for: item.folder, key: key)
            let isLive = now.timeIntervalSince(item.fp.modifiedAt) <= 45
            let activity = CodexActivity(
                timestamp: item.fp.modifiedAt,
                kind: isLive ? .fileChange : .completed,
                module: "Cursor 工作区",
                detail: isLive ? "正在编辑 / Agent 协作" : "工作区已静默"
            )
            let snap = ExternalAgentSessionSnapshot(
                id: "cursor-\(key)",
                source: .cursor,
                title: wsName,
                workspaceName: wsName,
                startedAt: item.fp.modifiedAt,
                lastActivityAt: item.fp.modifiedAt,
                activities: [activity],
                phase: isLive ? .running : .completed
            )
            sessionCache[key] = (item.fp, snap)
            sessions.append(snap)
        }

        sessionCache = sessionCache.filter { activeKeys.contains($0.key) }
        return ExternalAgentMonitorSnapshot(source: .cursor, sessions: sessions, lastUpdatedAt: now)
    }

    private func resolveStorageDirectory() -> URL {
        let fm = FileManager.default
        if rootURL.lastPathComponent == "workspaceStorage" { return rootURL }
        let direct = rootURL.appendingPathComponent("workspaceStorage", isDirectory: true)
        if fm.fileExists(atPath: direct.path) { return direct }
        let nested = rootURL.appendingPathComponent("User/workspaceStorage", isDirectory: true)
        if fm.fileExists(atPath: nested.path) { return nested }
        return rootURL
    }

    private func workspaceName(for folder: URL, key: String) -> String {
        if let cached = nameCache[key] { return cached }
        let wsFile = folder.appendingPathComponent("workspace.json")
        if let data = try? Data(contentsOf: wsFile),
           let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let folderURI = obj["folder"] as? String {
            let decoded = URL(string: folderURI)?.lastPathComponent ?? URL(fileURLWithPath: folderURI).lastPathComponent
            let cleaned = decoded.removingPercentEncoding ?? decoded
            if !cleaned.isEmpty {
                nameCache[key] = cleaned
                return cleaned
            }
        }
        let fallback = "Cursor · \(key.prefix(8))"
        nameCache[key] = fallback
        return fallback
    }
}
