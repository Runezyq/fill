import Foundation

/// Privacy-safe, machine- and agent-readable quota reset & live progress snapshot for Personal Agents
/// (Muse, Dots, Grok Bot), Apple Shortcuts (App Intents), Things 3, and Calendar/Reminders.
/// Contains zero emails, zero absolute local paths, zero raw prompts, and zero credentials.
public struct QuotaResetEntry: Codable, Equatable, Sendable, Identifiable {
    public enum Status: String, Codable, Sendable {
        case ok
        case tight
        case critical
        case exhausted
        case pendingRefresh = "pending_refresh"
    }

    public let id: String
    public let agent: String
    public let pool: String
    public let window: String
    public let remainingPercent: Double?
    public let status: Status
    public let resetsAt: Date?
    public let countdownSeconds: Int?

    public init(
        id: String,
        agent: String,
        pool: String,
        window: String,
        remainingPercent: Double?,
        resetsAt: Date?,
        now: Date = Date()
    ) {
        self.id = id
        self.agent = agent
        self.pool = pool
        self.window = window
        self.remainingPercent = remainingPercent
        self.resetsAt = resetsAt
        if let resetsAt, resetsAt > now {
            self.countdownSeconds = max(0, Int(resetsAt.timeIntervalSince(now).rounded()))
        } else {
            self.countdownSeconds = nil
        }
        if let pct = remainingPercent, pct.isFinite {
            if pct <= 0.5 {
                self.status = .exhausted
            } else if pct < 15 {
                self.status = .critical
            } else if pct < 40 {
                self.status = .tight
            } else {
                self.status = .ok
            }
        } else {
            self.status = .pendingRefresh
        }
    }

    public var hasFutureReset: Bool {
        guard let resetsAt else { return false }
        return resetsAt > Date(timeIntervalSince1970: 0) && (countdownSeconds ?? 0) > 0
    }

    public var displayTitle: String {
        pool.isEmpty || pool == "Default"
            ? "\(agent) \(window) 额度重置"
            : "\(agent) \(pool) \(window) 额度重置"
    }
}

public struct LiveAgentProgressEntry: Codable, Equatable, Sendable, Identifiable {
    public enum State: String, Codable, Sendable {
        case running
        case waitingForApproval = "waiting_for_approval"
        case waitingForInput = "waiting_for_input"
        case quiet
        case completed
        case stopped
        case idle
    }

    public let id: String
    public let agent: String
    public let state: State
    public let taskTitle: String?
    public let stage: String
    public let latestDetail: String?
    public let workspace: String?
    public let model: String?
    public let stepCount: Int?
    public let startedAt: Date?
    public let lastActivityAt: Date?
    public let elapsedSeconds: Int?
    public let needsAttention: Bool

    public init(
        id: String,
        agent: String,
        state: State,
        taskTitle: String? = nil,
        stage: String,
        latestDetail: String? = nil,
        workspace: String? = nil,
        model: String? = nil,
        stepCount: Int? = nil,
        startedAt: Date? = nil,
        lastActivityAt: Date? = nil,
        now: Date = Date()
    ) {
        self.id = id
        self.agent = agent
        self.state = state
        self.taskTitle = Self.sanitizeText(taskTitle, maxLength: 72)
        self.stage = Self.sanitizeText(stage, maxLength: 48) ?? "待命中"
        self.latestDetail = Self.sanitizeText(latestDetail, maxLength: 96)
        self.workspace = Self.sanitizeWorkspace(workspace)
        self.model = Self.sanitizeText(model, maxLength: 48)
        self.stepCount = stepCount.flatMap { $0 > 0 ? $0 : nil }
        self.startedAt = startedAt
        self.lastActivityAt = lastActivityAt
        if let startedAt, state == .running || state == .waitingForApproval || state == .waitingForInput {
            self.elapsedSeconds = max(0, Int(now.timeIntervalSince(startedAt).rounded()))
        } else {
            self.elapsedSeconds = nil
        }
        self.needsAttention = (state == .waitingForApproval || state == .waitingForInput)
    }

    public var isActive: Bool {
        state == .running || state == .waitingForApproval || state == .waitingForInput
    }

    public var stateLabel: String {
        switch state {
        case .running: return "进行中"
        case .waitingForApproval: return "待确认授权"
        case .waitingForInput: return "待你回复"
        case .quiet: return "静默"
        case .completed: return "已完成"
        case .stopped: return "已停止"
        case .idle: return "待命中"
        }
    }

