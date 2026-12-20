#if os(macOS)
import Foundation
import Observation
import TokenfieldCore

@MainActor @Observable
final class CodexQuotaHistoryStore {
    private(set) var isLoaded = false
    private(set) var hasUnreadableHistory = false
    private(set) var lastIssue: String?
    private(set) var permission = CodexQuotaNotificationPermission.notDetermined
    private(set) var historyRevision = 0
    private(set) var isRequestingPermission = false
    private var saved = CodexQuotaHistorySavedState()
    private var context = Context()
    private var pendingUserOperations = 0
    private var recordingSuspended = false
    private var confirmationInvalidated = false
    private var recoverySuppressed = false
    private enum UserOperation: Equatable { case start, reconfirm, stop, clear, cancel, arm(CodexQuotaWindowKind) }
    private var failedUserOperation: UserOperation?
    @ObservationIgnored private let persistence: any CodexQuotaHistoryPersistence
    @ObservationIgnored private let transport: any CodexQuotaAlertTransport
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let sleep: (TimeInterval) async throws -> Void
    @ObservationIgnored private var work: Task<Bool, Never>?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var greatestReportAt: Date?
    @ObservationIgnored private var contextRevision = 0
    @ObservationIgnored private var updateScheduled = false
    @ObservationIgnored private var cancellationTask: Task<Void, Never>?
    @ObservationIgnored private var retentionTask: Task<Void, Never>?
    @ObservationIgnored private var retentionDeadline: Date?

    private struct Context: Equatable {
        var quota: CodexQuotaSnapshot?
        var sourceID: String?
        var healthy = false
    }
    var isRecording: Bool { saved.recordingEnabled }
    var isSaving: Bool { pendingUserOperations > 0 || isRequestingPermission }
    var isConnected: Bool { context.healthy && context.sourceID != nil }
    var needsSourceConfirmation: Bool { saved.requiresConfirmation || confirmationInvalidated || (currentScope != nil && currentScope?.sourceID != context.sourceID) }
    var currentScope: CodexQuotaHistoryScope? { saved.currentScope }
    var scopes: [CodexQuotaHistoryScope] { saved.scopes }
    var observations: [CodexQuotaObservation] { saved.observations }
    var recoveryWatch: CodexQuotaRecoveryWatch? { saved.recovery }
    var lastQueuedAt: Date? { saved.lastQueuedAt }
    var interruptionNotice: String? { saved.interrupted ? "上次恢复提醒处理中断，可能未显示。为避免重复，本次不自动重发；你可以在额度低位时重新选择提醒。" : nil }
    var currentQuota: CodexQuotaSnapshot? {
        guard canObserve, let scope = currentScope,
              !CodexQuotaHistoryPolicy.observations(quota: context.quota, scopeID: scope.id, reportAfter: scope.reportAfter, now: now()).isEmpty else { return nil }
        return context.quota
    }
    private var canObserve: Bool { saved.recordingEnabled && isConnected && !needsSourceConfirmation && !recordingSuspended && !hasUnreadableHistory }

    init(transport: any CodexQuotaAlertTransport, persistence: any CodexQuotaHistoryPersistence = CodexQuotaHistoryFilePersistence(),
         now: @escaping () -> Date = { Date() },
         sleep: @escaping (TimeInterval) async throws -> Void = { try await Task.sleep(for: .seconds($0)) }) {
        self.transport = transport; self.persistence = persistence; self.now = now; self.sleep = sleep
        enqueue { await $0.load() }
    }

