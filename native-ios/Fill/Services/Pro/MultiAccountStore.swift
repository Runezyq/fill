#if os(macOS)
import AppKit
import Foundation
import Observation
import FillCore

/// Coordinates multi-account quota tracking, switch timing recommendations, and optional
/// local non-sandbox helper communication (Codex vault atomic switch & Antigravity guided switch).
/// The helper owns credentials. Display-only mailboxes never enter the ledger or account store.
@MainActor
@Observable
final class MultiAccountStore {
    struct PendingSwitchConfirmation: Identifiable, Equatable {
        let id = UUID()
        let provider: ManagedAccountProvider
        let targetAccountID: String?
        let targetAlias: String
        let message: String
    }

    struct FeedbackBanner: Equatable {
        let message: String
        let isError: Bool
        let timestamp: Date
    }

    private struct PersistedState: Codable {
        var version: Int = 1
        var profiles: [ManagedAccountProfile] = []
        var activeAccountIDs: [String: String] = [:]
        var switchEvents: [AccountSwitchEvent] = []
        var preferences: MultiAccountPreferences = MultiAccountPreferences()
    }

    private struct HelperRequest: Codable {
        let id: String
        let action: String
        let targetFingerprint: String?
        let policy: String?
        let forceInterrupt: Bool?
        let createdAt: Double
        let expiresAt: Double
        var apiName: String?
        var apiBaseURL: String?
        var apiModel: String?
        var ccSwitchCandidateIDs: [String]?
        var expectedSource: String?
        var limitAt: Double?
        var includeDisplay: Bool?
    }

    private struct HelperRequestEnvelope: Codable {
        var version: Int = 1
        var allowCodexQuickSwitch: Bool
        var allowAntigravityGuidedSwitch: Bool
        var requests: [HelperRequest]
    }

    private struct HelperReceipt: Decodable, Equatable {
        let state: String
        let action: String?
        let fingerprint: String?
        let message: String?
        let updatedAt: Double
    }

    private struct HelperWindowReading: Decodable, Equatable {
        let remainingPercent: Double
        let resetsAt: String?
        let observedAt: String?
    }

    private struct HelperCodexQuota: Decodable, Equatable {
        let fiveHour: HelperWindowReading?
        let weekly: HelperWindowReading?
        let updatedAt: String?
    }

    private struct HelperAntigravityPool: Decodable, Equatable {
        let id: String
        let fiveHour: HelperWindowReading?
        let weekly: HelperWindowReading?
    }

    private struct HelperAntigravityQuota: Decodable, Equatable {
        let pools: [HelperAntigravityPool]?
        let updatedAt: String?
    }

    private struct HelperStatus: Decodable, Equatable {
        let version: Int
        let heartbeat: Double
        let handoffVersion: Int?
        let codexActiveFingerprint: String?
        let codexAPIAccounts: [CodexAPIAccount]?
        let activeCodexAPI: CodexAPIAccount?
        let codexSubscriptionConfirmed: Bool?
        let codexCanRestoreSubscription: Bool?
        let ccSwitchCodexCandidates: [CCSwitchCodexCandidate]?
        let codexStoreMode: String?
        let codexVaultFingerprints: [String]?
        let codexAccountQuotas: [String: HelperCodexQuota]?
        let antigravityActiveFingerprint: String?
        let antigravityAccountQuotas: [String: HelperAntigravityQuota]?
        let codexBusyCount: Int?
        let antigravityBusyCount: Int?
        let codexDesktopRunning: Bool?
        let antigravityDesktopRunning: Bool?
        let lastDriftWarning: String?
        let receipts: [String: HelperReceipt]?
    }

    private struct PendingRequestMeta {
        let provider: ManagedAccountProvider
        let action: String
        let targetAccountID: String?
        let targetAlias: String
    }

    struct DisplayIdentity: Codable, Equatable {
        var provider: ManagedAccountProvider
        var email: String?
        var plan: String?
    }
    private struct DisplayResponse: Decodable {
        let request: String
        let accounts: [String: DisplayIdentity]
    }

    // A display name is never an identifier for an operation. Only match a fresh
    // response to a pending UUID, a known provider and an existing local profile.
    var selectedProvider: ManagedAccountProvider = .codex
    private(set) var displayIdentities: [String: DisplayIdentity] = [:]
    @ObservationIgnored private var showingIdentities = false
    @ObservationIgnored private var displayRequestID: String?

    func setAccountPageVisible(_ visible: Bool) {
        showingIdentities = visible
        guard !isDemoMode else { return }
        if visible && preferences.helperEnabled && !modulePaused {
            if isHelperConnected { requestProbe() }
            else { ensureHelperReadyOnDemand() }
        } else {
            displayRequestID = nil
            displayIdentities.removeAll()
        }
    }

    func displayName(_ account: ManagedAccountProfile) -> String {
        if let label = displayIdentities[account.id], label.provider == account.provider,
           let email = label.email { return email }
        let index = profiles.filter { $0.provider == account.provider }.firstIndex { $0.id == account.id }
        return index.map { "账号 \($0 + 1) · 邮箱未提供" } ?? "邮箱未提供"
    }

    func displayPlan(_ account: ManagedAccountProfile) -> String {
        guard let label = displayIdentities[account.id], label.provider == account.provider,
              let plan = label.plan else { return "套餐未提供" }
        return plan
    }

    func accountCaption(_ account: ManagedAccountProfile) -> String {
        displayName(account) + " · " + displayPlan(account)
    }

    private func consumeDisplayResponse(_ id: String, success: Bool) {
        guard UUID(uuidString: id) != nil else { return }
        let url = stateDirectory.appendingPathComponent("account-display-\(id).json")
        defer { try? FileManager.default.removeItem(at: url) }
        guard success, showingIdentities, displayRequestID == id, preferences.helperEnabled, !modulePaused,
              let attributes = try? FileManager.default.attributesOfItem(atPath: url.path),
              attributes[.type] as? FileAttributeType == .typeRegular,
              let permissions = attributes[.posixPermissions] as? NSNumber, permissions.intValue & 0o077 == 0,
              let size = attributes[.size] as? NSNumber, size.intValue <= 128 * 1024,
              let data = try? Data(contentsOf: url), let result = try? JSONDecoder().decode(DisplayResponse.self, from: data),
              result.request == id else { return }
        let tiers: Set<String> = ["Free", "Go", "Pro", "Pro 100", "Pro 200", "Pro 500", "Plus",
                                   "Workspace Business", "Workspace Team", "Enterprise", "Edu",
                                   "Google AI Plus", "Google AI Pro", "Google AI Ultra"]
        var next: [String: DisplayIdentity] = [:]
        for profile in profiles {
            guard var row = result.accounts[profile.id], row.provider == profile.provider else { continue }
            if let email = row.email, email.utf8.count > 254 ||
                email.range(of: #"^[\p{L}\p{N}_.+\-']{1,64}@[\p{L}\p{N}-]+(?:\.[\p{L}\p{N}-]+)+\z"#, options: .regularExpression) == nil {
                row.email = nil
            }
            if let plan = row.plan, !tiers.contains(plan) { row.plan = nil }
            next[profile.id] = row
        }
        if displayIdentities != next { displayIdentities = next }
    }

    private(set) var profiles: [ManagedAccountProfile] = []
    private(set) var activeAccountIDs: [ManagedAccountProvider: String] = [:]
    private(set) var switchEvents: [AccountSwitchEvent] = []
    private(set) var preferences: MultiAccountPreferences = MultiAccountPreferences()

    private(set) var codexAPIAccounts: [CodexAPIAccount] = []
    private(set) var activeCodexAPI: CodexAPIAccount?
    @ObservationIgnored private var returnedFromAPIAt: Date?

    func latestSwitch(_ provider: ManagedAccountProvider) -> Date? {
        let last = switchEvents.last(where: { $0.provider == provider && $0.toAccountID == activeAccountIDs[provider] })?.at
        guard provider == .codex, let returnedFromAPIAt else { return last }
        return max(last ?? .distantPast, returnedFromAPIAt)
    }

    private(set) var codexSubscriptionConfirmed = false
    private(set) var codexCanRestoreSubscription = false
    private(set) var ccSwitchCandidates: [CCSwitchCodexCandidate] = []
    private(set) var apiAction: String?
    private(set) var apiIssue: String?
    var showAPIUsage = false
    private var pendingAPIConfirmation: String?
    private(set) var isHelperConnected = false
    private(set) var isStartingHelper = false
    private(set) var helperHeartbeatAt: Date?
    private(set) var codexStoreMode: String = "file"
    private(set) var codexVaultFingerprints: Set<String> = []
    private(set) var codexBusyCount: Int = 0
    private(set) var antigravityBusyCount: Int = 0
    private(set) var lastDriftWarning: String?
    private(set) var isSwitching = false
    private(set) var isAddingAccount = false
    private(set) var isRefreshingQuotas = false
    var pendingConfirmation: PendingSwitchConfirmation?
    private(set) var lastFeedback: FeedbackBanner?

