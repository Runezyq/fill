import Foundation

/// Supported outbound phone/team push channels (zero private backend required; user-owned URL).
public enum SentinelChannelKind: String, Codable, Equatable, Sendable, CaseIterable, Identifiable {
    case bark
    case feishu
    case dingtalk
    case wecom
    case customJSON

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .bark: return "Bark（iPhone 推送）"
        case .feishu: return "飞书机器人"
        case .dingtalk: return "钉钉机器人"
        case .wecom: return "企业微信机器人"
        case .customJSON: return "自定义 JSON Webhook"
        }
    }

    public var placeholderURL: String {
        switch self {
        case .bark: return "https://api.day.app/你的DeviceKey/"
        case .feishu: return "https://open.feishu.cn/open-apis/bot/v2/hook/..."
        case .dingtalk: return "https://oapi.dingtalk.com/robot/send?access_token=..."
        case .wecom: return "https://qyapi.weixin.qq.com/cgi-bin/webhook/send?key=..."
        case .customJSON: return "https://example.com/webhook/tokenfield"
        }
    }
}

public struct SentinelRuleConfig: Codable, Equatable, Sendable {
    public var enabled: Bool
    public var channelKind: SentinelChannelKind
    public var webhookURL: String
    /// Alert when an agent stays in waitingForApproval / waitingForInput longer than this threshold.
    public var stuckApprovalSeconds: TimeInterval
    /// Notify when a long-running task finishes (only when duration >= minTaskDurationForCompletion).
    public var notifyTaskCompleted: Bool
    public var minTaskDurationForCompletion: TimeInterval
    /// Notify when constrained Codex quota genuinely becomes usable again (respects 7d-exhausted gate).
    public var notifyQuotaRecovered: Bool

    public init(
        enabled: Bool = false,
        channelKind: SentinelChannelKind = .bark,
        webhookURL: String = "",
        stuckApprovalSeconds: TimeInterval = 45,
        notifyTaskCompleted: Bool = false,
        minTaskDurationForCompletion: TimeInterval = 180,
        notifyQuotaRecovered: Bool = true
    ) {
        self.enabled = enabled
        self.channelKind = channelKind
        self.webhookURL = webhookURL
        self.stuckApprovalSeconds = stuckApprovalSeconds
        self.notifyTaskCompleted = notifyTaskCompleted
        self.minTaskDurationForCompletion = minTaskDurationForCompletion
        self.notifyQuotaRecovered = notifyQuotaRecovered
    }

    public var sanitizedWebhookURL: URL? {
        let trimmed = webhookURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty,
              let url = URL(string: trimmed),
              let scheme = url.scheme?.lowercased(),
              (scheme == "https" || scheme == "http"),
              url.host != nil else {
            return nil
        }
        return url
    }
}

public struct SentinelSessionInput: Equatable, Sendable {
    public var id: String
    public var sourceName: String
    public var title: String
    public var phase: CodexTaskPhase
    public var startedAt: Date?
    public var lastActivityAt: Date?

    public init(
        id: String,
        sourceName: String,
        title: String,
        phase: CodexTaskPhase,
        startedAt: Date? = nil,
        lastActivityAt: Date? = nil
    ) {
        self.id = id
        self.sourceName = sourceName
        self.title = title
        self.phase = phase
        self.startedAt = startedAt
        self.lastActivityAt = lastActivityAt
    }
}

public enum SentinelAlertKind: String, Codable, Equatable, Sendable {
    case stuckApproval
    case longTaskFinished
    case quotaRecovered
    case test
}

public struct SentinelAlertEvent: Equatable, Sendable {
    public var dedupeKey: String
    public var kind: SentinelAlertKind
    public var title: String
    public var body: String
    public var sourceName: String
    public var occurredAt: Date

    public init(
        dedupeKey: String,
        kind: SentinelAlertKind,
        title: String,
        body: String,
        sourceName: String,
        occurredAt: Date
    ) {
        self.dedupeKey = dedupeKey
        self.kind = kind
        self.title = title
        self.body = body
        self.sourceName = sourceName
        self.occurredAt = occurredAt
    }
}

public struct SentinelTrackerState: Codable, Equatable, Sendable {
    public var waitingSinceBySession: [String: Date]
    public var alertedStuckSessionKeys: Set<String>
    public var lastPhaseBySession: [String: String]
    public var alertedCompletedSessionKeys: Set<String>
    public var wasQuotaBlocked: Bool
    public var lastRecoveryBucket: String?

