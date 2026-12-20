#if os(macOS)
import Foundation
import Observation
import TokenfieldCore

@MainActor @Observable
final class QuotaAutoResumeStore {
    enum Provider: String, Codable, CaseIterable, Identifiable {
        case codex, antigravity

        var id: String { rawValue }
        var source: DevTaskSource { self == .codex ? .codex : .antigravity }
    }

    struct Target: Codable, Equatable {
        var sessionID: String? = nil
        var workingDirectory: String? = nil
    }

    enum QuotaState: Equatable {
        case waitingForReport, usable, exhausted(Date?)
    }

    enum Execution: String, Codable {
        case running, succeeded, failed, unavailable, interrupted, manual, expired, cancelled, queued
    }

    struct Receipt: Codable, Equatable {
        let state: Execution
        let updatedAt: Date
    }

    struct Job: Codable, Equatable {
        let id: UUID
        let provider: Provider
        let scope: String
        let createdAt: Date
        let expiresAt: Date
        let blockedUntil: Date?
        let nextFiveHour: Date?
        let nextWeekly: Date?
        let target: Target
        let prompt: String
        var disposition: Execution? = nil
        var handoffAccount: String? = nil
        var handoffPool: String? = nil
    }

    private struct Queue: Codable {
        var version = 1
        var jobs: [Job] = []
    }

    private struct HelperStatus: Decodable, Equatable {
        let version: Int
        let heartbeat: Date
        let handoffVersion: Int?
        let jobs: [UUID: Receipt]

        // JSON object keys are UUID strings in the daemon's status file.
        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            version = try container.decode(Int.self, forKey: .version)
            heartbeat = try container.decode(Date.self, forKey: .heartbeat)
            handoffVersion = try container.decodeIfPresent(Int.self, forKey: .handoffVersion)
            let records = try container.decode([String: Receipt].self, forKey: .jobs)
            jobs = records.reduce(into: [:]) { result, entry in
                if let id = UUID(uuidString: entry.key) { result[id] = entry.value }
            }
        }

