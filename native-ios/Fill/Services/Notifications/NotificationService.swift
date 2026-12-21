import Foundation
import Observation
import UserNotifications
import FillCore
#if os(macOS)
import AppKit
import CoreGraphics
#endif

private final class ForegroundNotifications: NSObject, UNUserNotificationCenterDelegate {
    #if os(macOS)
    var onTestPresented: (@MainActor (Date) -> Void)?
    var onQuotaResponse: (@MainActor () -> Void)?
    var onRecoveryResponse: (@MainActor () -> Void)?
    #else
    var onMobileQuotaResponse: (@MainActor () -> Void)?
    #endif
    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse,
                                withCompletionHandler completionHandler: @escaping () -> Void) {
        let action = response.actionIdentifier
        let id = response.notification.request.identifier
        let userInfo = response.notification.request.content.userInfo
        // UIKit may restore the scene inside the completion handler.
        DispatchQueue.main.async {
            defer { completionHandler() }
            guard action == UNNotificationDefaultActionIdentifier else { return }
            #if os(macOS)
            if id.hasPrefix(NotificationService.manualResumePrefix) {
                let source = (userInfo[NotificationService.targetAgentSourceKey] as? String).flatMap(DevTaskSource.init(rawValue:))
                if let source, HostAppActivator.activate(source: source) { return }
                self.onQuotaResponse?()
                return
            }
            if let rawSource = userInfo[NotificationService.targetAgentSourceKey] as? String,
               let source = DevTaskSource(rawValue: rawSource) {
                HostAppActivator.activate(source: source)
                return
            }
            if id.hasPrefix(NotificationService.agentAttentionPrefix) {
                HostAppActivator.activate(source: .codex)
                return
            }
            if id.hasPrefix(CodexApprovalReminderStore.notificationPrefix) {
                if !HostAppActivator.activate(source: .codex),
                   let codex = NSWorkspace.shared.urlForApplication(withBundleIdentifier: "com.openai.codex") {
                    NSWorkspace.shared.openApplication(at: codex, configuration: .init(), completionHandler: nil)
                }
                return
            }
            if id.hasPrefix(UsageNotification.prefix) { self.onQuotaResponse?(); return }
            switch CodexQuotaNotificationRequest.route(for: id) {
            case "codex-trends": self.onRecoveryResponse?()
            case "codex-quota": self.onQuotaResponse?()
            default: break
            }
            #else
            if id.hasPrefix(FillStorage.current.key + "-mobile-usage.") { self.onMobileQuotaResponse?() }
            #endif
        }
    }
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification,
                                withCompletionHandler completionHandler: @escaping (UNNotificationPresentationOptions) -> Void) {
        #if os(macOS)
        if notification.request.identifier == CodexQuotaNotificationRequest.resetTestID {
            let date = notification.date
            Task { @MainActor in self.onTestPresented?(date) }
        }
        #endif
        completionHandler([.banner, .sound, .list])
    }
}

@MainActor @Observable
final class NotificationService {
    private(set) var authorization: UNAuthorizationStatus = .notDetermined
    private(set) var pendingCount = 0
    private(set) var errorMessage: String?
    @ObservationIgnored private let center = UNUserNotificationCenter.current()
    @ObservationIgnored private let delegate = ForegroundNotifications()
    @ObservationIgnored private var refreshTask: Task<Void, Never>?
    @ObservationIgnored private let historyKey = "native-notification-schedule"
    #if os(macOS)
    static weak var current: NotificationService?
    static let agentAttentionPrefix = FillStorage.current.key + "-agent-attention."
    static let targetAgentSourceKey = "targetAgentSource"
    nonisolated static let manualResumePrefix = FillStorage.current.key + "-quota-resume.manual."
    let codexNavigation = CodexNotificationNavigation()
    @ObservationIgnored private var attentionDeliveryHistory: [String: Date] = [:]
    @ObservationIgnored private var suppressCodexLedgerReset = false
    @ObservationIgnored private var suppressAntigravityLedgerReset = false
    @ObservationIgnored private var antigravityLiveResets: [Reminder] = []
    @ObservationIgnored private var liveScheduleRefresh: Task<Void, Never>?
    #else
    private(set) var mobileUsageNavigation = 0
    private(set) var mobileUsageReminderIssue: String?
    @ObservationIgnored private var mobileUsageTask: Task<Void, Never>?
    @ObservationIgnored private let mobileUsagePrefix = FillStorage.current.key + "-mobile-usage."
    @ObservationIgnored private let lowMemoryKey = "mobile-usage-low-groups"
    #endif