    /// Strips local home paths, email addresses, and overly long fragments so Personal Agents never see private data.
    public static func sanitizeWorkspace(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        let base = URL(fileURLWithPath: trimmed).lastPathComponent
        let candidate = base.isEmpty ? trimmed : base
        return sanitizeText(candidate, maxLength: 42)
    }

    private static let homePathRegex = try? NSRegularExpression(pattern: #"/(Users|home)/[^\s/]+(/[^\s]*)*"#)
    private static let emailRegex = try? NSRegularExpression(pattern: #"[A-Z0-9a-z._%+-]+@[A-Za-z0-9.-]+\.[A-Za-z]{2,}"#)

    public static func sanitizeText(_ raw: String?, maxLength: Int) -> String? {
        guard var text = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else {
            return nil
        }
        text = text.replacingOccurrences(of: "\r", with: " ").replacingOccurrences(of: "\n", with: " ")
        // Strip absolute home paths such as /Users/<name>/... or /home/<name>/...
        if let pathRegex = Self.homePathRegex, text.contains("/") {
            let range = NSRange(text.startIndex..., in: text)
            text = pathRegex.stringByReplacingMatches(in: text, range: range, withTemplate: "[local-path]")
        }
        // Strip email addresses
        if let emailRegex = Self.emailRegex, text.contains("@") {
            let range = NSRange(text.startIndex..., in: text)
            text = emailRegex.stringByReplacingMatches(in: text, range: range, withTemplate: "[redacted]")
        }
        // Collapse repeated spaces
        while text.contains("  ") {
            text = text.replacingOccurrences(of: "  ", with: " ")
        }
        text = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return nil }
        if text.count > maxLength {
            let end = text.index(text.startIndex, offsetBy: max(1, maxLength - 1))
            return String(text[..<end]) + "…"
        }
        return text
    }

    public static func state(from phase: CodexTaskPhase) -> State {
        switch phase {
        case .running: return .running
        case .waitingForApproval: return .waitingForApproval
        case .waitingForInput: return .waitingForInput
        case .completed: return .completed
        case .stopped: return .stopped
        case .quiet, .unknown: return .quiet
        }
    }

    public static func stageLabel(phase: CodexTaskPhase, latestActivity: CodexActivity?) -> String {
        switch phase {
        case .waitingForApproval: return "等待你确认授权"
        case .waitingForInput: return "等待你回复"
        case .running:
            switch latestActivity?.kind {
            case .command: return "正在执行命令"
            case .fileChange: return "正在修改文件"
            case .tool: return "正在调用工具"
            case .thinking: return "正在分析推理"
            case .message: return "正在生成回复"
            case .compaction: return "正在整理上下文"
            case .reviewing: return "正在自动审核"
            case .started, .completed, .stopped, .none: return "正在推进任务"
            default: return latestActivity?.kind.capsuleLabel ?? "正在推进任务"
            }
        case .completed: return "最近一轮已完成"
        case .stopped: return "已停止"
        case .quiet, .unknown: return "待命中"
        }
    }
}

public enum ResetAutoSyncTarget: String, Codable, CaseIterable, Sendable, Identifiable {
    case off
    case things3
    case reminders
    case calendar

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .off: return "手动"
        case .things3: return "Things 3"
        case .reminders: return "提醒事项"
        case .calendar: return "日历"
        }
    }
}

public enum ResetAutoSyncScope: String, Codable, CaseIterable, Sendable, Identifiable {
    case urgentOnly = "urgent_only"
    case allWindows = "all_windows"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .urgentOnly: return "仅告急(<20%)"
        case .allWindows: return "全部窗口"
        }
    }
}

public struct QuotaResetExportSnapshot: Codable, Equatable, Sendable {
    public let schemaVersion: Int
    public let updatedAt: Date
    public let timezone: String
    public let autoSyncTarget: ResetAutoSyncTarget
    public let autoSyncScope: ResetAutoSyncScope
    public let liveSummary: String
    public let activeCount: Int
    public let needsAttentionCount: Int
    public let agents: [LiveAgentProgressEntry]
    public let resets: [QuotaResetEntry]

