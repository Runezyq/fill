#if os(macOS)
import Foundation
import Observation
import TokenfieldCore

/// Uses the existing monitor refresh cycle. No extra timer, network lookup, or system notification.
@MainActor @Observable
final class UsageBudgetStore {
    struct Preferences: Codable, Equatable {
        var mode = CodexBillingRoute.Mode.automatic
        var policies: [String: CodexBillingPolicy] = [:]
        var weeklyThreshold: Int?
        var acknowledgements: [String] = []
    }

    private(set) var preferences: Preferences
    private(set) var route: CodexBillingRoute?
    private(set) var spend: CodexAPISpend?
    private(set) var notices: [SharedUsageNotice] = []
    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let agentRoot: URL?
    @ObservationIgnored private var helper: CodexBillingRoute?
    @ObservationIgnored private var subscription = false
    @ObservationIgnored private var sessions: [CodexSessionSnapshot] = []
    @ObservationIgnored private var routingSessions: [CodexSessionSnapshot] = []
    @ObservationIgnored private var scanLimited = false
    @ObservationIgnored private var agentBill: CodexAgentBill?
    @ObservationIgnored private var fileRead: Task<Void, Never>?
    @ObservationIgnored private var settings = AppSettings()
    @ObservationIgnored private var antigravity: AntigravityLiveQuota?
    @ObservationIgnored private var scope = "local"
    @ObservationIgnored private var showCodex = true
    @ObservationIgnored private var connected = false
    @ObservationIgnored private var lastRead: Date?
    private static let key = "codex.usage-budget.v1"

    init(defaults: UserDefaults, agentRoot: URL?) {
        self.defaults = defaults
        self.agentRoot = agentRoot
        preferences = defaults.data(forKey: Self.key).flatMap { try? JSONDecoder().decode(Preferences.self, from: $0) } ?? .init()
    }

    func setHelper(_ helper: CodexBillingRoute?, subscription: Bool) {
        guard self.helper != helper || self.subscription != subscription else { return }
        self.helper = helper
        self.subscription = subscription
        resolve(now: Date(), force: true)
        onChange?()
    }

    func ingest(_ snapshot: CodexMonitorSnapshot?, now: Date = Date()) {
        routingSessions = snapshot?.sessions ?? []
        scanLimited = snapshot?.isUsageScanLimited ?? false
        sessions = snapshot?.usageSessions ?? []
        connected = snapshot != nil
        resolve(now: now, force: false)
    }

    func updateContext(antigravity: AntigravityLiveQuota?, scope: String, showCodex: Bool, settings: AppSettings, now: Date) {
        self.antigravity = antigravity
        self.scope = scope
        self.showCodex = showCodex
        let nextDay = spend.map { $0.day != DateCodec.day(now) } == true
        if self.settings != settings || nextDay || (route != nil && agentRoot != nil && lastRead.map({ now.timeIntervalSince($0) >= 15 }) == true) {
            self.settings = settings
            resolve(now: now, force: nextDay)
        } else {
            updateNotices(now: now)
        }
    }

    func refreshBillIfNeeded(now: Date = Date()) {
        guard route != nil else { return }
        let old = spend
        resolve(now: now, force: false)
        if old != spend { onChange?() }
    }

    func save(_ edits: Preferences, now: Date = Date()) {
        guard preferences != edits else { return }
        preferences = edits
        persist()
        resolve(now: now, force: true)
        onChange?()
    }

    func dismiss(_ notice: SharedUsageNotice) {
        guard !preferences.acknowledgements.contains(notice.id) else { return }
        preferences.acknowledgements = Array((preferences.acknowledgements + [notice.id]).suffix(64))
        notices.removeAll { $0.id == notice.id }
        persist()
        onChange?()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(preferences) { defaults.set(data, forKey: Self.key) }
    }

    func proposedRoute(_ mode: CodexBillingRoute.Mode) -> CodexBillingRoute? {
        guard connected || helper != nil || mode == .api else { return nil }
        return CodexBillingRoute.resolve(mode: mode, helper: helper, subscription: subscription, sessions: routingSessions)
    }

    @ObservationIgnored private var meterEnabled = true

    func setMeterEnabled(_ enabled: Bool) {
        guard meterEnabled != enabled else { return }
        meterEnabled = enabled
        fileRead?.cancel()
        lastRead = nil
        agentBill = nil
        resolve(now: Date(), force: enabled)
        onChange?()
    }

    private func resolve(now: Date, force: Bool) {
        let next = proposedRoute(preferences.mode)
        if next != route || spend?.day != DateCodec.day(now) {
            fileRead?.cancel()
            lastRead = nil
            agentBill = nil
            route = next
        }
        // Keep route detection active even without pricing. It prevents
        // proxy upstreams being mistaken for individual subscriptions.
        if !meterEnabled {
            spend = nil
            notices = []
            return
        }
        calculate(now: now)
        guard let route, let agentRoot, force || lastRead.map({ abs(now.timeIntervalSince($0)) >= 2 }) != false else { return }
        lastRead = now
        let day = DateCodec.day(now)
        fileRead?.cancel()
        fileRead = Task { [weak self] in
            let value = await Task.detached(priority: .utility) {
                CodexAgentBill.read(from: agentRoot, route: route.id, day: day)
            }.value
            guard !Task.isCancelled, let self, self.route == route, self.agentBill != value else { return }
            self.agentBill = value
            self.calculate(now: Date())
            self.onChange?()
        }
    }

    private func calculate(now: Date) {
        let next = route.map {
            CodexAPISpend.project(route: $0, sessions: sessions, policy: preferences.policies[$0.id] ?? .init(),
                                  agent: agentBill, settings: settings, now: now, isUsageScanLimited: scanLimited)
        }
        if next != spend { spend = next }
        updateNotices(now: now)
    }

    private func updateNotices(now: Date) {
        guard meterEnabled else { return }
        let next = SharedUsageNotice.evaluate(spend: showCodex ? spend : nil, antigravity: antigravity,
                                             weeklyThreshold: preferences.weeklyThreshold, scope: scope, now: now)
            .filter { !preferences.acknowledgements.contains($0.id) }
        if next != notices { notices = next }
    }
}
#endif
