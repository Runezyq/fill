import Foundation

public enum CodexTaskPhase: String, Codable, Sendable {
    case running, waitingForApproval, waitingForInput, completed, stopped, quiet, unknown
}

public struct CodexActivity: Codable, Equatable, Identifiable, Sendable {
    public enum Kind: String, Codable, Sendable {
        case started, command, fileChange, tool, message, thinking, compaction, completed, stopped
        case planning, fileLookup, webSearch, viewingImage, collaboration, waitingForTool, reviewing, toolFailed

        public var capsuleLabel: String? {
            switch self {
            case .command: return "执行命令"
            case .fileChange: return "修改文件"
            case .tool: return "调用工具"
            case .message: return "生成中"
            case .thinking: return "推理中"
            case .compaction: return "整理上下文"
            case .planning: return "制定计划"
            case .fileLookup: return "查阅文件"
            case .webSearch: return "联网检索"
            case .viewingImage: return "查看图片"
            case .collaboration: return "子任务协作"
            case .waitingForTool: return "等待工具"
            case .reviewing: return "自动审批"
            case .toolFailed: return "工具失败"
            case .started, .completed, .stopped: return nil
            }
        }
    }
    public let timestamp: Date
    public let kind: Kind
    public let module: String?
    public let detail: String?
    public var id: String { "\(timestamp.timeIntervalSince1970)-\(kind.rawValue)-\(module ?? "")" }

    public init(timestamp: Date, kind: Kind, module: String? = nil, detail: String? = nil) {
        self.timestamp = timestamp
        self.kind = kind
        self.module = module
        self.detail = detail
    }
}

public struct CodexTokens: Codable, Equatable, Sendable {
    public let input: Int64?
    public let cachedInput: Int64?
    public let output: Int64?
    public let reasoningOutput: Int64?
    public let total: Int64?
}

public struct CodexQuotaWindow: Codable, Equatable, Sendable {
    public let usedPercent: Double
    public let durationMinutes: Int
    public let resetsAt: Date?

    public func remainingPercent(at now: Date) -> Double? {
        guard let resetsAt, now < resetsAt else { return nil }
        return max(0, 100 - usedPercent)
    }
}

public struct CodexQuotaSnapshot: Codable, Equatable, Sendable {
    static let maximumReportAge: TimeInterval = 300
    public let reportedAt: Date
    public let limitID: String?
    public let plan: String?
    public let primary: CodexQuotaWindow?
    public let secondary: CodexQuotaWindow?
    public func isStale(at now: Date) -> Bool {
        now.timeIntervalSince(reportedAt) > Self.maximumReportAge || reportedAt.timeIntervalSince(now) > 30
    }
}