    // One explicitly chosen task and a finite, ordered list. No authorization
    // survives a relaunch. Use the existing status poll, never a second watcher.
    private(set) var handoff: CodexHandoffPlan?
    private(set) var handoffStatus: String?
    private(set) var handoffSupported = false
    @ObservationIgnored private var refreshedHandoff = false
    @ObservationIgnored private var handoffTarget: String?
    @ObservationIgnored private var handoffReceipt: UUID?
    @ObservationIgnored var pinnedSnapshot: ((String) -> CodexSessionSnapshot?)?
    @ObservationIgnored var otherCodexWork: ((String) -> Bool)?
    @ObservationIgnored var canQueueHandoff: (() -> Bool)?
    @ObservationIgnored var holdRecovery: ((Bool) -> Void)?
    @ObservationIgnored var queueHandoff: ((CodexHandoffPlan, UUID, String) -> Bool)?

    var handoffReady: Bool {
        handoffSupported && isHelperConnected && preferences.helperEnabled && preferences.allowCodexQuickSwitch
            && codexSubscriptionConfirmed && activeCodexAPI == nil && codexStoreMode == "file"
            && lastDriftWarning == nil
    }

    var handoffBackups: [ManagedAccountProfile] {
        profiles(for: .codex).filter {
            $0.id != activeAccountIDs[.codex] && !$0.usedElsewhere && !$0.isManualSlot
                && $0.hasVaultSnapshot && codexVaultFingerprints.contains($0.id)
        }
    }

    func armHandoff(sessionID: String, backups: [String]) {
        guard handoff == nil, handoffReady, !isSwitching, !isAddingAccount, apiAction == nil,
              let active = activeAccountIDs[.codex], Set(backups).isSubset(of: Set(handoffBackups.map(\.id))),
              let session = pinnedSnapshot?(sessionID),
              let plan = CodexHandoffPlan(session: session, active: active, backups: backups, now: handoffNow()),
              canQueueHandoff?() == true else {
            handoffStatus = "账号或会话已改变，请刷新后重试。"
            return
        }
        handoff = plan
        refreshedHandoff = false
        holdRecovery?(true)
        handoffStatus = "已为这条会话开启一次接力"
    }

    func stopHandoff(_ message: String = "已取消接力") {
        guard handoff != nil else { return }
        handoff = nil
        handoffTarget = nil
        handoffReceipt = nil
        refreshedHandoff = false
        holdRecovery?(false)
        handoffStatus = message
        let pending = requestHistory.filter { $0.action == "persistentSwitchCodex" }
        if !pending.isEmpty {
            requestHistory.removeAll { $0.action == "persistentSwitchCodex" }
            for request in pending { pendingRequests.removeValue(forKey: request.id) }
            let envelope = HelperRequestEnvelope(version: 1,
                allowCodexQuickSwitch: preferences.helperEnabled && preferences.allowCodexQuickSwitch,
                allowAntigravityGuidedSwitch: preferences.helperEnabled && preferences.allowAntigravityGuidedSwitch,
                requests: requestHistory)
            do { try JSONEncoder().encode(envelope).write(to: requestFileURL, options: .atomic) }
            catch { handoffStatus = "已停止续跑，请检查账号助手中的切换状态。" }
            isSwitching = false
        }
    }

    private func tickHandoff() {
        guard let plan = handoff else { return }
        let now = handoffNow()
        let busy = codexBusyCount != 0 || otherCodexWork?(plan.sessionID) == true
        guard handoffReady, !isAddingAccount, apiAction == nil, canQueueHandoff?() == true,
              let session = pinnedSnapshot?(plan.sessionID) else {
            stopHandoff("会话或助手不可用，已停止接力。")
            return
        }
        if let target = handoffTarget {
            guard plan.interruption(session, at: now) != nil else {
                stopHandoff("原会话状态已变化，已取消接力。")
                return
            }
            if isSwitching { return }
            guard let receipt = handoffReceipt, activeAccountIDs[.codex] == target,
                  let account = activeAccount(for: .codex), !account.usedElsewhere,
                  !busy, CodexHandoffPlan.available(account, after: plan.armedAt, at: now),
                  queueHandoff?(plan, receipt, target) == true else {
                stopHandoff("未能确认其他账号或原会话，未发送继续指令。")
                return
            }
            stopHandoff("已提交原会话，正在等待续跑助手确认。")
            return
        }
        guard !isSwitching else { stopHandoff("手动切换已取消这次接力。"); return }
        let step = plan.next(session: session, active: activeAccountIDs[.codex], profiles: profiles,
                             busy: busy || isRefreshingQuotas,
                             refreshedAfterInterruption: refreshedHandoff, now: now)
        switch step {
        case .observing: break
        case .busy:
            handoffStatus = isRefreshingQuotas ? "正在核对两段额度…" : "正在等待其他任务空闲…"
        case .stop: stopHandoff("任务已结束或额度无法确认，未切换账号。")
        case .noCapacity: stopHandoff("没有确认可用的其他账号，未切换。")
        case .refreshQuota:
            refreshedHandoff = true
            handoffStatus = "正在核对两段额度…"
            refreshAllAccountQuotas()
        case .switchTo(let next):
            guard let target = handoffBackups.first(where: { $0.id == next }),
                  let limitAt = plan.interruption(session, at: now) else { stopHandoff(); return }
            handoffTarget = next
            isSwitching = true
            handoffStatus = "正在切换至 \(target.alias)…"
            enqueueHelperRequest(action: "persistentSwitchCodex", provider: .codex, targetAccountID: next,
                                 targetAlias: target.alias, targetFingerprint: next,
                                 policy: "cliOnlyNoAppRestart", forceInterrupt: false,
                                 expectedSource: plan.source, limitAt: limitAt.timeIntervalSince1970)
        }
    }

    @ObservationIgnored private var guidedCallback: ((UUID?, String?) -> Bool)?

    func startGuidedTransfer(to id: String, completed: @escaping (UUID?, String?) -> Bool) {
        guard !isDemoMode, isHelperConnected, preferences.helperEnabled, preferences.allowAntigravityGuidedSwitch,
              !isSwitching, !isAddingAccount, antigravityBusyCount == 0, activeAccountIDs[.antigravity] != id,
              profiles.contains(where: { $0.provider == .antigravity && $0.id == id && !$0.isManualSlot }) else {
            _ = completed(nil, nil)
            return
        }
        guidedCallback = completed
        requestSwitch(provider: .antigravity, to: id)
        if !isSwitching { _ = guidedCallback?(nil, nil); guidedCallback = nil }
    }

    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored var onHelperAccessChanged: ((Bool) -> Void)?
    @ObservationIgnored var onSwitchCompleted: ((ManagedAccountProvider) -> Void)?

    @ObservationIgnored private let stateDirectory: URL
    @ObservationIgnored private let dataFileURL: URL
    @ObservationIgnored private let requestFileURL: URL
    @ObservationIgnored private let statusFileURL: URL
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var pendingRequests: [String: PendingRequestMeta] = [:]
    @ObservationIgnored private var handledReceipts: Set<String> = []
    @ObservationIgnored private var requestHistory: [HelperRequest] = []
    @ObservationIgnored private let isDemoMode: Bool

    @ObservationIgnored private let handoffNow: () -> Date

    init(directory: URL? = nil, demoMode: Bool = false, handoffNow: @escaping () -> Date = Date.init) {
        self.handoffNow = handoffNow
        let baseDir = directory ?? FillStorage.current.directory
        self.stateDirectory = baseDir
        self.dataFileURL = baseDir.appendingPathComponent("multi-accounts.json")
        self.requestFileURL = baseDir.appendingPathComponent("account-helper-requests.json")
        self.statusFileURL = baseDir.appendingPathComponent("account-helper-status.json")
        self.isDemoMode = demoMode || ProcessInfo.processInfo.environment["FILL_MULTI_ACCOUNT_DEMO"] == "1"

        if isDemoMode {
            loadDemoFixtures()
        } else {
            loadPersistedState()
        }
    }

    var hasEmbeddedHelperBundle: Bool {
        embeddedHelperURL != nil
    }

