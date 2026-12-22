import Foundation

/// Resolved state of a single 5h or 7d quota window at a given instant.
public struct ResolvedAccountWindow: Equatable, Sendable {
    public var remainingPercent: Double
    public var resetsAt: Date?
    public var observedAt: Date
    public var source: AccountQuotaObservationSource
    public var lowConfidence: Bool
    public var freshnessLabel: String?

    public init(
        remainingPercent: Double,
        resetsAt: Date?,
        observedAt: Date,
        source: AccountQuotaObservationSource,
        lowConfidence: Bool,
        freshnessLabel: String?
    ) {
        self.remainingPercent = remainingPercent
        self.resetsAt = resetsAt
        self.observedAt = observedAt
        self.source = source
        self.lowConfidence = lowConfidence
        self.freshnessLabel = freshnessLabel
    }

    public var isExhausted: Bool {
        remainingPercent <= 0.01
    }
}

/// Resolved state of a single pool (e.g. codex, gemini, 3p) for a managed account.
public struct ResolvedAccountPool: Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    public var fiveHour: ResolvedAccountWindow?
    public var weekly: ResolvedAccountWindow?

    public init(id: String, title: String, fiveHour: ResolvedAccountWindow?, weekly: ResolvedAccountWindow?) {
        self.id = id
        self.title = title
        self.fiveHour = fiveHour
        self.weekly = weekly
    }

    public var isUsable: Bool {
        if let weekly, weekly.isExhausted { return false }
        if let fiveHour, fiveHour.isExhausted { return false }
        return fiveHour != nil || weekly != nil
    }

    public var effectiveRemaining: Double? {
        switch (fiveHour?.remainingPercent, weekly?.remainingPercent) {
        case let (f?, w?): return min(f, w)
        case let (f?, nil): return f
        case let (nil, w?): return w
        case (nil, nil): return nil
        }
    }
}

/// Resolved runtime projection of one managed account at `now`.
public struct ResolvedManagedAccount: Identifiable, Equatable, Sendable {
    public var profile: ManagedAccountProfile
    public var isActive: Bool
    public var pools: [ResolvedAccountPool]
    /// Representative 5h window (for Codex: the codex pool; for Antigravity: tightest/primary pool).
    public var fiveHour: ResolvedAccountWindow?
    /// Representative 7d window.
    public var weekly: ResolvedAccountWindow?
    public var isUsableNow: Bool
    public var nextResetAt: Date?
    public var nextRecoveryAt: Date?
    public var estimatedExhaustAt: Date?
    public var availabilityScore: Double
    public var statusNote: String?

    public var id: String { profile.id }
    public var provider: ManagedAccountProvider { profile.provider }
    public var alias: String { profile.alias }
    public var tone: AccountAccentTone { profile.tone }

    /// Projection is useful to the calendar. Recommending a switch requires a measured window.
    /// A previously observed window which has just rolled over is unknown, not full or exhausted.
    fileprivate func hasCurrentReadings(at date: Date) -> Bool {
        var observed = false
        for pool in profile.pools {
            for window in [pool.fiveHour, pool.weekly].compactMap({ $0 }) {
                guard window.source == .live, window.remainingPercent.isFinite,
                      (0...100).contains(window.remainingPercent),
                      window.resetsAt.map({ $0 > date }) ?? true else { return false }
                observed = true
            }
        }
        return observed
    }
}

/// Actionable switch guidance for one provider (Codex or Antigravity).
public struct AccountSwitchRecommendation: Equatable, Sendable {
    public enum Kind: String, Equatable, Sendable {
        /// Current account is exhausted or about to exhaust; switch immediately or at `recommendedAt`.
        case preventExhaustion
        /// Another account's 7d quota is about to expire with plenty of remaining capacity (EDF).
        case preventWaste
        /// Primary-first policy: primary account has recovered and cooldown elapsed.
        case returnToPrimary
        /// All accounts are currently exhausted; switch when the earliest recovery arrives.
        case waitForRecovery
        /// Current account is the right one to keep using; may include a future forecast time.
        case stayCurrent
        /// Strategy is `passiveOnly`: informational summary only.
        case passiveReference
    }

    public var provider: ManagedAccountProvider
    public var kind: Kind
    public var currentAccountID: String?
    public var targetAccountID: String?
    public var targetAlias: String?
    public var recommendedAt: Date?
    public var urgentWithinOneHour: Bool
    public var headline: String
    public var reason: String