public struct CodexSessionSnapshot: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let title: String
    public let project: String?
    public let model: String?
    public let modelProvider: String?
    /// Evidence that Codex associated this thread with a ChatGPT account at creation.
    public let isAccountScoped: Bool?
    /// Whether creation metadata explicitly identifies a ChatGPT account.
    public let hasSubscriptionIdentity: Bool?
    public let startedAt: Date?
    public let lastActivityAt: Date?
    public let tokens: CodexTokens?
    public let quota: CodexQuotaSnapshot?
    public let activities: [CodexActivity]
    /// A structured limit error only. Never inferred from messages or user text.
    public let usageLimitAt: Date?
    public private(set) var dailyUsage: [CodexDailyUsage]
    public private(set) var isDailyUsagePartial: Bool
    // A resumed rollout can change its provider without identifying a provider on individual usage lines.
    let hasAmbiguousUsageProvider: Bool
    private let recordedPhase: CodexTaskPhase

    var canReportSubscriptionQuota: Bool { Self.canReportSubscriptionQuota(modelProvider) }

    fileprivate static func canReportSubscriptionQuota(_ modelProvider: String?) -> Bool {
        modelProvider.map { $0.caseInsensitiveCompare("openai") == .orderedSame } ?? true
    }

    public func phase(at now: Date) -> CodexTaskPhase {
        if recordedPhase == .running, let lastActivityAt, now.timeIntervalSince(lastActivityAt) > 90 { return .quiet }
        return recordedPhase
    }

    fileprivate init(id: String, title: String, project: String?, model: String?, modelProvider: String?,
                     isAccountScoped: Bool?, hasSubscriptionIdentity: Bool?, startedAt: Date?, lastActivityAt: Date?, tokens: CodexTokens?,
                     quota: CodexQuotaSnapshot?, activities: [CodexActivity], phase: CodexTaskPhase,
                     dailyUsage: [CodexDailyUsage], isDailyUsagePartial: Bool, hasAmbiguousUsageProvider: Bool,
                     usageLimitAt: Date?) {
        self.usageLimitAt = usageLimitAt
        self.id = id; self.title = title; self.project = project; self.model = model
        self.modelProvider = modelProvider; self.isAccountScoped = isAccountScoped
        self.hasSubscriptionIdentity = hasSubscriptionIdentity
        self.startedAt = startedAt; self.lastActivityAt = lastActivityAt; self.tokens = tokens; self.quota = quota
        self.activities = activities; recordedPhase = phase
        self.dailyUsage = dailyUsage; self.isDailyUsagePartial = isDailyUsagePartial
        self.hasAmbiguousUsageProvider = hasAmbiguousUsageProvider
    }

    private enum CodingKeys: String, CodingKey {
        case id, title, project, model, modelProvider, isAccountScoped, startedAt, lastActivityAt
        case hasSubscriptionIdentity, tokens, quota, activities, recordedPhase, dailyUsage, isDailyUsagePartial
        case hasAmbiguousUsageProvider, usageLimitAt
    }

    public init(from decoder: Decoder) throws {
        let values = try decoder.container(keyedBy: CodingKeys.self)
        id = try values.decode(String.self, forKey: .id)
        title = try values.decode(String.self, forKey: .title)
        project = try values.decodeIfPresent(String.self, forKey: .project)
        model = try values.decodeIfPresent(String.self, forKey: .model)
        modelProvider = try values.decodeIfPresent(String.self, forKey: .modelProvider)
        isAccountScoped = try values.decodeIfPresent(Bool.self, forKey: .isAccountScoped)
        hasSubscriptionIdentity = try values.decodeIfPresent(Bool.self, forKey: .hasSubscriptionIdentity)
        startedAt = try values.decodeIfPresent(Date.self, forKey: .startedAt)
        lastActivityAt = try values.decodeIfPresent(Date.self, forKey: .lastActivityAt)
        tokens = try values.decodeIfPresent(CodexTokens.self, forKey: .tokens)
        let savedQuota = try values.decodeIfPresent(CodexQuotaSnapshot.self, forKey: .quota)
        quota = Self.canReportSubscriptionQuota(modelProvider) ? savedQuota : nil
        activities = try values.decode([CodexActivity].self, forKey: .activities)
        usageLimitAt = try values.decodeIfPresent(Date.self, forKey: .usageLimitAt)
        recordedPhase = try values.decode(CodexTaskPhase.self, forKey: .recordedPhase)
        dailyUsage = try values.decodeIfPresent([CodexDailyUsage].self, forKey: .dailyUsage) ?? []
        isDailyUsagePartial = try values.decodeIfPresent(Bool.self, forKey: .isDailyUsagePartial) ?? false
        hasAmbiguousUsageProvider = try values.decodeIfPresent(Bool.self, forKey: .hasAmbiguousUsageProvider) ?? false
    }

    func withGuardianReview(_ review: CodexSessionSnapshot) -> Self {
        guard recordedPhase == .running, let reviewStart = review.startedAt, let reviewTime = review.lastActivityAt,
              reviewStart >= (startedAt ?? .distantPast),
              reviewStart >= (activities.last?.timestamp ?? .distantPast) else { return self }
        let activity = CodexActivity(timestamp: reviewTime, kind: .reviewing,
                                     module: "Codex · 自动审批", detail: "正在自动审核授权请求")
        return Self(id: id, title: title, project: project, model: model, modelProvider: modelProvider,
                    isAccountScoped: isAccountScoped, hasSubscriptionIdentity: hasSubscriptionIdentity, startedAt: startedAt,
                    lastActivityAt: max(lastActivityAt ?? .distantPast, reviewTime), tokens: tokens, quota: quota,
                    activities: Array((activities + [activity]).suffix(8)), phase: recordedPhase,
                    dailyUsage: dailyUsage, isDailyUsagePartial: isDailyUsagePartial,
                    hasAmbiguousUsageProvider: hasAmbiguousUsageProvider, usageLimitAt: usageLimitAt)
    }
}