        enum CodingKeys: String, CodingKey { case version, heartbeat, jobs, handoffVersion }
    }

    private struct Preferences: Codable {
        var enabled = false
        var providers: Set<Provider> = []
        var prompt = "额度已恢复。请从上次中断的位置继续完成当前任务，并先核对已有进度。"
    }

    private struct Block {
        let scope: String
        let since: Date
        let target: Target
        var exhausted: [QuotaUsabilityResolver.Window: QuotaUsabilityResolver.Reading] = [:]
    }

    private static let preferencesKey = "quota.auto-resume.preferences.v1"
    private(set) var isHelperRunning = false
    private(set) var supportsHandoff = false
    private(set) var handoffExecution: Execution?
    @ObservationIgnored private var holdsCodexRecovery = false
    @ObservationIgnored private var ignoreCodexBefore: Date?
    private(set) var storageIssue = false
    private(set) var quotaStates: [Provider: QuotaState] = [:]
    private(set) var lastRecoveredAt: [Provider: Date] = [:]
    private(set) var lastExecutions: [Provider: Execution] = [:]

    private var preferences: Preferences
    @ObservationIgnored private var queue: Queue
    @ObservationIgnored private var helperStatus: HelperStatus?
    @ObservationIgnored private var blocked: [Provider: Block] = [:]
    @ObservationIgnored private var sourceGroups: [Provider: String] = [:]
    @ObservationIgnored private var latest: [String: QuotaUsabilityResolver.Readings] = [:]
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let directory: URL
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private let isDisplayAwake: () -> Bool
    @ObservationIgnored private let onManualPrompt: (Job) -> Void
    @ObservationIgnored private var statusTask: Task<Void, Never>?

    var isEnabled: Bool { preferences.enabled }

    var prompt: String {
        get { preferences.prompt }
        set {
            guard preferences.prompt != newValue else { return }
            preferences.prompt = newValue
            savePreferences()
        }
    }

    init(directory: URL, defaults: UserDefaults = .standard, now: @escaping () -> Date = { Date() },
         isDisplayAwake: @escaping () -> Bool = { false },
         onManualPrompt: @escaping (Job) -> Void = { _ in }) {
        self.directory = directory
        self.defaults = defaults
        self.now = now
        self.isDisplayAwake = isDisplayAwake
        self.onManualPrompt = onManualPrompt
        preferences = defaults.data(forKey: Self.preferencesKey)
            .flatMap { try? JSONDecoder().decode(Preferences.self, from: $0) } ?? Preferences()
        queue = (try? Self.read(Queue.self, from: directory.appendingPathComponent("auto-resume-queue.json"))) ?? Queue()
        cancelQueued(where: { !allows($0.provider) })
        refreshStatus()
    }

    func setEnabled(_ enabled: Bool) {
        guard preferences.enabled != enabled else { return }
        preferences.enabled = enabled
        if !enabled {
            blocked.removeAll()
            cancelQueued(where: { _ in true })
        }
        savePreferences()
    }

    func isSelected(_ provider: Provider) -> Bool { preferences.providers.contains(provider) }
    func allows(_ provider: Provider) -> Bool { isEnabled && isSelected(provider) }

    func setSelected(_ selected: Bool, for provider: Provider) {
        guard isSelected(provider) != selected else { return }
        if selected {
            preferences.providers.insert(provider)
        } else {
            preferences.providers.remove(provider)
            blocked[provider] = nil
            cancelQueued(where: { $0.provider == provider })
        }
        savePreferences()
    }

    func stop() {
        statusTask?.cancel()
        statusTask = nil
        holdsCodexRecovery = false
        guidedDeadline = nil
        sourceGroups.removeAll()
        blocked.removeAll()
        latest.removeAll()
        cancelQueued { _ in true }
        isHelperRunning = false
        supportsHandoff = false
    }

    func start() {
        guard statusTask == nil else { return }
        statusTask = Task { [weak self] in
            while !Task.isCancelled {
                self?.refreshStatus()
                do { try await Task.sleep(for: .seconds(5)) } catch { break }
                if self == nil { break }
            }
        }
    }

    /// Scope changes (including disconnect and explicit account reconfirmation) discard any armed transition.
    func setSource(_ group: String?, for provider: Provider) {
        guard sourceGroups[provider] != group else { return }
        if let old = sourceGroups[provider] { latest = latest.filter { $0.key != old && !$0.key.hasPrefix(old + "/") } }
        sourceGroups[provider] = group
        blocked[provider] = nil
        quotaStates[provider] = nil
        cancelQueued(where: { $0.provider == provider && ($0.scope != group && !$0.scope.hasPrefix((group ?? "") + "/")) })
    }

    func armedScope(for provider: Provider) -> String? { blocked[provider]?.scope }
    func hasPinnedSession(for provider: Provider) -> Bool { blocked[provider]?.target.sessionID != nil }

    func observe(_ provider: Provider, scope: String, readings: QuotaUsabilityResolver.Readings, target: Target,
                 canResume: Bool = true) {
        let date = now()
        let fresh = readings.fresh(at: date)
        var newest = latest[scope] ?? .init()
        for window in QuotaUsabilityResolver.Window.allCases {
            if let incoming = fresh[window], let previous = newest[window],
               incoming.observedAt < previous.observedAt || (incoming.observedAt == previous.observedAt && incoming != previous) { return }
        }
        if let five = fresh.fiveHour { newest.fiveHour = five }
        if let week = fresh.weekly { newest.weekly = week }
        latest[scope] = newest
        let resolution = QuotaUsabilityResolver.resolve(fresh, at: date)
        let state: QuotaState = resolution.isBlocked ? .exhausted(resolution.recovery?.at)
            : resolution.isTrulyUsable ? .usable : .waitingForReport
        if quotaStates[provider] != state { quotaStates[provider] = state }
        guard allows(provider) else { return }
        if provider == .antigravity && date < (guidedDeadline ?? .distantPast) { return }
        if provider == .codex {
            if holdsCodexRecovery { return }
            if let date = ignoreCodexBefore, resolution.isBlocked,
               resolution.exhausted.contains(where: { (fresh[$0]?.observedAt ?? .distantPast) <= date }) { return }
        }

        if resolution.isBlocked {
            let existing = blocked[provider]
            guard (existing?.scope == scope) || (fresh.fiveHour != nil && fresh.weekly != nil) else { return }
            let first = [fresh.fiveHour?.observedAt, fresh.weekly?.observedAt].compactMap { $0 }.max() ?? date
            var block = existing.flatMap { $0.scope == scope ? $0 : nil } ?? Block(scope: scope, since: first, target: target)
            for window in resolution.exhausted {
                guard let reading = fresh[window], (block.exhausted[window]?.observedAt ?? .distantPast) < reading.observedAt else { continue }
                // A missing ETA on a later reading cannot erase the last known boundary for this block.
                let deadline = QuotaUsabilityResolver.futureReset(for: window, in: reading, at: reading.observedAt)
                    ?? block.exhausted[window]?.resetsAt
                block.exhausted[window] = .init(remaining: 0, resetsAt: deadline, observedAt: reading.observedAt)
            }
            blocked[provider] = block
            return
        }

        guard canResume, resolution.isTrulyUsable, let block = blocked[provider], block.scope == scope else { return }
        guard block.exhausted.allSatisfy({ window, last in
            guard let reading = fresh[window] else { return false }
            return reading.observedAt > last.observedAt && last.resetsAt.map { reading.observedAt >= $0 } != false
        }) else { return }

        let text = prompt.trimmingCharacters(in: .whitespacesAndNewlines)
        lastRecoveredAt[provider] = date
        guard !text.isEmpty else { blocked[provider] = nil; return }
        let until = block.exhausted.values.compactMap(\.resetsAt).max()
        let nextFive = fresh.fiveHour?.resetsAt
        let nextWeek = fresh.weekly?.resetsAt
        let prior = queue.jobs.filter { $0.provider == provider && $0.scope == scope }
        if prior.contains(where: { job in
            job.createdAt >= block.since || (until != nil && job.blockedUntil == until) ||
                (nextFive != nil && nextWeek != nil && job.nextFiveHour == nextFive && job.nextWeekly == nextWeek)
        }) {
            blocked[provider] = nil
            return
        }

        let job = Job(id: UUID(), provider: provider, scope: scope, createdAt: date, expiresAt: date.addingTimeInterval(180),
                      blockedUntil: until, nextFiveHour: nextFive, nextWeekly: nextWeek, target: block.target, prompt: text)
        let keepAfter = date.addingTimeInterval(-8 * 86_400)
        if saveQueue(queue.jobs.filter { $0.createdAt > keepAfter } + [job]) {
            blocked[provider] = nil
            refreshStatus()
        }
    }

    var canQueueHandoff: Bool { canQueue(.codex) }
    private(set) var guidedExecution: Execution?
    @ObservationIgnored private var guidedDeadline: Date?

    func canQueue(_ provider: Provider) -> Bool {
        guard supportsHandoff, isHelperRunning, sourceGroups[provider] != nil, !storageIssue else { return false }
        let date = now()
        return !queue.jobs.contains { job in
            guard job.provider == provider, job.disposition == nil else { return false }
            let state = helperStatus?.jobs[job.id]?.state
            return state == .running || (state == nil && job.expiresAt > date)
        }
    }

    func holdGuidedResume(_ on: Bool) {
        guidedDeadline = on ? now().addingTimeInterval(240) : nil
        blocked[.antigravity] = nil
        if on { guidedExecution = nil }
    }

    func enqueueGuided(session: String, directory: String?, pool: String, receipt: UUID, account: String) -> Bool {
        let date = now()
        guard date < (guidedDeadline ?? .distantPast), canQueue(.antigravity),
              let group = sourceGroups[.antigravity], UUID(uuidString: session) != nil, !pool.isEmpty,
              !queue.jobs.contains(where: { $0.id == receipt }) else { return false }
        let job = Job(id: receipt, provider: .antigravity, scope: group + "/" + pool, createdAt: date,
                      expiresAt: date.addingTimeInterval(30), blockedUntil: nil, nextFiveHour: nil, nextWeekly: nil,
                      target: Target(sessionID: session, workingDirectory: directory),
                      prompt: "请核对已有进度，从本会话上次中断处继续。保留原有权限和确认要求。",
                      handoffAccount: account, handoffPool: pool)
        guard saveQueue(queue.jobs.filter { date.timeIntervalSince($0.createdAt) < 8 * 86400 } + [job]) else { return false }
        holdGuidedResume(false)
        refreshStatus()
        return true
    }

    func holdCodexRecovery(_ on: Bool) {
        holdsCodexRecovery = on
        blocked[.codex] = nil
        if on { handoffExecution = nil }
    }

    func enqueueHandoff(_ plan: CodexHandoffPlan, receipt: UUID, account: String) -> Bool {
        let date = now()
        guard holdsCodexRecovery, canQueueHandoff, let scope = sourceGroups[.codex],
              plan.backups.contains(account), UUID(uuidString: plan.sessionID) != nil,
              !queue.jobs.contains(where: { $0.id == receipt }) else { return false }
        let text = "请从本会话因额度中断的位置继续。先核对已有进度，保留原有权限和确认要求。"
        let job = Job(id: receipt, provider: .codex, scope: scope, createdAt: date,
                      expiresAt: date.addingTimeInterval(30), blockedUntil: nil,
                      nextFiveHour: nil, nextWeekly: nil,
                      target: Target(sessionID: plan.sessionID, workingDirectory: plan.directory),
                      prompt: text, handoffAccount: account)
        guard saveQueue(queue.jobs.filter { date.timeIntervalSince($0.createdAt) < 8 * 86400 } + [job]) else { return false }
        ignoreCodexBefore = date
        blocked[.codex] = nil
        refreshStatus()
        return true
    }

    func refreshStatus() {
        let date = now()
        if let status = try? Self.read(HelperStatus.self, from: directory.appendingPathComponent("auto-resume-status.json")),
           status.version == 1 {
            helperStatus = status
        }
        let alive = helperStatus.map { (0...35).contains(date.timeIntervalSince($0.heartbeat)) } ?? false
        if isHelperRunning != alive { isHelperRunning = alive }
        supportsHandoff = alive && helperStatus?.handoffVersion == 1

        if !alive && isDisplayAwake() {
            let pending = queue.jobs.filter { job in
                job.handoffAccount == nil && job.disposition == nil && allows(job.provider) && sourceGroups[job.provider] != nil && job.expiresAt > date &&
                    date.timeIntervalSince(job.createdAt) >= 15 && helperStatus?.jobs[job.id] == nil
            }
            for job in pending where claimForManualResume(job.id) {
                var jobs = queue.jobs
                if let index = jobs.firstIndex(where: { $0.id == job.id }) { jobs[index].disposition = .manual }
                // The exclusive marker prevents a late-starting daemon from sending this prompt.
                _ = saveQueue(jobs)
                onManualPrompt(job)
            }
        }

        var latest: [Provider: Execution] = [:]
        for job in queue.jobs {
            let receipt = helperStatus?.jobs[job.id]?.state
            latest[job.provider] = receipt ?? job.disposition ?? (job.expiresAt <= date ? .expired : .queued)
            if job.handoffAccount != nil {
                if !holdsCodexRecovery && date.timeIntervalSince(job.createdAt) < 86400 {
                    if job.provider == .codex { handoffExecution = latest[job.provider] }
                    else { guidedExecution = latest[job.provider] }
                }
                continue
            }
            if (lastRecoveredAt[job.provider] ?? .distantPast) < job.createdAt { lastRecoveredAt[job.provider] = job.createdAt }
        }
        if latest != lastExecutions { lastExecutions = latest }
    }

    private func cancelQueued(where matches: (Job) -> Bool) {
        let date = now()
        let jobs = queue.jobs.map { job in
            guard job.disposition == nil, job.expiresAt > date, helperStatus?.jobs[job.id] == nil, matches(job) else { return job }
            var cancelled = job
            cancelled.disposition = .cancelled
            return cancelled
        }
        if jobs != queue.jobs { _ = saveQueue(jobs) }
    }

    private func claimForManualResume(_ id: UUID) -> Bool {
        let claims = directory.appendingPathComponent("auto-resume-claims", isDirectory: true)
        do {
            try FileManager.default.createDirectory(at: claims, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            try FileManager.default.createDirectory(at: claims.appendingPathComponent(id.uuidString.lowercased()), withIntermediateDirectories: false)
            return true
        } catch {
            return false
        }
    }

    private func savePreferences() {
        if let data = try? JSONEncoder().encode(preferences) { defaults.set(data, forKey: Self.preferencesKey) }
    }

    @discardableResult
    private func saveQueue(_ jobs: [Job]) -> Bool {
        do {
            let next = Queue(jobs: jobs)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .secondsSince1970
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try encoder.encode(next).write(to: directory.appendingPathComponent("auto-resume-queue.json"), options: .atomic)
            queue = next
            storageIssue = false
            return true
        } catch {
            storageIssue = true
            return false
        }
    }

    private static func read<T: Decodable>(_ type: T.Type, from url: URL) throws -> T {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .secondsSince1970
        return try decoder.decode(type, from: Data(contentsOf: url))
    }

    deinit { statusTask?.cancel() }
}
#endif