    public init(
        provider: ManagedAccountProvider,
        kind: Kind,
        currentAccountID: String?,
        targetAccountID: String?,
        targetAlias: String?,
        recommendedAt: Date?,
        urgentWithinOneHour: Bool,
        headline: String,
        reason: String
    ) {
        self.provider = provider
        self.kind = kind
        self.currentAccountID = currentAccountID
        self.targetAccountID = targetAccountID
        self.targetAlias = targetAlias
        self.recommendedAt = recommendedAt
        self.urgentWithinOneHour = urgentWithinOneHour
        self.headline = headline
        self.reason = reason
    }
}

/// Pure, deterministic engine that resolves inactive account windows, estimates exhaustion,
/// and computes when and which account to switch to.
public enum MultiAccountAdvisorEngine {
    /// Updates an EWMA burn rate (percentage points per hour) given two consecutive live readings.
    public static func updatedBurnRate(
        previousRatePerHour: Double?,
        previousWindow: AccountWindowSnapshot?,
        nextWindow: AccountWindowSnapshot,
        alpha: Double = 0.35
    ) -> Double? {
        guard let previousWindow else { return previousRatePerHour }
        // Ignore resets (remaining jumped up) or stale/out-of-order observations.
        let elapsedSeconds = nextWindow.observedAt.timeIntervalSince(previousWindow.observedAt)
        guard elapsedSeconds >= 60, elapsedSeconds <= 3 * 3600 else {
            return previousRatePerHour
        }
        let deltaUsed = previousWindow.remainingPercent - nextWindow.remainingPercent
        guard deltaUsed >= 0 else {
            // Quota reset or bounced upward; clear stale burn estimate if it jumped significantly.
            return deltaUsed <= -15 ? nil : previousRatePerHour
        }
        let instantRate = deltaUsed / (elapsedSeconds / 3600)
        // Clamp extreme spikes to keep forecasts sensible.
        let clamped = min(max(instantRate, 0), 200)
        guard let previousRatePerHour, previousRatePerHour.isFinite else {
            return clamped > 0.2 ? clamped : nil
        }
        let blended = alpha * clamped + (1 - alpha) * previousRatePerHour
        return blended > 0.2 ? blended : nil
    }

    /// Resolves a single window at `now`, inferring post-reset availability for inactive accounts.
    public static func resolveWindow(
        _ snapshot: AccountWindowSnapshot?,
        isActive: Bool,
        usedElsewhere: Bool,
        now: Date
    ) -> ResolvedAccountWindow? {
        guard let snapshot, snapshot.remainingPercent.isFinite, (0...100).contains(snapshot.remainingPercent)
        else { return nil }
        let age = now.timeIntervalSince(snapshot.observedAt)
        let passedReset = snapshot.resetsAt.map { $0 <= now } ?? false

        if passedReset {
            guard !isActive else { return nil }
            // Reset boundary has passed while account was inactive: infer full availability,
            // with next rolling reset unknown until next use.
            let note: String
            if usedElsewhere {
                note = "推算已重置 · 也在别处使用"
            } else if age > 24 * 3600 {
                note = "推算已重置"
            } else {
                note = "已重置 · 待切回核验"
            }
            return ResolvedAccountWindow(
                remainingPercent: 100,
                resetsAt: nil,
                observedAt: snapshot.observedAt,
                source: .inferred,
                lowConfidence: usedElsewhere || age > 24 * 3600,
                freshnessLabel: note
            )
        }

        var note: String? = nil
        var lowConfidence = false
        if !isActive {
            if usedElsewhere {
                lowConfidence = true
                note = "低置信 · 也在别处使用"
            } else if age > 3600 {
                note = "截至 \(shortClock(snapshot.observedAt, now: now))"
            }
        }
        return ResolvedAccountWindow(
            remainingPercent: snapshot.remainingPercent,
            resetsAt: snapshot.resetsAt.flatMap { $0 > now ? $0 : nil },
            observedAt: snapshot.observedAt,
            source: snapshot.source,
            lowConfidence: lowConfidence,
            freshnessLabel: note
        )
    }

