import Foundation
import SQLite3

public enum DevTaskSource: RawRepresentable, Codable, Hashable, CaseIterable, Sendable {
    case antigravity
    case codex
    case claudeCode
    case geminiCLI
    case cursor
    case thirdParty(id: String, name: String)

    /// Sources bundled with Fill. Third-party sources are discovered from the selected report folder.
    public static let allCases: [Self] = [.antigravity, .codex, .claudeCode, .geminiCLI, .cursor]

    public var rawValue: String {
        switch self {
        case .antigravity: return "antigravity"
        case .codex: return "codex"
        case .claudeCode: return "claudeCode"
        case .geminiCLI: return "geminiCLI"
        case .cursor: return "cursor"
        case .thirdParty(let id, _): return "external/\(id)"
        }
    }

    public init?(rawValue: String) {
        if let source = Self.allCases.first(where: { $0.rawValue == rawValue }) {
            self = source
        } else if rawValue.hasPrefix("external/") {
            let id = String(rawValue.dropFirst("external/".count))
            guard AgentBridgeReport.isAgentID(id) else { return nil }
            self = .thirdParty(id: id, name: id)
        } else {
            return nil
        }
    }

    private struct ThirdPartyIdentity: Codable {
        let id: String
        let name: String
    }

    public init(from decoder: Decoder) throws {
        let container = try decoder.singleValueContainer()
        if let raw = try? container.decode(String.self), let source = Self(rawValue: raw) {
            self = source
            return
        }
        let identity = try container.decode(ThirdPartyIdentity.self)
        guard AgentBridgeReport.isAgentID(identity.id) else {
            throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid agent identifier")
        }
        self = .thirdParty(id: identity.id, name: identity.name)
    }

    public func encode(to encoder: Encoder) throws {
        var container = encoder.singleValueContainer()
        if case .thirdParty(let id, let name) = self {
            try container.encode(ThirdPartyIdentity(id: id, name: name))
        } else {
            try container.encode(rawValue)
        }
    }

    public static func == (lhs: Self, rhs: Self) -> Bool { lhs.rawValue == rhs.rawValue }
    public func hash(into hasher: inout Hasher) { hasher.combine(rawValue) }

    public var isThirdParty: Bool {
        if case .thirdParty = self { return true }
        return false
    }

    public var displayName: String {
        switch self {
        case .antigravity: return "Antigravity"
        case .codex: return "Codex"
        case .claudeCode: return "Claude Code"
        case .geminiCLI: return "Gemini CLI"
        case .cursor: return "Cursor"
        case .thirdParty(_, let name): return name
        }
    }

    public var symbolName: String {
        switch self {
        case .antigravity: return "sparkles"
        case .codex: return "terminal"
        case .claudeCode: return "chevron.left.forwardslash.chevron.right"
        case .geminiCLI: return "command"
        case .cursor: return "cursorarrow.rays"
        case .thirdParty: return "puzzlepiece.extension"
        }
    }
}

public struct AntigravitySessionSnapshot: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let workspaceName: String?
    public let stepCount: Int
    public let startedAt: Date?
    public let lastActivityAt: Date?
    public let activities: [CodexActivity]
    private let recordedPhase: CodexTaskPhase

    public init(id: String, title: String, workspaceName: String?, stepCount: Int,
                startedAt: Date? = nil,
                lastActivityAt: Date?, activities: [CodexActivity], phase: CodexTaskPhase) {
        self.id = id
        self.title = title
        self.workspaceName = workspaceName
        self.stepCount = stepCount
        self.startedAt = startedAt
        self.lastActivityAt = lastActivityAt
        self.activities = activities
        self.recordedPhase = phase
    }

    fileprivate static let runningLifetime: TimeInterval = 180

    public func phase(at now: Date) -> CodexTaskPhase {
        if recordedPhase == .running, let lastActivityAt, now.timeIntervalSince(lastActivityAt) > Self.runningLifetime {
            return .quiet
        }
        return recordedPhase
    }
}

public struct AntigravityQuotaWindow: Codable, Equatable, Sendable {
    public let remainingPercent: Double
    public let usedPercent: Double
    public let resetsAt: Date?
    public let observedAt: Date?
    public let tokens: Int?
    public let requests: Int?
    public let estimatedCostUSD: Double?

    public init(
        remainingPercent: Double,
        usedPercent: Double,
        resetsAt: Date? = nil,
        observedAt: Date? = nil,
        tokens: Int? = nil,
        requests: Int? = nil,
        estimatedCostUSD: Double? = nil
    ) {
        self.remainingPercent = remainingPercent
        self.usedPercent = usedPercent
        self.resetsAt = resetsAt
        self.observedAt = observedAt
        self.tokens = tokens
        self.requests = requests
        self.estimatedCostUSD = estimatedCostUSD
    }

    public func isCurrent(at now: Date) -> Bool {
        guard let observedAt, (0...AntigravityQuotaReport.freshness).contains(now.timeIntervalSince(observedAt)),
              remainingPercent.isFinite, (0...100).contains(remainingPercent) else { return false }
        return resetsAt.map { $0 > now } ?? true
    }
}

public struct AntigravityTokenUsageBucket: Codable, Equatable, Sendable {
    public let conversationId: String?
    public let model: String?
    public let inputTokens: Int
    public let outputTokens: Int
    public let cacheReadTokens: Int
    public let totalTokens: Int
    public let requests: Int
    public let lastActivityAt: Date?

    public init(
        conversationId: String? = nil,
        model: String? = nil,
        inputTokens: Int,
        outputTokens: Int,
        cacheReadTokens: Int = 0,
        totalTokens: Int,
        requests: Int,
        lastActivityAt: Date? = nil
    ) {
        self.conversationId = conversationId
        self.model = model
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cacheReadTokens = cacheReadTokens
        self.totalTokens = totalTokens
        self.requests = requests
        self.lastActivityAt = lastActivityAt
    }

    /// Unified total token volume including cached input reads, matching Codex `total_tokens` accounting.
    public var effectiveTotalTokens: Int64 {
        let sum = Int64(max(0, inputTokens)) + Int64(max(0, cacheReadTokens)) + Int64(max(0, outputTokens))
        return max(Int64(max(0, totalTokens)), sum)
    }
}

public struct AntigravityDailyTokenUsage: Codable, Equatable, Sendable {
    public let date: String
    public let model: String?
    public let inputTokens: Int64
    public let outputTokens: Int64
    public let cacheReadTokens: Int64
    public let totalTokens: Int64
    public let requests: Int
    public let lastActivityAt: Date?

    public init(
        date: String,
        model: String? = nil,
        inputTokens: Int64,
        outputTokens: Int64,
        cacheReadTokens: Int64 = 0,
        totalTokens: Int64,
        requests: Int,
        lastActivityAt: Date? = nil
    ) {
        self.date = date
        self.model = model
        self.inputTokens = inputTokens
        self.outputTokens = outputTokens
        self.cacheReadTokens = cacheReadTokens
        self.totalTokens = totalTokens
        self.requests = requests
        self.lastActivityAt = lastActivityAt
    }

    /// Unified total token volume including cached input reads, matching Codex `total_tokens` accounting.
    public var effectiveTotalTokens: Int64 {
        let sum = max(0, inputTokens) + max(0, cacheReadTokens) + max(0, outputTokens)
        return max(max(0, totalTokens), sum)
    }
}

