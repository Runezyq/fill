import Foundation

public enum AutomationTrigger: String, Codable, Equatable, Sendable, CaseIterable, Identifiable {
    case taskCompleted
    case waitingForApproval
    case quotaRecovered

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .taskCompleted: return "长任务完成时"
        case .waitingForApproval: return "等待审批超时"
        case .quotaRecovered: return "受限额度恢复可用"
        }
    }
}

public enum AutomationActionKind: String, Codable, Equatable, Sendable, CaseIterable, Identifiable {
    case appleShortcut
    case systemSound
    case localWebhook

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .appleShortcut: return "运行 Apple 快捷指令"
        case .systemSound: return "播放系统提示音"
        case .localWebhook: return "触发本地 Webhook"
        }
    }

    public var targetPlaceholder: String {
        switch self {
        case .appleShortcut: return "快捷指令名称（例如：AI完成提醒）"
        case .systemSound: return "Glass / Hero / Ping / Purr / Submarine"
        case .localWebhook: return "http://127.0.0.1:8123/api/webhook/tokenfield"
        }
    }
}

public struct AutomationHookRule: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var enabled: Bool
    public var trigger: AutomationTrigger
    public var actionKind: AutomationActionKind
    public var targetValue: String
    public var cooldownSeconds: TimeInterval

    public init(
        id: String = UUID().uuidString,
        name: String,
        enabled: Bool = true,
        trigger: AutomationTrigger,
        actionKind: AutomationActionKind,
        targetValue: String,
        cooldownSeconds: TimeInterval = 60
    ) {
        self.id = id
        self.name = name
        self.enabled = enabled
        self.trigger = trigger
        self.actionKind = actionKind
        self.targetValue = targetValue
        self.cooldownSeconds = cooldownSeconds
    }

    public static let defaultPresets: [AutomationHookRule] = [
        AutomationHookRule(
            id: "preset-sound-approval",
            name: "审批卡住播提示音",
            enabled: false,
            trigger: .waitingForApproval,
            actionKind: .systemSound,
            targetValue: "Glass",
            cooldownSeconds: 60
        ),
        AutomationHookRule(
            id: "preset-shortcut-done",
            name: "长任务完成调快捷指令",
            enabled: false,
            trigger: .taskCompleted,
            actionKind: .appleShortcut,
            targetValue: "Fill 完成通知",
            cooldownSeconds: 120
        )
    ]
}

public struct AutomationHookExecution: Equatable, Sendable {
    public let rule: AutomationHookRule
    public let eventTitle: String
    public let eventBody: String
    public let occurredAt: Date

    public init(rule: AutomationHookRule, eventTitle: String, eventBody: String, occurredAt: Date) {
        self.rule = rule
        self.eventTitle = eventTitle
        self.eventBody = eventBody
        self.occurredAt = occurredAt
    }
}

/// Pure automation rule matcher & sandbox-safe Apple Shortcuts URL builder.
public enum TaskAutomationEngine {
    public static func evaluate(
        events: [SentinelAlertEvent],
        rules: [AutomationHookRule],
        lastFiredByRule: inout [String: Date],
        now: Date = Date()
    ) -> [AutomationHookExecution] {
        guard !events.isEmpty, !rules.isEmpty else { return [] }
        var executions: [AutomationHookExecution] = []

        for event in events {
            guard let trigger = mapTrigger(event.kind) else { continue }
            for rule in rules where rule.enabled && rule.trigger == trigger {
                let target = rule.targetValue.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !target.isEmpty else { continue }
                let cooldown = max(10, rule.cooldownSeconds)
                if let last = lastFiredByRule[rule.id], now.timeIntervalSince(last) < cooldown {
                    continue
                }
                lastFiredByRule[rule.id] = now
                executions.append(AutomationHookExecution(
                    rule: rule,
                    eventTitle: event.title,
                    eventBody: event.body,
                    occurredAt: now
                ))
            }
        }
        return executions
    }

    public static func shortcutURL(name: String, inputText: String) -> URL? {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }
        var comps = URLComponents()
        comps.scheme = "shortcuts"
        comps.host = "run-shortcut"
        comps.queryItems = [
            URLQueryItem(name: "name", value: trimmed),
            URLQueryItem(name: "input", value: "text"),
            URLQueryItem(name: "text", value: inputText)
        ]
        return comps.url
    }

    private static func mapTrigger(_ kind: SentinelAlertKind) -> AutomationTrigger? {
        switch kind {
        case .stuckApproval: return .waitingForApproval
        case .longTaskFinished: return .taskCompleted
        case .quotaRecovered: return .quotaRecovered
        case .test: return nil
        }
    }
}