/// Stores only telemetry. Prompt, reasoning, commands and tool results never enter a snapshot.
public struct CodexTelemetryAccumulator: Sendable {
    enum SessionRole: Sendable { case task, child, guardian, background }

    private(set) var id: String
    private(set) var role: SessionRole = .task
    var isGuardianReview: Bool { role == .guardian }
    private(set) var guardianParentID: String?
    private var hasSessionID = false
    private var project: String?
    private var model: String?
    private var modelProvider: String?
    private var hasAmbiguousUsageProvider = false
    private var isAccountScoped: Bool?
    private var hasSubscriptionIdentity: Bool?
    private var modelAt = Date.distantPast
    private var inheritedHistoryBefore: Date?
    private var startedAt: Date?
    private var lastActivity: Date?
    private var usageLimitAt: Date?
    private var state = CodexTaskPhase.unknown
    private var lifecycleAt = Date.distantPast
    private var lastStartAt: Date?
    private var turnID: String?
    private var usage: CodexUsageAccumulator
    private var quota: CodexQuotaSnapshot?
    private var activities: [CodexActivity] = []
    private var recentReasoningIDs: [String] = []
    private struct PendingRequest: Sendable { let phase: CodexTaskPhase; let timestamp: Date }
    private var pendingRequests: [String: PendingRequest] = [:]
    private var resolvedRequests: [String: Date] = [:]
    public private(set) var malformedLineCount = 0

    public init(fileID: String, calendar: Calendar = .current) {
        id = String(fileID.prefix(160))
        usage = CodexUsageAccumulator(calendar: calendar)
    }

    mutating func markUsageGap() { usage.markGap() }

    mutating func consumeSessionHeader(_ line: Data, observedAt now: Date) -> Bool {
        guard let record = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              record["type"] as? String == "session_meta", let payload = record["payload"] as? [String: Any] else { return false }
        consumeMetadata(payload, recordTimestamp: record["timestamp"], observedAt: now)
        return true
    }