    public init(
        updatedAt: Date = Date(),
        timezone: String = TimeZone.current.identifier,
        autoSyncTarget: ResetAutoSyncTarget = .off,
        autoSyncScope: ResetAutoSyncScope = .urgentOnly,
        agents: [LiveAgentProgressEntry] = [],
        resets: [QuotaResetEntry]
    ) {
        self.schemaVersion = 2
        self.updatedAt = updatedAt
        self.timezone = timezone
        self.autoSyncTarget = autoSyncTarget
        self.autoSyncScope = autoSyncScope
        self.agents = agents
        self.resets = resets
        self.activeCount = agents.filter(\.isActive).count
        self.needsAttentionCount = agents.filter(\.needsAttention).count
        self.liveSummary = Self.makeLiveSummary(agents: agents)
    }

    private enum CodingKeys: String, CodingKey {
        case schemaVersion, updatedAt, timezone, autoSyncTarget, autoSyncScope, liveSummary, activeCount, needsAttentionCount, agents, resets
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.schemaVersion = try c.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? 1
        self.updatedAt = try c.decode(Date.self, forKey: .updatedAt)
        self.timezone = try c.decodeIfPresent(String.self, forKey: .timezone) ?? TimeZone.current.identifier
        self.autoSyncTarget = try c.decodeIfPresent(ResetAutoSyncTarget.self, forKey: .autoSyncTarget) ?? .off
        self.autoSyncScope = try c.decodeIfPresent(ResetAutoSyncScope.self, forKey: .autoSyncScope) ?? .urgentOnly
        let decodedAgents = try c.decodeIfPresent([LiveAgentProgressEntry].self, forKey: .agents) ?? []
        self.agents = decodedAgents
        self.resets = try c.decodeIfPresent([QuotaResetEntry].self, forKey: .resets) ?? []
        self.activeCount = try c.decodeIfPresent(Int.self, forKey: .activeCount) ?? decodedAgents.filter(\.isActive).count
        self.needsAttentionCount = try c.decodeIfPresent(Int.self, forKey: .needsAttentionCount) ?? decodedAgents.filter(\.needsAttention).count
        self.liveSummary = try c.decodeIfPresent(String.self, forKey: .liveSummary) ?? Self.makeLiveSummary(agents: decodedAgents)
    }

    public static func makeLiveSummary(agents: [LiveAgentProgressEntry]) -> String {
        let active = agents.filter(\.isActive)
        if active.isEmpty {
            if agents.isEmpty {
                return "当前暂无活跃中的本地编程 Agent。"
            }
            let names = Array(Set(agents.map(\.agent))).sorted().joined(separator: "、")
            return "\(names) 当前均在待命。"
        }
        return active.prefix(4).map { entry in
            let scope = entry.workspace.map { "（\($0)）" } ?? ""
            let title = entry.taskTitle.map { " · \($0)" } ?? ""
            return "\(entry.agent) \(entry.stage)\(scope)\(title)"
        }.joined(separator: "；")
    }

