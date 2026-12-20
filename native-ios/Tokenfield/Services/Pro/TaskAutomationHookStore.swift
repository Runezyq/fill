#if os(macOS)
import AppKit
import Foundation
import Observation
import TokenfieldCore

/// Executes App Sandbox–compliant local automation hooks (Apple Shortcuts, System Sound, Local Webhook)
/// when Agent tasks finish, stall on approval, or quota recovers. Zero background work when all rules are off.
@MainActor
@Observable
final class TaskAutomationHookStore {
    private static let rulesKey = "pro.automation-hooks.rules.v1"

    private let defaults: UserDefaults
    private let session: URLSession
    private var trackerState = SentinelTrackerState()
    private var lastFiredByRule: [String: Date] = [:]

    var rules: [AutomationHookRule] {
        didSet { persist() }
    }

    private(set) var lastExecutionNote: String?

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 6
        self.session = URLSession(configuration: cfg)

        if let data = defaults.data(forKey: Self.rulesKey),
           let decoded = try? JSONDecoder().decode([AutomationHookRule].self, from: data) {
            self.rules = decoded
        } else {
            self.rules = AutomationHookRule.defaultPresets
        }
    }

    func evaluate(
        codexSnapshot: CodexMonitorSnapshot?,
        antigravitySnapshot: AntigravityMonitorSnapshot?,
        claudeCodeSnapshot: ClaudeCodeMonitorSnapshot?,
        statusSummary: CodexStatusSummary,
        activityEnabled: Bool,
        now: Date = Date()
    ) {
        guard activityEnabled, rules.contains(where: { $0.enabled }) else { return }

        var inputs: [SentinelSessionInput] = []
        for s in codexSnapshot?.sessions.prefix(10) ?? [] {
            inputs.append(.init(id: "codex-\(s.id)", sourceName: "Codex", title: s.title, phase: s.phase(at: now), startedAt: s.startedAt, lastActivityAt: s.lastActivityAt))
        }
        for s in antigravitySnapshot?.sessions.prefix(10) ?? [] {
            inputs.append(.init(id: "agy-\(s.id)", sourceName: "Antigravity", title: s.title, phase: s.phase(at: now), startedAt: s.startedAt, lastActivityAt: s.lastActivityAt))
        }
        for s in claudeCodeSnapshot?.sessions.prefix(10) ?? [] {
            inputs.append(.init(id: "claude-\(s.id)", sourceName: "Claude Code", title: s.title, phase: s.phase(at: now), startedAt: s.startedAt, lastActivityAt: s.lastActivityAt))
        }

        // Reuse the privacy-safe sentinel transition detector with a synthetic local config.
        let syntheticConfig = SentinelRuleConfig(
            enabled: true,
            channelKind: .customJSON,
            webhookURL: "http://localhost/local-hook",
            stuckApprovalSeconds: 45,
            notifyTaskCompleted: true,
            minTaskDurationForCompletion: 120,
            notifyQuotaRecovered: true
        )
        let events = RemoteSentinelEngine.evaluate(
            sessions: inputs,
            statusSummary: statusSummary,
            config: syntheticConfig,
            state: &trackerState,
            now: now
        )
        guard !events.isEmpty else { return }

        let executions = TaskAutomationEngine.evaluate(
            events: events,
            rules: rules,
            lastFiredByRule: &lastFiredByRule,
            now: now
        )
        for exec in executions {
            run(execution: exec)
        }
    }

    func testRule(_ rule: AutomationHookRule) {
        let exec = AutomationHookExecution(
            rule: rule,
            eventTitle: "Fill 自动化测试",
            eventBody: "规则「\(rule.name)」测试触发成功。",
            occurredAt: Date()
        )
        run(execution: exec)
    }

    func addRule(_ rule: AutomationHookRule) {
        rules.append(rule)
    }

    func removeRule(id: String) {
        rules.removeAll { $0.id == id }
    }

    private func run(execution: AutomationHookExecution) {
        let rule = execution.rule
        let target = rule.targetValue.trimmingCharacters(in: .whitespacesAndNewlines)
        switch rule.actionKind {
        case .systemSound:
            let soundName = target.isEmpty ? "Glass" : target
            if let sound = NSSound(named: NSSound.Name(soundName)) {
                sound.play()
                lastExecutionNote = "已播放提示音「\(soundName)」"
            } else {
                NSSound.beep()
                lastExecutionNote = "未找到「\(soundName)」，已播放默认提示音"
            }
        case .appleShortcut:
            if let url = TaskAutomationEngine.shortcutURL(name: target, inputText: "\(execution.eventTitle)：\(execution.eventBody)") {
                NSWorkspace.shared.open(url)
                lastExecutionNote = "已触发快捷指令「\(target)」"
            } else {
                lastExecutionNote = "快捷指令名称为空"
            }
        case .localWebhook:
            guard let url = URL(string: target), let scheme = url.scheme?.lowercased(), (scheme == "http" || scheme == "https") else {
                lastExecutionNote = "Webhook 地址无效"
                return
            }
            var request = URLRequest(url: url)
            request.httpMethod = "POST"
            request.setValue("application/json; charset=utf-8", forHTTPHeaderField: "Content-Type")
            let bodyObj: [String: Any] = [
                "app": "Fill",
                "rule": rule.name,
                "trigger": rule.trigger.rawValue,
                "title": execution.eventTitle,
                "body": execution.eventBody,
                "timestamp": DateCodec.iso(execution.occurredAt)
            ]
            request.httpBody = try? JSONSerialization.data(withJSONObject: bodyObj)
            let session = self.session
            Task {
                do {
                    let (_, resp) = try await session.data(for: request)
                    let code = (resp as? HTTPURLResponse)?.statusCode ?? 200
                    await MainActor.run {
                        self.lastExecutionNote = "已调用本地 Webhook（HTTP \(code)）"
                    }
                } catch {
                    await MainActor.run {
                        self.lastExecutionNote = "Webhook 调用失败：\(error.localizedDescription)"
                    }
                }
            }
        }
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(rules) {
            defaults.set(data, forKey: Self.rulesKey)
        }
    }
}
#endif