    func updateContext(quota candidate: CodexQuotaSnapshot?, directory: URL?, healthy: Bool) {
        let source = directory.flatMap { $0.isFileURL ? CodexQuotaAlertStore.sourceID(for: $0) : nil }
        let healthy = healthy && source != nil
        let sourceChanged = context.sourceID != source
        let eligible = healthy && !CodexQuotaHistoryPolicy.observations(quota: candidate, scopeID: "candidate", reportAfter: nil, now: now()).isEmpty
        var quota = eligible ? candidate : nil
        if sourceChanged { greatestReportAt = nil }
        if let candidate = quota {
            if let greatestReportAt, candidate.reportedAt < greatestReportAt { quota = context.quota }
            else { greatestReportAt = candidate.reportedAt }
        }
        let next = Context(quota: quota, sourceID: source, healthy: healthy)
        guard next != context else { return }
        let oldSource = context.sourceID
        if sourceChanged && (oldSource != nil || (isLoaded && currentScope != nil && source != currentScope?.sourceID)) { interrupt() }
        else if context.healthy && !healthy { interrupt(suppressRecovery: false) }
        if sourceChanged {
            if oldSource != nil || (source != nil && currentScope != nil && source != currentScope?.sourceID) { confirmationInvalidated = true }
            enqueue { store in
                guard store.saved.currentScope != nil else { return true }
                var next = store.saved
                if oldSource == nil, let source, source != next.currentScope?.sourceID { store.interrupt() }
                if oldSource != nil || (source != nil && source != next.currentScope?.sourceID) { next.requiresConfirmation = true }
                if oldSource != nil || source != next.currentScope?.sourceID { next.recovery = nil; next.intent = nil; next.lastQueuedAt = nil }
                return next == store.saved ? true : await store.commit(next)
            }
        }
        context = next; contextRevision &+= 1
        scheduleObservation()
    }

    @discardableResult func startRecording() async -> Bool {
        await performUserOperation(.start) { store in
            await store.confirmRecording(forceNewScope: !store.saved.recordingEnabled && store.currentScope != nil)
        }
    }
    @discardableResult func reconfirmSource() async -> Bool {
        interrupt(); confirmationInvalidated = true
        return await performUserOperation(.reconfirm) { store in
            await store.confirmRecording(forceNewScope: true, enableRecording: store.saved.recordingEnabled)
        }
    }
    @discardableResult func stopRecording() async -> Bool {
        interrupt(); recordingSuspended = true
        return await performUserOperation(.stop) { store in
            var next = store.saved; next.recordingEnabled = false; next.recovery = nil; next.intent = nil; next.lastQueuedAt = nil
            let ok = await store.commit(next)
            if !ok { store.lastIssue = "关闭记录尚未保存；本次已暂停，重新打开后请检查设置。" }
            return ok
        }
    }
    @discardableResult func clearHistory() async -> Bool {
        interrupt(); recordingSuspended = true
        return await performUserOperation(.clear) { store in
            let ticket = store.generation
            var next = CodexQuotaHistorySavedState()
            next.recordingEnabled = store.saved.recordingEnabled
            if let old = store.currentScope {
                let scope = CodexQuotaHistoryScope(id: UUID().uuidString, sourceID: old.sourceID, createdAt: store.now(), reportAfter: store.now())
                next.scopes = [scope]; next.currentScopeID = scope.id; next.requiresConfirmation = store.needsSourceConfirmation
            }
            let ok = await store.commit(next, backupExisting: store.hasUnreadableHistory)
            if ok && store.generation == ticket { store.recordingSuspended = false }
            if !ok { store.lastIssue = "清空尚未保存；本次已暂停记录，请重试。" }
            return ok
        }
    }
    @discardableResult func armRecovery(kind: CodexQuotaWindowKind) async -> Bool {
        _ = await enqueue { _ in true }.value
        guard !isRequestingPermission else { return false }
        guard canObserve, let scope = currentScope, saved.recovery == nil,
                  let observation = CodexQuotaHistoryPolicy.observations(quota: context.quota, scopeID: scope.id, reportAfter: scope.reportAfter, now: now())
                    .first(where: { $0.kind == kind && $0.remainingPercent <= 20 }) else {
            lastIssue = "需要当前记录范围的新上报，且该窗口剩余不高于 20%，才能等待恢复。"
            failedUserOperation = .arm(kind); return false
        }
        let ticket = generation
        isRequestingPermission = true
        defer { isRequestingPermission = false }
        // A system prompt may stay open indefinitely; it must not occupy the history transaction queue.
        do {
            let status = await transport.authorization()
            permission = status == .notDetermined ? try await transport.requestAuthorization() : status
        } catch {
            if ticket == generation {
                lastIssue = "通知许可请求未完成，可重试；趋势记录不受影响。"; failedUserOperation = .arm(kind)
            }
            return false
        }
        guard ticket == generation, canObserve else { return false }
        guard permission == .allowed else {
                lastIssue = permission == .unavailable
                    ? "系统暂未允许此应用安排通知，请检查系统通知设置。恢复提醒未开启，趋势记录照常保留。"
                    : "通知未获允许，恢复提醒未开启；趋势记录照常保留。"
                failedUserOperation = .arm(kind)
                return false
        }
        return await performUserOperation(.arm(kind)) { store in
            guard ticket == store.generation, store.canObserve, store.currentScope?.id == scope.id, store.saved.recovery == nil,
                  let current = CodexQuotaHistoryPolicy.observations(quota: store.context.quota, scopeID: scope.id, reportAfter: scope.reportAfter, now: store.now())
                .first(where: { $0.kind == kind && $0.durationMinutes == observation.durationMinutes && $0.remainingPercent <= 20 }) else {
                store.lastIssue = "额度上报已变化，请查看最新额度后再选择。"; return false
            }
            var next = store.saved
            next.recovery = .init(id: UUID().uuidString, scopeID: scope.id, kind: kind, durationMinutes: current.durationMinutes, armedAt: store.now())
            next.intent = nil; next.interrupted = false; next.lastQueuedAt = nil
            let ok = await store.commit(next)
            if ok && ticket == store.generation { store.recoverySuppressed = false }
            return ok && ticket == store.generation
        }
    }
    @discardableResult func cancelRecovery() async -> Bool {
        interrupt()
        return await performUserOperation(.cancel) { store in
            var next = store.saved; next.recovery = nil; next.intent = nil; next.lastQueuedAt = nil; next.interrupted = false
            let ok = await store.commit(next)
            if !ok { store.lastIssue = "取消尚未保存；本次已暂停，重新打开后请检查恢复提醒。" }
            return ok
        }
    }
    func refresh() async {
        _ = await enqueue { store in
            store.permission = await store.transport.authorization()
            return await store.observeLatest()
        }.value
    }
    func retryIssue() async {
        switch failedUserOperation {
        case .start: _ = await startRecording()
        case .reconfirm: _ = await reconfirmSource()
        case .stop: _ = await stopRecording()
        case .clear: _ = await clearHistory()
        case .cancel: _ = await cancelRecovery()
        case .arm(let kind): _ = await armRecovery(kind: kind)
        case nil: await refresh()
        }
    }