    /// Resolves all accounts for one provider at `now`.
    public static func resolveAccounts(
        profiles: [ManagedAccountProfile],
        activeAccountID: String?,
        now: Date = Date()
    ) -> [ResolvedManagedAccount] {
        profiles.map { profile in
            let isActive = activeAccountID != nil && profile.id == activeAccountID
            let resolvedPools = profile.pools.map { pool in
                ResolvedAccountPool(
                    id: pool.id,
                    title: pool.title,
                    fiveHour: resolveWindow(pool.fiveHour, isActive: isActive, usedElsewhere: profile.usedElsewhere, now: now),
                    weekly: resolveWindow(pool.weekly, isActive: isActive, usedElsewhere: profile.usedElsewhere, now: now)
                )
            }

            // Pick the primary/tightest pool for summary display.
            let representativePool: ResolvedAccountPool? = resolvedPools.min { lhs, rhs in
                let lScore = lhs.effectiveRemaining ?? 101
                let rScore = rhs.effectiveRemaining ?? 101
                if lScore != rScore { return lScore < rScore }
                return lhs.id < rhs.id
            }

            let fiveHour = representativePool?.fiveHour
            let weekly = representativePool?.weekly
            let hasAnyReading = !resolvedPools.isEmpty && (fiveHour != nil || weekly != nil)
            let isUsable: Bool = {
                guard hasAnyReading else { return false }
                return resolvedPools.contains { $0.isUsable }
            }()

            let futureResets: [Date] = resolvedPools.flatMap { pool -> [Date] in
                [pool.fiveHour?.resetsAt, pool.weekly?.resetsAt].compactMap { $0 }.filter { $0 > now }
            }
            let nextResetAt = futureResets.min()

            let recoveryCandidates: [Date] = resolvedPools.compactMap { pool -> Date? in
                guard !pool.isUsable else { return nil }
                var blocking: [Date] = []
                if let w = pool.weekly, w.isExhausted, let r = w.resetsAt, r > now { blocking.append(r) }
                if let f = pool.fiveHour, f.isExhausted, let r = f.resetsAt, r > now { blocking.append(r) }
                return blocking.max()
            }
            let nextRecoveryAt = recoveryCandidates.min()

            let estimatedExhaustAt: Date? = {
                guard isActive, isUsable, let burn = profile.recentBurnRatePerHour, burn > 0.5 else { return nil }
                var earliest: Date?
                if let f = fiveHour, f.remainingPercent > 0 {
                    let t = now.addingTimeInterval((f.remainingPercent / burn) * 3600)
                    // If exhaustion would happen after reset, it won't actually exhaust in this window.
                    if f.resetsAt == nil || t < f.resetsAt! {
                        earliest = t
                    }
                }
                if let w = weekly, w.remainingPercent > 0 {
                    let t = now.addingTimeInterval((w.remainingPercent / burn) * 3600)
                    if w.resetsAt == nil || t < w.resetsAt! {
                        earliest = earliest.map { min($0, t) } ?? t
                    }
                }
                return earliest
            }()

            let score: Double = {
                if !hasAnyReading { return isActive ? 45 : 40 }
                if !isUsable { return 0 }
                let f = fiveHour?.remainingPercent ?? 100
                let w = weekly?.remainingPercent ?? 100
                let base = min(f, w * 0.85 + f * 0.15)
                return profile.usedElsewhere && !isActive ? base * 0.85 : base
            }()

            let note: String? = {
                if let w = weekly, w.isExhausted {
                    return w.resetsAt.map { "7d 已用尽 · \(shortClock($0, now: now))恢复" } ?? "7d 已用尽"
                }
                if let f = fiveHour, f.isExhausted {
                    return f.resetsAt.map { "5h 已用尽 · \(shortClock($0, now: now))恢复" } ?? "5h 已用尽"
                }
                if let fresh = fiveHour?.freshnessLabel ?? weekly?.freshnessLabel {
                    return fresh
                }
                if !hasAnyReading {
                    return isActive ? "等待最新额度同步" : "尚未记录额度快照"
                }
                return nil
            }()

            return ResolvedManagedAccount(
                profile: profile,
                isActive: isActive,
                pools: resolvedPools,
                fiveHour: fiveHour,
                weekly: weekly,
                isUsableNow: isUsable,
                nextResetAt: nextResetAt,
                nextRecoveryAt: nextRecoveryAt,
                estimatedExhaustAt: estimatedExhaustAt,
                availabilityScore: score,
                statusNote: note
            )
        }
    }

