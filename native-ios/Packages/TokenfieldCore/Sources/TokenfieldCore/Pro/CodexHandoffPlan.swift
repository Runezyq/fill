import Foundation

/// An explicit, one-shot handoff. The plan is in memory only and cannot arm
/// itself again on launch. Account names and conversation text are not inputs.
public struct CodexHandoffPlan: Equatable, Sendable {
    public let sessionID: String
    public let directory: String
    public let source: String
    public let backups: [String]
    public let armedAt: Date
    public let turnStart: Date

    public enum Step: Equatable, Sendable {
        case observing, refreshQuota, busy, noCapacity, switchTo(String), stop
    }

    public static func eligible(_ session: CodexSessionSnapshot, at now: Date) -> Bool {
        guard UUID(uuidString: session.id) != nil, let path = session.project, path.hasPrefix("/"),
              path.utf8.count < 2048, !path.contains("\0"), session.startedAt != nil,
              session.modelProvider?.lowercased() == "openai",
              session.isAccountScoped != false, !session.hasAmbiguousUsageProvider else { return false }
        switch session.phase(at: now) {
        case .running, .quiet:
            return session.lastActivityAt.map { (0...600).contains(now.timeIntervalSince($0)) } ?? false
        default: return false
        }
    }

    public init?(session: CodexSessionSnapshot, active: String, backups: [String], now: Date) {
        guard Self.eligible(session, at: now), let path = session.project, let start = session.startedAt,
              !active.isEmpty, !backups.isEmpty, !backups.contains(active),
              Set(backups).count == backups.count else { return nil }
        self.sessionID = session.id
        self.directory = path
        self.turnStart = start
        self.source = active
        self.backups = backups
        self.armedAt = now
    }

    public func interruption(_ session: CodexSessionSnapshot, at now: Date) -> Date? {
        guard session.id == sessionID, session.project == directory, session.startedAt == turnStart,
              session.modelProvider?.lowercased() == "openai", !session.hasAmbiguousUsageProvider,
              session.isAccountScoped != false else { return nil }
        if let time = session.usageLimitAt, session.phase(at: now) == .stopped, time >= armedAt,
           (0...300).contains(now.timeIntervalSince(time)) { return time }
        // On versions without a structured error, require both the stalled
        // pinned turn's own zero report AND a live account-level confirmation.
        guard session.phase(at: now) == .quiet, let quota = session.quota,
              quota.reportedAt >= armedAt, !quota.isStale(at: now), quota.reportedAt <= now,
              (session.lastActivityAt ?? .distantPast) <= quota.reportedAt,
              [quota.primary, quota.secondary].compactMap({ $0 }).contains(where: {
                  [300, 10080].contains($0.durationMinutes) && $0.remainingPercent(at: now) == 0
              }) else { return nil }
        return quota.reportedAt
    }

    public func next(session: CodexSessionSnapshot?, active: String?, profiles: [ManagedAccountProfile],
                     busy: Bool, refreshedAfterInterruption: Bool, now: Date) -> Step {
        guard active == source, (0...86_400).contains(now.timeIntervalSince(armedAt)),
              let session, session.id == sessionID, session.project == directory, session.startedAt == turnStart,
              session.isAccountScoped != false, session.modelProvider?.lowercased() == "openai",
              !session.hasAmbiguousUsageProvider else { return .stop }
        guard let time = interruption(session, at: now) else {
            switch session.phase(at: now) {
            case .running, .quiet, .waitingForApproval, .waitingForInput: return .observing
            default: return .stop
            }
        }
        if busy { return .busy }
        guard refreshedAfterInterruption else { return .refreshQuota }
        let accounts = profiles.filter { $0.provider == .codex && !$0.isManualSlot && $0.hasVaultSnapshot }
        guard let current = accounts.first(where: { $0.id == source })?.pools.first(where: { $0.id == "codex" }),
              [current.weekly, current.fiveHour].compactMap({ $0 }).contains(where: {
                  $0.remainingPercent == 0 && Self.fresh($0, after: time, at: now)
              }) else { return .stop }
        for id in backups {
            guard let account = accounts.first(where: { $0.id == id }), !account.usedElsewhere,
                  Self.available(account, after: time, at: now) else { continue }
            return .switchTo(id)
        }
        return .noCapacity
    }

    public static func available(_ account: ManagedAccountProfile, after time: Date, at now: Date) -> Bool {
        guard let pool = account.pools.first(where: { $0.id == "codex" }),
              let five = pool.fiveHour, let weekly = pool.weekly else { return false }
        return [five, weekly].allSatisfy {
            $0.remainingPercent > 0 && $0.remainingPercent.isFinite && fresh($0, after: time, at: now)
        }
    }

    private static func fresh(_ window: AccountWindowSnapshot, after time: Date, at now: Date) -> Bool {
        window.source == .live && window.observedAt >= time &&
            (0...120).contains(now.timeIntervalSince(window.observedAt)) && (window.resetsAt ?? .distantPast) > now
    }
}