    public init(
        waitingSinceBySession: [String: Date] = [:],
        alertedStuckSessionKeys: Set<String> = [],
        lastPhaseBySession: [String: String] = [:],
        alertedCompletedSessionKeys: Set<String> = [],
        wasQuotaBlocked: Bool = false,
        lastRecoveryBucket: String? = nil
    ) {
        self.waitingSinceBySession = waitingSinceBySession
        self.alertedStuckSessionKeys = alertedStuckSessionKeys
        self.lastPhaseBySession = lastPhaseBySession
        self.alertedCompletedSessionKeys = alertedCompletedSessionKeys
        self.wasQuotaBlocked = wasQuotaBlocked
        self.lastRecoveryBucket = lastRecoveryBucket
    }
}

public struct SentinelHTTPPayload: Equatable, Sendable {
    public var url: URL
    public var method: String
    public var headers: [String: String]
    public var body: Data

    public init(url: URL, method: String = "POST", headers: [String: String], body: Data) {
        self.url = url
        self.method = method
        self.headers = headers
        self.body = body
    }
}

/// Pure, privacy-safe remote push decision & payload builder.
/// Never transmits chat messages, prompts, command arguments, or source code.
public enum RemoteSentinelEngine {
    public static func evaluate(
        sessions: [SentinelSessionInput],
        statusSummary: CodexStatusSummary,
        config: SentinelRuleConfig,
        state: inout SentinelTrackerState,
        now: Date = Date()
    ) -> [SentinelAlertEvent] {
        guard config.enabled, config.sanitizedWebhookURL != nil else {
            return []
        }

        var events: [SentinelAlertEvent] = []
        let activeIDs = Set(sessions.map(\.id))
        let threshold = max(10, config.stuckApprovalSeconds)

        for session in sessions {
            let previousPhaseRaw = state.lastPhaseBySession[session.id]
            let isWaiting = session.phase == .waitingForApproval || session.phase == .waitingForInput

            if isWaiting {
                let waitingStart = state.waitingSinceBySession[session.id] ?? session.lastActivityAt ?? now
                if state.waitingSinceBySession[session.id] == nil {
                    state.waitingSinceBySession[session.id] = waitingStart
                }
                let waited = now.timeIntervalSince(waitingStart)
                let stamp = Int(waitingStart.timeIntervalSince1970)
                let dedupeKey = "stuck|\(session.id)|\(stamp)"
                if waited >= threshold, !state.alertedStuckSessionKeys.contains(dedupeKey) {
                    state.alertedStuckSessionKeys.insert(dedupeKey)
                    let actionLabel = session.phase == .waitingForApproval ? "等待审批" : "等待回复"
                    let mins = max(1, Int((waited / 60).rounded()))
                    let waitedText = waited < 90 ? "\(Int(waited)) 秒" : "\(mins) 分钟"
                    events.append(SentinelAlertEvent(
                        dedupeKey: dedupeKey,
                        kind: .stuckApproval,
                        title: "[\(session.sourceName)] 任务\(actionLabel)",
                        body: "「\(shortTitle(session.title))」已\(actionLabel) \(waitedText)，需要你回到电脑确认。",
                        sourceName: session.sourceName,
                        occurredAt: now
                    ))
                }
            } else {
                state.waitingSinceBySession.removeValue(forKey: session.id)
            }

            if config.notifyTaskCompleted,
               previousPhaseRaw == CodexTaskPhase.running.rawValue,
               session.phase == .completed {
                let duration = session.startedAt.map { now.timeIntervalSince($0) } ?? 0
                if duration >= config.minTaskDurationForCompletion {
                    let finishBucket = Int((session.lastActivityAt ?? now).timeIntervalSince1970 / 60)
                    let dedupeKey = "done|\(session.id)|\(finishBucket)"
                    if !state.alertedCompletedSessionKeys.contains(dedupeKey) {
                        state.alertedCompletedSessionKeys.insert(dedupeKey)
                        let mins = max(1, Int((duration / 60).rounded()))
                        events.append(SentinelAlertEvent(
                            dedupeKey: dedupeKey,
                            kind: .longTaskFinished,
                            title: "[\(session.sourceName)] 长任务已完成",
                            body: "「\(shortTitle(session.title))」耗时约 \(mins) 分钟，现已执行完毕。",
                            sourceName: session.sourceName,
                            occurredAt: now
                        ))
                    }
                }
            }

            state.lastPhaseBySession[session.id] = session.phase.rawValue
        }

        // Prune vanished sessions to keep state tiny.
        state.waitingSinceBySession = state.waitingSinceBySession.filter { activeIDs.contains($0.key) }
        if state.alertedStuckSessionKeys.count > 120 {
            state.alertedStuckSessionKeys = Set(state.alertedStuckSessionKeys.suffix(60))
        }
        if state.alertedCompletedSessionKeys.count > 120 {
            state.alertedCompletedSessionKeys = Set(state.alertedCompletedSessionKeys.suffix(60))
        }

        // Quota recovery gate: strict 3-state model (blocked / usable / unknown).
        // Exhausted evidence remains blocking until its future resetsAt even if Codex stops logging (>300s).
        // Recovery ONLY fires when BOTH 5h AND 7d windows are present, current, and > 0% (never `?? true`).
        func isWindowBlocked(_ reading: CodexStatusSummary.QuotaReading?) -> Bool {
            guard let reading, reading.observation.remaining <= 0 else { return false }
            if let resetsAt = reading.observation.resetsAt {
                return now < resetsAt
            }
            return reading.isCurrent
        }
        let fiveBlocked = isWindowBlocked(statusSummary.fiveHour)
        let weekBlocked = isWindowBlocked(statusSummary.weekly)
        let blockedNow = fiveBlocked || weekBlocked

        if blockedNow {
            state.wasQuotaBlocked = true
        } else if config.notifyQuotaRecovered, state.wasQuotaBlocked {
            guard let five = statusSummary.fiveHour, five.isCurrent, five.observation.remaining > 0,
                  let week = statusSummary.weekly, week.isCurrent, week.observation.remaining > 0 else {
                // Unknown / incomplete state: keep `wasQuotaBlocked = true` and do not fire a false recovery push.
                return events
            }
            let bucket = "\(Int(now.timeIntervalSince1970 / 1800))"
            state.wasQuotaBlocked = false
            if state.lastRecoveryBucket != bucket {
                state.lastRecoveryBucket = bucket
                let fivePct = Int(five.observation.remaining.rounded())
                let weekPct = Int(week.observation.remaining.rounded())
                events.append(SentinelAlertEvent(
                    dedupeKey: "quota-recovered|\(bucket)",
                    kind: .quotaRecovered,
                    title: "[Codex] 额度已恢复可用",
                    body: "所有受限窗口已恢复，当前 5h 剩余 \(fivePct)% · 7d 剩余 \(weekPct)%。",
                    sourceName: "Codex",
                    occurredAt: now
                ))
            }
        }

        return events
    }