    /// Builds a unified privacy-safe snapshot from all live monitors in Fill.
    public static func build(
        codexQuota: CodexWorkspaceQuota?,
        antigravityReport: AntigravityQuotaReport?,
        codexSnapshot: CodexMonitorSnapshot?,
        codexConnected: Bool,
        antigravitySnapshot: AntigravityMonitorSnapshot?,
        antigravityConnected: Bool,
        claudeCodeSnapshot: ClaudeCodeMonitorSnapshot?,
        claudeCodeConnected: Bool,
        geminiCLISnapshot: ExternalAgentMonitorSnapshot? = nil,
        geminiCLIConnected: Bool = false,
        cursorSnapshot: ExternalAgentMonitorSnapshot? = nil,
        cursorConnected: Bool = false,
        thirdPartyReports: [AgentBridgeReport] = [],
        autoSyncTarget: ResetAutoSyncTarget = .off,
        autoSyncScope: ResetAutoSyncScope = .urgentOnly,
        now: Date = Date(),
        timezone: String = TimeZone.current.identifier
    ) -> QuotaResetExportSnapshot {
        var resetEntries: [QuotaResetEntry] = []

        if let agy = antigravityReport {
            for pool in agy.pools {
                let poolName = pool.id == "gemini" ? "Gemini" : pool.title
                for window in AntigravityQuotaReport.Window.allCases {
                    let cell = pool[window]
                    let winCode = window == .fiveHour ? "5h" : "7d"
                    resetEntries.append(
                        QuotaResetEntry(
                            id: "antigravity:\(pool.id):\(winCode)",
                            agent: "Antigravity",
                            pool: poolName,
                            window: winCode,
                            remainingPercent: cell.sample?.remaining,
                            resetsAt: cell.sample?.resetsAt,
                            now: now
                        )
                    )
                }
            }
        }

        if let codex = codexQuota {
            if let five = codex.fiveHour {
                resetEntries.append(
                    QuotaResetEntry(
                        id: "codex:default:5h",
                        agent: "Codex",
                        pool: "Default",
                        window: "5h",
                        remainingPercent: five.remaining,
                        resetsAt: five.resetsAt,
                        now: now
                    )
                )
            }
            if let week = codex.weekly {
                resetEntries.append(
                    QuotaResetEntry(
                        id: "codex:default:7d",
                        agent: "Codex",
                        pool: "Default",
                        window: "7d",
                        remainingPercent: week.remaining,
                        resetsAt: week.resetsAt,
                        now: now
                    )
                )
            }
        }

        var agentEntries: [LiveAgentProgressEntry] = []

        if antigravityConnected {
            let sessions = (antigravitySnapshot?.sessions ?? [])
                .sorted { ($0.lastActivityAt ?? .distantPast) > ($1.lastActivityAt ?? .distantPast) }
            let active = sessions.filter {
                [.running, .waitingForApproval, .waitingForInput].contains($0.phase(at: now))
            }
            let picked = active.isEmpty ? Array(sessions.prefix(1)) : Array(active.prefix(3))
            if picked.isEmpty {
                agentEntries.append(.init(id: "antigravity:idle", agent: "Antigravity", state: .idle, stage: "待命中", now: now))
            } else {
                for s in picked {
                    let phase = s.phase(at: now)
                    let latest = s.activities.last
                    agentEntries.append(LiveAgentProgressEntry(
                        id: "antigravity:\(s.id)",
                        agent: "Antigravity",
                        state: LiveAgentProgressEntry.state(from: phase),
                        taskTitle: s.title,
                        stage: LiveAgentProgressEntry.stageLabel(phase: phase, latestActivity: latest),
                        latestDetail: latest?.detail,
                        workspace: s.workspaceName,
                        stepCount: s.stepCount,
                        startedAt: s.startedAt,
                        lastActivityAt: s.lastActivityAt,
                        now: now
                    ))
                }
            }
        }

        if codexConnected {
            let sessions = (codexSnapshot?.sessions ?? [])
                .sorted { ($0.lastActivityAt ?? .distantPast) > ($1.lastActivityAt ?? .distantPast) }
            let active = sessions.filter {
                [.running, .waitingForApproval, .waitingForInput].contains($0.phase(at: now))
            }
            let picked = active.isEmpty ? Array(sessions.prefix(1)) : Array(active.prefix(3))
            if picked.isEmpty {
                agentEntries.append(.init(id: "codex:idle", agent: "Codex", state: .idle, stage: "待命中", now: now))
            } else {
                for s in picked {
                    let phase = s.phase(at: now)
                    let latest = s.activities.last
                    agentEntries.append(LiveAgentProgressEntry(
                        id: "codex:\(s.id)",
                        agent: "Codex",
                        state: LiveAgentProgressEntry.state(from: phase),
                        taskTitle: s.title,
                        stage: LiveAgentProgressEntry.stageLabel(phase: phase, latestActivity: latest),
                        latestDetail: latest?.detail,
                        workspace: s.project,
                        model: s.model,
                        startedAt: s.startedAt,
                        lastActivityAt: s.lastActivityAt,
                        now: now
                    ))
                }
            }
        }

        if claudeCodeConnected {
            let sessions = (claudeCodeSnapshot?.sessions ?? [])
                .sorted { ($0.lastActivityAt ?? .distantPast) > ($1.lastActivityAt ?? .distantPast) }
            let active = sessions.filter {
                [.running, .waitingForApproval, .waitingForInput].contains($0.phase(at: now))
            }
            let picked = active.isEmpty ? Array(sessions.prefix(1)) : Array(active.prefix(3))
            if picked.isEmpty {
                agentEntries.append(.init(id: "claudeCode:idle", agent: "Claude Code", state: .idle, stage: "待命中", now: now))
            } else {
                for s in picked {
                    let phase = s.phase(at: now)
                    let latest = s.activities.last
                    agentEntries.append(LiveAgentProgressEntry(
                        id: "claudeCode:\(s.id)",
                        agent: "Claude Code",
                        state: LiveAgentProgressEntry.state(from: phase),
                        taskTitle: s.title,
                        stage: LiveAgentProgressEntry.stageLabel(phase: phase, latestActivity: latest),
                        latestDetail: latest?.detail,
                        workspace: s.workspaceName,
                        model: s.model,
                        stepCount: s.stepCount,
                        startedAt: s.startedAt,
                        lastActivityAt: s.lastActivityAt,
                        now: now
                    ))
                }
            }
        }

        func appendExternal(
            _ snapshot: ExternalAgentMonitorSnapshot?,
            connected: Bool,
            agentName: String,
            prefix: String
        ) {
            guard connected else { return }
            let sessions = (snapshot?.sessions ?? [])
                .sorted { ($0.lastActivityAt ?? .distantPast) > ($1.lastActivityAt ?? .distantPast) }
            let active = sessions.filter {
                [.running, .waitingForApproval, .waitingForInput].contains($0.phase(at: now))
            }
            let picked = active.isEmpty ? Array(sessions.prefix(1)) : Array(active.prefix(2))
            for s in picked {
                let phase = s.phase(at: now)
                let latest = s.activities.last
                agentEntries.append(LiveAgentProgressEntry(
                    id: "\(prefix):\(s.id)",
                    agent: agentName,
                    state: LiveAgentProgressEntry.state(from: phase),
                    taskTitle: s.title,
                    stage: LiveAgentProgressEntry.stageLabel(phase: phase, latestActivity: latest),
                    latestDetail: latest?.detail,
                    workspace: s.workspaceName,
                    startedAt: s.startedAt,
                    lastActivityAt: s.lastActivityAt,
                    now: now
                ))
            }
        }

        appendExternal(geminiCLISnapshot, connected: geminiCLIConnected, agentName: "Gemini CLI", prefix: "geminiCLI")
        appendExternal(cursorSnapshot, connected: cursorConnected, agentName: "Cursor", prefix: "cursor")

        for report in thirdPartyReports {
            let sessions = report.sessions.sorted { ($0.lastActivityAt ?? .distantPast) > ($1.lastActivityAt ?? .distantPast) }
            let active = sessions.filter { [.running, .waitingForApproval, .waitingForInput].contains($0.phase(at: now)) }
            let picked = active.isEmpty ? Array(sessions.prefix(1)) : Array(active.prefix(2))
            for s in picked {
                let phase = s.phase(at: now)
                let latest = s.activities.last
                agentEntries.append(LiveAgentProgressEntry(
                    id: "3p:\(report.id):\(s.id)",
                    agent: report.displayName,
                    state: LiveAgentProgressEntry.state(from: phase),
                    taskTitle: s.title,
                    stage: LiveAgentProgressEntry.stageLabel(phase: phase, latestActivity: latest),
                    latestDetail: latest?.detail,
                    workspace: s.workspaceName,
                    startedAt: s.startedAt,
                    lastActivityAt: s.lastActivityAt,
                    now: now
                ))
            }
        }

        // Priority sort: needsAttention -> running -> most recently active
        agentEntries.sort { lhs, rhs in
            if lhs.needsAttention != rhs.needsAttention { return lhs.needsAttention }
            if lhs.isActive != rhs.isActive { return lhs.isActive }
            return (lhs.lastActivityAt ?? .distantPast) > (rhs.lastActivityAt ?? .distantPast)
        }

        return QuotaResetExportSnapshot(
            updatedAt: now,
            timezone: timezone,
            autoSyncTarget: autoSyncTarget,
            autoSyncScope: autoSyncScope,
            agents: agentEntries,
            resets: resetEntries
        )
    }

