#if os(macOS)
import Foundation
import Observation
import TokenfieldCore

/// Runs privacy-safe outbound phone/team push alerts (Bark / Feishu / DingTalk / WeCom / Custom JSON).
/// Does zero network or timer work unless explicitly enabled by the user with a valid URL.
@MainActor
@Observable
final class RemoteSentinelStore {
    struct DeliveryRecord: Identifiable, Equatable {
        let id = UUID()
        let timestamp: Date
        let title: String
        let succeeded: Bool
        let detail: String
    }

    private static let configKey = "pro.remote-sentinel.config.v1"
    private static let stateKey = "pro.remote-sentinel.state.v1"

    private let defaults: UserDefaults
    private let session: URLSession
    private var trackerState: SentinelTrackerState
    private var isSending = false

    var config: SentinelRuleConfig {
        didSet { persistConfig() }
    }

    private(set) var isTesting = false
    private(set) var lastStatusMessage: String?
    private(set) var lastStatusIsError = false
    private(set) var recentDeliveries: [DeliveryRecord] = []

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 8
        cfg.timeoutIntervalForResource = 12
        self.session = URLSession(configuration: cfg)

        if let data = defaults.data(forKey: Self.configKey),
           let decoded = try? JSONDecoder().decode(SentinelRuleConfig.self, from: data) {
            self.config = decoded
        } else {
            self.config = SentinelRuleConfig()
        }

        if let data = defaults.data(forKey: Self.stateKey),
           let decoded = try? JSONDecoder().decode(SentinelTrackerState.self, from: data) {
            self.trackerState = decoded
        } else {
            self.trackerState = SentinelTrackerState()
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
        guard activityEnabled, config.enabled, config.sanitizedWebhookURL != nil else { return }

        var inputs: [SentinelSessionInput] = []
        if let codexSnapshot {
            for s in codexSnapshot.sessions.prefix(12) {
                inputs.append(SentinelSessionInput(
                    id: "codex-\(s.id)",
                    sourceName: "Codex",
                    title: s.title,
                    phase: s.phase(at: now),
                    startedAt: s.startedAt,
                    lastActivityAt: s.lastActivityAt
                ))
            }
        }
        if let antigravitySnapshot {
            for s in antigravitySnapshot.sessions.prefix(12) {
                inputs.append(SentinelSessionInput(
                    id: "agy-\(s.id)",
                    sourceName: "Antigravity",
                    title: s.title,
                    phase: s.phase(at: now),
                    startedAt: s.startedAt,
                    lastActivityAt: s.lastActivityAt
                ))
            }
        }
        if let claudeCodeSnapshot {
            for s in claudeCodeSnapshot.sessions.prefix(12) {
                inputs.append(SentinelSessionInput(
                    id: "claude-\(s.id)",
                    sourceName: "Claude Code",
                    title: s.title,
                    phase: s.phase(at: now),
                    startedAt: s.startedAt,
                    lastActivityAt: s.lastActivityAt
                ))
            }
        }

        let previousState = trackerState
        let events = RemoteSentinelEngine.evaluate(
            sessions: inputs,
            statusSummary: statusSummary,
            config: config,
            state: &trackerState,
            now: now
        )
        if trackerState != previousState {
            persistState()
        }
        guard !events.isEmpty else { return }

        let snapshotConfig = config
        Task {
            for event in events {
                await send(event: event, using: snapshotConfig)
            }
        }
    }

    func sendTestPush() async {
        guard config.sanitizedWebhookURL != nil else {
            lastStatusIsError = true
            lastStatusMessage = "请先填写有效的 http(s) Webhook 地址。"
            return
        }
        isTesting = true
        defer { isTesting = false }
        let event = RemoteSentinelEngine.testEvent()
        await send(event: event, using: config)
    }

    func sendBudgetAlert(id: String, title: String, body: String) {
        guard config.enabled, config.sanitizedWebhookURL != nil else { return }
        let event = SentinelAlertEvent(
            dedupeKey: "api-budget-\(id)",
            kind: .quotaRecovered,
            title: title,
            body: body,
            sourceName: "API 预算中心",
            occurredAt: Date()
        )
        let snapshotConfig = config
        Task {
            await send(event: event, using: snapshotConfig)
        }
    }

    private func send(event: SentinelAlertEvent, using config: SentinelRuleConfig) async {
        guard let payload = RemoteSentinelEngine.buildPayload(event: event, config: config) else {
            record(title: event.title, succeeded: false, detail: "Webhook 地址格式无效")
            return
        }
        var request = URLRequest(url: payload.url)
        request.httpMethod = payload.method
        request.httpBody = payload.body
        for (k, v) in payload.headers {
            request.setValue(v, forHTTPHeaderField: k)
        }

        do {
            let (_, response) = try await session.data(for: request)
            if let http = response as? HTTPURLResponse, (200...299).contains(http.statusCode) {
                record(title: event.title, succeeded: true, detail: "HTTP \(http.statusCode) 发送成功")
            } else if let http = response as? HTTPURLResponse {
                record(title: event.title, succeeded: false, detail: "服务端返回 HTTP \(http.statusCode)")
            } else {
                record(title: event.title, succeeded: true, detail: "已发送")
            }
        } catch {
            record(title: event.title, succeeded: false, detail: error.localizedDescription)
        }
    }

    private func record(title: String, succeeded: Bool, detail: String) {
        lastStatusIsError = !succeeded
        lastStatusMessage = succeeded ? "已推送：\(title)（\(detail)）" : "推送失败：\(detail)"
        recentDeliveries.insert(
            DeliveryRecord(timestamp: Date(), title: title, succeeded: succeeded, detail: detail),
            at: 0
        )
        if recentDeliveries.count > 12 {
            recentDeliveries = Array(recentDeliveries.prefix(12))
        }
    }

    private func persistConfig() {
        if let data = try? JSONEncoder().encode(config) {
            defaults.set(data, forKey: Self.configKey)
        }
    }

    private func persistState() {
        if let data = try? JSONEncoder().encode(trackerState) {
            defaults.set(data, forKey: Self.stateKey)
        }
    }
}
#endif