    /// Live readers pass their observation time before quota watermarks advance.
    /// Omitting it supports offline parsing of historical fixtures.
    public mutating func consume(line: Data, observedAt now: Date? = nil) {
        guard !line.isEmpty else { return }
        guard let record = try? JSONSerialization.jsonObject(with: line) as? [String: Any],
              let type = record["type"] as? String, let payload = record["payload"] as? [String: Any] else {
            malformedLineCount += 1
            usage.markGap()
            return
        }
        if type == "session_meta" {
            consumeMetadata(payload, recordTimestamp: record["timestamp"], observedAt: now)
            return
        }
        guard let stamp = Self.timestamp(record["timestamp"]), now.map({ stamp <= $0 }) ?? true,
              inheritedHistoryBefore.map({ stamp >= $0 }) ?? true else { return }
        if hasSessionID, let thread = payload["thread_id"] as? String, thread != id { return }
        if type == "turn_context" {
            updateModel(payload["model"], at: stamp)
            return
        }
        if type == "token_usage_record" {
            consumeResponseUsage(payload, at: stamp)
            return
        }
        if type == "event_msg", let event = payload["type"] as? String {
            switch event {
            case "task_started", "turn_started":
                let startedID = Self.identifier(payload["turn_id"], maximumLength: 160)
                guard stamp >= lifecycleAt,
                      startedID == nil || startedID != turnID,
                      stamp != lastStartAt || startedID != turnID else { return }
                usageLimitAt = nil
                lifecycleAt = stamp; lastStartAt = stamp; turnID = startedID; state = .running
                usage.startTurn()
                pendingRequests.removeAll()
                resolvedRequests.removeAll()
                updateModel(payload["model"], at: stamp)
                activity(.started, at: stamp)
            case "error":
                let failedID = Self.identifier(payload["turn_id"], maximumLength: 160)
                guard stamp >= lifecycleAt, state == .running, pendingRequests.isEmpty,
                      turnID == nil || failedID == nil || failedID == turnID,
                      payload["will_retry"] as? Bool != true, payload["willRetry"] as? Bool != true,
                      Self.isLimitError(payload) else { return }
                usageLimitAt = stamp
                lifecycleAt = stamp
                state = .stopped
                activity(.stopped, at: stamp)
            case "task_complete", "turn_complete", "turn_completed", "turn_aborted", "task_aborted", "turn_failed":
                let completedID = Self.identifier(payload["turn_id"], maximumLength: 160)
                guard stamp >= lifecycleAt, turnID == nil || completedID == nil || completedID == turnID else { return }
                let completed = ["task_complete", "turn_complete", "turn_completed"].contains(event)
                let interrupted = ["failed", "interrupted", "cancelled"].contains(payload["status"] as? String ?? "")
                let failed = event == "turn_failed" || (completed && payload["status"] as? String == "failed")
                if failed && pendingRequests.isEmpty && Self.isLimitError(payload) {
                    usageLimitAt = stamp
                } else if !failed || !pendingRequests.isEmpty {
                    usageLimitAt = nil
                }
                if turnID == nil { turnID = completedID }
                lifecycleAt = stamp; state = completed && !interrupted ? .completed : .stopped
                pendingRequests.removeAll()
                activity(state == .completed ? .completed : .stopped, at: stamp)
            case "token_count":
                consumeTokenCount(payload, at: stamp)
            case "token_usage_record":
                consumeResponseUsage(payload, at: stamp)
            case "item_started", "item_completed":
                if let item = payload["item"] as? [String: Any], let kind = Self.kind(for: item) {
                    recordProgress(kind, at: stamp, itemID: item["id"] as? String)
                }
            case "model_reroute":
                updateModel(payload["to_model"], at: stamp)
            default:
                if let kind = Self.legacyProgress(event, payload: payload) {
                    recordProgress(kind, at: stamp, itemID: payload["item_id"] as? String)
                }
            }
        } else if type == "response_item" {
            // Only a tool's exact name and matching call ID are read; never inspect prompt text, approval reasons, or tool output.
            let itemType = payload["type"] as? String
            if itemType == "function_call", let name = payload["name"] as? String,
               let waiting = Self.blockingRequest(name) {
                guard let callID = payload["call_id"] as? String,
                      !callID.isEmpty, callID.utf8.count <= 160, pendingRequests.count < 32,
                      isTurnInProgress(at: stamp), resolvedRequests[callID] == nil else { return }
                pendingRequests[callID] = PendingRequest(phase: waiting, timestamp: stamp)
                state = .running
                let meta = Self.classifyToolCall(name, namespace: payload["namespace"] as? String)
                activity(.tool, at: stamp, module: meta.module, detail: meta.detail)
            } else if itemType == "function_call_output",
                      let callID = payload["call_id"] as? String, !callID.isEmpty, callID.utf8.count <= 160,
                      isTurnInProgress(at: stamp), pendingRequests[callID].map({ stamp >= $0.timestamp }) ?? true {
                if pendingRequests.removeValue(forKey: callID) != nil { touch(stamp) }
                resolvedRequests[callID] = stamp
                if resolvedRequests.count > 256, let oldest = resolvedRequests.min(by: { $0.value < $1.value })?.key {
                    resolvedRequests.removeValue(forKey: oldest)
                }
            } else if (itemType == "function_call" || itemType == "custom_tool_call"),
                      let name = payload["name"] as? String, !name.isEmpty, isTurnInProgress(at: stamp) {
                let meta = Self.classifyToolCall(name, namespace: payload["namespace"] as? String)
                activity(meta.kind, at: stamp, module: meta.module, detail: meta.detail)
                state = .running
            } else if let kind = Self.kind(for: payload) {
                recordProgress(kind, at: stamp, itemID: payload["id"] as? String)
            }
        }
    }