    init() {
        #if os(macOS)
        delegate.onTestPresented = { [weak self] date in self?.foregroundTestDate = date }
        let navigation = codexNavigation
        delegate.onQuotaResponse = { [weak navigation] in
            navigation?.openQuota()
        }
        delegate.onRecoveryResponse = { [weak navigation] in navigation?.openTrends() }
        navigation.openMainWindow = {
            if let window = NSApp.windows.first(where: { $0.canBecomeMain && !$0.isSheet && !($0 is NSPanel) }) {
                window.makeKeyAndOrderFront(nil)
                NSApp.activate()
            } else {
                let configuration = NSWorkspace.OpenConfiguration()
                configuration.activates = true
                configuration.createsNewApplicationInstance = false
                NSWorkspace.shared.openApplication(at: Bundle.main.bundleURL, configuration: configuration, completionHandler: nil)
            }
        }
        #else
        delegate.onMobileQuotaResponse = { [weak self] in self?.openMobileUsage() }
        #endif
        center.delegate = delegate
        #if os(macOS)
        Self.current = self
        watchDisplayWake()
        #endif
    }

    #if os(macOS)
    func quotaTransport() -> UNCodexQuotaAlertTransport {
        UNCodexQuotaAlertTransport(center: center, updateAuthorization: { [weak self] status in self?.authorization = status })
    }

    func updateLiveQuotaSchedules(codex: QuotaUsabilityResolver.Resolution, codexReminderOwnsSchedule: Bool,
                                  antigravity: AntigravityLiveQuota, backup: Backup, now: Date) {
        let codexOwns = codex.isBlocked || codexReminderOwnsSchedule
        let pools = antigravity.pools.map { ($0, QuotaUsabilityResolver.resolve($0.readings, at: now)) }
        let agyOwns = pools.contains { _, state in state.isBlocked || !state.resets.isEmpty }
        let optedIn = backup.accounts.contains { $0.localQuotaSource == .antigravity && $0.resetKind == .hours && $0.notifyReset }
        let live: [Reminder] = optedIn ? pools.compactMap { pool, decision -> Reminder? in
            guard decision.isBlocked, let recovery = decision.recovery else { return nil }
            let delivery = recovery.at.addingTimeInterval(CodexQuotaResetReminderStore.defaultRecoveryGraceSeconds)
            return Reminder(
                id: "agy-live-\(pool.id)-recovery",
                at: delivery,
                title: "Antigravity · \(pool.title) 预计恢复可用",
                body: "受限窗口均已到预计重置时间，打开 盏 · Fill 查看实时剩余额度。"
            )
        } : []
        guard codexOwns != suppressCodexLedgerReset || agyOwns != suppressAntigravityLedgerReset || live != antigravityLiveResets else { return }
        suppressCodexLedgerReset = codexOwns
        suppressAntigravityLedgerReset = agyOwns
        antigravityLiveResets = live
        liveScheduleRefresh?.cancel()
        liveScheduleRefresh = Task { [weak self] in await self?.refresh(backup: backup) }
    }