    /// Computes when and which account to switch to for a provider, honoring user preferences.
    public static func recommend(
        provider: ManagedAccountProvider,
        accounts: [ResolvedManagedAccount],
        recentSwitches: [AccountSwitchEvent],
        preferences: MultiAccountPreferences,
        now: Date = Date()
    ) -> AccountSwitchRecommendation? {
        guard accounts.count >= 2 else { return nil }

        let active = accounts.first { $0.isActive }
        let candidates = accounts.filter { !$0.isActive }
        let usableCandidates = candidates.filter { $0.isUsableNow && $0.hasCurrentReadings(at: now) }

        // Passive-only mode: informational summary, never urges switching.
        if preferences.strategy == .passiveOnly {
            let activeName = active?.alias ?? "当前账号"
            let nextOther = candidates
                .compactMap { acc -> (ResolvedManagedAccount, Date)? in
                    guard let reset = acc.nextResetAt else { return nil }
                    return (acc, reset)
                }
                .min { $0.1 < $1.1 }
            let reason: String
            if let (other, resetAt) = nextOther {
                reason = "「\(other.alias)」预计 \(shortClock(resetAt, now: now)) 重置；切换策略当前为「仅参考展示」"
            } else if let best = usableCandidates.max(by: { $0.availabilityScore < $1.availabilityScore }) {
                reason = "「\(best.alias)」当前\(percentSummary(best))，可按需手动切换"
            } else {
                reason = "已记录 \(accounts.count) 个账号，可在设置中调整切换策略"
            }
            return AccountSwitchRecommendation(
                provider: provider,
                kind: .passiveReference,
                currentAccountID: active?.id,
                targetAccountID: nil,
                targetAlias: nil,
                recommendedAt: nil,
                urgentWithinOneHour: false,
                headline: "当前使用「\(activeName)」",
                reason: reason
            )
        }

        let inCooldown: Bool = {
            guard preferences.antiFlapCooldownMinutes > 0 else { return false }
            let cutoff = now.addingTimeInterval(-Double(preferences.antiFlapCooldownMinutes) * 60)
            return recentSwitches.contains { $0.provider == provider && $0.at >= cutoff }
        }()

        // Helper: rank usable candidates by strategy.
        func bestCandidate(from list: [ResolvedManagedAccount]) -> ResolvedManagedAccount? {
            list.sorted { lhs, rhs in
                if preferences.strategy == .preventWaste {
                    let lUrgent = isWasteGuardCandidate(lhs, preferences: preferences, now: now)
                    let rUrgent = isWasteGuardCandidate(rhs, preferences: preferences, now: now)
                    if lUrgent != rUrgent { return lUrgent }
                    if lUrgent, let lr = lhs.weekly?.resetsAt, let rr = rhs.weekly?.resetsAt, lr != rr {
                        return lr < rr // Earliest Deadline First
                    }
                } else if preferences.strategy == .primaryFirst {
                    if lhs.profile.isPrimary != rhs.profile.isPrimary {
                        return lhs.profile.isPrimary
                    }
                }
                if lhs.availabilityScore != rhs.availabilityScore {
                    return lhs.availabilityScore > rhs.availabilityScore
                }
                return lhs.alias < rhs.alias
            }.first
        }

        // 1. Prevent Exhaustion (applies to both preventWaste and primaryFirst).
        if let active {
            guard active.hasCurrentReadings(at: now) else { return nil }
            let leadSeconds = Double(preferences.exhaustionLeadMinutes) * 60
            let effectiveRemaining = min(
                active.fiveHour?.remainingPercent ?? 100,
                active.weekly?.remainingPercent ?? 100
            )
            let nearExhaustionByRemaining = !active.isUsableNow || effectiveRemaining <= 10
            let nearExhaustionByRate: Bool = {
                guard let exhaustAt = active.estimatedExhaustAt else { return false }
                return exhaustAt.timeIntervalSince(now) <= leadSeconds
            }()

            if nearExhaustionByRemaining || nearExhaustionByRate {
                if let target = bestCandidate(from: usableCandidates) {
                    let switchTime: Date
                    if !active.isUsableNow || effectiveRemaining <= 5 {
                        switchTime = now
                    } else if let exhaustAt = active.estimatedExhaustAt {
                        switchTime = max(now, exhaustAt.addingTimeInterval(-min(leadSeconds / 2, 600)))
                    } else {
                        switchTime = now
                    }
                    let immediate = switchTime.timeIntervalSince(now) <= 120
                    let headline = immediate
                        ? "建议现在切到「\(target.alias)」"
                        : "建议 \(shortClock(switchTime, now: now)) 切到「\(target.alias)」"
                    let currentDetail: String
                    if !active.isUsableNow {
                        currentDetail = "「\(active.alias)」额度已用尽"
                    } else if let exhaustAt = active.estimatedExhaustAt {
                        currentDetail = "「\(active.alias)」预计 \(shortClock(exhaustAt, now: now)) 用完"
                    } else {
                        currentDetail = "「\(active.alias)」剩余 \(Int(effectiveRemaining.rounded()))%"
                    }
                    let targetDetail = targetSummary(target, now: now)
                    return AccountSwitchRecommendation(
                        provider: provider,
                        kind: .preventExhaustion,
                        currentAccountID: active.id,
                        targetAccountID: target.id,
                        targetAlias: target.alias,
                        recommendedAt: switchTime,
                        urgentWithinOneHour: switchTime.timeIntervalSince(now) <= 3600,
                        headline: headline,
                        reason: "\(currentDetail)；\(targetDetail)"
                    )
                }

                // All accounts exhausted: point to earliest recovery.
                if !active.isUsableNow && candidates.allSatisfy({ $0.hasCurrentReadings(at: now) }) {
                    let earliestRecovery = accounts
                        .compactMap { acc -> (ResolvedManagedAccount, Date)? in
                            guard let rec = acc.nextRecoveryAt else { return nil }
                            return (acc, rec)
                        }
                        .min { $0.1 < $1.1 }
                    if let (recoverAccount, recAt) = earliestRecovery {
                        let isOther = recoverAccount.id != active.id
                        let headline = isOther
                            ? "预计 \(shortClock(recAt, now: now)) 切到「\(recoverAccount.alias)」"
                            : "预计 \(shortClock(recAt, now: now)) 恢复「\(recoverAccount.alias)」"
                        return AccountSwitchRecommendation(
                            provider: provider,
                            kind: .waitForRecovery,
                            currentAccountID: active.id,
                            targetAccountID: isOther ? recoverAccount.id : nil,
                            targetAlias: recoverAccount.alias,
                            recommendedAt: recAt,
                            urgentWithinOneHour: isOther && recAt.timeIntervalSince(now) <= 3600,
                            headline: headline,
                            reason: "全部账号当前均已用尽，「\(recoverAccount.alias)」将最早恢复可用"
                        )
                    }
                }
            }

            // 2. Prevent Waste (EDF): if another account's 7d quota expires soon with plenty left.
            if preferences.strategy == .preventWaste && !inCooldown {
                let wasteTargets = usableCandidates
                    .filter { isWasteGuardCandidate($0, preferences: preferences, now: now) }
                    .sorted { ($0.weekly?.resetsAt ?? .distantFuture) < ($1.weekly?.resetsAt ?? .distantFuture) }
                if let target = wasteTargets.first, let targetWeekReset = target.weekly?.resetsAt {
                    let currentWeekReset = active.weekly?.resetsAt ?? .distantFuture
                    let currentIsEarlierWaste = isWasteGuardCandidate(active, preferences: preferences, now: now)
                        && currentWeekReset <= targetWeekReset
                    if !currentIsEarlierWaste {
                        let rem = Int((target.weekly?.remainingPercent ?? 0).rounded())
                        return AccountSwitchRecommendation(
                            provider: provider,
                            kind: .preventWaste,
                            currentAccountID: active.id,
                            targetAccountID: target.id,
                            targetAlias: target.alias,
                            recommendedAt: now,
                            urgentWithinOneHour: true,
                            headline: "建议先切到「\(target.alias)」（防过期浪费）",
                            reason: "「\(target.alias)」7d 还剩 \(rem)%，将在 \(shortClock(targetWeekReset, now: now)) 重置"
                        )
                    }
                }
            }

            // 3. Primary-first: return to primary once it has recovered and cooldown passed.
            if preferences.strategy == .primaryFirst && !active.profile.isPrimary && !inCooldown {
                if let primary = usableCandidates.first(where: { $0.profile.isPrimary && $0.availabilityScore >= 50 }) {
                    return AccountSwitchRecommendation(
                        provider: provider,
                        kind: .returnToPrimary,
                        currentAccountID: active.id,
                        targetAccountID: primary.id,
                        targetAlias: primary.alias,
                        recommendedAt: now,
                        urgentWithinOneHour: false,
                        headline: "星标账号「\(primary.alias)」已恢复，可切回",
                        reason: "星标账号优先 · \(targetSummary(primary, now: now))"
                    )
                }
            }

            // 4. Future forecast while staying on current account.
            if let exhaustAt = active.estimatedExhaustAt,
               let nextTarget = bestCandidate(from: usableCandidates) {
                let switchAt = max(now.addingTimeInterval(60), exhaustAt.addingTimeInterval(-Double(preferences.exhaustionLeadMinutes) * 60))
                let withinHour = switchAt.timeIntervalSince(now) <= 3600
                return AccountSwitchRecommendation(
                    provider: provider,
                    kind: .stayCurrent,
                    currentAccountID: active.id,
                    targetAccountID: nextTarget.id,
                    targetAlias: nextTarget.alias,
                    recommendedAt: switchAt,
                    urgentWithinOneHour: withinHour,
                    headline: "预计 \(shortClock(switchAt, now: now)) 切到「\(nextTarget.alias)」",
                    reason: "「\(active.alias)」按当前速率预计 \(shortClock(exhaustAt, now: now)) 用完；\(targetSummary(nextTarget, now: now))"
                )
            }

            // 5. Stay current with next reset milestone hint.
            let nextResetDesc: String
            if let nextOther = candidates.compactMap({ acc -> (String, Date)? in
                acc.nextResetAt.map { (acc.alias, $0) }
            }).min(by: { $0.1 < $1.1 }) {
                nextResetDesc = "「\(nextOther.0)」下次重置 \(shortClock(nextOther.1, now: now))"
            } else if let best = bestCandidate(from: usableCandidates) {
                nextResetDesc = "可用「\(best.alias)」\(percentSummary(best))"
            } else {
                nextResetDesc = "当前账号额度充足，暂无需切换"
            }
            return AccountSwitchRecommendation(
                provider: provider,
                kind: .stayCurrent,
                currentAccountID: active.id,
                targetAccountID: nil,
                targetAlias: nil,
                recommendedAt: nil,
                urgentWithinOneHour: false,
                headline: "继续使用「\(active.alias)」",
                reason: nextResetDesc
            )
        }

        // No active account identified yet: recommend the best available one.
        if let best = bestCandidate(from: usableCandidates) {
            return AccountSwitchRecommendation(
                provider: provider,
                kind: .stayCurrent,
                currentAccountID: nil,
                targetAccountID: best.id,
                targetAlias: best.alias,
                recommendedAt: nil,
                urgentWithinOneHour: false,
                headline: "推荐使用「\(best.alias)」",
                reason: targetSummary(best, now: now)
            )
        }
        return nil
    }