    private var embeddedHelperURL: URL? {
        let bundled = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/FillAccountHelper.app")
        if FileManager.default.fileExists(atPath: bundled.path) {
            return bundled
        }
        let installed = URL(fileURLWithPath: "/Applications/盏 · Fill.app/Contents/Helpers/FillAccountHelper.app")
        if FileManager.default.fileExists(atPath: installed.path) {
            return installed
        }
        return nil
    }

    @ObservationIgnored private var modulePaused = false

    func start() {
        modulePaused = false
        guard !isDemoMode, pollTask == nil else { return }
        if preferences.helperEnabled {
            launchEmbeddedHelperIfNeeded()
        }
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.refreshHelperStatus()
                do { try await Task.sleep(for: .seconds(2.5)) } catch { break }
            }
        }
    }

    func stop() {
        modulePaused = true
        displayIdentities.removeAll()
        displayRequestID = nil
        stopHandoff()
        _ = guidedCallback?(nil, nil)
        guidedCallback = nil
        isSwitching = false
        isRefreshingQuotas = false
        isAddingAccount = false
        isHelperConnected = false
        apiAction = nil
        requestHistory.removeAll()
        pendingRequests.removeAll()
        clearHelperRoute()
        pollTask?.cancel()
        pollTask = nil
    }

    /// Launches the built-in background helper directly from inside the app — zero Terminal required.
    func launchEmbeddedHelperIfNeeded() {
        guard !isDemoMode else {
            isHelperConnected = true
            isStartingHelper = false
            return
        }
        guard let helperURL = embeddedHelperURL else {
            setFeedback("未找到内置切号服务，请重新打开已安装的「盏 · Fill」。", isError: true)
            return
        }
        isStartingHelper = true
        let config = NSWorkspace.OpenConfiguration()
        config.activates = false
        config.hides = true
        config.addsToRecentItems = false
        config.createsNewApplicationInstance = true
        config.arguments = ["--state-dir", stateDirectory.path]
        NSWorkspace.shared.openApplication(at: helperURL, configuration: config) { [weak self] _, error in
            Task { @MainActor in
                guard let self else { return }
                if let error {
                    self.isStartingHelper = false
                    self.setFeedback("后台切号服务启动失败：\(error.localizedDescription)", isError: true)
                    return
                }
                self.requestProbe()
                try? await Task.sleep(for: .seconds(1.5))
                self.refreshHelperStatus()
                if !self.isHelperConnected {
                    try? await Task.sleep(for: .seconds(2.0))
                    self.refreshHelperStatus()
                }
                self.isStartingHelper = false
            }
        }
    }

    func stopEmbeddedHelper() {
        guard !isDemoMode else {
            isHelperConnected = false
            return
        }
        enqueueHelperRequest(
            action: "shutdown",
            provider: .codex,
            targetAccountID: nil,
            targetAlias: "",
            targetFingerprint: nil,
            policy: nil,
            forceInterrupt: nil
        )
        if let helperURL = embeddedHelperURL {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = false
            config.hides = true
            config.addsToRecentItems = false
            config.createsNewApplicationInstance = true
            config.arguments = ["--stop", "--state-dir", stateDirectory.path]
            NSWorkspace.shared.openApplication(at: helperURL, configuration: config) { _, _ in }
        }
        isHelperConnected = false
        isStartingHelper = false
    }

    // MARK: - Queries

    func profiles(for provider: ManagedAccountProvider) -> [ManagedAccountProfile] {
        profiles
            .filter { $0.provider == provider }
            .sorted { lhs, rhs in
                let lActive = activeAccountIDs[provider] == lhs.id
                let rActive = activeAccountIDs[provider] == rhs.id
                if lActive != rActive { return lActive }
                if lhs.isPrimary != rhs.isPrimary { return lhs.isPrimary }
                return lhs.addedAt < rhs.addedAt
            }
    }

    func activeAccount(for provider: ManagedAccountProvider) -> ManagedAccountProfile? {
        guard let id = activeAccountIDs[provider] else { return nil }
        return profiles.first { $0.provider == provider && $0.id == id }
    }

    func resolvedAccounts(for provider: ManagedAccountProvider, now: Date = Date()) -> [ResolvedManagedAccount] {
        if provider == .codex && (showAPIUsage || activeCodexAPI != nil) { return [] }
        let items = profiles(for: provider)
        return MultiAccountAdvisorEngine.resolveAccounts(
            profiles: items,
            activeAccountID: activeAccountIDs[provider],
            now: now
        )
    }

    func allResolvedAccounts(now: Date = Date()) -> [ResolvedManagedAccount] {
        ManagedAccountProvider.allCases.flatMap { resolvedAccounts(for: $0, now: now) }
    }

    func recommendation(for provider: ManagedAccountProvider, now: Date = Date()) -> AccountSwitchRecommendation? {
        let resolved = resolvedAccounts(for: provider, now: now)
        return MultiAccountAdvisorEngine.recommend(
            provider: provider,
            accounts: resolved,
            recentSwitches: switchEvents,
            preferences: preferences,
            now: now
        )
    }

    func allRecommendations(now: Date = Date()) -> [AccountSwitchRecommendation] {
        ManagedAccountProvider.allCases.compactMap { recommendation(for: $0, now: now) }
    }

    /// Returns a compact menu bar capsule suffix (e.g. "⇄ 21:40" or "⇄ 切号") when a switch is recommended within 1 hour.
    func urgentMenuBarHint(now: Date = Date()) -> String? {
        guard preferences.strategy != .passiveOnly else { return nil }
        let urgent = allRecommendations(now: now)
            .filter { $0.urgentWithinOneHour && $0.targetAccountID != nil }
            .sorted { ($0.recommendedAt ?? now) < ($1.recommendedAt ?? now) }
        guard let first = urgent.first else { return nil }
        if let at = first.recommendedAt, at.timeIntervalSince(now) > 120 {
            return "⇄ \(at.formatted(date: .omitted, time: .shortened))"
        }
        return "⇄ 切号"
    }

    // MARK: - User Preferences (All user-selectable)

    func setStrategy(_ strategy: AccountSwitchStrategy) {
        guard preferences.strategy != strategy else { return }
        preferences.strategy = strategy
        persistAndNotify()
    }

    func setCodexInterruptPolicy(_ policy: CodexSwitchInterruptPolicy) {
        guard preferences.codexInterruptPolicy != policy else { return }
        preferences.codexInterruptPolicy = policy
        persistAndNotify()
    }

    func setHelperEnabled(_ enabled: Bool) {
        guard preferences.helperEnabled != enabled else { return }
        preferences.helperEnabled = enabled
        onHelperAccessChanged?(enabled)
        if !enabled {
            displayRequestID = nil
            displayIdentities.removeAll()
            stopHandoff()
            clearHelperRoute()
        }
        persistAndNotify()
        if enabled {
            launchEmbeddedHelperIfNeeded()
        } else {
            stopEmbeddedHelper()
        }
    }

    func setAllowCodexQuickSwitch(_ allowed: Bool) {
        guard preferences.allowCodexQuickSwitch != allowed else { return }
        if !allowed { stopHandoff() }
        preferences.allowCodexQuickSwitch = allowed
        persistAndNotify()
        if preferences.helperEnabled {
            requestProbe()
        }
    }

    func setAllowAntigravityGuidedSwitch(_ allowed: Bool) {
        guard preferences.allowAntigravityGuidedSwitch != allowed else { return }
        preferences.allowAntigravityGuidedSwitch = allowed
        persistAndNotify()
        if preferences.helperEnabled {
            requestProbe()
        }
    }

    // MARK: - Profile Management

    @discardableResult
    func addManualAccount(provider: ManagedAccountProvider, alias: String? = nil) -> ManagedAccountProfile {
        let existing = profiles(for: provider)
        let nextIndex = existing.count
        let resolvedAlias: String = {
            if let trimmed = alias?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty {
                return trimmed
            }
            return "账号 \(nextIndex + 1)"
        }()
        let profile = ManagedAccountProfile(
            id: "slot-\(UUID().uuidString.prefix(8).lowercased())",
            provider: provider,
            alias: resolvedAlias,
            tone: AccountAccentTone.defaultTone(forIndex: nextIndex),
            isPrimary: existing.isEmpty,
            usedElsewhere: false,
            hasVaultSnapshot: false,
            addedAt: Date()
        )
        profiles.append(profile)
        if activeAccountIDs[provider] == nil {
            activeAccountIDs[provider] = profile.id
        }
        persistAndNotify()
        return profile
    }

    func updateAccount(
        id: String,
        isPrimary: Bool? = nil,
        usedElsewhere: Bool? = nil
    ) {
        guard let idx = profiles.firstIndex(where: { $0.id == id }) else { return }
        let provider = profiles[idx].provider
        if let usedElsewhere { profiles[idx].usedElsewhere = usedElsewhere }
        if let isPrimary {
            if isPrimary {
                for i in profiles.indices where profiles[i].provider == provider {
                    profiles[i].isPrimary = (profiles[i].id == id)
                }
            } else {
                profiles[idx].isPrimary = false
            }
        }
        persistAndNotify()
    }

    func removeAccount(id: String) {
        guard let idx = profiles.firstIndex(where: { $0.id == id }) else { return }
        let removed = profiles.remove(at: idx)
        displayIdentities[id] = nil
        if activeAccountIDs[removed.provider] == id {
            activeAccountIDs[removed.provider] = profiles(for: removed.provider).first?.id
        }
        if removed.provider == .codex && removed.hasVaultSnapshot && preferences.helperEnabled && !removed.isManualSlot {
            enqueueHelperRequest(
                action: "deleteCodexSnapshot",
                provider: .codex,
                targetAccountID: removed.id,
                targetAlias: removed.alias,
                targetFingerprint: removed.id,
                policy: nil,
                forceInterrupt: nil
            )
        }
        persistAndNotify()
    }

    /// Manually marks an account as currently active (useful when helper is off or using manual slots).
    func markActiveManually(provider: ManagedAccountProvider, accountID: String, now: Date = Date()) {
        guard profiles.contains(where: { $0.provider == provider && $0.id == accountID }) else { return }
        let prev = activeAccountIDs[provider]
        guard prev != accountID else { return }
        activeAccountIDs[provider] = accountID
        if let idx = profiles.firstIndex(where: { $0.id == accountID }) {
            profiles[idx].lastActiveAt = now
        }
        recordSwitchEvent(provider: provider, from: prev, to: accountID, at: now, origin: .external)
        persistAndNotify()
    }

    // MARK: - Live Quota Attribution

    /// Records live Codex readings against the currently active Codex account profile.
    func observeCodexQuota(_ quota: CodexWorkspaceQuota, now: Date = Date()) {
        guard !isDemoMode else { return }
        guard !showAPIUsage, activeCodexAPI == nil else { return }
        guard quota.fiveHour != nil || quota.weekly != nil else { return }
        let targetID = ensureActiveAccountID(for: .codex, now: now)
        guard let idx = profiles.firstIndex(where: { $0.id == targetID }) else { return }

        let prevFive = profiles[idx].pools.first(where: { $0.id == "codex" })?.fiveHour
        let earliest = latestSwitch(.codex) ?? Date.distantPast
        let previousWeek = profiles[idx].pools.first(where: { $0.id == "codex" })?.weekly
        let nextFive = quota.fiveHour.flatMap { value in
            value.observedAt >= max(earliest, prevFive?.observedAt ?? .distantPast) ? value : nil
        }.map {
            AccountWindowSnapshot(remainingPercent: $0.remaining, resetsAt: $0.resetsAt, observedAt: $0.observedAt, source: .live)
        }
        let nextWeek = quota.weekly.flatMap { value in
            value.observedAt >= max(earliest, previousWeek?.observedAt ?? .distantPast) ? value : nil
        }.map {
            AccountWindowSnapshot(remainingPercent: $0.remaining, resetsAt: $0.resetsAt, observedAt: $0.observedAt, source: .live)
        }

        guard nextFive != nil || nextWeek != nil else { return }
        if let nextFive {
            profiles[idx].recentBurnRatePerHour = MultiAccountAdvisorEngine.updatedBurnRate(
                previousRatePerHour: profiles[idx].recentBurnRatePerHour,
                previousWindow: prevFive,
                nextWindow: nextFive
            )
        }
        let updatedPool = AccountQuotaPoolSnapshot(id: "codex", fiveHour: nextFive ?? prevFive, weekly: nextWeek ?? profiles[idx].pools.first(where: { $0.id == "codex" })?.weekly)
        let changed = profiles[idx].pools != [updatedPool]
        profiles[idx].pools = [updatedPool]
        profiles[idx].lastActiveAt = now
        profiles[idx].lastSyncedAt = now
        if changed {
            persistAndNotify()
        }
    }

    /// Records live Antigravity readings against the currently active Antigravity account profile.
    func observeAntigravityQuota(_ quota: AntigravityLiveQuota, now: Date = Date()) {
        guard !isDemoMode else { return }
        guard !quota.pools.isEmpty else { return }
        let targetID = ensureActiveAccountID(for: .antigravity, now: now)
        guard let idx = profiles.firstIndex(where: { $0.id == targetID }) else { return }

        let earliest = latestSwitch(.antigravity) ?? Date.distantPast
        let oldPools = Dictionary(profiles[idx].pools.map { ($0.id, $0) }, uniquingKeysWith: { _, new in new })
        var nextPools: [AccountQuotaPoolSnapshot] = []
        for pool in quota.pools {
            let prev = oldPools[pool.id]
            let five = pool.readings.fiveHour.flatMap { value in
                value.observedAt >= max(earliest, prev?.fiveHour?.observedAt ?? .distantPast) ? value : nil
            }.map {
                AccountWindowSnapshot(remainingPercent: $0.remaining, resetsAt: $0.resetsAt, observedAt: $0.observedAt, source: .live)
            } ?? prev?.fiveHour
            let week = pool.readings.weekly.flatMap { value in
                value.observedAt >= max(earliest, prev?.weekly?.observedAt ?? .distantPast) ? value : nil
            }.map {
                AccountWindowSnapshot(remainingPercent: $0.remaining, resetsAt: $0.resetsAt, observedAt: $0.observedAt, source: .live)
            } ?? prev?.weekly
            guard five != nil || week != nil else { continue }
            if let five, pool.id == quota.activePoolID, five.observedAt > (prev?.fiveHour?.observedAt ?? .distantPast) {
                profiles[idx].recentBurnRatePerHour = MultiAccountAdvisorEngine.updatedBurnRate(
                    previousRatePerHour: profiles[idx].recentBurnRatePerHour,
                    previousWindow: prev?.fiveHour,
                    nextWindow: five
                )
            }
            nextPools.append(AccountQuotaPoolSnapshot(id: pool.id, fiveHour: five, weekly: week))
        }
        guard !nextPools.isEmpty else { return }
        // Keep absent pools at their real observation time. A directory scan is not a new reading.
        let ids = Set(nextPools.map(\.id))
        nextPools.append(contentsOf: profiles[idx].pools.filter { !ids.contains($0.id) })
        guard profiles[idx].pools != nextPools else { return }
        profiles[idx].pools = nextPools
        let measured = nextPools.flatMap { [$0.fiveHour?.observedAt, $0.weekly?.observedAt] }.compactMap { $0 }.max()
        if let measured {
            profiles[idx].lastActiveAt = max(profiles[idx].lastActiveAt ?? .distantPast, measured)
            profiles[idx].lastSyncedAt = max(profiles[idx].lastSyncedAt ?? .distantPast, measured)
        }
        persistAndNotify()
    }

    // MARK: - One-Click Account Switching & Helper Actions

    /// Ensures the built-in background helper is enabled and running when user visits the Multi-Account tab.
    func ensureHelperReadyOnDemand() {
        guard !isDemoMode else { return }
        if !preferences.helperEnabled {
            preferences.helperEnabled = true
            onHelperAccessChanged?(true)
            persistAndNotify()
        }
        if !isHelperConnected && !isStartingHelper {
            launchEmbeddedHelperIfNeeded()
        }
    }

    /// Opens official OpenAI (Codex) or Google (Antigravity) browser login directly from inside Fill,
    /// saves the account locally, and fetches its live remaining quota.
    func loginAndAddAccount(provider: ManagedAccountProvider, from entry: CCSwitchCodexCandidate? = nil) {
        guard !isSwitching, !isAddingAccount, apiAction == nil else { return }
        if let entry {
            guard provider == .codex, entry.requiresLogin, ccSwitchCandidates.contains(entry),
                  preferences.allowCodexQuickSwitch, isHelperConnected else {
                setFeedback("请刷新 CC Switch 列表后重试。", isError: true)
                return
            }
        }
        if isDemoMode {
            let added = addManualAccount(provider: provider)
            setFeedback("已登录并添加「\(added.alias)」。", isError: false)
            return
        }
        ensureHelperReadyOnDemand()
        isAddingAccount = true
        let action = provider == .codex ? "loginAddCodex" : "loginAddAntigravity"
        let hint = provider == .codex
            ? "正在打开浏览器跳转 OpenAI 登录页，登录完成后会自动保存并读取额度（不会打断当前 Codex）…"
            : "正在打开浏览器选择要添加的 Google 账号，登录完成后会自动记住该账号并刷新额度…"
        setFeedback(hint, isError: false)

        let dispatch: () -> Void = { [weak self] in
            guard let self else { return }
            self.enqueueHelperRequest(
                action: action,
                provider: provider,
                targetAccountID: nil,
                targetAlias: entry?.name ?? provider.displayName,
                targetFingerprint: nil,
                policy: self.preferences.codexInterruptPolicy.rawValue,
                forceInterrupt: false
            )
        }
        if isHelperConnected {
            dispatch()
        } else {
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(1.8))
                self?.refreshHelperStatus()
                dispatch()
            }
        }
    }

    /// Refreshes live remaining quotas across all saved Codex accounts and the active Antigravity account.
    func refreshAllAccountQuotas() {
        if isDemoMode {
            setFeedback("已刷新全部账号的实时额度。", isError: false)
            return
        }
        ensureHelperReadyOnDemand()
        isRefreshingQuotas = true
        let dispatch: () -> Void = { [weak self] in
            self?.enqueueHelperRequest(
                action: "refreshQuotas",
                provider: .codex,
                targetAccountID: nil,
                targetAlias: "",
                targetFingerprint: nil,
                policy: nil,
                forceInterrupt: nil
            )
        }
        if isHelperConnected {
            dispatch()
        } else {
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(1.8))
                self?.refreshHelperStatus()
                dispatch()
            }
        }
    }

    func requestProbe() {
        guard !isDemoMode, preferences.helperEnabled else { return }
        enqueueHelperRequest(
            action: "probe",
            provider: .codex,
            targetAccountID: nil,
            targetAlias: "",
            targetFingerprint: nil,
            policy: nil,
            forceInterrupt: nil
        )
    }

    func captureCurrentCodexAccount() {
        if isDemoMode {
            setFeedback("已记住当前登录的 Codex 账号。", isError: false)
            return
        }
        if !preferences.helperEnabled {
            preferences.helperEnabled = true
            onHelperAccessChanged?(true)
            persistAndNotify()
        }
        if !isHelperConnected {
            launchEmbeddedHelperIfNeeded()
            setFeedback("正在自动准备切号服务，稍候会自动记住当前登录的 Codex 账号…", isError: false)
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(1.8))
                self?.refreshHelperStatus()
                self?.enqueueHelperRequest(
                    action: "captureCodex",
                    provider: .codex,
                    targetAccountID: nil,
                    targetAlias: "当前 Codex",
                    targetFingerprint: nil,
                    policy: nil,
                    forceInterrupt: nil
                )
            }
            return
        }
        enqueueHelperRequest(
            action: "captureCodex",
            provider: .codex,
            targetAccountID: nil,
            targetAlias: "当前 Codex",
            targetFingerprint: nil,
            policy: nil,
            forceInterrupt: nil
        )
    }

    func captureCurrentAccount(for provider: ManagedAccountProvider) {
        switch provider {
        case .codex:
            captureCurrentCodexAccount()
        case .antigravity:
            if isDemoMode {
                setFeedback("已记住当前登录的 Antigravity 账号。", isError: false)
                return
            }
            if !preferences.helperEnabled {
                preferences.helperEnabled = true
                persistAndNotify()
            }
            if !isHelperConnected {
                launchEmbeddedHelperIfNeeded()
            }
            setFeedback("正在识别当前登录的 Antigravity 账号…", isError: false)
            Task { @MainActor [weak self] in
                try? await Task.sleep(for: .seconds(1.5))
                self?.requestProbe()
            }
        }
    }

    func requestSwitch(provider: ManagedAccountProvider, to targetAccountID: String?, forceInterrupt: Bool = false) {
        let targetProfile = targetAccountID.flatMap { id in profiles.first { $0.id == id && $0.provider == provider } }
        let targetAlias = targetProfile.map(displayName) ?? (provider == .antigravity ? "另一个 Antigravity 账号" : "目标账号")

        if isDemoMode {
            if let targetID = targetProfile?.id {
                let prev = activeAccountIDs[provider]
                activeAccountIDs[provider] = targetID
                recordSwitchEvent(provider: provider, from: prev, to: targetID, at: Date(), origin: .fill)
                setFeedback("已切换到「\(targetAlias)」。", isError: false)
                onChange?()
            }
            return
        }

        if !preferences.helperEnabled {
            preferences.helperEnabled = true
            onHelperAccessChanged?(true)
            persistAndNotify()
        }
        if !isHelperConnected {
            launchEmbeddedHelperIfNeeded()
            setFeedback("正在启动切号服务，请等 2 秒再点一次「切换」。", isError: false)
            return
        }

        switch provider {
        case .codex:
            guard preferences.allowCodexQuickSwitch else {
                setFeedback("你在设置里关闭了「允许一键切换 Codex」，打开后即可切换。", isError: true)
                return
            }
            guard let targetProfile, !targetProfile.isManualSlot, targetProfile.hasVaultSnapshot else {
                setFeedback("请先在 Codex 登录「\(targetAlias)」，再点「保存此账号」。", isError: true)
                return
            }
            isSwitching = true
            enqueueHelperRequest(
                action: "switchCodex",
                provider: .codex,
                targetAccountID: targetProfile.id,
                targetAlias: targetAlias,
                targetFingerprint: targetProfile.id,
                policy: preferences.codexInterruptPolicy.rawValue,
                forceInterrupt: forceInterrupt
            )

        case .antigravity:
            guard preferences.allowAntigravityGuidedSwitch else {
                setFeedback("你在设置里关闭了「允许一键切换 Antigravity」，打开后即可切换。", isError: true)
                return
            }
            isSwitching = true
            enqueueHelperRequest(
                action: "switchAntigravityGuided",
                provider: .antigravity,
                targetAccountID: targetProfile?.id,
                targetAlias: targetAlias,
                targetFingerprint: nil,
                policy: nil,
                forceInterrupt: forceInterrupt
            )
        }
    }

    func confirmPendingSwitch() {
        guard let pending = pendingConfirmation else { return }
        pendingConfirmation = nil
        if let action = pendingAPIConfirmation {
            pendingAPIConfirmation = nil
            sendAPIAction(action, target: pending.targetAccountID, force: true)
        } else {
            requestSwitch(provider: pending.provider, to: pending.targetAccountID, forceInterrupt: true)
        }
    }

    func cancelPendingSwitch() {
        pendingAPIConfirmation = nil
        pendingConfirmation = nil
        isSwitching = false
    }

    func clearFeedback() {
        lastFeedback = nil
    }

    private static let apiActions: Set<String> = [
        "addCodexAPI", "listCCSwitchCodex", "importCCSwitchCodex", "switchCodexAPI",
        "deleteCodexAPI", "restoreCodexSubscription"
    ]

    private func clearHelperRoute() {
        activeCodexAPI = nil
        codexSubscriptionConfirmed = false
        codexCanRestoreSubscription = false
        codexAPIAccounts = []
        ccSwitchCandidates = []
    }

    /// The helper alone collects the key in a secure prompt. Never enqueue credentials or imported configs.
    func sendAPIAction(_ action: String, target: String? = nil, name: String? = nil, baseURL: String? = nil,
                       model: String? = nil, candidates: [String]? = nil, force: Bool = false) {
        guard Self.apiActions.contains(action), apiAction == nil, !isSwitching, !isAddingAccount else { return }
        apiIssue = nil
        if action == "listCCSwitchCodex" { ccSwitchCandidates = [] }
        guard !isDemoMode, isHelperConnected, preferences.helperEnabled, preferences.allowCodexQuickSwitch else {
            apiIssue = "请在切换设置中启用 Codex 账号助手，等待连接后重试。"
            setFeedback(apiIssue!, isError: true)
            return
        }
        if action == "addCodexAPI" {
            guard let name, CodexAPIForm.validLabel(name),
                  baseURL.map(CodexAPIForm.validEndpoint) != false,
                  model.map(CodexAPIForm.validModel) != false else {
                apiIssue = "请检查名称、模型和地址。密钥只在助手的安全输入框中填写。"
                return
            }
        }
        if action == "importCCSwitchCodex" {
            guard let candidates, !candidates.isEmpty, Set(candidates).isSubset(of: Set(ccSwitchCandidates.filter(\.importsKey).map(\.id))) else {
                apiIssue = "请重新读取 CC Switch 并选择要导入的入口。"
                return
            }
        }
        apiAction = action
        let switching = action == "switchCodexAPI" || action == "restoreCodexSubscription"
        isSwitching = switching
        let alias = codexAPIAccounts.first { $0.id == target }?.name ?? "OpenAI 订阅"
        enqueueHelperRequest(action: action, provider: .codex, targetAccountID: target,
                             targetAlias: alias, targetFingerprint: target,
                             policy: switching ? preferences.codexInterruptPolicy.rawValue : nil,
                             forceInterrupt: force, apiName: name, apiBaseURL: baseURL,
                             apiModel: model, ccSwitchCandidateIDs: candidates)
    }

    // MARK: - Helper Status & Queue I/O

    func refreshHelperStatus() {
        guard !isDemoMode, !modulePaused else { return }
        defer { tickHandoff() }
        let epoch = handoffNow().timeIntervalSince1970
        for request in requestHistory where request.expiresAt <= epoch {
            guard let meta = pendingRequests.removeValue(forKey: request.id) else { continue }
            if meta.action == "refreshQuotas", refreshedHandoff { stopHandoff("账号额度核对超时，未切换。") }
            if meta.action == "switchAntigravityGuided" { _ = guidedCallback?(nil, nil); guidedCallback = nil }
            if Self.apiActions.contains(meta.action) {
                apiAction = nil
                apiIssue = "账号助手未按时响应，请确认连接后重试。"
                setFeedback(apiIssue!, isError: true)
            }
            isSwitching = false
            isAddingAccount = false
            isRefreshingQuotas = false
        }
        requestHistory.removeAll { $0.expiresAt <= epoch }
        guard let data = try? Data(contentsOf: statusFileURL),
              let status = try? JSONDecoder().decode(HelperStatus.self, from: data),
              status.version == 1 else {
            if isHelperConnected {
                isHelperConnected = false
                clearHelperRoute()
                onChange?()
            }
            return
        }

        let heartbeat = Date(timeIntervalSince1970: status.heartbeat)
        let alive = (-5...45).contains(handoffNow().timeIntervalSince(heartbeat))
        let oldRoute = activeCodexAPI
        let oldSubscription = codexSubscriptionConfirmed
        if preferences.helperEnabled && alive {
            activeCodexAPI = status.activeCodexAPI
            codexSubscriptionConfirmed = activeCodexAPI == nil && status.codexSubscriptionConfirmed == true
            codexCanRestoreSubscription = status.codexCanRestoreSubscription == true
            codexAPIAccounts = (status.codexAPIAccounts ?? []).filter { $0.billingRoute != nil }
        } else if oldRoute != nil || oldSubscription || !codexAPIAccounts.isEmpty {
            clearHelperRoute()
        }
        if oldRoute != nil && codexSubscriptionConfirmed { returnedFromAPIAt = Date() }
        let routeChanged = oldRoute != activeCodexAPI || oldSubscription != codexSubscriptionConfirmed
        let changedConnection = (isHelperConnected != alive)
        isHelperConnected = alive
        helperHeartbeatAt = heartbeat
        handoffSupported = alive && status.handoffVersion == 1 && status.codexBusyCount != nil && status.codexActiveFingerprint != nil
        codexStoreMode = status.codexStoreMode ?? "file"
        codexBusyCount = status.codexBusyCount ?? 0
        antigravityBusyCount = status.antigravityBusyCount ?? 0
        lastDriftWarning = status.lastDriftWarning

        let nextVault = Set(status.codexVaultFingerprints ?? [])
        let vaultChanged = (nextVault != codexVaultFingerprints)
        codexVaultFingerprints = nextVault

        var mutated = false
        if preferences.helperEnabled && alive {
            if activeCodexAPI == nil, let fp = status.codexActiveFingerprint, !fp.isEmpty {
                mutated = reconcileActiveFingerprint(fp, for: .codex) || mutated
            }
            if let fp = status.antigravityActiveFingerprint, !fp.isEmpty {
                mutated = reconcileActiveFingerprint(fp, for: .antigravity) || mutated
            }
            for fp in nextVault where activeCodexAPI == nil {
                if !profiles.contains(where: { $0.provider == .codex && $0.id == fp }) {
                    let existingCount = profiles(for: .codex).count
                    profiles.append(ManagedAccountProfile(
                        id: fp,
                        provider: .codex,
                        alias: defaultAlias(index: existingCount),
                        tone: AccountAccentTone.defaultTone(forIndex: existingCount),
                        isPrimary: existingCount == 0,
                        hasVaultSnapshot: true,
                        addedAt: Date()
                    ))
                    mutated = true
                }
            }
            for idx in profiles.indices where profiles[idx].provider == .codex {
                let hasSnap = nextVault.contains(profiles[idx].id)
                if profiles[idx].hasVaultSnapshot != hasSnap {
                    profiles[idx].hasVaultSnapshot = hasSnap
                    mutated = true
                }
            }
            // Merge live per-account Codex quotas fetched by helper across all saved accounts!
            if let codexQuotas = status.codexAccountQuotas {
                for (fp, reading) in codexQuotas {
                    guard let idx = profiles.firstIndex(where: { $0.provider == .codex && $0.id == fp }) else { continue }
                    let prevPool = profiles[idx].pools.first(where: { $0.id == "codex" })
                    let five = reading.fiveHour.map(Self.convertHelperWindow) ?? prevPool?.fiveHour
                    let week = reading.weekly.map(Self.convertHelperWindow) ?? prevPool?.weekly
                    if let five, fp == status.codexActiveFingerprint {
                        profiles[idx].recentBurnRatePerHour = MultiAccountAdvisorEngine.updatedBurnRate(
                            previousRatePerHour: profiles[idx].recentBurnRatePerHour,
                            previousWindow: prevPool?.fiveHour,
                            nextWindow: five
                        )
                    }
                    let nextPools = [AccountQuotaPoolSnapshot(id: "codex", fiveHour: five, weekly: week)]
                    if profiles[idx].pools != nextPools {
                        profiles[idx].pools = nextPools
                        profiles[idx].lastSyncedAt = Self.parseISO(reading.updatedAt) ?? Date()
                        mutated = true
                    }
                }
            }
            // Merge live Antigravity quotas fetched by helper.
            if let agyQuotas = status.antigravityAccountQuotas {
                for (fp, reading) in agyQuotas {
                    guard let idx = profiles.firstIndex(where: { $0.provider == .antigravity && $0.id == fp }),
                          let incomingPools = reading.pools, !incomingPools.isEmpty else { continue }
                    let nextPools = incomingPools.map { pool in
                        AccountQuotaPoolSnapshot(
                            id: pool.id,
                            fiveHour: pool.fiveHour.map(Self.convertHelperWindow),
                            weekly: pool.weekly.map(Self.convertHelperWindow)
                        )
                    }
                    if profiles[idx].pools != nextPools {
                        profiles[idx].pools = nextPools
                        profiles[idx].lastSyncedAt = Self.parseISO(reading.updatedAt) ?? Date()
                        mutated = true
                    }
                }
            }
        }

        // Process helper receipts.
        if let receipts = status.receipts {
            for (rawID, receipt) in receipts {
                let id = rawID.lowercased()
                guard receipt.state != "running", !handledReceipts.contains(id) else { continue }
                handledReceipts.insert(id)
                let meta = pendingRequests.removeValue(forKey: id)
                if pendingRequests.isEmpty {
                    isSwitching = false
                    isAddingAccount = false
                    isRefreshingQuotas = false
                }

                guard let meta else { continue }
                // A successful login can introduce a profile that is not in the
                // heartbeat's vault list yet. Match display claims after reconciliation.
                defer {
                    if requestHistory.contains(where: { $0.id == id && $0.includeDisplay == true }) {
                        consumeDisplayResponse(id, success: alive && receipt.state == "succeeded"
                            && receipt.action == meta.action && (0...45).contains(epoch - receipt.updatedAt))
                    }
                }
                if meta.action == "switchAntigravityGuided", let callback = guidedCallback {
                    guidedCallback = nil
                    let confirmed = alive && receipt.state == "succeeded" && receipt.action == meta.action &&
                        receipt.fingerprint == meta.targetAccountID && receipt.fingerprint == status.antigravityActiveFingerprint &&
                        status.antigravityBusyCount == 0 && (0...25).contains(epoch - receipt.updatedAt)
                    let queued = callback(confirmed ? UUID(uuidString: id) : nil, confirmed ? receipt.fingerprint : nil)
                    if receipt.state == "succeeded" {
                        isSwitching = false
                        setFeedback(queued ? "Google 登录已核对，正在验证原会话与额度。" : "已登录，未确认目标账号或原会话，未续跑。", isError: !queued)
                        onSwitchCompleted?(.antigravity)
                        continue
                    }
                }
                if meta.action == "persistentSwitchCodex" {
                    isSwitching = false
                    if receipt.state == "succeeded", receipt.action == meta.action,
                       receipt.fingerprint == handoffTarget, receipt.fingerprint == status.codexActiveFingerprint,
                       (0...25).contains(epoch - receipt.updatedAt) {
                        handoffReceipt = UUID(uuidString: id)
                    } else {
                        stopHandoff("接力未通过切换检查，未启动 CLI。")
                    }
                }
                if Self.apiActions.contains(meta.action) {
                    apiAction = nil
                    isSwitching = false
                    if meta.action == "listCCSwitchCodex", receipt.state == "succeeded" {
                        ccSwitchCandidates = status.ccSwitchCodexCandidates ?? []
                        if ccSwitchCandidates.isEmpty { apiIssue = "没有可导入的 Codex 入口。请检查 CC Switch 的账号绑定和 API 配置。" }
                        continue
                    }
                    if receipt.state == "needs_confirmation" {
                        pendingAPIConfirmation = meta.action
                    } else if receipt.state != "succeeded" {
                        apiIssue = receipt.message ?? "操作未完成，请检查账号助手。"
                    }
                }
                if meta.action == "loginAddCodex" || meta.action == "loginAddAntigravity" {
                    isAddingAccount = false
                }
                if meta.action == "refreshQuotas" {
                    isRefreshingQuotas = false
                    if handoff != nil && refreshedHandoff &&
                        (receipt.state != "succeeded" || receipt.action != meta.action || !(0...25).contains(epoch - receipt.updatedAt)) {
                        stopHandoff("账号额度刷新失败，未切换。")
                    }
                }
                if meta.action == "switchCodex" || meta.action == "switchAntigravityGuided" {
                    isSwitching = false
                }
                switch receipt.state {
                case "needs_confirmation":
                    pendingConfirmation = PendingSwitchConfirmation(
                        provider: meta.provider,
                        targetAccountID: meta.targetAccountID,
                        targetAlias: meta.targetAlias,
                        message: receipt.message ?? "当前检测到正在运行的任务，确认后将退出并重启软件完成切换？"
                    )
                case "blocked_busy":
                    setFeedback(receipt.message ?? "检测到正在运行的任务，按你的设置已先拦住切换。", isError: true)
                case "succeeded":
                    if !Self.apiActions.contains(meta.action), (meta.provider != .codex || activeCodexAPI == nil || meta.action == "loginAddCodex"),
                       let fp = receipt.fingerprint, !fp.isEmpty {
                        if meta.action == "loginAddCodex" {
                            // Do NOT override active Codex account when adding a second account in isolated login!
                            if !profiles.contains(where: { $0.provider == .codex && $0.id == fp }) {
                                let count = profiles(for: .codex).count
                                let label = meta.targetAlias
                                let named = label != ManagedAccountProvider.codex.displayName && label != "OpenAI"
                                    && CodexAPIForm.validLabel(label) && !profiles.contains { $0.alias == label }
                                profiles.append(ManagedAccountProfile(
                                    id: fp,
                                    provider: .codex,
                                    alias: named ? label : defaultAlias(index: count),
                                    tone: AccountAccentTone.defaultTone(forIndex: count),
                                    isPrimary: count == 0,
                                    hasVaultSnapshot: true,
                                    addedAt: Date()
                                ))
                                mutated = true
                            }
                        } else {
                            _ = reconcileActiveFingerprint(fp, for: meta.provider, origin: .fill)
                            mutated = true
                        }
                    }
                    if meta.action != "probe" {
                        setFeedback(receipt.message ?? "操作已完成。", isError: false)
                        if ["switchCodex", "persistentSwitchCodex", "switchAntigravityGuided", "switchCodexAPI", "restoreCodexSubscription"].contains(meta.action) {
                            onSwitchCompleted?(meta.provider)
                        }
                    }
                default:
                    setFeedback(receipt.message ?? "操作未完成，请稍后重试。", isError: true)
                }
            }
        }

        if mutated {
            persistAndNotify()
        } else if changedConnection || vaultChanged || routeChanged {
            onChange?()
        }
    }

    private func reconcileActiveFingerprint(
        _ fingerprint: String,
        for provider: ManagedAccountProvider,
        origin: AccountSwitchEvent.Origin = .external
    ) -> Bool {
        let now = Date()
        var changed = false
        if !profiles.contains(where: { $0.provider == provider && $0.id == fingerprint }) {
            // Upgrade the first unlinked manual slot if it is active, so existing quota history carries over cleanly.
            if let manualIdx = profiles.firstIndex(where: { $0.provider == provider && $0.isManualSlot && $0.id == activeAccountIDs[provider] }) {
                let oldID = profiles[manualIdx].id
                profiles[manualIdx].id = fingerprint
                if activeAccountIDs[provider] == oldID {
                    activeAccountIDs[provider] = fingerprint
                }
                changed = true
            } else {
                let count = profiles(for: provider).count
                profiles.append(ManagedAccountProfile(
                    id: fingerprint,
                    provider: provider,
                    alias: defaultAlias(index: count),
                    tone: AccountAccentTone.defaultTone(forIndex: count),
                    isPrimary: count == 0,
                    hasVaultSnapshot: provider == .codex && codexVaultFingerprints.contains(fingerprint),
                    addedAt: now,
                    lastActiveAt: now
                ))
                changed = true
            }
        }
        let previous = activeAccountIDs[provider]
        if previous != fingerprint {
            activeAccountIDs[provider] = fingerprint
            if let idx = profiles.firstIndex(where: { $0.id == fingerprint }) {
                profiles[idx].lastActiveAt = now
            }
            if previous != nil {
                recordSwitchEvent(provider: provider, from: previous, to: fingerprint, at: now, origin: origin)
            }
            changed = true
        }
        return changed
    }

    private func enqueueHelperRequest(
        action: String,
        provider: ManagedAccountProvider,
        targetAccountID: String?,
        targetAlias: String,
        targetFingerprint: String?,
        policy: String?,
        forceInterrupt: Bool?,
        apiName: String? = nil,
        apiBaseURL: String? = nil,
        apiModel: String? = nil,
        ccSwitchCandidateIDs: [String]? = nil,
        expectedSource: String? = nil,
        limitAt: Double? = nil
    ) {
        guard !modulePaused else { return }
        let now = handoffNow().timeIntervalSince1970
        let id = UUID().uuidString.lowercased()
        requestHistory.removeAll { $0.expiresAt <= now }
        let display = showingIdentities && ["probe", "loginAddCodex", "loginAddAntigravity", "refreshQuotas",
             "switchCodex", "switchAntigravityGuided", "restoreCodexSubscription", "deleteCodexSnapshot"].contains(action)
        if display { displayRequestID = id }
        let req = HelperRequest(
            id: id,
            action: action,
            targetFingerprint: targetFingerprint,
            policy: policy,
            forceInterrupt: forceInterrupt,
            createdAt: now,
            expiresAt: now + (expectedSource == nil ? 240 : 35),
            apiName: apiName, apiBaseURL: apiBaseURL, apiModel: apiModel, ccSwitchCandidateIDs: ccSwitchCandidateIDs,
            expectedSource: expectedSource, limitAt: limitAt,
            includeDisplay: display ? true : nil
        )
        requestHistory.append(req)
        pendingRequests[id] = PendingRequestMeta(
            provider: provider,
            action: action,
            targetAccountID: targetAccountID,
            targetAlias: targetAlias
        )

        let envelope = HelperRequestEnvelope(
            version: 1,
            allowCodexQuickSwitch: preferences.helperEnabled && preferences.allowCodexQuickSwitch,
            allowAntigravityGuidedSwitch: preferences.helperEnabled && preferences.allowAntigravityGuidedSwitch,
            requests: requestHistory
        )
        do {
            try FileManager.default.createDirectory(at: stateDirectory, withIntermediateDirectories: true)
            let data = try JSONEncoder().encode(envelope)
            try data.write(to: requestFileURL, options: .atomic)
        } catch {
            isSwitching = false
            apiAction = nil
            pendingRequests.removeValue(forKey: id)
            requestHistory.removeAll { $0.id == id }
            setFeedback("无法写入助手请求队列：\(error.localizedDescription)", isError: true)
        }
    }

    private func ensureActiveAccountID(for provider: ManagedAccountProvider, now: Date) -> String {
        if let active = activeAccountIDs[provider],
           profiles.contains(where: { $0.provider == provider && $0.id == active }) {
            return active
        }
        if let existing = profiles(for: provider).first {
            activeAccountIDs[provider] = existing.id
            return existing.id
        }
        let created = ManagedAccountProfile(
            id: "slot-\(UUID().uuidString.prefix(8).lowercased())",
            provider: provider,
            alias: "账号 1",
            tone: .blue,
            isPrimary: true,
            addedAt: now,
            lastActiveAt: now
        )
        profiles.append(created)
        activeAccountIDs[provider] = created.id
        persistAndNotify()
        return created.id
    }

    private func defaultAlias(index: Int) -> String {
        "账号 \(index + 1)"
    }

    private func recordSwitchEvent(
        provider: ManagedAccountProvider,
        from: String?,
        to: String,
        at: Date,
        origin: AccountSwitchEvent.Origin
    ) {
        switchEvents.append(AccountSwitchEvent(
            provider: provider,
            fromAccountID: from,
            toAccountID: to,
            at: at,
            origin: origin
        ))
        if switchEvents.count > 60 {
            switchEvents.removeFirst(switchEvents.count - 60)
        }
    }

    private static func parseISO(_ raw: String?) -> Date? {
        guard let raw, !raw.isEmpty else { return nil }
        let formatter = ISO8601DateFormatter()
        formatter.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        if let d = formatter.date(from: raw) { return d }
        formatter.formatOptions = [.withInternetDateTime]
        return formatter.date(from: raw)
    }

    private static func convertHelperWindow(_ raw: HelperWindowReading) -> AccountWindowSnapshot {
        AccountWindowSnapshot(
            remainingPercent: raw.remainingPercent,
            resetsAt: parseISO(raw.resetsAt),
            observedAt: parseISO(raw.observedAt) ?? .distantPast,
            source: .live
        )
    }

    private func setFeedback(_ message: String, isError: Bool) {
        lastFeedback = FeedbackBanner(message: message, isError: isError, timestamp: Date())
    }

    private func loadPersistedState() {
        guard let data = try? Data(contentsOf: dataFileURL) else { return }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        guard let state = try? decoder.decode(PersistedState.self, from: data) else { return }
        profiles = state.profiles
        for i in profiles.indices where ["主力号", "备用号"].contains(profiles[i].alias) {
            profiles[i].alias = defaultAlias(index: i)
        }
        activeAccountIDs = state.activeAccountIDs.reduce(into: [:]) { result, entry in
            if let provider = ManagedAccountProvider(rawValue: entry.key) {
                result[provider] = entry.value
            }
        }
        switchEvents = state.switchEvents
        preferences = state.preferences
    }

    private func persistAndNotify() {
        if !isDemoMode {
            let state = PersistedState(
                version: 1,
                profiles: profiles,
                activeAccountIDs: Dictionary(uniqueKeysWithValues: activeAccountIDs.map { ($0.key.rawValue, $0.value) }),
                switchEvents: switchEvents,
                preferences: preferences
            )
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
            do {
                try FileManager.default.createDirectory(at: stateDirectory, withIntermediateDirectories: true)
                let data = try encoder.encode(state)
                try data.write(to: dataFileURL, options: .atomic)
            } catch {
                // Best-effort local persistence.
            }
        }
        onChange?()
    }

    /// Synthetic demo data used strictly for isolated screenshot/visual QA (`FILL_MULTI_ACCOUNT_DEMO=1`).
    private func loadDemoFixtures() {
        let now = Date()
        preferences = MultiAccountPreferences(
            strategy: .preventWaste,
            codexInterruptPolicy: .confirmAndRestartApp,
            helperEnabled: true,
            allowCodexQuickSwitch: true,
            allowAntigravityGuidedSwitch: true
        )
        isHelperConnected = true
        helperHeartbeatAt = now
        displayIdentities = [
            "demo01a1": .init(provider: .codex, email: "studio@example.com", plan: "Workspace Business"),
            "demo02b2": .init(provider: .codex, email: "work@example.com", plan: "Pro 200"),
            "demo03c3": .init(provider: .antigravity, email: "studio@example.com", plan: "Google AI Pro"),
            "demo04d4": .init(provider: .antigravity, email: "work@example.com", plan: "Google AI Plus")
        ]
        codexVaultFingerprints = ["demo01a1", "demo02b2"]

        profiles = [
            ManagedAccountProfile(
                id: "demo01a1",
                provider: .codex,
                alias: "账号 1",
                tone: .blue,
                isPrimary: true,
                usedElsewhere: false,
                hasVaultSnapshot: true,
                addedAt: now.addingTimeInterval(-86400 * 10),
                lastActiveAt: now,
                lastSyncedAt: now,
                pools: [
                    AccountQuotaPoolSnapshot(
                        id: "codex",
                        fiveHour: AccountWindowSnapshot(remainingPercent: 34, resetsAt: now.addingTimeInterval(2.2 * 3600), observedAt: now),
                        weekly: AccountWindowSnapshot(remainingPercent: 76, resetsAt: now.addingTimeInterval(4.5 * 86400), observedAt: now)
                    )
                ],
                recentBurnRatePerHour: 48
            ),
            ManagedAccountProfile(
                id: "demo02b2",
                provider: .codex,
                alias: "账号 2",
                tone: .teal,
                isPrimary: false,
                usedElsewhere: false,
                hasVaultSnapshot: true,
                addedAt: now.addingTimeInterval(-86400 * 8),
                lastActiveAt: now.addingTimeInterval(-5 * 3600),
                lastSyncedAt: now.addingTimeInterval(-5 * 3600),
                pools: [
                    AccountQuotaPoolSnapshot(
                        id: "codex",
                        fiveHour: AccountWindowSnapshot(remainingPercent: 92, resetsAt: now.addingTimeInterval(3.8 * 3600), observedAt: now.addingTimeInterval(-5 * 3600)),
                        weekly: AccountWindowSnapshot(remainingPercent: 64, resetsAt: now.addingTimeInterval(11 * 3600), observedAt: now.addingTimeInterval(-5 * 3600))
                    )
                ]
            ),
            ManagedAccountProfile(
                id: "demo03c3",
                provider: .antigravity,
                alias: "账号 1",
                tone: .purple,
                isPrimary: true,
                usedElsewhere: false,
                hasVaultSnapshot: false,
                addedAt: now.addingTimeInterval(-86400 * 10),
                lastActiveAt: now,
                lastSyncedAt: now,
                pools: [
                    AccountQuotaPoolSnapshot(
                        id: "gemini",
                        fiveHour: AccountWindowSnapshot(remainingPercent: 22, resetsAt: now.addingTimeInterval(1.8 * 3600), observedAt: now),
                        weekly: AccountWindowSnapshot(remainingPercent: 68, resetsAt: now.addingTimeInterval(3.2 * 86400), observedAt: now)
                    ),
                    AccountQuotaPoolSnapshot(
                        id: "3p",
                        fiveHour: AccountWindowSnapshot(remainingPercent: 55, resetsAt: now.addingTimeInterval(2.5 * 3600), observedAt: now),
                        weekly: AccountWindowSnapshot(remainingPercent: 72, resetsAt: now.addingTimeInterval(3.2 * 86400), observedAt: now)
                    )
                ],
                recentBurnRatePerHour: 40
            ),
            ManagedAccountProfile(
                id: "demo04d4",
                provider: .antigravity,
                alias: "账号 2",
                tone: .amber,
                isPrimary: false,
                usedElsewhere: false,
                hasVaultSnapshot: false,
                addedAt: now.addingTimeInterval(-86400 * 6),
                lastActiveAt: now.addingTimeInterval(-6 * 3600),
                lastSyncedAt: now.addingTimeInterval(-6 * 3600),
                pools: [
                    AccountQuotaPoolSnapshot(
                        id: "gemini",
                        fiveHour: AccountWindowSnapshot(remainingPercent: 18, resetsAt: now.addingTimeInterval(-600), observedAt: now.addingTimeInterval(-6 * 3600)),
                        weekly: AccountWindowSnapshot(remainingPercent: 84, resetsAt: now.addingTimeInterval(5.1 * 86400), observedAt: now.addingTimeInterval(-6 * 3600))
                    )
                ]
            )
        ]
        activeAccountIDs = [
            .codex: "demo01a1",
            .antigravity: "demo03c3"
        ]
    }
}
#endif