    func offerManualResume(_ job: QuotaAutoResumeStore.Job) {
        guard Self.isAnyDisplayAwake() else { return }
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(job.prompt, forType: .string)
        Task {
            let permission = await center.notificationSettings().authorizationStatus
            guard [.authorized, .provisional].contains(permission), Self.isAnyDisplayAwake() else { return }
            let content = UNMutableNotificationContent()
            content.title = "\(job.provider.source.displayName) 额度已恢复"
            content.body = "继续提示词已复制。点此返回客户端。"
            content.interruptionLevel = .active
            content.userInfo = [Self.targetAgentSourceKey: job.provider.rawValue]
            let id = Self.manualResumePrefix + job.id.uuidString
            try? await center.add(UNNotificationRequest(identifier: id, content: content, trigger: nil))
        }
    }

    private static let receiptsKey = "usage-notification-receipts.v1"
    @ObservationIgnored private var outbox = UsageNotificationOutbox(
        accepted: UserDefaults.standard.stringArray(forKey: NotificationService.receiptsKey) ?? []
    )
    @ObservationIgnored private var latestNotices: [SharedUsageNotice] = []
    @ObservationIgnored private var usageTask: Task<Void, Never>?
    @ObservationIgnored private var usageRetry: Task<Void, Never>?
    @ObservationIgnored private var wakeListener: Task<Void, Never>?
    @ObservationIgnored private var blockedByPermission = false
    @ObservationIgnored private var foregroundTestDate: Date?
    private(set) var testStatus: String?
    private(set) var testing = false
    private(set) var usageDeliveryIssue: String?
    private(set) var macAlertSummary = "正在检查通知权限"

    private func applyMacSettings(_ settings: UNNotificationSettings) {
        authorization = settings.authorizationStatus
        switch authorization {
        case .notDetermined: macAlertSummary = "尚未请求通知权限"
        case .denied: macAlertSummary = "系统通知已关闭"
        case .provisional: macAlertSummary = "当前为静默推送"
        default:
            if settings.alertSetting != .enabled || settings.alertStyle == .none {
                macAlertSummary = "已允许通知，横幅已关闭"
            } else {
                macAlertSummary = settings.alertStyle == .alert ? "系统提醒已开启" : "横幅已开启"
            }
        }
        blockedByPermission = !isEnabled
        if isEnabled { flushUsage() }
    }

    func checkMacPermission() async {
        let settings = await center.notificationSettings()
        guard !Task.isCancelled else { return }
        applyMacSettings(settings)
    }

    /// This check never requests new permissions. Keep the test outcome
    /// separate from the last real quota reset and from scheduled reminders.
    func sendMacQuotaResetTest(silent: Bool = false) async {
        guard !testing else { return }
        testing = true
        defer { testing = false }
        await checkMacPermission()
        guard isEnabled else {
            testStatus = "请先允许系统通知，再发送测试。"
            return
        }
        let id = CodexQuotaNotificationRequest.resetTestID
        center.removePendingNotificationRequests(withIdentifiers: [id])
        center.removeDeliveredNotifications(withIdentifiers: [id])
        let start = Date()
        foregroundTestDate = nil
        let content = UNMutableNotificationContent()
        content.title = "Fill · 通知测试"
        content.body = "你会在这里收到用量、额度和到期提醒。"
        if !silent { content.sound = .default }
        guard Self.isAnyDisplayAwake() else {
            testStatus = "屏幕已休眠，暂未发送。"
            return
        }
        content.interruptionLevel = .active
        do {
            try await center.add(.init(identifier: id, content: content, trigger: nil))
            testStatus = "已提交给系统，正在确认送达…"
            for delay in [0, 50, 80, 120, 200, 300, 450, 600, 800, 1_000, 1_200] {
                if delay > 0 { try await Task.sleep(for: .milliseconds(delay)) }
                if let date = foregroundTestDate, date >= start { break }
                let received = await center.deliveredNotifications().contains {
                    $0.request.identifier == id && $0.date >= start
                }
                if received {
                    testStatus = "通知中心已收到测试。若未看到横幅，请检查专注模式和通知样式。"
                    return
                }
            }
            testStatus = foregroundTestDate.map { $0 >= start } == true
                ? "已收到前台回调。若未看到横幅，请检查专注模式和通知样式。"
                : "系统已接受请求，尚未确认送达。请检查专注模式和系统通知设置。"
        } catch is CancellationError {
            testStatus = "确认已取消。"
        } catch {
            testStatus = "发送失败，\(error.localizedDescription)"
        }
    }

