#if os(macOS)
import Foundation
import Observation
import TokenfieldCore

/// Evaluates Codex quota windows on each update and fires at most one notification per weekly cycle
/// when unused quota is close to resetting or when remaining weekly quota needs multiple 5h cycles.
@MainActor @Observable
final class CodexQuotaWasteGuardStore {
    private static let enabledKey = "codex.quota-waste-guard.enabled.v1"
    private static let sentKeysKey = "codex.quota-waste-guard.sent-keys.v1"

    var isEnabled: Bool {
        didSet { defaults.set(isEnabled, forKey: Self.enabledKey) }
    }
    private(set) var lastTriggeredTitle: String?
    private(set) var lastTriggeredAt: Date?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let transport: any CodexQuotaAlertTransport
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var sentKeys: [String]
    @ObservationIgnored private var evaluating = false

    init(
        defaults: UserDefaults = .standard,
        transport: any CodexQuotaAlertTransport,
        now: @escaping () -> Date = { Date() }
    ) {
        self.defaults = defaults
        self.transport = transport
        self.now = now
        self.isEnabled = defaults.object(forKey: Self.enabledKey) as? Bool ?? true
        self.sentKeys = defaults.stringArray(forKey: Self.sentKeysKey) ?? []
    }

    func evaluate(summary: CodexStatusSummary) {
        guard isEnabled, !evaluating else { return }
        let alerts = CodexQuotaWasteGuard.evaluate(
            summary: summary,
            now: now(),
            sentKeys: Set(sentKeys)
        )
        guard !alerts.isEmpty else { return }

        evaluating = true
        Task { @MainActor [weak self] in
            defer { self?.evaluating = false }
            guard let self else { return }
            let permission = await self.transport.authorization()
            guard permission == .allowed else { return }
            for alert in alerts {
                guard !self.sentKeys.contains(alert.dedupeKey) else { continue }
                let request = CodexQuotaNotificationRequest(
                    identifier: "\(CodexQuotaNotificationRequest.wastePrefix)\(alert.dedupeKey)",
                    title: alert.title,
                    body: alert.body
                )
                do {
                    try await self.transport.enqueue(request)
                    self.sentKeys.append(alert.dedupeKey)
                    if self.sentKeys.count > 24 {
                        self.sentKeys.removeFirst(self.sentKeys.count - 24)
                    }
                    self.defaults.set(self.sentKeys, forKey: Self.sentKeysKey)
                    self.lastTriggeredTitle = alert.title
                    self.lastTriggeredAt = self.now()
                } catch {
                    // Best-effort delivery; retry on next fresh quota report.
                }
            }
        }
    }
}
#endif