    public func snapshot(title: String? = nil) -> CodexSessionSnapshot {
        let name = title?.trimmingCharacters(in: .whitespacesAndNewlines)
        let fallback = project.map { URL(fileURLWithPath: $0).lastPathComponent } ?? "Codex 会话"
        let waiting = pendingRequests.values.contains { $0.phase == .waitingForApproval } ? CodexTaskPhase.waitingForApproval
            : pendingRequests.isEmpty ? nil : CodexTaskPhase.waitingForInput
        return CodexSessionSnapshot(id: id, title: String((name?.isEmpty == false ? name! : fallback).prefix(160)),
            project: project, model: model, modelProvider: modelProvider, isAccountScoped: isAccountScoped,
            hasSubscriptionIdentity: hasSubscriptionIdentity, startedAt: lastStartAt ?? startedAt,
            lastActivityAt: lastActivity, tokens: usage.tokens, quota: quota, activities: activities,
            phase: state == .running ? waiting ?? state : state, dailyUsage: usage.dailyUsage,
            isDailyUsagePartial: usage.isPartial, hasAmbiguousUsageProvider: hasAmbiguousUsageProvider, usageLimitAt: usageLimitAt)
    }

    private static func isLimitError(_ payload: [String: Any]) -> Bool {
        let error = (payload["error"] as? [String: Any]) ?? payload
        let code = (error["codex_error_info"] ?? error["codexErrorInfo"] ?? error["code"]) as? String
        return code == "usage_limit_reached" || code == "usage_limit_exceeded" || code == "usageLimitExceeded"
    }

    private mutating func consumeMetadata(_ payload: [String: Any], recordTimestamp: Any?, observedAt now: Date?) {
        let stamp = Self.timestamp(payload["timestamp"]) ?? Self.timestamp(recordTimestamp)
        if let stamp, let now, stamp > now { return }
        if let value = payload["id"] as? String, !value.isEmpty {
            id = String(value.prefix(160))
            hasSessionID = true
        }
        if let cwd = payload["cwd"] as? String { project = String(cwd.prefix(2048)) }
        if let provider = Self.identifier(payload["model_provider"], maximumLength: 120) {
            if modelProvider != provider, usage.tokens != nil { hasAmbiguousUsageProvider = true }
            modelProvider = provider
            if !CodexSessionSnapshot.canReportSubscriptionQuota(provider) { quota = nil }
        }
        if let stamp {
            startedAt = min(startedAt ?? stamp, stamp)
            updateModel(payload["model"], at: stamp)
        }

        let creatorPresent = (payload["creator_account_id"] as? String)?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty == false
        if payload.keys.contains("creator_account_id") {
            hasSubscriptionIdentity = hasSubscriptionIdentity == true || creatorPresent
        }
        if creatorPresent || isAccountScoped == true {
            isAccountScoped = true
        } else if let scoped = payload["account_scoped"] as? NSNumber, CFGetTypeID(scoped) == CFBooleanGetTypeID() {
            isAccountScoped = scoped.boolValue
        }

        let source = payload["source"] as? [String: Any]
        let sourceName = (payload["source"] as? String) ?? (source?["custom"] as? String)
        let threadSource = payload["thread_source"] as? String
        let subagent = source?["subagent"] as? [String: Any]
        if threadSource == "guardian_review" || subagent?["other"] as? String == "guardian"
            || source?["internal"] as? String == "guardian" || sourceName == "internal_guardian" {
            role = .guardian
            if let parent = Self.identifier(payload["parent_thread_id"], maximumLength: 160) { guardianParentID = parent }
        } else if ["memory_consolidation", "daemon"].contains(threadSource ?? "") || source?["internal"] != nil
                    || ["memory_consolidation", "internal_memory_consolidation", "daemon"].contains(sourceName ?? "") {
            role = .background
        } else if threadSource == "subagent" || source?["subagent"] != nil || sourceName == "subagent" {
            role = .child
        }
        if payload["forked_from_id"] is String || payload["history_base"] is [String: Any] {
            if inheritedHistoryBefore == nil {
                inheritedHistoryBefore = stamp
                usage.markGap()
            }
        }
    }