    public func encodedJSON() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        return try encoder.encode(self)
    }

    /// Content fingerprint ignoring clock-only fields (`updatedAt`, `countdownSeconds`, `elapsedSeconds`)
    /// so unchanged monitor ticks incur zero disk/UserDefaults writes.
    public var semanticFingerprint: String {
        let agentSig = agents.map {
            "\($0.id)|\($0.state.rawValue)|\($0.stage)|\($0.taskTitle ?? "")|\($0.latestDetail ?? "")|\($0.workspace ?? "")"
        }.joined(separator: ";")
        let resetSig = resets.map {
            let pct = $0.remainingPercent.map { String(Int($0.rounded())) } ?? "-"
            let ts = $0.resetsAt.map { String(Int($0.timeIntervalSince1970)) } ?? "-"
            return "\($0.id)|\(pct)|\(ts)"
        }.joined(separator: ";")
        return "\(autoSyncTarget.rawValue)|\(autoSyncScope.rawValue)#\(liveSummary)#\(agentSig)#\(resetSig)"
    }

    public static func decodeJSON(_ data: Data) throws -> QuotaResetExportSnapshot {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return try decoder.decode(QuotaResetExportSnapshot.self, from: data)
    }

    public func markdownSummary(timeZone: TimeZone = .current) -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "zh_CN")
        fmt.timeZone = timeZone
        fmt.dateFormat = "yyyy-MM-dd HH:mm (EEE)"

        var lines: [String] = [
            "# 盏 · Fill · AI 实时进度与额度重置",
            "",
            "- 更新时间：\(fmt.string(from: updatedAt))",
            "- 时区：\(timezone)",
            "- 当前概览：\(liveSummary)",
            "",
            "## 当前 Agent 进度",
            ""
        ]
        if agents.isEmpty {
            lines.append("当前暂无已接入的本地编程 Agent 活动记录。")
        } else {
            for item in agents {
                let ws = item.workspace.map { " [\($0)]" } ?? ""
                let title = item.taskTitle.map { " · \($0)" } ?? ""
                let detail = item.latestDetail.map { "（\($0)）" } ?? ""
                let timeStr = item.lastActivityAt.map { " · 最近活动 \(fmt.string(from: $0))" } ?? ""
                lines.append("- **\(item.agent)**\(ws)：\(item.stateLabel) · \(item.stage)\(title)\(detail)\(timeStr)")
            }
        }
        lines.append("")
        lines.append("## 额度重置时间")
        lines.append("")
        if resets.isEmpty {
            lines.append("当前暂无可核对的重置时间。")
        } else {
            for item in resets {
                let pct = item.remainingPercent.map { "\(Int($0.rounded()))%" } ?? "待更新"
                let resetStr = item.resetsAt.map { fmt.string(from: $0) } ?? "待上报"
                lines.append("- **\(item.displayTitle)**：剩余 \(pct) · 重置时间 \(resetStr)")
            }
        }
        return lines.joined(separator: "\n") + "\n"
    }

    public func liveProgressText(timeZone: TimeZone = .current) -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "zh_CN")
        fmt.timeZone = timeZone
        fmt.dateFormat = "HH:mm"
        guard !agents.isEmpty else {
            return "盏 · Fill：当前暂无运行中的本地 Agent 任务。"
        }
        var lines = ["盏 · Fill 实时进度（\(fmt.string(from: updatedAt))）：\(liveSummary)"]
        for item in agents.prefix(6) {
            let ws = item.workspace.map { " [\($0)]" } ?? ""
            let title = item.taskTitle.map { " · \($0)" } ?? ""
            let detail = item.latestDetail.map { "（\($0)）" } ?? ""
            lines.append("- \(item.agent)\(ws)：\(item.stateLabel) · \(item.stage)\(title)\(detail)")
        }
        return lines.joined(separator: "\n")
    }

    public func shortcutsText(timeZone: TimeZone = .current) -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "zh_CN")
        fmt.timeZone = timeZone
        fmt.dateFormat = "M月d日 HH:mm"
        let active = resets.filter { $0.resetsAt != nil }
        guard !active.isEmpty else { return "盏 · Fill：当前暂无待重置的 AI 额度窗口。" }
        return active.map { item in
            let pct = item.remainingPercent.map { "\(Int($0.rounded()))%" } ?? "待更新"
            let time = item.resetsAt.map { fmt.string(from: $0) } ?? "待定"
            return "\(item.displayTitle)：\(time)（当前余 \(pct)）"
        }.joined(separator: "\n")
    }
}