    func updateUsageNotifications(_ notices: [SharedUsageNotice]) {
        if notices != latestNotices {
            latestNotices = notices
            outbox.replace(with: notices)
            usageRetry?.cancel()
            usageRetry = nil
            if !outbox.hasWork { usageDeliveryIssue = nil }
        }
        flushUsage()
    }

    deinit {
        wakeListener?.cancel()
        usageRetry?.cancel()
        usageTask?.cancel()
    }

    private func watchDisplayWake() {
        wakeListener = Task { @MainActor [weak self] in
            for await _ in NSWorkspace.shared.notificationCenter.notifications(named: NSWorkspace.screensDidWakeNotification) {
                guard !Task.isCancelled, let self else { return }
                guard outbox.hasWork else { continue }
                await checkMacPermission()
            }
        }
    }

    private func flushUsage() {
        guard usageTask == nil, usageRetry == nil, !blockedByPermission,
              let delay = outbox.delay(at: Date()), Self.isAnyDisplayAwake() else { return }
        if delay > 0 {
            usageRetry = Task { @MainActor [weak self] in
                do { try await Task.sleep(for: .seconds(min(delay, 60))) } catch { return }
                guard let self, !Task.isCancelled else { return }
                usageRetry = nil
                flushUsage()
            }
            return
        }
        usageTask = Task { @MainActor [weak self] in
            guard let self else { return }
            defer {
                usageTask = nil
                if !outbox.hasWork { usageDeliveryIssue = nil }
                else { flushUsage() }
            }
            let status = await center.notificationSettings().authorizationStatus
            guard status == .authorized || status == .provisional else {
                blockedByPermission = true
                return
            }
            while let item = outbox.begin(authorized: true, awake: Self.isAnyDisplayAwake()) {
                let content = UNMutableNotificationContent()
                content.title = item.title
                content.body = item.body
                content.sound = .default
                content.interruptionLevel = .active
                do {
                    try await center.add(.init(identifier: item.id, content: content, trigger: nil))
                    outbox.finish(item, accepted: true)
                    UserDefaults.standard.set(outbox.accepted, forKey: Self.receiptsKey)
                } catch {
                    outbox.retry(item, at: Date())
                    usageDeliveryIssue = "用量提醒暂未送达，稍后重试。"
                }
            }
        }
    }

    func latestMacQuotaResetDelivery() async -> Date? {
        await center.deliveredNotifications()
            .filter { $0.request.identifier.hasPrefix(CodexQuotaNotificationRequest.resetPrefix) }
            .map(\.date).max()
    }