    private mutating func consumeTokenCount(_ payload: [String: Any], at stamp: Date) {
        if let info = payload["info"] as? [String: Any],
           matchesUsageTurn(payload["turn_id"] ?? info["turn_id"]), usage.consumeLegacy(
            total: CodexTokens(usage: info["total_token_usage"]), last: CodexTokens(usage: info["last_token_usage"]),
            at: stamp, model: Self.identifier(info["model"], maximumLength: 120) ?? modelForUsage(at: stamp),
            turnStartedAt: lastStartAt
        ) {
            touchUsage(stamp)
        }
        guard CodexSessionSnapshot.canReportSubscriptionQuota(modelProvider),
              let limits = payload["rate_limits"] as? [String: Any],
              limits["limit_id"] == nil || limits["limit_id"] is NSNull || limits["limit_id"] as? String == "codex",
              quota.map({ stamp >= $0.reportedAt }) ?? true else { return }
        let primary = Self.window(limits["primary"]), secondary = Self.window(limits["secondary"])
        if primary != nil || secondary != nil {
            quota = CodexQuotaSnapshot(reportedAt: stamp, limitID: limits["limit_id"] as? String,
                        plan: Self.identifier(limits["plan_type"], maximumLength: 60), primary: primary, secondary: secondary)
        }
    }

    private mutating func consumeResponseUsage(_ payload: [String: Any], at stamp: Date) {
        guard let responseID = Self.identifier(payload["response_id"], maximumLength: 160),
              let reported = CodexTokens(usage: payload["usage"]) else { return }
        guard matchesUsageTurn(payload["turn_id"]) else {
            usage.markPartial(at: stamp)
            return
        }
        let responseModel = Self.identifier(payload["model"], maximumLength: 120)
        if usage.consumeResponse(reported, cumulative: CodexTokens(usage: payload["thread_token_usage"]),
                                 id: responseID, at: stamp, model: responseModel ?? modelForUsage(at: stamp),
                                 turnStartedAt: lastStartAt) {
            updateModel(responseModel, at: stamp)
            touchUsage(stamp)
        }
    }

    private func matchesUsageTurn(_ rawID: Any?) -> Bool {
        guard let turnID, let reported = Self.identifier(rawID, maximumLength: 160) else { return true }
        return reported == turnID
    }

    private func modelForUsage(at stamp: Date) -> String? {
        guard modelAt <= stamp, lastStartAt.map({ modelAt >= $0 }) ?? true else { return nil }
        return model
    }

    private mutating func updateModel(_ value: Any?, at stamp: Date) {
        guard stamp >= modelAt, stamp >= lifecycleAt, let value = Self.identifier(value, maximumLength: 120) else { return }
        model = value
        modelAt = stamp
    }

    private static func timestamp(_ rawValue: Any?) -> Date? {
        guard let value = rawValue as? String, value.utf8.count <= 64 else { return nil }
        return (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(value))
            ?? (try? Date.ISO8601FormatStyle().parse(value))
    }

    private static func identifier(_ rawValue: Any?, maximumLength: Int) -> String? {
        guard let value = rawValue as? String, !value.isEmpty, value.utf8.count <= maximumLength,
              !value.contains("://"), !value.lowercased().hasPrefix("sk-"),
              value.unicodeScalars.allSatisfy({ CharacterSet.alphanumerics.contains($0) || "-_./:+".unicodeScalars.contains($0) }) else { return nil }
        return value
    }

    private static func blockingRequest(_ name: String) -> CodexTaskPhase? {
        switch name {
        case "request_permissions", "functions.request_permissions": return .waitingForApproval
        case "request_user_input", "functions.request_user_input": return .waitingForInput
        default: return nil
        }
    }

    private mutating func touch(_ date: Date) {
        if startedAt == nil || date < startedAt! { startedAt = date }
        if lastActivity == nil || date > lastActivity! { lastActivity = date }
    }

    private func isTurnInProgress(at date: Date) -> Bool {
        date >= lifecycleAt && state != .completed && state != .stopped
    }

    private mutating func touchUsage(_ date: Date) {
        guard isTurnInProgress(at: date) else { return }
        touch(date)
        state = .running
    }