public enum QuotaResetActions {
    /// Builds an official Things 3 URL Scheme (`things:///add?...`) requiring zero API keys or extra permissions.
    public static func things3URL(for entry: QuotaResetEntry, timeZone: TimeZone = .current) -> URL? {
        guard let resetsAt = entry.resetsAt else { return nil }
        let dayFmt = DateFormatter()
        dayFmt.locale = Locale(identifier: "en_US_POSIX")
        dayFmt.timeZone = timeZone
        dayFmt.dateFormat = "yyyy-MM-dd"

        let timeFmt = DateFormatter()
        timeFmt.locale = Locale(identifier: "zh_CN")
        timeFmt.timeZone = timeZone
        timeFmt.dateFormat = "yyyy-MM-dd HH:mm"

        let whenDate = dayFmt.string(from: resetsAt)
        let exactTime = timeFmt.string(from: resetsAt)
        let pctStr = entry.remainingPercent.map { "\(Int($0.rounded()))%" } ?? "待更新"
        let notes = "精准重置时间：\(exactTime)（\(timeZone.identifier)）\n当前剩余：\(pctStr)\n来源：盏 · Fill"

        var components = URLComponents()
        components.scheme = "things"
        components.host = ""
        components.path = "/add"
        components.queryItems = [
            URLQueryItem(name: "title", value: "\(entry.displayTitle)（\(exactTime.suffix(5))）"),
            URLQueryItem(name: "when", value: whenDate),
            URLQueryItem(name: "deadline", value: whenDate),
            URLQueryItem(name: "notes", value: notes),
            URLQueryItem(name: "tags", value: "AI额度")
        ]
        return components.url
    }

