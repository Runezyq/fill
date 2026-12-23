import Foundation

public struct ClaudeCodeSessionSnapshot: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let workspaceName: String?
    public let model: String?
    public let stepCount: Int
    public let startedAt: Date?
    public let lastActivityAt: Date?
    public let activities: [CodexActivity]
    private let recordedPhase: CodexTaskPhase

    public init(
        id: String,
        title: String,
        workspaceName: String?,
        model: String?,
        stepCount: Int,
        startedAt: Date? = nil,
        lastActivityAt: Date?,
        activities: [CodexActivity],
        phase: CodexTaskPhase
    ) {
        self.id = id
        self.title = title
        self.workspaceName = workspaceName
        self.model = model
        self.stepCount = stepCount
        self.startedAt = startedAt
        self.lastActivityAt = lastActivityAt
        self.activities = activities
        self.recordedPhase = phase
    }

    public func phase(at now: Date) -> CodexTaskPhase {
        if recordedPhase == .running, let lastActivityAt, now.timeIntervalSince(lastActivityAt) > 120 {
            return .quiet
        }
        return recordedPhase
    }

    public var agentSummary: AgentSessionSummary {
        AgentSessionSummary(
            id: id,
            source: .claudeCode,
            title: title,
            workspaceName: workspaceName,
            model: model,
            stepCount: stepCount,
            startedAt: startedAt,
            lastActivityAt: lastActivityAt,
            activities: activities,
            phase: recordedPhase,
            quietTimeout: 120
        )
    }
}

public struct ClaudeCodeDailyTokenUsage: Codable, Equatable, Sendable {
    public let date: String
    public let model: String?
    public let inputTokens: Int64
    public let cacheCreationTokens: Int64
    public let cacheReadTokens: Int64
    public let outputTokens: Int64
    public let requests: Int
    public let lastActivityAt: Date?

    public init(
        date: String,
        model: String? = nil,
        inputTokens: Int64,
        cacheCreationTokens: Int64 = 0,
        cacheReadTokens: Int64 = 0,
        outputTokens: Int64,
        requests: Int,
        lastActivityAt: Date? = nil
    ) {
        self.date = date
        self.model = model
        self.inputTokens = inputTokens
        self.cacheCreationTokens = cacheCreationTokens
        self.cacheReadTokens = cacheReadTokens
        self.outputTokens = outputTokens
        self.requests = requests
        self.lastActivityAt = lastActivityAt
    }

    /// Unified total token volume including prompt cache writes and reads.
    public var effectiveTotalTokens: Int64 {
        max(0, inputTokens) + max(0, cacheCreationTokens) + max(0, cacheReadTokens) + max(0, outputTokens)
    }
}

public struct ClaudeCodeMonitorSnapshot: Equatable, Sendable {
    public let sessions: [ClaudeCodeSessionSnapshot]
    public let scannedAt: Date
    public let warnings: Int
    // Local only. An empty key denotes an unassigned workspace.
    public let projectUsage: [String: [ClaudeCodeDailyTokenUsage]]
    public let dailyTokenUsage: [ClaudeCodeDailyTokenUsage]

    public init(
        sessions: [ClaudeCodeSessionSnapshot],
        scannedAt: Date,
        warnings: Int,
        projectUsage: [String: [ClaudeCodeDailyTokenUsage]] = [:],
        dailyTokenUsage: [ClaudeCodeDailyTokenUsage] = []
    ) {
        self.sessions = sessions
        self.scannedAt = scannedAt
        self.warnings = warnings
        self.projectUsage = projectUsage
        self.dailyTokenUsage = dailyTokenUsage
    }
}

public enum ClaudeCodeLogIssue: Error, LocalizedError {
    case missingData

    public var errorDescription: String? {
        "所选目录里没有 Claude Code 会话记录（projects 文件夹）。请选择 ~/.claude 目录。"
    }
}