    public static func testEvent(now: Date = Date()) -> SentinelAlertEvent {
        SentinelAlertEvent(
            dedupeKey: "test|\(Int(now.timeIntervalSince1970))",
            kind: .test,
            title: "Fill 哨兵推送测试",
            body: "配置成功！当 Agent 卡在审批或额度恢复可用时，你将在此收到脱敏推送。",
            sourceName: "Fill",
            occurredAt: now
        )
    }

    public static func buildPayload(event: SentinelAlertEvent, config: SentinelRuleConfig) -> SentinelHTTPPayload? {
        guard let url = config.sanitizedWebhookURL else { return nil }
        let jsonObject: [String: Any]
        switch config.channelKind {
        case .bark:
            jsonObject = [
                "title": event.title,
                "body": event.body,
                "group": "Fill",
                "level": event.kind == .stuckApproval ? "timeSensitive" : "active"
            ]
        case .feishu:
            jsonObject = [
                "msg_type": "text",
                "content": ["text": "\(event.title)\n\(event.body)"]
            ]
        case .dingtalk, .wecom:
            jsonObject = [
                "msgtype": "text",
                "text": ["content": "\(event.title)\n\(event.body)"]
            ]
        case .customJSON:
            jsonObject = [
                "app": "Fill",
                "kind": event.kind.rawValue,
                "source": event.sourceName,
                "title": event.title,
                "body": event.body,
                "timestamp": DateCodec.iso(event.occurredAt)
            ]
        }

        guard let data = try? JSONSerialization.data(withJSONObject: jsonObject, options: [.sortedKeys]) else {
            return nil
        }
        return SentinelHTTPPayload(
            url: url,
            method: "POST",
            headers: ["Content-Type": "application/json; charset=utf-8"],
            body: data
        )
    }

    private static func shortTitle(_ raw: String) -> String {
        let cleaned = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !cleaned.isEmpty else { return "当前会话" }
        if cleaned.count <= 26 { return cleaned }
        return String(cleaned.prefix(25)) + "…"
    }
}