    func status(at date: Date) -> String {
        if !isLoaded { return "正在读取本机趋势" }
        if hasUnreadableHistory { return "历史无法读取，已暂停" }
        if !isRecording { return "记录未开启" }
        if recordingSuspended { return "记录已暂停，请处理保存提示" }
        if !isConnected { return "连接 Codex 后继续记录" }
        if needsSourceConfirmation { return "来源已改变，请重新确认" }
        if currentQuota == nil { return "等待有效的新额度上报" }
        return "正在本机记录额度变化"
    }

    private func interrupt(suppressRecovery: Bool = true) {
        generation &+= 1
        guard suppressRecovery else { return }
        recoverySuppressed = true
        let previous = cancellationTask
        cancellationTask = Task { [transport] in
            await previous?.value
            await transport.cancelPending(prefix: CodexQuotaNotificationRequest.recoveryPrefix)
        }
    }
    private func performUserOperation(_ operation: UserOperation, _ action: @escaping @MainActor (CodexQuotaHistoryStore) async -> Bool) async -> Bool {
        let ok = await enqueue(user: true, action).value
        failedUserOperation = ok ? nil : operation
        if ok { lastIssue = nil }
        return ok
    }
    @discardableResult private func enqueue(user: Bool = false, _ action: @escaping @MainActor (CodexQuotaHistoryStore) async -> Bool) -> Task<Bool, Never> {
        let previous = work
        if user { pendingUserOperations += 1 }
        let next = Task { @MainActor [weak self] in
            _ = await previous?.value
            guard let self else { return false }
            defer { if user { self.pendingUserOperations -= 1 } }
            return await action(self)
        }
        work = next
        return next
    }
    private func scheduleObservation() {
        guard !updateScheduled else { return }
        updateScheduled = true
        enqueue { store in
            defer { store.updateScheduled = false }
            repeat {
                let revision = store.contextRevision
                _ = await store.observeLatest()
                if revision == store.contextRevision { break }
            } while !Task.isCancelled
            return true
        }
    }