/// Passive, metadata-only Claude Code telemetry reader (`~/.claude/projects/*/*.jsonl`).
/// Never retains user prompts, raw shell commands, or tool outputs.
public actor ClaudeCodeLogReader: AgentTelemetryProvider {
    public nonisolated let source: DevTaskSource = .claudeCode

    private struct FileCacheEntry {
        let fileNumber: UInt64?
        let size: UInt64
        let modified: Date?
        let snapshot: ClaudeCodeSessionSnapshot
    }

    private struct UsageKey: Hashable {
        let day: String
        let model: String?
        let path: String
    }

    private struct DailyTokenAccum {
        var inputTokens: Int64 = 0
        var cacheCreationTokens: Int64 = 0
        var cacheReadTokens: Int64 = 0
        var outputTokens: Int64 = 0
        var requests: Int = 0
        var model: String?
        var lastActivityAt: Date?
    }

    private struct TokenUsageCacheEntry {
        let fileNumber: UInt64?
        let size: UInt64
        let modified: Date?
        let perDay: [UsageKey: DailyTokenAccum]
    }

    private let root: URL
    private let projectsDirectory: URL
    private let tailBytes: UInt64 = 196_608
    private let maxLineBytes = 262_144
    private let maxTokenScanBytes: UInt64 = 128 * 1024 * 1024
    private var fileCache: [String: FileCacheEntry] = [:]
    private var tokenUsageCache: [String: TokenUsageCacheEntry] = [:]

    public init(rootURL: URL) {
        let resolved = rootURL.standardizedFileURL.resolvingSymlinksInPath()
        self.root = resolved
        if resolved.lastPathComponent == "projects" {
            self.projectsDirectory = resolved
        } else {
            self.projectsDirectory = resolved.appendingPathComponent("projects", isDirectory: true)
        }
    }

    public func readSessionSummaries(now: Date) async throws -> [AgentSessionSummary] {
        try refresh(now: now).sessions.map(\.agentSummary)
    }

    /// Returns directories and recent active log files suitable for kqueue watching.
    public func watchTargets() -> [URL] {
        let fm = FileManager.default
        var targets: [URL] = [root]
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: projectsDirectory.path, isDirectory: &isDir),
              isDir.boolValue, !isLink(projectsDirectory), allowed(projectsDirectory) else {
            return targets
        }
        targets.append(projectsDirectory)
        let recentFiles = discoverSessionFiles(limit: 4)
        for item in recentFiles {
            targets.append(item.url.deletingLastPathComponent())
            targets.append(item.url)
        }
        return targets
    }

    public func refresh(now requestedNow: Date? = nil) throws -> ClaudeCodeMonitorSnapshot {
        try Task.checkCancellation()
        let now = requestedNow ?? Date()
        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: projectsDirectory.path, isDirectory: &isDir),
              isDir.boolValue, !isLink(projectsDirectory), allowed(projectsDirectory) else {
            throw ClaudeCodeLogIssue.missingData
        }

        let allFiles = discoverSessionFiles(limit: 500)
        let candidates = Array(allFiles.prefix(16))
        var sessions: [ClaudeCodeSessionSnapshot] = []
        var warnings = 0
        var livePaths: Set<String> = []

        for item in candidates {
            try Task.checkCancellation()
            let key = item.url.path
            livePaths.insert(key)
            if let attrs = try? fm.attributesOfItem(atPath: key),
               let size = (attrs[.size] as? NSNumber)?.uint64Value {
                let mod = attrs[.modificationDate] as? Date
                // A replaced log can retain its size and mtime; only reuse the same file's snapshot.
                let fileNumber = (attrs[.systemFileNumber] as? NSNumber)?.uint64Value
                if let fileNumber, let cached = fileCache[key],
                   cached.fileNumber == fileNumber, cached.size == size, cached.modified == mod {
                    sessions.append(cached.snapshot)
                    continue
                }
                if let parsed = parseSessionFile(at: item.url, projectFolderName: item.projectFolder, now: now) {
                    fileCache[key] = FileCacheEntry(fileNumber: fileNumber, size: size, modified: mod, snapshot: parsed)
                    sessions.append(parsed)
                } else {
                    warnings += 1
                }
            } else {
                warnings += 1
            }
        }
        fileCache = fileCache.filter { livePaths.contains($0.key) }

        var projects: [String: [ClaudeCodeDailyTokenUsage]] = [:]
        let dailyTokenUsage = try scanAllSessionDailyTokens(files: allFiles, projects: &projects)

        sessions.sort { ($0.lastActivityAt ?? .distantPast) > ($1.lastActivityAt ?? .distantPast) }
        if sessions.count > 24 { sessions = Array(sessions.prefix(24)) }
        return ClaudeCodeMonitorSnapshot(
            sessions: sessions,
            scannedAt: now,
            warnings: warnings,
            projectUsage: projects,
            dailyTokenUsage: dailyTokenUsage
        )
    }

    private func discoverSessionFiles(limit: Int) -> [(url: URL, projectFolder: String, modified: Date)] {
        let fm = FileManager.default
        let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey]
        guard let projectDirs = try? fm.contentsOfDirectory(at: projectsDirectory, includingPropertiesForKeys: keys) else {
            return []
        }
        var files: [(url: URL, projectFolder: String, modified: Date)] = []

        func collectJSONL(in directory: URL, projectFolder: String, depth: Int) {
            guard depth <= 3,
                  let children = try? fm.contentsOfDirectory(at: directory, includingPropertiesForKeys: keys) else {
                return
            }
            for item in children {
                guard !isLink(item), allowed(item),
                      let values = try? item.resourceValues(forKeys: Set(keys)) else { continue }
                if values.isDirectory == true {
                    collectJSONL(in: item, projectFolder: projectFolder, depth: depth + 1)
                } else if item.pathExtension == "jsonl" {
                    let mod = values.contentModificationDate ?? .distantPast
                    files.append((item, projectFolder, mod))
                }
            }
        }

        for dir in projectDirs {
            guard !isLink(dir), allowed(dir),
                  let values = try? dir.resourceValues(forKeys: Set(keys)),
                  values.isDirectory == true else { continue }
            collectJSONL(in: dir, projectFolder: dir.lastPathComponent, depth: 1)
        }
        files.sort { $0.modified > $1.modified }
        return Array(files.prefix(limit))
    }

    private func scanAllSessionDailyTokens(
        files: [(url: URL, projectFolder: String, modified: Date)],
        projects: inout [String: [ClaudeCodeDailyTokenUsage]]
    ) throws -> [ClaudeCodeDailyTokenUsage] {
        let fm = FileManager.default
        let cal = DateCodec.gregorianCalendar(.current)
        func usage(_ day: String, _ acc: DailyTokenAccum) -> ClaudeCodeDailyTokenUsage {
            ClaudeCodeDailyTokenUsage(
                date: day,
                model: acc.model,
                inputTokens: acc.inputTokens,
                cacheCreationTokens: acc.cacheCreationTokens,
                cacheReadTokens: acc.cacheReadTokens,
                outputTokens: acc.outputTokens,
                requests: acc.requests,
                lastActivityAt: acc.lastActivityAt
            )
        }
        var combined: [String: DailyTokenAccum] = [:]
        var activeKeys: Set<String> = []

        for item in files {
            try Task.checkCancellation()
            let key = item.url.path
            activeKeys.insert(key)
            guard let attrs = try? fm.attributesOfItem(atPath: key),
                  let size = (attrs[.size] as? NSNumber)?.uint64Value,
                  size > 0, size <= maxTokenScanBytes else {
                continue
            }
            let mod = attrs[.modificationDate] as? Date
            let fileNumber = (attrs[.systemFileNumber] as? NSNumber)?.uint64Value
            let perDay: [UsageKey: DailyTokenAccum]
            if let fileNumber,
               let cached = tokenUsageCache[key],
               cached.fileNumber == fileNumber,
               cached.size == size,
               cached.modified == mod {
                perDay = cached.perDay
            } else {
                let parsed = parseSessionDailyTokens(
                    at: item.url,
                    fallbackDate: mod ?? item.modified,
                    calendar: cal
                )
                tokenUsageCache[key] = TokenUsageCacheEntry(
                    fileNumber: fileNumber,
                    size: size,
                    modified: mod,
                    perDay: parsed
                )
                perDay = parsed
            }

            for (key, bucket) in perDay {
                let day = key.day
                let path = key.path
                projects[path, default: []].append(usage(day, bucket))
                var acc = combined[day] ?? DailyTokenAccum()
                acc.inputTokens += bucket.inputTokens
                acc.cacheCreationTokens += bucket.cacheCreationTokens
                acc.cacheReadTokens += bucket.cacheReadTokens
                acc.outputTokens += bucket.outputTokens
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
        tokenUsageCache = tokenUsageCache.filter { activeKeys.contains($0.key) }

        return combined.map { usage($0.key, $0.value) }
        .filter { $0.effectiveTotalTokens > 0 }
        .sorted { $0.date < $1.date }
    }

    private func parseSessionDailyTokens(
        at url: URL,
        fallbackDate: Date,
        calendar: Calendar
    ) -> [UsageKey: DailyTokenAccum] {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return [:] }
        defer { try? handle.close() }

        struct DedupEntry {
            let path: String
            let day: String
            let model: String?
            let stamp: Date
            let inputTokens: Int64
            let cacheCreationTokens: Int64
            let cacheReadTokens: Int64
            let outputTokens: Int64

            var total: Int64 {
                inputTokens + cacheCreationTokens + cacheReadTokens + outputTokens
            }
        }

        let usageMarker = Data("\"usage\"".utf8)
        let assistantMarker = Data("\"assistant\"".utf8)
        let chunkSize = 262_144
        var buffer = Data()
        var lineIndex = 0
        var deduplicated: [String: DedupEntry] = [:]

        func processLine(_ segment: Data) {
            lineIndex += 1
            guard !segment.isEmpty,
                  segment.count <= maxLineBytes * 4,
                  segment.range(of: usageMarker) != nil,
                  segment.range(of: assistantMarker) != nil,
                  let obj = try? JSONSerialization.jsonObject(with: segment) as? [String: Any],
                  (obj["type"] as? String) == "assistant",
                  let message = obj["message"] as? [String: Any],
                  let usage = message["usage"] as? [String: Any] else {
                return
            }

            let input = Self.nonNegativeInt64(usage["input_tokens"])
            let cacheCreate = Self.nonNegativeInt64(usage["cache_creation_input_tokens"])
            let cacheRead = Self.nonNegativeInt64(usage["cache_read_input_tokens"])
            let output = Self.nonNegativeInt64(usage["output_tokens"])
            guard input > 0 || cacheCreate > 0 || cacheRead > 0 || output > 0 else { return }

            let stamp = (obj["timestamp"] as? String).flatMap(AntigravityLogReader.parseTimestamp) ?? fallbackDate
            let day = DateCodec.day(stamp, calendar: calendar)
            let rawModel = (message["model"] as? String) ?? (obj["requestedModel"] as? String)
            let model = rawModel?.trimmingCharacters(in: .whitespacesAndNewlines)

            // Claude Code writes multiple streaming JSONL lines per API response carrying repeated message.usage.
            // Deduplicate by message.id (or requestId) so token volume is never inflated 3x-5x.
            let msgID = (message["id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let reqID = (obj["requestId"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            let dedupKey: String
            if let msgID, !msgID.isEmpty {
                dedupKey = "msg:\(msgID)"
            } else if let reqID, !reqID.isEmpty {
                dedupKey = "req:\(reqID)"
            } else {
                dedupKey = "line:\(lineIndex)"
            }

            let cwd = obj["cwd"] as? String ?? ""
            let entry = DedupEntry(
                path: cwd.hasPrefix("/") ? URL(fileURLWithPath: cwd, isDirectory: true).path : "",
                day: day,
                model: (model?.isEmpty == false) ? model : nil,
                stamp: stamp,
                inputTokens: input,
                cacheCreationTokens: cacheCreate,
                cacheReadTokens: cacheRead,
                outputTokens: output
            )
            if let existing = deduplicated[dedupKey] {
                if entry.total >= existing.total {
                    deduplicated[dedupKey] = entry
                }
            } else {
                deduplicated[dedupKey] = entry
            }
        }

        while true {
            let chunk = (try? handle.read(upToCount: chunkSize)) ?? Data()
            if chunk.isEmpty { break }
            buffer.append(chunk)
            var searchStart = buffer.startIndex
            while let newlineIdx = buffer[searchStart...].firstIndex(of: 10) {
                let lineData = Data(buffer[searchStart..<newlineIdx])
                processLine(lineData)
                searchStart = buffer.index(after: newlineIdx)
            }
            if searchStart > buffer.startIndex {
                buffer.removeSubrange(buffer.startIndex..<searchStart)
            }
            if buffer.count > maxLineBytes * 8 {
                buffer.removeAll(keepingCapacity: false)
            }
        }
        if !buffer.isEmpty {
            processLine(buffer)
        }

        var perDay: [UsageKey: DailyTokenAccum] = [:]
        for entry in deduplicated.values {
            let key = UsageKey(day: entry.day, model: entry.model, path: entry.path)
            var acc = perDay[key] ?? DailyTokenAccum()
            acc.inputTokens += entry.inputTokens
            acc.cacheCreationTokens += entry.cacheCreationTokens
            acc.cacheReadTokens += entry.cacheReadTokens
            acc.outputTokens += entry.outputTokens
            acc.requests += 1
            if acc.lastActivityAt == nil || entry.stamp >= acc.lastActivityAt! {
                acc.lastActivityAt = entry.stamp
                if let m = entry.model { acc.model = m }
            } else if acc.model == nil, let m = entry.model {
                acc.model = m
            }
            perDay[key] = acc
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

    private func parseSessionFile(at url: URL, projectFolderName: String, now: Date) -> ClaudeCodeSessionSnapshot? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (attrs[.size] as? NSNumber)?.uint64Value,
              let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }

        let offset = size > tailBytes ? size - tailBytes : 0
        try? handle.seek(toOffset: offset)
        guard let data = try? handle.readToEnd() else { return nil }

        var lines = data.split(separator: 10)
        if offset > 0, !lines.isEmpty { lines.removeFirst() }

        var sessionID = url.deletingPathExtension().lastPathComponent
        var customTitle: String?
        var summaryTitle: String?
        var workspaceName: String?
        var modelName: String?
        var currentTurnStartedAt: Date?
        var earliestTailAt: Date?
        var lastActivityAt: Date?
        var activities: [CodexActivity] = []
        var stepCount = 0

        var pendingToolIDs: Set<String> = []
        var pendingInputIDs: Set<String> = []
        var lastStopReason: String?
        var lastLifecycleWasUserPrompt = false

        for segment in lines {
            guard segment.count <= maxLineBytes,
                  let obj = try? JSONSerialization.jsonObject(with: Data(segment)) as? [String: Any] else { continue }

            let type = obj["type"] as? String
            if let sid = obj["sessionId"] as? String, !sid.isEmpty {
                sessionID = String(sid.prefix(160))
            }
            if let cwd = obj["cwd"] as? String, !cwd.isEmpty {
                let name = URL(fileURLWithPath: cwd).lastPathComponent
                if !name.isEmpty { workspaceName = String(name.prefix(120)) }
            }
            if let reqModel = obj["requestedModel"] as? String, !reqModel.isEmpty {
                modelName = String(reqModel.prefix(120))
            }

            if type == "custom-title", let t = (obj["customTitle"] as? String) ?? (obj["title"] as? String), !t.isEmpty {
                customTitle = String(t.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
                continue
            }
            if type == "summary", let s = obj["summary"] as? String, !s.isEmpty {
                summaryTitle = String(s.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
                continue
            }

            let stamp = (obj["timestamp"] as? String).flatMap(AntigravityLogReader.parseTimestamp)
            if let stamp, stamp <= now.addingTimeInterval(30) {
                if earliestTailAt == nil || stamp < earliestTailAt! {
                    earliestTailAt = stamp
                }
                if lastActivityAt == nil || stamp > lastActivityAt! {
                    lastActivityAt = stamp
                }
            }

            guard let message = obj["message"] as? [String: Any] else { continue }
            if let msgModel = message["model"] as? String, !msgModel.isEmpty {
                modelName = String(msgModel.prefix(120))
            }

            if type == "user" {
                let contentItems = message["content"] as? [[String: Any]] ?? []
                let toolResults = contentItems.filter { ($0["type"] as? String) == "tool_result" }
                if !toolResults.isEmpty {
                    for result in toolResults {
                        if let useID = result["tool_use_id"] as? String {
                            pendingToolIDs.remove(useID)
                            pendingInputIDs.remove(useID)
                        }
                    }
                    lastLifecycleWasUserPrompt = false
                } else if let stamp, stamp <= now.addingTimeInterval(30) {
                    stepCount += 1
                    currentTurnStartedAt = stamp
                    pendingToolIDs.removeAll()
                    pendingInputIDs.removeAll()
                    lastStopReason = nil
                    lastLifecycleWasUserPrompt = true
                    appendActivity(.started, at: stamp, module: "Claude Code · 新指令", detail: "已接收任务并开始处理", to: &activities)
                }
            } else if type == "assistant" {
                lastLifecycleWasUserPrompt = false
                if let stopReason = message["stop_reason"] as? String {
                    lastStopReason = stopReason
                    if stopReason == "end_turn" || stopReason == "stop_sequence" {
                        pendingToolIDs.removeAll()
                        pendingInputIDs.removeAll()
                    }
                }
                let contentItems = message["content"] as? [[String: Any]] ?? []
                var emittedForLine = false
                for item in contentItems {
                    guard let blockType = item["type"] as? String else { continue }
                    if blockType == "tool_use", let name = item["name"] as? String, !name.isEmpty {
                        stepCount += 1
                        let useID = item["id"] as? String
                        if let useID, !useID.isEmpty {
                            pendingToolIDs.insert(useID)
                            if name == "AskUserQuestion" {
                                pendingInputIDs.insert(useID)
                            }
                        }
                        if let stamp, stamp <= now.addingTimeInterval(30) {
                            let described = Self.describeToolUse(name: name, input: item["input"] as? [String: Any] ?? [:])
                            appendActivity(described.kind, at: stamp, module: described.module, detail: described.detail, to: &activities)
                            emittedForLine = true
                        }
                    } else if blockType == "thinking", let stamp, stamp <= now.addingTimeInterval(30), !emittedForLine {
                        appendActivity(.thinking, at: stamp, module: "Claude Code · 深度思考", detail: "正在分析问题与规划步骤", to: &activities)
                        emittedForLine = true
                    } else if blockType == "text", let stamp, stamp <= now.addingTimeInterval(30), !emittedForLine {
                        appendActivity(.message, at: stamp, module: "Claude Code · 生成回复", detail: "正在输出回复与总结", to: &activities)
                        emittedForLine = true
                    }
                }
            }
        }

        guard lastActivityAt != nil || !activities.isEmpty else { return nil }

        let fallbackWorkspace = workspaceName ?? Self.inferWorkspaceName(fromProjectFolder: projectFolderName)
        let resolvedTitle = customTitle ?? summaryTitle ?? fallbackWorkspace ?? "Claude Code 会话"

        let phase: CodexTaskPhase
        if !pendingInputIDs.isEmpty {
            phase = .waitingForInput
        } else if lastStopReason == "end_turn" || lastStopReason == "stop_sequence" {
            phase = .completed
        } else if !pendingToolIDs.isEmpty || lastLifecycleWasUserPrompt || lastStopReason == "tool_use" {
            phase = .running
        } else if let last = lastActivityAt, now.timeIntervalSince(last) <= 25 {
            phase = .running
        } else if !activities.isEmpty {
            phase = .completed
        } else {
            phase = .unknown
        }

        return ClaudeCodeSessionSnapshot(
            id: String(sessionID.prefix(160)),
            title: String(resolvedTitle.prefix(160)),
            workspaceName: fallbackWorkspace,
            model: modelName,
            stepCount: max(stepCount, activities.count),
            startedAt: currentTurnStartedAt ?? earliestTailAt,
            lastActivityAt: lastActivityAt,
            activities: activities,
            phase: phase
        )
    }

    private func appendActivity(_ kind: CodexActivity.Kind, at date: Date, module: String, detail: String, to list: inout [CodexActivity]) {
        let item = CodexActivity(timestamp: date, kind: kind, module: module, detail: detail)
        if !list.contains(item) { list.append(item) }
        list.sort { $0.timestamp < $1.timestamp }
        if list.count > 8 { list.removeFirst(list.count - 8) }
    }

    private func allowed(_ url: URL) -> Bool {
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        return path == root.path || path.hasPrefix(root.path + "/")
    }

    private func isLink(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
    }

    public static func inferWorkspaceName(fromProjectFolder folder: String) -> String? {
        let trimmed = folder.trimmingCharacters(in: CharacterSet(charactersIn: "-"))
        guard !trimmed.isEmpty else { return nil }
        let parts = trimmed.split(separator: "-")
        guard let last = parts.last, !last.isEmpty else { return nil }
        return String(last.prefix(80))
    }

    private static func describeToolUse(name rawName: String, input: [String: Any]) -> (kind: CodexActivity.Kind, module: String, detail: String) {
        let name = String(rawName.prefix(80))
        let lower = name.lowercased()

        if lower == "askuserquestion" {
            return (.tool, "Claude Code · 交互确认", "等待你确认或选择方案")
        }
        if lower.hasPrefix("mcp__") {
            let parts = name.dropFirst(5).split(separator: "_", maxSplits: 1, omittingEmptySubsequences: true)
            let server = parts.first.map(String.init) ?? "MCP"
            let tool = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: CharacterSet(charactersIn: "_")) : name
            return (.tool, "MCP · \(server)", "正在调用 \(tool)")
        }
        if lower == "bash" {
            if let desc = input["description"] as? String, !desc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return (.command, "Claude Code · Bash", String(desc.trimmingCharacters(in: .whitespacesAndNewlines).prefix(90)))
            }
            return (.command, "Claude Code · Bash", "正在执行终端命令")
        }
        if lower == "edit" || lower == "multiedit" || lower == "write" || lower == "notebookedit" {
            if let path = (input["file_path"] as? String) ?? (input["notebook_path"] as? String), !path.isEmpty {
                let file = URL(fileURLWithPath: path).lastPathComponent
                return (.fileChange, "Claude Code · \(name)", "正在修改 \(file)")
            }
            return (.fileChange, "Claude Code · \(name)", "正在修改工作区文件")
        }
        if lower == "read" {
            if let path = input["file_path"] as? String, !path.isEmpty {
                let file = URL(fileURLWithPath: path).lastPathComponent
                return (.tool, "Claude Code · Read", "正在读取 \(file)")
            }
            return (.tool, "Claude Code · Read", "正在读取文件")
        }
        if lower == "grep" || lower == "glob" {
            return (.tool, "Claude Code · \(name)", "正在检索工作区代码与文件")
        }
        if lower == "agent" || lower == "task" {
            if let desc = input["description"] as? String, !desc.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                return (.tool, "Claude Code · 子代理", "委派：\(String(desc.trimmingCharacters(in: .whitespacesAndNewlines).prefix(64)))")
            }
            return (.tool, "Claude Code · 子代理", "正在委派子代理执行任务")
        }
        if lower == "webfetch" || lower == "websearch" {
            return (.tool, "Claude Code · 联网检索", "正在检索外部资料")
        }
        return (.tool, "Claude Code · \(name)", "正在调用 \(name)")
    }
}