    private mutating func recordProgress(_ kind: CodexActivity.Kind, at date: Date, itemID: String? = nil) {
        guard isTurnInProgress(at: date) else { return }
        if kind == .thinking, let itemID, !itemID.isEmpty, itemID.utf8.count <= 160 {
            // Codex emits the same reasoning item in both item_completed and response_item.
            guard !recentReasoningIDs.contains(itemID) else { return }
            recentReasoningIDs.append(itemID)
            if recentReasoningIDs.count > 32 { recentReasoningIDs.removeFirst() }
        }
        let meta = Self.defaultMeta(for: kind)
        activity(kind, at: date, module: meta.module, detail: meta.detail)
        state = .running
    }
    private mutating func activity(_ kind: CodexActivity.Kind, at date: Date, module: String? = nil, detail: String? = nil) {
        touch(date)
        let item = CodexActivity(timestamp: date, kind: kind, module: module, detail: detail)
        if !activities.contains(item) { activities.append(item) }
        activities.sort { $0.timestamp < $1.timestamp }
        if activities.count > 8 { activities.removeFirst(activities.count - 8) }
    }
    private static func classifyToolCall(_ rawName: String, namespace: String?) -> (kind: CodexActivity.Kind, module: String?, detail: String?) {
        let name = String(rawName.prefix(80))
        let lower = name.lowercased()
        if lower == "request_permissions" || lower == "functions.request_permissions" {
            return (.tool, "Codex · 权限审批", "等待你确认授权请求")
        }
        if lower == "request_user_input" || lower == "functions.request_user_input" {
            return (.tool, "Codex · 交互确认", "等待你补充回复")
        }
        if let kind = specializedToolKind(lower, namespace: namespace) {
            let meta = defaultMeta(for: kind)
            return (kind, meta.module, meta.detail)
        }
        if lower.hasPrefix("mcp__") {
            let parts = name.dropFirst(5).split(separator: "_", maxSplits: 1, omittingEmptySubsequences: true)
            let server = parts.first.map(String.init) ?? "MCP"
            let tool = parts.count > 1 ? String(parts[1]).trimmingCharacters(in: CharacterSet(charactersIn: "_")) : name
            return (.tool, "MCP · \(server)", "正在调用 \(tool)")
        }
        if lower.contains("exec") || lower.contains("shell") || lower.contains("command") || lower.contains("terminal") {
            return (.command, "Codex · 终端命令", "正在执行命令 (\(name))")
        }
        if lower.contains("patch") || lower.contains("edit") || lower.contains("write") {
            return (.fileChange, "Codex · 代码修改", "正在修改文件 (\(name))")
        }
        if lower.contains("read") || lower.contains("search") || lower.contains("grep") || lower.contains("find") {
            return (.fileLookup, "Codex · 代码检索", "正在查阅代码 (\(name))")
        }
        return (.tool, "Codex · 工具模块", "正在调用 \(name)")
    }
    private static func defaultMeta(for kind: CodexActivity.Kind) -> (module: String?, detail: String?) {
        switch kind {
        case .command: return ("Codex · 终端", "正在执行终端命令")
        case .fileChange: return ("Codex · 文件", "正在修改工作区文件")
        case .tool: return ("Codex · 工具", "正在调用工具模块")
        case .message: return ("Codex · 回复", "正在生成回复")
        case .thinking: return ("Codex · 推理", "正在分析与规划步骤")
        case .compaction: return ("Codex · 上下文", "正在压缩上下文")
        case .planning: return ("Codex · 任务计划", "正在更新任务计划")
        case .fileLookup: return ("Codex · 文件查阅", "正在读取或检索工作区文件")
        case .webSearch: return ("Codex · 联网检索", "正在搜索或查阅网页")
        case .viewingImage: return ("Codex · 图片", "正在查看图片")
        case .collaboration: return ("Codex · 子任务协作", "正在协调子任务")
        case .waitingForTool: return ("Codex · 等待工具", "正在等待工具返回")
        case .reviewing: return ("Codex · 自动审批", "正在自动审核授权请求")
        case .toolFailed: return ("Codex · 工具失败", "工具执行失败")
        case .started, .completed, .stopped: return (nil, nil)
        }
    }
    private static func specializedToolKind(_ name: String, namespace: String? = nil) -> CodexActivity.Kind? {
        if name == "sleep", namespace == "clock" { return .waitingForTool }
        if namespace == "collaboration" { return .collaboration }
        switch name {
        case "update_plan", "functions.update_plan": return .planning
        case "read_file", "view_file", "list_dir", "list_files", "search_code": return .fileLookup
        case "web.search", "web.run", "web_search", "search_web": return .webSearch
        case "view_image", "functions.view_image": return .viewingImage
        case "spawn_agent", "send_input", "wait_agent", "resume_agent", "close_agent",
             "collaboration.spawn_agent", "collaboration.send_message", "collaboration.wait_agent",
             "collaboration.followup_task", "collaboration.interrupt_agent": return .collaboration
        case "wait", "functions.wait", "clock.sleep": return .waitingForTool
        default: return nil
        }
    }
    private static func kind(for item: [String: Any]) -> CodexActivity.Kind? {
        let failed = item["status"] as? String == "failed"
        switch item["type"] as? String {
        case "CommandExecution", "command_execution": return failed ? .toolFailed : commandKind(item)
        case "FileChange", "file_change": return failed ? .toolFailed : .fileChange
        case "McpToolCall", "mcp_tool_call":
            if failed { return .toolFailed }
            return (item["tool"] as? String).flatMap { specializedToolKind($0.lowercased()) } ?? .tool
        case "function_call", "custom_tool_call": return .tool
        case "AgentMessage", "agent_message": return .message
        case "message": return item["role"] as? String == "assistant" ? .message : nil
        case "Reasoning", "reasoning": return .thinking
        case "ContextCompaction", "context_compaction": return .compaction
        case "Plan", "plan": return .planning
        case "WebSearch", "web_search", "web_search_call": return .webSearch
        case "ImageView", "image_view": return .viewingImage
        case "CollabToolCall", "CollabAgentToolCall", "collab_agent_tool_call": return .collaboration
        case "Extension":
            return (item["kind"] as? String).flatMap { specializedToolKind($0) }
        default: return nil
        }
    }
    private static func legacyProgress(_ event: String, payload: [String: Any]) -> CodexActivity.Kind? {
        let failed = payload["status"] as? String == "failed"
        switch event {
        case "agent_message": return .message
        case "agent_reasoning", "agent_reasoning_delta": return .thinking
        case "context_compacted": return .compaction
        case "exec_command_begin", "exec_command_end": return failed ? .toolFailed : commandKind(payload)
        case "patch_apply_begin", "patch_apply_end": return failed ? .toolFailed : .fileChange
        case "mcp_tool_call_begin", "mcp_tool_call_end": return failed ? .toolFailed : .tool
        case "web_search_begin", "web_search_end": return .webSearch
        default: return nil
        }
    }