    /// Sends an immediate macOS notification when any monitored agent requests approval,
    /// administrator elevation (sudo / password / Touch ID / Apple Watch), or user confirmation.
    /// Strictly respects display sleep (never wakes asleep displays) and skips if host app is frontmost.
    /// Clicking the notification activates the corresponding host agent app directly.
    func notifyAgentAttentionIfNeeded(
        source: DevTaskSource,
        sessionID: String,
        taskTitle: String,
        permissionDetail: String,
        isElevationOrApproval: Bool
    ) {
        guard Self.isAnyDisplayAwake() else { return }
        guard !HostAppActivator.isHostFrontmost(for: source) else { return }

        let now = Date()
        let dedupKey = "\(source.rawValue)|\(sessionID)|\(permissionDetail)"
        if let last = attentionDeliveryHistory[dedupKey], now.timeIntervalSince(last) < 180 {
            return
        }
        attentionDeliveryHistory[dedupKey] = now
        // Keep history bounded
        if attentionDeliveryHistory.count > 48 {
            attentionDeliveryHistory = attentionDeliveryHistory.filter { now.timeIntervalSince($0.value) < 900 }
        }

        let agentName = HostAppActivator.displayTargetName(for: source)
        let title = isElevationOrApproval
            ? "\(agentName) 需要审批或权限授权"
            : "\(agentName) 等待你确认"
        let cleanTitle = taskTitle.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanDetail = permissionDetail.trimmingCharacters(in: .whitespacesAndNewlines)
        let body = cleanDetail.isEmpty
            ? "点按直接切回 \(agentName) 处理当前请求。"
            : "\(cleanDetail) · 点按直接切回 \(agentName)"

        Task { [weak self] in
            guard let self else { return }
            let settings = await self.center.notificationSettings()
            let status = settings.authorizationStatus
            self.authorization = status
            if status == .notDetermined {
                _ = try? await self.center.requestAuthorization(options: [.alert, .sound])
            }
            let refreshed = await self.center.notificationSettings().authorizationStatus
            self.authorization = refreshed
            guard refreshed == .authorized || refreshed == .provisional else { return }

            let content = UNMutableNotificationContent()
            content.title = AppLocalization.localize(title)
            if !cleanTitle.isEmpty {
                content.subtitle = cleanTitle
            }
            content.body = AppLocalization.localize(body)
            content.sound = .default
            content.interruptionLevel = .timeSensitive
            content.userInfo = [Self.targetAgentSourceKey: source.rawValue]

            let safeSession = sessionID.replacingOccurrences(of: "/", with: "-")
            let id = Self.agentAttentionPrefix + "\(source.rawValue).\(safeSession)"
            let request = UNNotificationRequest(identifier: id, content: content, trigger: nil)
            try? await self.center.add(request)
        }
    }

    static func isAnyDisplayAwake() -> Bool {
        var displayCount: UInt32 = 0
        guard CGGetActiveDisplayList(0, nil, &displayCount) == .success, displayCount > 0 else {
            return false
        }
        var displays = Array(repeating: CGDirectDisplayID(0), count: Int(displayCount))
        guard CGGetActiveDisplayList(displayCount, &displays, &displayCount) == .success else {
            return false
        }
        return displays.contains { CGDisplayIsAsleep($0) == 0 }
    }
    #endif

    var isEnabled: Bool {
        #if os(iOS)
        authorization == .authorized || authorization == .provisional || authorization == .ephemeral
        #else
        authorization == .authorized || authorization == .provisional
        #endif
    }

    func request(backup: Backup) async {
        do {
            _ = try await center.requestAuthorization(options: [.alert, .sound, .badge])
            await refresh(backup: backup)
        } catch {
            let failure = error as NSError
            errorMessage = failure.domain == UNErrorDomain && failure.code == UNError.Code.notificationsNotAllowed.rawValue
                ? "系统暂未允许此应用安排通知，请检查系统通知设置。"
                : error.localizedDescription
        }
    }

    func refresh(backup: Backup) async {
        guard !Task.isCancelled else { return }
        let previous = refreshTask
        previous?.cancel()
        let work = Task { @MainActor [weak self] in
            await previous?.value
            guard let self, !Task.isCancelled else { return }
            await self.performRefresh(backup: backup)
        }
        refreshTask = work
        await work.value
    }

    #if os(iOS)
    private func openMobileUsage() { mobileUsageNavigation += 1 }

    func refreshMobileUsage(_ summary: SharedUsageSummary, enabled: Bool, requestPermission: Bool = false) async {
        let previous = mobileUsageTask
        previous?.cancel()
        let task = Task { @MainActor [weak self] in
            await previous?.value
            guard let self, !Task.isCancelled else { return }
            await self.scheduleMobileUsage(summary, enabled: enabled, requestPermission: requestPermission)
        }
        mobileUsageTask = task
        await task.value
    }