public struct AntigravityQuotaBridgeSnapshot: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let pluginVersion: String?
    public let source: String
    public let updatedAt: Date?
    public let hookEvent: String?
    public let activeModel: String?
    public let poolName: String?
    public let fiveHour: AntigravityQuotaWindow?
    public let weekly: AntigravityQuotaWindow?
    public let currentSession: AntigravityTokenUsageBucket?
    public let window5hUsage: AntigravityTokenUsageBucket?
    public let todayUsage: AntigravityTokenUsageBucket?
    public let window7dUsage: AntigravityTokenUsageBucket?
    public let dailyUsage: [AntigravityDailyTokenUsage]?

    public init(
        schemaVersion: Int = 1,
        pluginVersion: String? = nil,
        source: String,
        updatedAt: Date? = nil,
        hookEvent: String? = nil,
        activeModel: String? = nil,
        poolName: String? = nil,
        fiveHour: AntigravityQuotaWindow? = nil,
        weekly: AntigravityQuotaWindow? = nil,
        currentSession: AntigravityTokenUsageBucket? = nil,
        window5hUsage: AntigravityTokenUsageBucket? = nil,
        todayUsage: AntigravityTokenUsageBucket? = nil,
        window7dUsage: AntigravityTokenUsageBucket? = nil,
        dailyUsage: [AntigravityDailyTokenUsage]? = nil
    ) {
        self.schemaVersion = schemaVersion
        self.pluginVersion = pluginVersion
        self.source = source
        self.updatedAt = updatedAt
        self.hookEvent = hookEvent
        self.activeModel = activeModel
        self.poolName = poolName
        self.fiveHour = fiveHour
        self.weekly = weekly
        self.currentSession = currentSession
        self.window5hUsage = window5hUsage
        self.todayUsage = todayUsage
        self.window7dUsage = window7dUsage
        self.dailyUsage = dailyUsage
    }

    public var hasQuotaPercentages: Bool {
        fiveHour != nil || weekly != nil
    }

    public var quotaObservedAt: Date? {
        [fiveHour?.observedAt, weekly?.observedAt].compactMap { $0 }.max()
    }

    public var hasAnyUsage: Bool {
        hasQuotaPercentages
            || (currentSession?.effectiveTotalTokens ?? 0) > 0
            || (window5hUsage?.effectiveTotalTokens ?? 0) > 0
            || (todayUsage?.effectiveTotalTokens ?? 0) > 0
            || (dailyUsage?.contains(where: { $0.effectiveTotalTokens > 0 }) ?? false)
    }

    public static func formatTokens(_ count: Int) -> String {
        formatTokens(Int64(count))
    }

    public static func formatTokens(_ count: Int64) -> String {
        let value = max(0, count)
        if value >= 1_000_000_000 {
            return String(format: "%.2fB", Double(value) / 1_000_000_000)
        }
        if value >= 1_000_000 {
            return String(format: "%.1fM", Double(value) / 1_000_000)
        }
        if value >= 1_000 {
            return String(format: "%.1fK", Double(value) / 1_000)
        }
        return "\(value)"
    }
}

public struct AntigravityAccountQuotaSnapshot: Decodable, Equatable, Sendable {
    public struct Pool: Decodable, Equatable, Identifiable, Sendable {
        public let id: String
        public let fiveHour: AntigravityQuotaWindow?
        public let weekly: AntigravityQuotaWindow?
        var invalidWindows = Set<QuotaUsabilityResolver.Window>()

        init(id: String, fiveHour: AntigravityQuotaWindow?, weekly: AntigravityQuotaWindow?) {
            self.id = id
            self.fiveHour = fiveHour
            self.weekly = weekly
        }

        private enum CodingKeys: String, CodingKey { case id, fiveHour, weekly }

        public init(from decoder: Decoder) throws {
            let box = try decoder.container(keyedBy: CodingKeys.self)
            id = try box.decode(String.self, forKey: .id)
            do { fiveHour = try box.decodeIfPresent(AntigravityQuotaWindow.self, forKey: .fiveHour) }
            catch { fiveHour = nil; invalidWindows.insert(.fiveHour) }
            do { weekly = try box.decodeIfPresent(AntigravityQuotaWindow.self, forKey: .weekly) }
            catch { weekly = nil; invalidWindows.insert(.weekly) }
        }
    }

    let schemaVersion: Int
    public let updatedAt: Date
    public let pools: [Pool]
}

public struct AntigravityMonitorSnapshot: Equatable, Sendable {
    public let sessions: [AntigravitySessionSnapshot]
    public let scannedAt: Date
    public let warnings: Int
    public let quotaBridge: AntigravityQuotaBridgeSnapshot?
    // Local only. An empty key denotes an unassigned workspace.
    public let projectUsage: [String: [AntigravityDailyTokenUsage]]
    public let dailyTokenUsage: [AntigravityDailyTokenUsage]
    public let accountQuota: AntigravityAccountQuotaSnapshot?
    public let quotaReport: AntigravityQuotaReport

    public init(
        sessions: [AntigravitySessionSnapshot],
        scannedAt: Date,
        warnings: Int,
        quotaBridge: AntigravityQuotaBridgeSnapshot? = nil,
        projectUsage: [String: [AntigravityDailyTokenUsage]] = [:],
        dailyTokenUsage: [AntigravityDailyTokenUsage] = [],
        accountQuota: AntigravityAccountQuotaSnapshot? = nil,
        quotaReport: AntigravityQuotaReport? = nil
    ) {
        self.sessions = sessions
        self.scannedAt = scannedAt
        self.warnings = warnings
        self.quotaBridge = quotaBridge
        self.projectUsage = projectUsage
        self.dailyTokenUsage = dailyTokenUsage
        self.accountQuota = accountQuota
        self.quotaReport = quotaReport ?? .init(account: accountQuota, bridge: quotaBridge, now: scannedAt)
    }
}

public enum AntigravityLogIssue: Error, LocalizedError {
    case missingData

    public var errorDescription: String? {
        "所选目录里没有 Antigravity 会话记录（conversation_summaries.db 或 brain 文件夹）。请选择 ~/.gemini/antigravity 目录。"
    }
}