    private static func commandKind(_ payload: [String: Any]) -> CodexActivity.Kind {
        // Codex's parsed categories describe the activity without reading command text or filenames.
        let commands = payload["parsed_cmd"] as? [[String: Any]] ?? []
        let lookup = !commands.isEmpty && commands.allSatisfy {
            ["read", "list_files", "search"].contains($0["type"] as? String ?? "")
        }
        return lookup ? .fileLookup : .command
    }
    private static func window(_ value: Any?) -> CodexQuotaWindow? {
        guard let data = value as? [String: Any], let percent = data["used_percent"] as? NSNumber,
              CFGetTypeID(percent) != CFBooleanGetTypeID(), percent.doubleValue.isFinite,
              (0...100).contains(percent.doubleValue), let minutes = CodexTokens.count(data["window_minutes"]), minutes > 0, minutes <= 525_600 else { return nil }
        let date = (data["resets_at"] as? NSNumber).flatMap { value -> Date? in
            guard CFGetTypeID(value) != CFBooleanGetTypeID(), value.doubleValue.isFinite, value.doubleValue > 0 else { return nil }
            return Date(timeIntervalSince1970: value.doubleValue)
        }
        return CodexQuotaWindow(usedPercent: percent.doubleValue, durationMinutes: Int(minutes), resetsAt: date)
    }
}