    private static func isWasteGuardCandidate(
        _ account: ResolvedManagedAccount,
        preferences: MultiAccountPreferences,
        now: Date
    ) -> Bool {
        guard account.isUsableNow,
              let weekly = account.weekly,
              let resetAt = weekly.resetsAt,
              resetAt > now else { return false }
        let hoursUntilReset = resetAt.timeIntervalSince(now) / 3600
        return hoursUntilReset <= preferences.wasteGuardWindowHours
            && weekly.remainingPercent >= preferences.wasteGuardMinRemainingPercent
    }

    private static func percentSummary(_ account: ResolvedManagedAccount) -> String {
        var parts: [String] = []
        if let f = account.fiveHour {
            parts.append("5h 剩 \(Int(f.remainingPercent.rounded()))%")
        }
        if let w = account.weekly {
            parts.append("7d 剩 \(Int(w.remainingPercent.rounded()))%")
        }
        return parts.isEmpty ? "待同步" : parts.joined(separator: " · ")
    }

    private static func targetSummary(_ account: ResolvedManagedAccount, now: Date) -> String {
        let base = "「\(account.alias)」\(percentSummary(account))"
        if let weekReset = account.weekly?.resetsAt {
            return "\(base)，\(shortClock(weekReset, now: now)) 重置"
        }
        if let fiveReset = account.fiveHour?.resetsAt {
            return "\(base)，\(shortClock(fiveReset, now: now)) 重置"
        }
        if account.fiveHour?.source == .inferred || account.weekly?.source == .inferred {
            return "\(base)（推算已重置）"
        }
        return base
    }

    public static func shortClock(_ date: Date, now: Date) -> String {
        let calendar = Calendar.current
        let timeStr = date.formatted(date: .omitted, time: .shortened)
        if calendar.isDate(date, inSameDayAs: now) {
            return timeStr
        }
        if let tomorrow = calendar.date(byAdding: .day, value: 1, to: now),
           calendar.isDate(date, inSameDayAs: tomorrow) {
            return "明天 \(timeStr)"
        }
        let weekday = calendar.component(.weekday, from: date)
        let labels = ["", "周日", "周一", "周二", "周三", "周四", "周五", "周六"]
        let dayLabel = (1...7).contains(weekday) ? labels[weekday] : ""
        return "\(dayLabel) \(timeStr)"
    }
}