    private func load() async -> Bool {
        defer { isLoaded = true; scheduleRetention() }
        do {
            guard let data = try await persistence.load() else { return true }
            let current = now()
            let parsed = try await Task.detached(priority: .utility) {
                let original = try JSONDecoder().decode(CodexQuotaHistorySavedState.self, from: data)
                guard original.isValid else { throw CocoaError(.fileReadCorruptFile) }
                var state = original
                state.prune(now: current)
                return (state: state, changed: original != state)
            }.value
            var loaded = parsed.state
            if loaded.intent != nil {
                loaded.intent = nil; loaded.recovery = nil; loaded.interrupted = true; loaded.lastQueuedAt = nil
                guard await commit(loaded) else { hasUnreadableHistory = true; return false }
            } else {
                saved = loaded; historyRevision &+= 1
                // Expired entries are physically removed when the app next runs, even if recording is off.
                if parsed.changed { _ = await commit(loaded) }
            }
            if let source = context.sourceID, let scope = currentScope, source != scope.sourceID { confirmationInvalidated = true }
            return true
        } catch {
            hasUnreadableHistory = true
            lastIssue = "历史无法读取，原文件已保留。重新开启时会先备份，再建立新记录。"
            return false
        }
    }

    private func confirmRecording(forceNewScope: Bool, enableRecording: Bool = true) async -> Bool {
        guard isConnected, let source = context.sourceID else { lastIssue = "先连接本机 Codex，再开启额度趋势。"; return false }
        let ticket = generation
        var next = hasUnreadableHistory ? CodexQuotaHistorySavedState() : saved
        if forceNewScope || next.currentScope?.sourceID != source || needsSourceConfirmation {
            let first = next.currentScope == nil && next.scopes.isEmpty
            let scope = CodexQuotaHistoryScope(id: UUID().uuidString, sourceID: source, createdAt: now(), reportAfter: first ? nil : now())
            next.scopes.append(scope); next.currentScopeID = scope.id; next.recovery = nil; next.intent = nil; next.lastQueuedAt = nil
        }
        next.recordingEnabled = enableRecording; next.requiresConfirmation = false; next.interrupted = false
        let unpruned = next, current = now()
        next = await Task.detached(priority: .utility) { var value = unpruned; value.prune(now: current); return value }.value
        guard await commit(next, backupExisting: hasUnreadableHistory), ticket == generation else { return false }
        recordingSuspended = false; confirmationInvalidated = false; recoverySuppressed = false
        return await observeLatest()
    }

    private func observeLatest() async -> Bool {
        guard isLoaded, !hasUnreadableHistory else { return false }
        let ticket = generation
        let current = now()
        let seed = saved
        let additions: [CodexQuotaObservation]
        if canObserve, let scope = currentScope {
            additions = CodexQuotaHistoryPolicy.observations(quota: context.quota, scopeID: scope.id, reportAfter: scope.reportAfter, now: current)
        } else { additions = [] }
        let next = await Task.detached(priority: .utility) {
            var value = seed
            value.observations = CodexQuotaHistoryPolicy.appending(additions, to: seed.observations, now: current)
            value.prune(now: current)
            return value
        }.value
        if next != saved, !(await commit(next)) { return false }
        guard ticket == generation else { return true }
        return await notifyRecoveryIfReady()
    }