    private func scheduleMobileUsage(_ summary: SharedUsageSummary, enabled: Bool, requestPermission: Bool) async {
        mobileUsageReminderIssue = nil
        do {
            authorization = await center.notificationSettings().authorizationStatus
            if enabled, requestPermission, authorization == .notDetermined {
                _ = try await center.requestAuthorization(options: [.alert, .sound])
                authorization = await center.notificationSettings().authorizationStatus
            }
            let pending = await center.pendingNotificationRequests().filter { request in
                #if DEBUG && targetEnvironment(simulator)
                // The simulator's navigation probe is independent of sync and reminder opt-in.
                if request.identifier == mobileUsagePrefix + "ui-test" { return false }
                #endif
                return request.identifier.hasPrefix(mobileUsagePrefix)
            }
            guard !Task.isCancelled else { return }
            guard enabled, isEnabled else {
                center.removePendingNotificationRequests(withIdentifiers: pending.map(\.identifier))
                if !enabled { UserDefaults.standard.removeObject(forKey: lowMemoryKey) }
                return
            }
            let now = Date()
            let resets = summary.reportedResets(at: now)
            var obsolete = Set(pending.map(\.identifier).filter { $0 != mobileUsagePrefix + "low" })
            // Keep an earlier schedule while waiting for another fresh report from the Mac.
            if !summary.reportedCodexQuota(at: now).isBlocked {
                if let last = summary.codex, now.timeIntervalSince(last.observedAt) > 900 { obsolete.remove(mobileUsagePrefix + "codex-five-hour") }
                if let last = summary.codexWeekly, now.timeIntervalSince(last.observedAt) > 900 { obsolete.remove(mobileUsagePrefix + "codex-weekly") }
            }
            if let gateway = summary.gateway, now.timeIntervalSince(gateway.observedAt) > 900 {
                obsolete = obsolete.filter { !$0.hasPrefix(mobileUsagePrefix + "fan-") }
            }
            for reset in resets where !reset.id.hasPrefix("fan-") {
                guard !Task.isCancelled else { return }
                let identifier = mobileUsagePrefix + reset.id
                obsolete.remove(identifier)
                let existing = pending.first { $0.identifier == identifier }
                let title = reset.title + (reset.isRecovery ? "预计恢复可用" : "额度预计重置")
                if let date = (existing?.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate(),
                   abs(date.timeIntervalSince(reset.at)) < 30, existing?.content.title == title { continue }
                var utc = Calendar(identifier: .gregorian)
                utc.timeZone = .gmt
                let parts = utc.dateComponents([.calendar, .timeZone, .year, .month, .day, .hour, .minute, .second], from: reset.at)
                let trigger = UNCalendarNotificationTrigger(dateMatching: parts, repeats: false)
                guard trigger.nextTriggerDate().map({ $0 > Date() }) == true else { continue }
                try await enqueueMobileUsage(identifier, title: title,
                                             body: "打开 盏 · Fill 查看最新上报。", trigger: trigger)
            }
            guard !Task.isCancelled else { return }
            center.removePendingNotificationRequests(withIdentifiers: Array(obsolete))
        } catch {
            mobileUsageReminderIssue = "额度提醒暂未安排完成，下次同步会重试。"
        }
    }

    private func enqueueMobileUsage(_ id: String, title: String, body: String, trigger: UNNotificationTrigger) async throws {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = body
        content.sound = .default
        try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
    }

    #if DEBUG && targetEnvironment(simulator)
    func scheduleMobileQuotaTestNotification() async {
        do {
            _ = try await center.requestAuthorization(options: [.alert, .sound])
            // Some simulator versions finish the authorization callback before Settings is updated.
            for _ in 0..<20 {
                authorization = await center.notificationSettings().authorizationStatus
                if isEnabled { break }
                try await Task.sleep(for: .milliseconds(100))
            }
            guard isEnabled else { return }
            let identifier = mobileUsagePrefix + "ui-test"
            center.removeDeliveredNotifications(withIdentifiers: [identifier])
            try await enqueueMobileUsage(identifier, title: "额度通知验收",
                                         body: "点按打开额度页。",
                                         trigger: UNTimeIntervalNotificationTrigger(timeInterval: 18, repeats: false))
        } catch {
            mobileUsageReminderIssue = error.localizedDescription
        }
    }
    #endif
    #endif

    private func performRefresh(backup: Backup) async {
        let settings = await center.notificationSettings()
        guard !Task.isCancelled else { return }
        #if os(macOS)
        applyMacSettings(settings)
        #else
        authorization = settings.authorizationStatus
        #endif
        guard isEnabled else { pendingCount = 0; return }

        let pending = await center.pendingNotificationRequests()
        guard !Task.isCancelled else { return }
        let delivered = await center.deliveredNotifications()
        guard !Task.isCancelled else { return }
        let now = Date()
        let prefix = ReminderReconciliation.prefix
        #if os(macOS)
        guard ModuleLibrary.shared.features.contains("ledger.reminders") else {
            let ids = pending.map(\.identifier).filter { $0.hasPrefix(prefix) }
            if !ids.isEmpty { center.removePendingNotificationRequests(withIdentifiers: ids) }
            pendingCount = 0
            return
        }
        #endif
        let previous = UserDefaults.standard.dictionary(forKey: historyKey) as? [String: Double] ?? [:]
        #if os(macOS)
        let excluded = Set(backup.accounts.filter { account in
            switch account.localQuotaSource {
            case .codex: suppressCodexLedgerReset
            case .antigravity: suppressAntigravityLedgerReset
            default: false
            }
        }.map(\.id))
        let live = antigravityLiveResets.filter { $0.at > now && backup.accounts.contains {
            $0.localQuotaSource == .antigravity && $0.notifyReset && $0.resetKind == .hours
        } }
        #else
        let excluded = Set<Int>()
        let live = [Reminder]()
        #endif
        let reconciliation = ReminderReconciliation(backup: backup, now: now, history: previous,
            pendingIDs: Set(pending.map(\.identifier)), deliveredIDs: Set(delivered.map { $0.request.identifier }),
            excludingHourlyResetAccountIDs: excluded, liveReminders: live)
        var history = reconciliation.history
        let reminders = reconciliation.reminders
        let obsolete = reconciliation.obsolete
        if !obsolete.isEmpty { center.removePendingNotificationRequests(withIdentifiers: obsolete) }
        // Save cancellation history before the scheduling loop can be superseded.
        UserDefaults.standard.set(history, forKey: historyKey)
        let pendingByID = Dictionary(uniqueKeysWithValues: pending.map { ($0.identifier, $0) })

        do {
            for reminder in reminders {
                guard !Task.isCancelled else { return }
                let id = prefix + reminder.id
                // Preserve an imminent pending reminder instead of postponing it on every refresh.
                if reminder.at.timeIntervalSince(now) <= 11,
                   let existing = (pendingByID[id]?.trigger as? UNTimeIntervalNotificationTrigger)?.nextTriggerDate(), existing > now {
                    history[id] = existing.timeIntervalSince1970
                    UserDefaults.standard.set(history, forKey: historyKey)
                    continue
                }
                let content = UNMutableNotificationContent()
                content.title = reminder.title
                content.body = reminder.body
                content.sound = .default
                let trigger = UNTimeIntervalNotificationTrigger(timeInterval: max(1, reminder.at.timeIntervalSinceNow), repeats: false)
                try await center.add(UNNotificationRequest(identifier: id, content: content, trigger: trigger))
                history[id] = reminder.at.timeIntervalSince1970
                UserDefaults.standard.set(history, forKey: historyKey)
            }
            UserDefaults.standard.set(history, forKey: historyKey)
            pendingCount = reminders.count
            errorMessage = nil
        } catch { errorMessage = "提醒安排失败：\(error.localizedDescription)" }
    }
}