    /// Generates an RFC 5545 `.ics` event with a 0-minute reset alarm for native Apple Calendar / Reminders handoff.
    public static func icsCalendarEvent(for entry: QuotaResetEntry, now: Date = Date()) -> String? {
        guard let resetsAt = entry.resetsAt else { return nil }
        let utc = DateFormatter()
        utc.locale = Locale(identifier: "en_US_POSIX")
        utc.timeZone = TimeZone(secondsFromGMT: 0)
        utc.dateFormat = "yyyyMMdd'T'HHmmss'Z'"

        let start = utc.string(from: resetsAt)
        let end = utc.string(from: resetsAt.addingTimeInterval(15 * 60))
        let stamp = utc.string(from: now)
        let safeID = entry.id.replacingOccurrences(of: ":", with: "-")
        let pctStr = entry.remainingPercent.map { "\(Int($0.rounded()))%" } ?? "待更新"

        return [
            "BEGIN:VCALENDAR",
            "VERSION:2.0",
            "PRODID:-//Fill//Quota Reset Reminder//CN",
            "BEGIN:VEVENT",
            "UID:fill-reset-\(safeID)-\(start)@fill.local",
            "DTSTAMP:\(stamp)",
            "DTSTART:\(start)",
            "DTEND:\(end)",
            "SUMMARY:\(entry.displayTitle)",
            "DESCRIPTION:当前剩余 \(pctStr)，来源 盏 · Fill",
            "BEGIN:VALARM",
            "TRIGGER:PT0M",
            "ACTION:DISPLAY",
            "DESCRIPTION:\(entry.displayTitle)",
            "END:VALARM",
            "END:VEVENT",
            "END:VCALENDAR",
            ""
        ].joined(separator: "\r\n")
    }

    /// Builds a clean structured prompt for pasting directly into Dots, Muse, or Grok Bot.
    public static func personalAgentPrompt(for entry: QuotaResetEntry, timeZone: TimeZone = .current) -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "zh_CN")
        fmt.timeZone = timeZone
        fmt.dateFormat = "yyyy年M月d日 HH:mm (EEE)"

        let iso = ISO8601DateFormatter()
        iso.timeZone = timeZone
        iso.formatOptions = [.withInternetDateTime]

        let pct = entry.remainingPercent.map { "\(Int($0.rounded()))%" } ?? "待更新"
        if let resetsAt = entry.resetsAt {
            return "请帮我在提醒事项或 Things 3 中新增一条待办：「\(entry.displayTitle)」，提醒时间 \(fmt.string(from: resetsAt))（ISO: \(iso.string(from: resetsAt))），备注：当前余量 \(pct)，来源 盏 · Fill。"
        }
        return "请记录「\(entry.displayTitle)」当前余量 \(pct)，重置时间待下一次客户端上报（来源 盏 · Fill）。"
    }

    /// Builds a clean live multi-agent progress briefing for Dots, Muse, or Grok Bot.
    public static func liveStatusPrompt(for snapshot: QuotaResetExportSnapshot, timeZone: TimeZone = .current) -> String {
        var sections = [snapshot.liveProgressText(timeZone: timeZone)]
        let upcoming = snapshot.resets.filter { $0.resetsAt != nil }
        if !upcoming.isEmpty {
            sections.append("额度重置：\n" + snapshot.shortcutsText(timeZone: timeZone))
        }
        return sections.joined(separator: "\n\n")
    }
}