    private func notifyRecoveryIfReady() async -> Bool {
        guard canObserve, !recoverySuppressed, saved.intent == nil, let watch = saved.recovery, let scope = currentScope,
              CodexQuotaRecoveryPolicy.recovered(quota: context.quota, watch: watch, scopeID: scope.id, reportAfter: scope.reportAfter, now: now()) != nil else { return true }
        let ticket = generation
        await cancellationTask?.value
        guard ticket == generation, canObserve, !recoverySuppressed else { return true }
        permission = await transport.authorization()
        guard ticket == generation, canObserve, !recoverySuppressed else { return true }
        guard permission == .allowed else { return true }
        let identifier = CodexQuotaNotificationRequest.recoveryPrefix + watch.id
        var pending = saved; pending.intent = .init(identifier: identifier, watchID: watch.id)
        guard await commit(pending) else { return false }
        guard ticket == generation, canObserve, !recoverySuppressed,
              let latest = CodexQuotaRecoveryPolicy.recovered(quota: context.quota, watch: watch, scopeID: scope.id, reportAfter: scope.reportAfter, now: now()) else {
            await clearIntent(identifier); return true
        }
        let duration = Self.duration(watch.durationMinutes)
        let percent = latest.remainingPercent.formatted(.number.precision(.fractionLength(0...1)))
        let request = CodexQuotaNotificationRequest(identifier: identifier, title: "Codex 额度已回升",
            body: "所选日志新上报：\(duration)窗口剩余 \(percent)%，已达到 30%。上报于 \(latest.reportedAt.formatted(date: .omitted, time: .shortened))。",
            destination: "codex-trends")
        do {
            try await transport.enqueue(request)
            guard ticket == generation, canObserve, !recoverySuppressed else {
                await transport.cancelPending(identifier: identifier); await clearIntent(identifier); return true
            }
            var consumed = saved; consumed.recovery = nil; consumed.intent = nil; consumed.lastQueuedAt = now(); consumed.interrupted = false
            if !(await commit(consumed)) {
                // The queue may already contain the request: suppress repeat attempts in memory;
                // the durable intent gives the same conservative result after a crash.
                consumed.lastQueuedAt = nil; consumed.interrupted = true; saved = consumed
                lastIssue = "恢复请求可能已排队，但确认记录未保存；为避免重复，本次不自动重发。"
                return false
            }
            return true
        } catch {
            await clearIntent(identifier)
            if ticket == generation { lastIssue = "恢复提醒未能排队，可重试；趋势记录已保留。" }
            return false
        }
    }
    private func clearIntent(_ identifier: String) async {
        guard saved.intent?.identifier == identifier else { return }
        var next = saved; next.intent = nil
        _ = await commit(next)
    }
    private func commit(_ state: CodexQuotaHistorySavedState, backupExisting: Bool = false) async -> Bool {
        do {
            let data = try await Task.detached(priority: .utility) {
                guard state.isValid else { throw CocoaError(.fileWriteUnknown) }
                return try JSONEncoder().encode(state)
            }.value
            try await persistence.save(data, backupExisting: backupExisting)
            saved = state; historyRevision &+= 1; hasUnreadableHistory = false
            if failedUserOperation == nil { lastIssue = nil }
            scheduleRetention()
            return true
        } catch { lastIssue = "趋势或提醒设置未能保存，请重试；账本没有变化。"; return false }
    }
    private func scheduleRetention(minimumDelay: TimeInterval = 0) {
        let deadline = saved.observations.map(\.reportedAt).min().map {
            max($0.addingTimeInterval(Double(CodexQuotaHistoryPolicy.retentionDays) * 86400 + 0.1), now().addingTimeInterval(minimumDelay))
        }
        guard deadline != retentionDeadline else { return }
        retentionTask?.cancel(); retentionTask = nil; retentionDeadline = deadline
        guard let deadline else { return }
        let delay = max(0.1, deadline.timeIntervalSince(now())), sleep = sleep
        retentionTask = Task { [weak self] in
            do { try await sleep(delay) } catch { return }
            guard let self, !Task.isCancelled else { return }
            self.retentionTask = nil; self.retentionDeadline = nil
            _ = await self.enqueue { store in
                let seed = store.saved, current = store.now()
                let pruned = await Task.detached(priority: .utility) { var value = seed; value.prune(now: current); return value }.value
                if pruned != store.saved, !(await store.commit(pruned)) { store.scheduleRetention(minimumDelay: 60); return false }
                store.scheduleRetention(); return true
            }.value
        }
    }
    deinit { retentionTask?.cancel() }
    static func duration(_ minutes: Int) -> String {
        if minutes % 1440 == 0 { return "\(minutes / 1440) 天" }
        if minutes % 60 == 0 { return "\(minutes / 60) 小时" }
        return "\(minutes) 分钟"
    }
}
#endif