/// Passive, metadata-only Antigravity monitor. Never retains prompt text, reasoning, or tool outputs.
public actor AntigravityLogReader: AgentTelemetryProvider {
    public nonisolated let source: DevTaskSource = .antigravity
    private struct DBRow {
        let id: String
        let title: String
        let stepCount: Int
        let lastModified: Date?
        let lastUserInputTime: Date?
        let workspacePath: String?
        let workspaceName: String?
        let phase: CodexTaskPhase
    }

    private struct TranscriptSummary {
        var currentTurnStartedAt: Date?
        var lastActivityAt: Date?
        var activities: [CodexActivity] = []
        var stepCount: Int = 0
        var waitingForInput = false
        var waitingForApproval = false
        var runningFromTranscript = false
        var stoppedFromTranscript = false
    }

    private struct DBFingerprint: Equatable {
        let dbSize: UInt64
        let dbMod: Date?
        let walSize: UInt64
        let walMod: Date?
    }

    private struct TranscriptCacheEntry {
        let size: UInt64
        let modified: Date?
        let summary: TranscriptSummary
    }

    private struct UsageKey: Hashable {
        let day: String
        let model: String?
    }

    private struct DailyTokenAccum {
        var inputTokens: Int64 = 0
        var outputTokens: Int64 = 0
        var cacheReadTokens: Int64 = 0
        var requests: Int = 0
        var lastActivityAt: Date?
        var model: String?
    }

    private struct TranscriptFile: Equatable {
        let url: URL
        let size: UInt64
        let modified: Date
    }

    // Temporary metadata only, scoped to one mirrored conversation during a scan.
    private struct ResponseKey: Hashable {
        let time: Date?
        let step: Int?
        let model: String?
        let input, output, cacheRead: Int64
    }

    private struct TokenUsageCacheEntry {
        let files: [TranscriptFile]
        let perDay: [UsageKey: DailyTokenAccum]
    }

    private let roots: [URL]
    private let extraQuotaDirectories: [URL]
    private let maxDBSize: UInt64 = 32 * 1024 * 1024
    private let maxBridgeSize: UInt64 = 2 * 1024 * 1024
    private let maxTranscriptTokenScanBytes: UInt64 = 64 * 1024 * 1024
    private let tailBytes: UInt64 = 131_072
    private let maxLineBytes = 262_144
    private var cachedDBByRoot: [String: (fingerprint: DBFingerprint, rows: [DBRow])] = [:]
    private var transcriptCache: [String: TranscriptCacheEntry] = [:]
    private var tokenUsageCache: [String: TokenUsageCacheEntry] = [:]
    private var lastReport: AntigravityQuotaReport?

    private func pluginDirectory(in base: URL) -> URL {
        base.appendingPathComponent("plugin_data", isDirectory: true)
            .appendingPathComponent(FillStorage.quotaPlugin, isDirectory: true)
    }

    private func bridgeFile(in base: URL) -> URL { pluginDirectory(in: base).appendingPathComponent("quota-bridge.json") }
    private func accountQuotaFile(in base: URL) -> URL { pluginDirectory(in: base).appendingPathComponent("account-quota.json") }
    private func statusFile(in base: URL) -> URL { pluginDirectory(in: base).appendingPathComponent("account-quota-status.json") }

    public init(rootURL: URL, additionalRoots: [URL] = [], extraQuotaDirectories: [URL] = [], previousQuota: AntigravityQuotaReport? = nil) {
        let primary = rootURL.standardizedFileURL.resolvingSymlinksInPath()
        var seen: Set<String> = [primary.path]
        var list: [URL] = [primary]
        for extra in additionalRoots {
            let clean = extra.standardizedFileURL.resolvingSymlinksInPath()
            guard (try? extra.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true else { continue }
            if seen.insert(clean.path).inserted {
                list.append(clean)
            }
        }
        var seenQuota: Set<String> = []
        var quotaDirs: [URL] = []
        for dir in extraQuotaDirectories {
            guard (try? dir.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true else { continue }
            let clean = dir.standardizedFileURL.resolvingSymlinksInPath()
            if seenQuota.insert(clean.path).inserted {
                quotaDirs.append(clean)
            }
        }
        self.roots = list
        self.extraQuotaDirectories = quotaDirs
        lastReport = previousQuota
    }

    public func readSessionSummaries(now: Date) async throws -> [AgentSessionSummary] {
        try refresh(now: now).sessions.map(\.agentSummary)
    }

    /// Returns database, WAL, brain root, and active transcript paths suitable for kqueue event watching.
    public func watchTargets() -> [URL] {
        let manager = FileManager.default
        var targets: [URL] = []
        var seenPaths: Set<String> = []
        func appendTarget(_ url: URL) {
            if seenPaths.insert(url.path).inserted {
                targets.append(url)
            }
        }
        var logs: [(url: URL, modified: Date)] = []
        for base in roots {
            if manager.fileExists(atPath: base.path) {
                appendTarget(base)
            }
            let dbURL = base.appendingPathComponent("conversation_summaries.db")
            let walURL = URL(fileURLWithPath: dbURL.path + "-wal")
            let brainURL = base.appendingPathComponent("brain", isDirectory: true)
            let pDir = pluginDirectory(in: base)
            for url in [dbURL, walURL, brainURL, pDir, bridgeFile(in: base), accountQuotaFile(in: base), statusFile(in: base)]
                where manager.fileExists(atPath: url.path) && !isLink(url) && allowed(url) {
                appendTarget(url)
            }
            var isBrainDir: ObjCBool = false
            if manager.fileExists(atPath: brainURL.path, isDirectory: &isBrainDir), isBrainDir.boolValue,
               !isLink(brainURL), allowed(brainURL) {
                let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey]
                if let items = try? manager.contentsOfDirectory(at: brainURL, includingPropertiesForKeys: keys) {
                    for folder in items {
                        guard !isLink(folder), allowed(folder),
                              let values = try? folder.resourceValues(forKeys: Set(keys)),
                              values.isDirectory == true else { continue }
                        let logURL = folder
                            .appendingPathComponent(".system_generated", isDirectory: true)
                            .appendingPathComponent("logs", isDirectory: true)
                            .appendingPathComponent("transcript.jsonl")
                        guard !isLink(logURL), allowed(logURL), manager.fileExists(atPath: logURL.path) else { continue }
                        let mod = (try? logURL.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate)
                            ?? values.contentModificationDate ?? .distantPast
                        logs.append((logURL, mod))
                    }
                }
            }
        }
        logs.sort { $0.modified > $1.modified }
        for item in logs.prefix(4) {
            appendTarget(item.url)
        }
        for qDir in extraQuotaDirectories where !isLink(qDir) && allowed(qDir) {
            for url in [
                qDir,
                qDir.appendingPathComponent("antigravity-account-quota.json"),
                qDir.appendingPathComponent("antigravity-account-quota-status.json"),
                qDir.appendingPathComponent("account-quota.json"),
                qDir.appendingPathComponent("account-quota-status.json")
            ] where manager.fileExists(atPath: url.path) && !isLink(url) && allowed(url) {
                appendTarget(url)
            }
        }
        return targets
    }

    private static func phasePriority(_ phase: CodexTaskPhase) -> Int {
        switch phase {
        case .waitingForApproval: return 5
        case .waitingForInput: return 4
        case .running: return 3
        case .stopped: return 2
        case .completed: return 1
        case .quiet, .unknown: return 0
        }
    }

    private static func mergedDBRow(_ lhs: DBRow, _ rhs: DBRow, now: Date) -> DBRow {
        // Never lend a stale RUNNING mirror the fresh timestamp of an idle peer.
        func priority(_ row: DBRow, relativeTo peer: DBRow) -> Int {
            if row.phase == .waitingForInput || row.phase == .waitingForApproval,
               let waitingAt = row.lastModified, let advancedAt = peer.lastModified,
               advancedAt > waitingAt, advancedAt <= now.addingTimeInterval(30),
               peer.stepCount > row.stepCount || (peer.lastUserInputTime ?? .distantPast) > waitingAt,
               peer.phase != .unknown {
                return 0
            }
            if row.phase == .running, let stamp = row.lastModified,
               now.timeIntervalSince(stamp) > AntigravitySessionSnapshot.runningLifetime { return 0 }
            return phasePriority(row.phase)
        }
        let lp = priority(lhs, relativeTo: rhs)
        let rp = priority(rhs, relativeTo: lhs)
        let primary: DBRow
        let secondary: DBRow
        if lp != rp {
            primary = lp > rp ? lhs : rhs
            secondary = lp > rp ? rhs : lhs
        } else if (lhs.lastModified ?? .distantPast) != (rhs.lastModified ?? .distantPast) {
            let leftNewer = (lhs.lastModified ?? .distantPast) > (rhs.lastModified ?? .distantPast)
            primary = leftNewer ? lhs : rhs
            secondary = leftNewer ? rhs : lhs
        } else {
            primary = lhs.stepCount >= rhs.stepCount ? lhs : rhs
            secondary = lhs.stepCount >= rhs.stepCount ? rhs : lhs
        }
        return DBRow(
            id: primary.id,
            title: primary.title.isEmpty ? secondary.title : primary.title,
            stepCount: max(primary.stepCount, secondary.stepCount),
            lastModified: primary.lastModified ?? secondary.lastModified,
            lastUserInputTime: [primary.lastUserInputTime, secondary.lastUserInputTime].compactMap { $0 }.max(),
            workspacePath: primary.workspacePath ?? secondary.workspacePath,
            workspaceName: primary.workspaceName ?? secondary.workspaceName,
            phase: primary.phase
        )
    }

    public func refresh(now requestedNow: Date? = nil) throws -> AntigravityMonitorSnapshot {
        try Task.checkCancellation()
        let now = requestedNow ?? Date()
        let manager = FileManager.default

        var hasAnyDB = false
        var hasAnyBrain = false
        var hasAnyQuotaFolder = false
        var warnings = 0
        var rowsByID: [String: DBRow] = [:]
        var activeDBRoots: Set<String> = []
        var brainByID: [String: [TranscriptFile]] = [:]

        for qDir in extraQuotaDirectories {
            if manager.fileExists(atPath: qDir.path) && !isLink(qDir) && allowed(qDir) {
                hasAnyQuotaFolder = true
            }
        }

        for base in roots {
            let dbURL = base.appendingPathComponent("conversation_summaries.db")
            let brainURL = base.appendingPathComponent("brain", isDirectory: true)
            let pDir = pluginDirectory(in: base)

            let hasDB = manager.fileExists(atPath: dbURL.path) && !isLink(dbURL) && allowed(dbURL)
            var isBrainDir: ObjCBool = false
            let hasBrain = manager.fileExists(atPath: brainURL.path, isDirectory: &isBrainDir)
                && isBrainDir.boolValue && !isLink(brainURL) && allowed(brainURL)
            let hasQuotaFolder = manager.fileExists(atPath: pDir.path) && !isLink(pDir) && allowed(pDir)

            hasAnyDB = hasAnyDB || hasDB
            hasAnyBrain = hasAnyBrain || hasBrain
            hasAnyQuotaFolder = hasAnyQuotaFolder || hasQuotaFolder

            if hasDB {
                activeDBRoots.insert(dbURL.path)
                do {
                    let rows = try readDatabaseCached(at: dbURL)
                    for row in rows {
                        if let existing = rowsByID[row.id] {
                            rowsByID[row.id] = Self.mergedDBRow(existing, row, now: now)
                        } else {
                            rowsByID[row.id] = row
                        }
                    }
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    warnings += 1
                }
            }

            if hasBrain {
                let keys: [URLResourceKey] = [.isDirectoryKey, .isSymbolicLinkKey, .contentModificationDateKey]
                if let items = try? manager.contentsOfDirectory(at: brainURL, includingPropertiesForKeys: keys) {
                    for folder in items {
                        guard !isLink(folder), allowed(folder),
                              let values = try? folder.resourceValues(forKeys: Set(keys)),
                              values.isDirectory == true else { continue }
                        let logURL = folder
                            .appendingPathComponent(".system_generated", isDirectory: true)
                            .appendingPathComponent("logs", isDirectory: true)
                            .appendingPathComponent("transcript.jsonl")
                        guard !isLink(logURL), allowed(logURL), manager.fileExists(atPath: logURL.path) else { continue }
                        guard let attrs = try? manager.attributesOfItem(atPath: logURL.path),
                              attrs[.type] as? FileAttributeType == .typeRegular,
                              let size = (attrs[.size] as? NSNumber)?.uint64Value, size > 0 else { continue }
                        let mod = attrs[.modificationDate] as? Date ?? values.contentModificationDate ?? .distantPast
                        brainByID[folder.lastPathComponent, default: []].append(
                            TranscriptFile(url: logURL, size: size, modified: mod))
                    }
                }
            }
        }
        cachedDBByRoot = cachedDBByRoot.filter { activeDBRoots.contains($0.key) }

        let prior = lastReport?.lastObserved
        let (report, quotaBridge) = readQuota(at: now)
        guard hasAnyDB || hasAnyBrain || hasAnyQuotaFolder || prior != nil else { throw AntigravityLogIssue.missingData }

        let recentIDs = brainByID.map { (id: $0.key, modified: $0.value.map(\.modified).max() ?? .distantPast) }
            .sorted { $0.modified > $1.modified }
        var transcripts: [String: TranscriptSummary] = [:]
        var activeCacheKeys: Set<String> = []
        for entry in recentIDs.prefix(15) {
            for file in brainByID[entry.id] ?? [] {
                try Task.checkCancellation()
                let path = file.url.path
                activeCacheKeys.insert(path)
                let summary: TranscriptSummary
                if let cached = transcriptCache[path], cached.size == file.size, cached.modified == file.modified {
                    summary = cached.summary
                } else if let parsed = readTranscriptMetadata(at: file.url, now: now) {
                    transcriptCache[path] = TranscriptCacheEntry(size: file.size, modified: file.modified, summary: parsed)
                    summary = parsed
                } else {
                    warnings += 1
                    continue
                }
                // Copying a partial mirror updates mtime, not the last event in it.
                if let old = transcripts[entry.id],
                   (old.lastActivityAt ?? .distantPast, old.stepCount) >= (summary.lastActivityAt ?? .distantPast, summary.stepCount) {
                    continue
                }
                transcripts[entry.id] = summary
            }
        }
        transcriptCache = transcriptCache.filter { activeCacheKeys.contains($0.key) }

        let allIDs = Set(rowsByID.keys).union(transcripts.keys)
        var sessions: [AntigravitySessionSnapshot] = []
        for id in allIDs {
            let row = rowsByID[id]
            let transcript = transcripts[id]
            let title: String
            if let rowTitle = row?.title, !rowTitle.isEmpty {
                title = rowTitle
            } else if let workspace = row?.workspaceName, !workspace.isEmpty {
                title = workspace
            } else {
                title = "Antigravity 会话"
            }

            let stepCount = max(row?.stepCount ?? 0, transcript?.stepCount ?? 0)
            let lastActivity = [row?.lastModified, transcript?.lastActivityAt]
                .compactMap { $0 }
                .filter { $0 <= now.addingTimeInterval(30) }
                .max()

            var phase = row?.phase ?? .unknown
            if let transcript {
                if transcript.waitingForApproval {
                    phase = .waitingForApproval
                } else if transcript.waitingForInput && (phase == .running || phase == .unknown) {
                    phase = .waitingForInput
                } else if row == nil {
                    if transcript.stoppedFromTranscript {
                        phase = .stopped
                    } else if transcript.runningFromTranscript {
                        phase = .running
                    } else if !transcript.activities.isEmpty {
                        phase = .completed
                    }
                } else if phase == .completed,
                          let tLast = transcript.lastActivityAt,
                          let dbLast = row?.lastModified,
                          tLast > dbLast.addingTimeInterval(2),
                          transcript.runningFromTranscript {
                    phase = .running
                }
            }

            // Anchor to the most recent plausible user message (resets on every new message sent in this session)
            let startedAt = [transcript?.currentTurnStartedAt, row?.lastUserInputTime]
                .compactMap { $0 }
                .filter { $0.timeIntervalSince1970 >= Self.minimumValidTimestamp && $0 <= now.addingTimeInterval(30) }
                .max()
                ?? (transcript?.activities.first?.timestamp)
                    .flatMap { $0.timeIntervalSince1970 >= Self.minimumValidTimestamp ? $0 : nil }

            sessions.append(AntigravitySessionSnapshot(
                id: String(id.prefix(160)),
                title: String(title.prefix(160)),
                workspaceName: row?.workspaceName,
                stepCount: stepCount,
                startedAt: startedAt,
                lastActivityAt: lastActivity,
                activities: transcript?.activities ?? [],
                phase: phase
            ))
        }

        sessions.sort {
            let leftLive = Self.phasePriority($0.phase(at: now)) >= 3
            let rightLive = Self.phasePriority($1.phase(at: now)) >= 3
            if leftLive != rightLive { return leftLive }
            return ($0.lastActivityAt ?? .distantPast) > ($1.lastActivityAt ?? .distantPast)
        }
        if sessions.count > 30 { sessions = Array(sessions.prefix(30)) }

        var projects: [String: [AntigravityDailyTokenUsage]] = [:]
        let dailyTokenUsage = try scanAllTranscriptDailyTokens(brainByID: brainByID, projects: &projects, rows: rowsByID)

        return AntigravityMonitorSnapshot(
            sessions: sessions,
            scannedAt: now,
            warnings: warnings,
            quotaBridge: quotaBridge,
            projectUsage: projects,
            dailyTokenUsage: dailyTokenUsage,
            accountQuota: report.account,
            quotaReport: report
        )
    }

    private func scanAllTranscriptDailyTokens(
        brainByID: [String: [TranscriptFile]],
        projects: inout [String: [AntigravityDailyTokenUsage]], rows: [String: DBRow]
    ) throws -> [AntigravityDailyTokenUsage] {
        let cal = DateCodec.gregorianCalendar(.current)
        func usage(_ day: String, _ acc: DailyTokenAccum) -> AntigravityDailyTokenUsage {
            let total = acc.inputTokens + acc.cacheReadTokens + acc.outputTokens
            return AntigravityDailyTokenUsage(
                date: day,
                model: acc.model,
                inputTokens: acc.inputTokens,
                outputTokens: acc.outputTokens,
                cacheReadTokens: acc.cacheReadTokens,
                totalTokens: total,
                requests: acc.requests,
                lastActivityAt: acc.lastActivityAt
            )
        }
        var combined: [String: DailyTokenAccum] = [:]
        var activeKeys: Set<String> = []

        for (id, candidates) in brainByID {
            try Task.checkCancellation()
            let files = candidates.filter { $0.size <= maxTranscriptTokenScanBytes }
            guard !files.isEmpty else { continue }
            activeKeys.insert(id)
            let perDay: [UsageKey: DailyTokenAccum]
            if let cached = tokenUsageCache[id], cached.files == files {
                perDay = cached.perDay
            } else {
                var parsed: [UsageKey: DailyTokenAccum] = [:]
                var seen: [ResponseKey: Int] = [:]
                for file in files {
                    try Task.checkCancellation()
                    // Merge as multisets: a repeated response inside one log still counts.
                    // Keep only per-day totals in the cache, never the event keys.
                    var occurrences: [ResponseKey: Int] = [:]
                    parseTranscriptDailyTokens(at: file.url, fallbackDate: file.modified, calendar: cal,
                                               perDay: &parsed, include: files.count == 1 ? nil : { key in
                        occurrences[key, default: 0] += 1
                        return occurrences[key, default: 0] > seen[key, default: 0]
                    })
                    seen.merge(occurrences, uniquingKeysWith: max)
                }
                tokenUsageCache[id] = TokenUsageCacheEntry(files: files, perDay: parsed)
                perDay = parsed
            }
            for (key, bucket) in perDay {
                let day = key.day
                let path = rows[id]?.workspacePath ?? ""
                projects[path, default: []].append(usage(day, bucket))
                var acc = combined[day] ?? DailyTokenAccum()
                acc.inputTokens += bucket.inputTokens
                acc.outputTokens += bucket.outputTokens
                acc.cacheReadTokens += bucket.cacheReadTokens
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

    private func parseTranscriptDailyTokens(
        at url: URL,
        fallbackDate: Date,
        calendar: Calendar,
        perDay: inout [UsageKey: DailyTokenAccum],
        include: ((ResponseKey) -> Bool)?
    ) {
        guard let handle = try? FileHandle(forReadingFrom: url) else { return }
        defer { try? handle.close() }

        let plannerMarker = Data("PLANNER_RESPONSE".utf8)
        let tokensMarker = Data("_tokens".utf8)
        var buffer = Data()
        let chunkSize = 262_144

        func processLine(_ segment: Data) {
            guard !segment.isEmpty,
                  segment.range(of: plannerMarker) != nil,
                  segment.range(of: tokensMarker) != nil,
                  let obj = try? JSONSerialization.jsonObject(with: segment) as? [String: Any],
                  (obj["type"] as? String) == "PLANNER_RESPONSE" else {
                return
            }
            let input = Self.nonNegativeInt64(obj["input_tokens"])
            let output = Self.nonNegativeInt64(obj["output_tokens"])
            let cacheRead = Self.nonNegativeInt64(obj["cache_read_tokens"])
            guard input > 0 || output > 0 || cacheRead > 0 else { return }

            let eventTime = (obj["created_at"] as? String).flatMap(Self.parseTimestamp)
            let model = (obj["model"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines)
            if let include, !include(ResponseKey(time: eventTime, step: obj["step_index"] as? Int,
                                                 model: model, input: input, output: output, cacheRead: cacheRead)) {
                return
            }
            let stamp = eventTime ?? fallbackDate
            let day = DateCodec.day(stamp, calendar: calendar)

            let key = UsageKey(day: day, model: model)
            var acc = perDay[key] ?? DailyTokenAccum()
            acc.inputTokens += input
            acc.outputTokens += output
            acc.cacheReadTokens += cacheRead
            acc.requests += 1
            if acc.lastActivityAt == nil || stamp >= acc.lastActivityAt! {
                acc.lastActivityAt = stamp
                if let model, !model.isEmpty { acc.model = model }
            }
            perDay[key] = acc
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
            if buffer.count > 8 * 1024 * 1024 {
                // Guard against pathological single-line blobs without newlines
                buffer.removeAll(keepingCapacity: false)
            }
        }
        if !buffer.isEmpty {
            processLine(buffer)
        }
    }

    private static func nonNegativeInt64(_ raw: Any?) -> Int64 {
        if let v = raw as? Int64 { return max(0, v) }
        if let v = raw as? Int { return max(0, Int64(v)) }
        if let v = raw as? NSNumber, CFGetTypeID(v) != CFBooleanGetTypeID() {
            let d = v.doubleValue
            if d.isFinite && d > 0 && d < Double(Int64.max) { return Int64(d.rounded()) }
        }
        return 0
    }

    private struct SidecarFailure: Decodable {
        let schemaVersion: Int
        let attemptedAt: Date
        let reason: AntigravityQuotaReport.Issue
    }

    private typealias QuotaIssue = AntigravityQuotaReport.Issue

    /// An unreadable file and an unchanged successful file are different observations.
    /// Re-read the tiny account payload even when atomic replacements retain size and mtime.
    private func readQuota(at now: Date) -> (AntigravityQuotaReport, AntigravityQuotaBridgeSnapshot?) {
        // A failure sidecar describes only the account file beside it. A CLI
        // transcript bridge can still supply the active model for a desktop account.
        var sources: [(account: Result<AntigravityAccountQuotaSnapshot, QuotaIssue>,
                       status: Result<SidecarFailure, QuotaIssue>,
                       bridge: Result<AntigravityQuotaBridgeSnapshot, QuotaIssue>)] = []
        for qDir in extraQuotaDirectories {
            let directAccount = qDir.appendingPathComponent("antigravity-account-quota.json")
            let directStatus = qDir.appendingPathComponent("antigravity-account-quota-status.json")
            sources.append((readPluginFile(at: directAccount, in: qDir),
                            readPluginFile(at: directStatus, in: qDir),
                            .failure(.missing)))
        }
        for base in roots {
            let dir = pluginDirectory(in: base)
            sources.append((readPluginFile(at: accountQuotaFile(in: base), in: dir),
                            readPluginFile(at: statusFile(in: base), in: dir),
                            readPluginFile(at: bridgeFile(in: base), in: dir)))
        }
        let usage = sources.compactMap { try? $0.bridge.get() }
            .filter { $0.schemaVersion == 1 && ($0.updatedAt ?? .distantPast) <= now }
            .max { ($0.updatedAt ?? .distantPast) < ($1.updatedAt ?? .distantPast) }
        var best: (rank: Int, time: Date, report: AntigravityQuotaReport)?
        for source in sources {
            let raw = try? source.account.get()
            let localBridge = try? source.bridge.get()
            var issue: QuotaIssue?
            if case .failure(let problem) = source.account {
                if problem == .missing && lastReport?.official != true {
                    if case .failure(let bridgeProblem) = source.bridge { issue = bridgeProblem }
                    if let localBridge, localBridge.schemaVersion != 1 { issue = .incompatible }
                } else { issue = problem }
            }
            if case .success(let failure) = source.status {
                if failure.schemaVersion != 1 { issue = .incompatible }
                else if failure.attemptedAt > now { issue = .future }
                else if failure.attemptedAt >= (raw?.updatedAt ?? .distantPast) { issue = failure.reason }
            } else if case .failure(let fault) = source.status, fault != .missing {
                issue = fault
            }
            // Preserve the official-source rule and evaluate freshness before ranking.
            let bridge = raw != nil || lastReport?.official == true ? usage : localBridge
            let candidate = AntigravityQuotaReport(account: raw, bridge: bridge, previous: lastReport, issue: issue, now: now)
            let current = candidate.pools.contains { $0.fiveHour.current != nil || $0.weekly.current != nil }
            let rank = raw != nil ? (current ? 4 : 3) : (current ? 2 : (issue == .missing ? 0 : 1))
            let time = raw?.updatedAt ?? localBridge?.updatedAt ?? .distantPast
            if let best, (best.rank, best.time) >= (rank, time) { continue }
            best = (rank, time, candidate)
        }
        let report = best?.report ?? AntigravityQuotaReport(account: nil, bridge: nil, issue: .missing, now: now)
        lastReport = report
        // Keep the legacy session rollup, but never feed history into an active quota.
        let requested = report.activeFamily
        // Only the legacy account-only projection defaults to the Gemini display.
        // A stale or ambiguous session bridge cannot receive another group's quota.
        let display: AntigravityQuotaReport.Family? = usage == nil ? .gemini : requested
        let pool = report.pools.first { $0.family == display }
        let five = pool?.fiveHour.current?.window
        let week = pool?.weekly.current?.window
        guard usage != nil || five != nil || week != nil else { return (report, nil) }
        let combined = AntigravityQuotaBridgeSnapshot(
            pluginVersion: usage?.pluginVersion,
            source: report.official ? "plugin+official-quota" : (usage?.source ?? "plugin-transcripts"),
            updatedAt: usage?.updatedAt,
            hookEvent: usage?.hookEvent,
            activeModel: usage?.activeModel,
            poolName: requested?.rawValue,
            fiveHour: five,
            weekly: week,
            currentSession: usage?.currentSession,
            window5hUsage: usage?.window5hUsage,
            todayUsage: usage?.todayUsage,
            window7dUsage: usage?.window7dUsage,
            dailyUsage: usage?.dailyUsage
        )
        return (report, combined)
    }

    private func readPluginFile<Value: Decodable>(at url: URL, in pDir: URL) -> Result<Value, QuotaIssue> {
        guard !isLink(url), !isLink(pDir), allowed(url) else { return .failure(.unreadable) }
        do {
            let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
            guard attrs[.type] as? FileAttributeType == .typeRegular,
                  let size = (attrs[.size] as? NSNumber)?.uint64Value,
                  size <= maxBridgeSize else { return .failure(.invalid) }
            guard size > 0 else { return .failure(.empty) }
            let data = try Data(contentsOf: url)
            guard data.count <= maxBridgeSize else { return .failure(.invalid) }
            let decoder = JSONDecoder()
            decoder.dateDecodingStrategy = .custom { decoder in
                let container = try decoder.singleValueContainer()
                let raw = try container.decode(String.self)
                if let date = Self.parseTimestamp(raw) { return date }
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "Invalid quota timestamp")
            }
            return .success(try decoder.decode(Value.self, from: data))
        } catch is DecodingError {
            return .failure(.invalid)
        } catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
            return .failure(.missing)
        } catch {
            return .failure(.unreadable)
        }
    }

    private func allowed(_ url: URL) -> Bool {
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        return roots.contains { base in
            path == base.path || path.hasPrefix(base.path + "/")
        } || extraQuotaDirectories.contains { base in
            path == base.path || path.hasPrefix(base.path + "/")
        }
    }

    private func isLink(_ url: URL) -> Bool {
        (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true
    }

    private func readDatabaseCached(at dbURL: URL) throws -> [DBRow] {
        let manager = FileManager.default
        let dbAttrs = try manager.attributesOfItem(atPath: dbURL.path)
        let dbSize = (dbAttrs[.size] as? NSNumber)?.uint64Value ?? 0
        let dbMod = dbAttrs[.modificationDate] as? Date
        let walURL = URL(fileURLWithPath: dbURL.path + "-wal")
        var walSize: UInt64 = 0
        var walMod: Date?
        if manager.fileExists(atPath: walURL.path), !isLink(walURL), allowed(walURL),
           let walAttrs = try? manager.attributesOfItem(atPath: walURL.path) {
            walSize = (walAttrs[.size] as? NSNumber)?.uint64Value ?? 0
            walMod = walAttrs[.modificationDate] as? Date
        }
        let fingerprint = DBFingerprint(dbSize: dbSize, dbMod: dbMod, walSize: walSize, walMod: walMod)
        if let cached = cachedDBByRoot[dbURL.path], cached.fingerprint == fingerprint {
            return cached.rows
        }
        let rows = try readDatabase(at: dbURL)
        cachedDBByRoot[dbURL.path] = (fingerprint, rows)
        return rows
    }

    private func readDatabase(at dbURL: URL) throws -> [DBRow] {
        let manager = FileManager.default
        let attrs = try manager.attributesOfItem(atPath: dbURL.path)
        let dbSize = (attrs[.size] as? NSNumber)?.uint64Value ?? 0
        guard dbSize > 0, dbSize <= maxDBSize else { return [] }

        let tempDir = FileManager.default.temporaryDirectory
            .appendingPathComponent("fill-agy-snap-\(UUID().uuidString)", isDirectory: true)
        try manager.createDirectory(at: tempDir, withIntermediateDirectories: true)
        defer { try? manager.removeItem(at: tempDir) }

        let copiedDB = tempDir.appendingPathComponent("summaries.db")
        try manager.copyItem(at: dbURL, to: copiedDB)

        let walURL = URL(fileURLWithPath: dbURL.path + "-wal")
        if manager.fileExists(atPath: walURL.path), !isLink(walURL), allowed(walURL) {
            let walSize = ((try? manager.attributesOfItem(atPath: walURL.path)[.size]) as? NSNumber)?.uint64Value ?? 0
            if walSize > 0, walSize <= maxDBSize {
                try? manager.copyItem(at: walURL, to: URL(fileURLWithPath: copiedDB.path + "-wal"))
            }
        }

        var db: OpaquePointer?
        // Open ONLY the disposable temp copy read-write so SQLite can cleanly replay WAL and create its temporary -shm index.
        let flags = SQLITE_OPEN_READWRITE | SQLITE_OPEN_NOMUTEX
        guard sqlite3_open_v2(copiedDB.path, &db, flags, nil) == SQLITE_OK, let db else {
            if let db { sqlite3_close(db) }
            return []
        }
        defer { sqlite3_close(db) }

        let extendedSQL = """
        SELECT conversation_id, title, step_count, last_modified_time, workspace_uris, status, not_fully_idle, killed, last_user_input_time
        FROM conversation_summaries
        ORDER BY last_modified_time DESC
        LIMIT 30
        """
        let baseSQL = """
        SELECT conversation_id, title, step_count, last_modified_time, workspace_uris, status, not_fully_idle, killed
        FROM conversation_summaries
        ORDER BY last_modified_time DESC
        LIMIT 30
        """
        var stmt: OpaquePointer?
        var hasUserInputCol = false
        if sqlite3_prepare_v2(db, extendedSQL, -1, &stmt, nil) == SQLITE_OK {
            hasUserInputCol = true
        } else {
            guard sqlite3_prepare_v2(db, baseSQL, -1, &stmt, nil) == SQLITE_OK else { return [] }
        }
        guard let stmt else { return [] }
        defer { sqlite3_finalize(stmt) }

        var rows: [DBRow] = []
        while sqlite3_step(stmt) == SQLITE_ROW {
            let id = columnString(stmt, 0)
            guard !id.isEmpty else { continue }
            let title = columnString(stmt, 1).trimmingCharacters(in: .whitespacesAndNewlines)
            let stepCount = Int(sqlite3_column_int(stmt, 2))
            let modifiedText = columnString(stmt, 3)
            let workspaceURIs = columnString(stmt, 4)
            let status = columnString(stmt, 5)
            let notFullyIdle = sqlite3_column_int(stmt, 6) != 0
            let killed = sqlite3_column_int(stmt, 7) != 0
            let userInputText = hasUserInputCol ? columnString(stmt, 8) : ""

            rows.append(DBRow(
                id: String(id.prefix(160)),
                title: String(title.prefix(160)),
                stepCount: max(0, stepCount),
                lastModified: Self.parseTimestamp(modifiedText),
                lastUserInputTime: Self.parseTimestamp(userInputText),
                workspacePath: Self.singleWorkspacePath(workspaceURIs),
                workspaceName: Self.extractWorkspaceName(workspaceURIs),
                phase: Self.classifyDBStatus(status: status, notFullyIdle: notFullyIdle, killed: killed)
            ))
        }
        return rows
    }

    private func columnString(_ stmt: OpaquePointer, _ index: Int32) -> String {
        guard let cString = sqlite3_column_text(stmt, index) else { return "" }
        return String(cString: cString)
    }

    private func readTranscriptMetadata(at url: URL, now: Date) -> TranscriptSummary? {
        guard let attrs = try? FileManager.default.attributesOfItem(atPath: url.path),
              let size = (attrs[.size] as? NSNumber)?.uint64Value,
              let handle = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? handle.close() }

        let offset = size > tailBytes ? size - tailBytes : 0
        try? handle.seek(toOffset: offset)
        guard let data = try? handle.readToEnd() else { return nil }

        var lines = data.split(separator: 10)
        if offset > 0, !lines.isEmpty { lines.removeFirst() }

        var summary = TranscriptSummary()
        var lastSource: String?
        var lastType: String?
        var lastStatus: String?
        var lastToolName: String?

        for segment in lines {
            guard segment.count <= maxLineBytes,
                  let obj = try? JSONSerialization.jsonObject(with: Data(segment)) as? [String: Any] else { continue }
            let source = obj["source"] as? String
            let type = obj["type"] as? String
            let status = obj["status"] as? String
            if let stepIndex = obj["step_index"] as? Int {
                summary.stepCount = max(summary.stepCount, stepIndex + 1)
            }
            let stamp = (obj["created_at"] as? String).flatMap(Self.parseTimestamp)
            if let stamp, stamp <= now.addingTimeInterval(30) {
                if summary.lastActivityAt == nil || stamp > summary.lastActivityAt! {
                    summary.lastActivityAt = stamp
                }
            }

            let rawCalls = (obj["tool_calls"] as? [[String: Any]]) ?? []
            let toolNames: [String] = rawCalls.compactMap { $0["name"] as? String }
            if let stamp {
                if type == "USER_INPUT" {
                    if stamp <= now.addingTimeInterval(30) {
                        summary.currentTurnStartedAt = stamp
                    }
                    appendActivity(.started, at: stamp, module: "Antigravity · 新指令", detail: "已接收任务并开始分析", to: &summary.activities)
                } else if !rawCalls.isEmpty {
                    for call in rawCalls {
                        let described = Self.describeToolCall(call)
                        appendActivity(described.kind, at: stamp, module: described.module, detail: described.detail, to: &summary.activities)
                    }
                } else if type == "PLANNER_RESPONSE" {
                    appendActivity(.message, at: stamp, module: "Antigravity · 模型规划", detail: "正在分析思路并生成回复", to: &summary.activities)
                } else if type == "GENERIC" && source == "MODEL" {
                    appendActivity(.tool, at: stamp, module: "Antigravity · 工具执行", detail: "正在处理工具结果", to: &summary.activities)
                }
            }

            lastSource = source
            lastType = type
            lastStatus = status
            lastToolName = toolNames.last
        }

        if let lastStatus {
            let upper = lastStatus.uppercased()
            if upper.contains("WAIT") {
                summary.waitingForInput = true
            } else if upper.contains("RUN") || upper.contains("PROGRESS") || upper.contains("PENDING") {
                summary.runningFromTranscript = true
            } else if upper.contains("ERROR") || upper.contains("CANCEL") || upper.contains("ABORT") {
                summary.stoppedFromTranscript = true
            }
        }
        if lastType == "PLANNER_RESPONSE", let tool = lastToolName {
            if tool == "ask_question" {
                summary.waitingForInput = true
            } else {
                summary.runningFromTranscript = true
            }
        } else if lastType == "USER_INPUT" {
            summary.runningFromTranscript = true
        } else if lastSource == "MODEL", lastType == "GENERIC" {
            if let last = summary.lastActivityAt, now.timeIntervalSince(last) <= 25 {
                summary.runningFromTranscript = true
            }
        }

        return summary
    }

    private func appendActivity(_ kind: CodexActivity.Kind, at date: Date, module: String? = nil, detail: String? = nil, to list: inout [CodexActivity]) {
        let item = CodexActivity(timestamp: date, kind: kind, module: module, detail: detail)
        if !list.contains(item) { list.append(item) }
        list.sort { $0.timestamp < $1.timestamp }
        if list.count > 8 { list.removeFirst(list.count - 8) }
    }

    private static func unquoteString(_ raw: Any?) -> String? {
        guard let str = raw as? String else { return nil }
        let trimmed = str.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        if trimmed.hasPrefix("\""), trimmed.hasSuffix("\""),
           let data = trimmed.data(using: .utf8),
           let decoded = try? JSONSerialization.jsonObject(with: data) as? String {
            return decoded.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return trimmed
    }

    private static func parseJSONMap(_ raw: Any?) -> [String: Any]? {
        if let dict = raw as? [String: Any] { return dict }
        if let str = raw as? String, let data = str.data(using: .utf8),
           let dict = try? JSONSerialization.jsonObject(with: data) as? [String: Any] {
            return dict
        }
        return nil
    }

    private static func describeToolCall(_ call: [String: Any]) -> (kind: CodexActivity.Kind, module: String, detail: String) {
        let rawName = (call["name"] as? String) ?? "tool"
        let name = String(rawName.prefix(80))
        let args = parseJSONMap(call["arguments"]) ?? parseJSONMap(call["args"]) ?? [:]
        let kind = activityKind(forTool: name)

        switch name {
        case "call_mcp_tool":
            let server = unquoteString(args["ServerName"]) ?? "MCP"
            let tool = unquoteString(args["ToolName"]) ?? "工具"
            let nested = parseJSONMap(args["Arguments"])
            var targetDetail = "正在调用 \(tool)"
            var effectiveKind: CodexActivity.Kind = .tool
            if tool == "apply_edits" {
                effectiveKind = .fileChange
                let edits = nested?["edits"] as? [[String: Any]] ?? []
                let files = edits.compactMap { ($0["path"] as? String).map { URL(fileURLWithPath: $0).lastPathComponent } }
                if !files.isEmpty {
                    let preview = files.prefix(2).joined(separator: "、")
                    targetDetail = files.count > 2 ? "批量修改 \(preview) 等 \(files.count) 个文件" : "修改 \(preview)"
                }
            } else if tool == "batch_search" {
                effectiveKind = .fileLookup
                targetDetail = "并发检索工作区代码与符号"
            } else if tool == "read_slices" {
                effectiveKind = .fileLookup
                targetDetail = "批量读取源码结构大纲"
            } else if tool == "run_checks" {
                effectiveKind = .command
                targetDetail = "并发执行校验与测试命令"
            }
            return (effectiveKind, "MCP · \(server)", String(targetDetail.prefix(90)))

        case "run_command":
            if let summary = unquoteString(args["toolSummary"]), !summary.isEmpty {
                return (.command, "终端 · run_command", String(summary.prefix(90)))
            }
            return (.command, "终端 · run_command", "正在执行终端命令")

        case "read_file":
            if let path = unquoteString(args["Path"]), !path.isEmpty {
                let file = URL(fileURLWithPath: path).lastPathComponent
                return (.fileLookup, "文件读取 · read_file", "正在读取 \(file)")
            }
            return (.fileLookup, "文件读取 · read_file", "正在读取工作区文件")

        case "edit_file":
            if let path = unquoteString(args["Path"]), !path.isEmpty {
                let file = URL(fileURLWithPath: path).lastPathComponent
                return (.fileChange, "代码编辑 · edit_file", "正在修改 \(file)")
            }
            return (.fileChange, "代码编辑 · edit_file", "正在修改文件")

        case "write_file":
            if let path = unquoteString(args["Path"]), !path.isEmpty {
                let file = URL(fileURLWithPath: path).lastPathComponent
                return (.fileChange, "写入文件 · write_file", "正在写入 \(file)")
            }
            return (.fileChange, "写入文件 · write_file", "正在创建或写入文件")

        case "search_web":
            if let query = unquoteString(args["query"]), !query.isEmpty {
                return (.webSearch, "联网搜索 · search_web", "检索：\(String(query.prefix(48)))")
            }
            return (.webSearch, "联网搜索 · search_web", "正在检索网络资料")

        case "invoke_subagent":
            let role = unquoteString(args["Role"]) ?? "子任务"
            let typeName = unquoteString(args["TypeName"]) ?? "subagent"
            return (.collaboration, "子智能体 · \(typeName)", "委派执行：\(String(role.prefix(60)))")

        case "ask_question":
            return (.tool, "交互确认 · ask_question", "等待你确认或选择方案")

        case "manage_task":
            let action = unquoteString(args["Action"]) ?? "status"
            return (.tool, "后台任务 · manage_task", "正在管理后台任务 (\(action))")

        default:
            return (kind, "Antigravity · \(name)", "正在调用 \(name)")
        }
    }

    public static func classifyDBStatus(status: String, notFullyIdle: Bool, killed: Bool) -> CodexTaskPhase {
        let upper = status.uppercased()
        if killed || upper.contains("CANCEL") || upper.contains("ABORT") || upper.contains("ERROR") {
            return .stopped
        }
        if upper.contains("APPROVAL") || upper.contains("PERMISSION") {
            return .waitingForApproval
        }
        if upper.contains("WAIT") || upper.contains("INPUT") || upper.contains("QUESTION") {
            return .waitingForInput
        }
        if upper.contains("RUNNING") || notFullyIdle {
            return .running
        }
        if upper.contains("IDLE") || upper.contains("COMPLETE") || upper.contains("DONE") {
            return .completed
        }
        return .unknown
    }

    public static func activityKind(forTool name: String) -> CodexActivity.Kind {
        let lower = name.lowercased()
        if lower.contains("command") || lower.contains("shell") || lower.contains("terminal") {
            return .command
        }
        if lower.contains("edit") || lower.contains("write") || lower.contains("patch") {
            return .fileChange
        }
        return .tool
    }

    static func singleWorkspacePath(_ raw: String) -> String? {
        guard let uris = try? JSONDecoder().decode([String].self, from: Data(raw.utf8)),
              uris.count == 1, let first = uris.first else { return nil }
        if first.hasPrefix("/") { return URL(fileURLWithPath: first, isDirectory: true).path }
        guard let url = URL(string: first), url.isFileURL, url.host?.isEmpty != false,
              url.path.hasPrefix("/") else { return nil }
        return url.path
    }

    public static func extractWorkspaceName(_ raw: String) -> String? {
        guard let data = raw.data(using: .utf8),
              let uris = try? JSONSerialization.jsonObject(with: data) as? [String],
              let first = uris.first, !first.isEmpty else { return nil }
        let url = URL(string: first) ?? URL(fileURLWithPath: first)
        let name = url.lastPathComponent.removingPercentEncoding ?? url.lastPathComponent
        return name.isEmpty ? nil : String(name.prefix(120))
    }

    /// Reject Go zero values (`0001-01-01T00:00:00Z`), Unix epoch `0`, and corrupted pre-2000 timestamps.
    private static let minimumValidTimestamp: TimeInterval = 946_684_800 // 2000-01-01T00:00:00Z

    public static func parseTimestamp(_ raw: String) -> Date? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let parsed: Date? = {
            if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(trimmed) {
                return date
            }
            if let date = try? Date.ISO8601FormatStyle().parse(trimmed) {
                return date
            }
            let normalized = trimmed.replacingOccurrences(of: " ", with: "T")
            if let date = try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(normalized) {
                return date
            }
            if let date = try? Date.ISO8601FormatStyle().parse(normalized) {
                return date
            }
            return nil
        }()
        guard let date = parsed,
              date.timeIntervalSince1970.isFinite,
              date.timeIntervalSince1970 >= minimumValidTimestamp else {
            return nil
        }
        return date
    }
}

/// Combined live progress projection across Antigravity, Codex, and Claude Code for UI and local Dynamic Island.
public struct DevLiveProgressSnapshot: Equatable, Sendable {
    public let statusSummary: CodexStatusSummary
    public let activeSources: [DevTaskSource]
    public let codexActiveCount: Int
    public let antigravityActiveCount: Int
    public let claudeCodeActiveCount: Int
    public let geminiCLIActiveCount: Int
    public let cursorActiveCount: Int
    private let thirdPartyActiveCount: Int
    public let activeTaskState: CodexStatusSummary.ActiveTaskState?
    public let latestActivityKind: CodexActivity.Kind?
    public let latestActivityModule: String?
    public let latestActivityDetail: String?
    public let lastActivityAt: Date?

    public var totalActiveCount: Int {
        codexActiveCount + antigravityActiveCount + claudeCodeActiveCount + geminiCLIActiveCount + cursorActiveCount + thirdPartyActiveCount
    }
    public var isActive: Bool { activeTaskState != nil }

    public var sourceHeadline: String {
        if activeSources.isEmpty { return "开发任务" }
        return activeSources.map(\.displayName).joined(separator: " · ")
    }

    public var activityStepLabel: String {
        if let active = activeTaskState {
            switch active.phase {
            case .waitingForApproval: return "等待你确认授权"
            case .waitingForInput: return "等待你回复"
            case .running:
                switch latestActivityKind {
                case .command: return "正在执行命令"
                case .fileChange: return "正在修改文件"
                case .tool: return "正在调用工具"
                case .thinking: return "正在分析推理"
                case .message: return "正在生成回复"
                case .compaction: return "正在整理上下文"
                case .started, .completed, .stopped, .none: return active.description
                default: return latestActivityDetail ?? latestActivityKind?.capsuleLabel ?? active.description
                }
            }
        }
        return statusSummary.taskDescription
    }

    public static func make(
        codexSnapshot: CodexMonitorSnapshot?,
        codexConnected: Bool,
        antigravitySnapshot: AntigravityMonitorSnapshot?,
        antigravityConnected: Bool,
        claudeCodeSnapshot: ClaudeCodeMonitorSnapshot? = nil,
        claudeCodeConnected: Bool = false,
        geminiCLISnapshot: ExternalAgentMonitorSnapshot? = nil,
        geminiCLIConnected: Bool = false,
        cursorSnapshot: ExternalAgentMonitorSnapshot? = nil,
        cursorConnected: Bool = false,
        thirdPartySessions: [ExternalAgentSessionSnapshot] = [],
        accountUsage: SharedUsageSummary = .init(),
        now: Date
    ) -> DevLiveProgressSnapshot {
        let codexSessions = (codexConnected ? codexSnapshot?.sessions ?? [] : [])
            .filter { ($0.lastActivityAt ?? .distantPast) <= now.addingTimeInterval(30) }
        let codexActive = codexSessions.filter {
            [.running, .waitingForApproval, .waitingForInput].contains($0.phase(at: now))
        }

        let agySessions = (antigravityConnected ? antigravitySnapshot?.sessions ?? [] : [])
            .filter { ($0.lastActivityAt ?? .distantPast) <= now.addingTimeInterval(30) }
        let agyActive = agySessions.filter {
            [.running, .waitingForApproval, .waitingForInput].contains($0.phase(at: now))
        }

        let claudeSessions = (claudeCodeConnected ? claudeCodeSnapshot?.sessions ?? [] : [])
            .filter { ($0.lastActivityAt ?? .distantPast) <= now.addingTimeInterval(30) }
        let claudeActive = claudeSessions.filter {
            [.running, .waitingForApproval, .waitingForInput].contains($0.phase(at: now))
        }

        let geminiSessions = (geminiCLIConnected ? geminiCLISnapshot?.sessions ?? [] : [])
            .filter { ($0.lastActivityAt ?? .distantPast) <= now.addingTimeInterval(30) }
        let geminiActive = geminiSessions.filter {
            [.running, .waitingForApproval, .waitingForInput].contains($0.phase(at: now))
        }

        let cursorSessions = (cursorConnected ? cursorSnapshot?.sessions ?? [] : [])
            .filter { ($0.lastActivityAt ?? .distantPast) <= now.addingTimeInterval(30) }
        let cursorActive = cursorSessions.filter {
            [.running, .waitingForApproval, .waitingForInput].contains($0.phase(at: now))
        }
        let thirdPartyActive = thirdPartySessions.filter {
            ($0.lastActivityAt ?? .distantPast) <= now.addingTimeInterval(30) &&
                [.running, .waitingForApproval, .waitingForInput].contains($0.phase(at: now))
        }

        var sources: [DevTaskSource] = []
        if !agyActive.isEmpty { sources.append(.antigravity) }
        if !codexActive.isEmpty { sources.append(.codex) }
        if !claudeActive.isEmpty { sources.append(.claudeCode) }
        if !geminiActive.isEmpty { sources.append(.geminiCLI) }
        if !cursorActive.isEmpty { sources.append(.cursor) }
        var thirdPartySources = Set<DevTaskSource>()
        for session in thirdPartyActive where thirdPartySources.insert(session.source).inserted {
            sources.append(session.source)
        }

        let codexLatestActivity = codexActive.compactMap { $0.activities.last }.max { $0.timestamp < $1.timestamp }
        let agyLatestActivity = agyActive.compactMap { $0.activities.last }.max { $0.timestamp < $1.timestamp }
        let claudeLatestActivity = claudeActive.compactMap { $0.activities.last }.max { $0.timestamp < $1.timestamp }
        let geminiLatestActivity = geminiActive.compactMap { $0.activities.last }.max { $0.timestamp < $1.timestamp }
        let cursorLatestActivity = cursorActive.compactMap { $0.activities.last }.max { $0.timestamp < $1.timestamp }
        let thirdPartyLatestActivity = thirdPartyActive.compactMap { $0.activities.last }.max { $0.timestamp < $1.timestamp }
        let latestActivity = [codexLatestActivity, agyLatestActivity, claudeLatestActivity, geminiLatestActivity, cursorLatestActivity, thirdPartyLatestActivity]
            .compactMap { $0 }
            .max { $0.timestamp < $1.timestamp }
        let lastAt = (
            codexActive.compactMap(\.lastActivityAt)
            + agyActive.compactMap(\.lastActivityAt)
            + claudeActive.compactMap(\.lastActivityAt)
            + geminiActive.compactMap(\.lastActivityAt)
            + cursorActive.compactMap(\.lastActivityAt)
            + thirdPartyActive.compactMap(\.lastActivityAt)
        ).max()

        let summary = CodexStatusSummary.make(
            snapshot: codexSnapshot,
            connected: codexConnected,
            accountUsage: accountUsage,
            antigravitySnapshot: antigravitySnapshot,
            antigravityConnected: antigravityConnected,
            claudeCodeSnapshot: claudeCodeSnapshot,
            claudeCodeConnected: claudeCodeConnected,
            geminiCLISnapshot: geminiCLISnapshot,
            geminiCLIConnected: geminiCLIConnected,
            cursorSnapshot: cursorSnapshot,
            cursorConnected: cursorConnected,
            now: now
        )
        let activeTaskState: CodexStatusSummary.ActiveTaskState?
        if thirdPartyActive.isEmpty {
            activeTaskState = summary.activeTaskState
        } else {
            let builtIn = summary.activeTaskState
            let phases = thirdPartyActive.map { $0.phase(at: now) }
            let phase: CodexStatusSummary.ActiveTaskState.Phase
            if builtIn?.phase == .waitingForApproval || phases.contains(.waitingForApproval) {
                phase = .waitingForApproval
            } else if builtIn?.phase == .waitingForInput || phases.contains(.waitingForInput) {
                phase = .waitingForInput
            } else {
                phase = .running
            }
            activeTaskState = .init(phase: phase, taskCount: (builtIn?.taskCount ?? 0) + thirdPartyActive.count)
        }

        return DevLiveProgressSnapshot(
            statusSummary: summary,
            activeSources: sources,
            codexActiveCount: codexActive.count,
            antigravityActiveCount: agyActive.count,
            claudeCodeActiveCount: claudeActive.count,
            geminiCLIActiveCount: geminiActive.count,
            cursorActiveCount: cursorActive.count,
            thirdPartyActiveCount: thirdPartyActive.count,
            activeTaskState: activeTaskState,
            latestActivityKind: latestActivity?.kind,
            latestActivityModule: latestActivity?.module,
            latestActivityDetail: latestActivity?.detail,
            lastActivityAt: lastAt ?? latestActivity?.timestamp
        )
    }
}
