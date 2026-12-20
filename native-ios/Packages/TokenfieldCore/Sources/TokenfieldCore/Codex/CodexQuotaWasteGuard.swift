import Foundation

/// Evaluates Codex 5-hour and 7-day quota windows to prevent unused quota waste.
/// Pure, deterministic logic with strict once-per-weekly-cycle deduplication keys.
public enum CodexQuotaWasteGuard {
    public enum Kind: String, Codable, Equatable, Sendable {
        /// Both 5h and 7d windows are close to resetting while meaningful quota remains unused.
        case dualResetApproaching
        /// Remaining 7d quota requires multiple consecutive 5h windows to consume, and weekly reset time is running short.
        case weeklyNeedsMultiCycles
    }

    public struct Alert: Equatable, Sendable {
        public let kind: Kind
        /// Stable deduplication key scoped to the weekly reset epoch + alert kind (ensures once-per-cycle delivery).
        public let dedupeKey: String
        public let title: String
        public let body: String

        public init(kind: Kind, dedupeKey: String, title: String, body: String) {
            self.kind = kind
            self.dedupeKey = dedupeKey
            self.title = title
            self.body = body
        }
    }

    public struct Policy: Equatable, Sendable {
        /// Rule 1: weekly reset within this horizon (default 6h) & 5h reset within `dualFiveHourHorizon` (default 90m).
        public var dualWeeklyHorizon: TimeInterval = 6 * 3600
        public var dualFiveHourHorizon: TimeInterval = 90 * 60
        public var dualMinFiveHourRemaining: Double = 15
        public var dualMinWeeklyRemaining: Double = 10

        /// Rule 2: estimated share of the 7-day quota one full 5-hour window can consume (default 20% -> ~5 cycles per week).
        public var weeklyPercentPerFiveHourCycle: Double = 20
        public var multiCycleMinWeeklyRemaining: Double = 25
        /// Minimum warning lead time before weekly reset when multiple 5h cycles are needed (default 24h).
        public var multiCycleMinLeadTime: TimeInterval = 24 * 3600

        public init() {}
    }

    /// Convenience overload evaluating directly from an aggregated `CodexStatusSummary`.
    public static func evaluate(
        summary: CodexStatusSummary,
        now: Date,
        sentKeys: Set<String>,
        policy: Policy = .init()
    ) -> [Alert] {
        let fiveWindow: CodexQuotaWindow? = summary.fiveHour.flatMap { reading -> CodexQuotaWindow? in
            guard reading.isCurrent, let resetsAt = reading.observation.resetsAt else { return nil }
            return CodexQuotaWindow(
                usedPercent: max(0, min(100, 100 - reading.observation.remaining)),
                durationMinutes: reading.durationMinutes,
                resetsAt: resetsAt
            )
        }
        let weeklyWindow: CodexQuotaWindow? = summary.weekly.flatMap { reading -> CodexQuotaWindow? in
            guard reading.isCurrent, let resetsAt = reading.observation.resetsAt else { return nil }
            return CodexQuotaWindow(
                usedPercent: max(0, min(100, 100 - reading.observation.remaining)),
                durationMinutes: reading.durationMinutes,
                resetsAt: resetsAt
            )
        }
        return evaluate(fiveHour: fiveWindow, weekly: weeklyWindow, now: now, sentKeys: sentKeys, policy: policy)
    }

    /// Evaluates current quota windows and returns at most one unsent alert per rule for the current weekly cycle.
    public static func evaluate(
        fiveHour: CodexQuotaWindow?,
        weekly: CodexQuotaWindow?,
        now: Date,
        sentKeys: Set<String>,
        policy: Policy = .init()
    ) -> [Alert] {
        guard let weekly, let weeklyReset = weekly.resetsAt,
              let weeklyRemaining = weekly.remainingPercent(at: now),
              weeklyRemaining > 0 else { return [] }

        let weeklyTimeLeft = weeklyReset.timeIntervalSince(now)
        guard weeklyTimeLeft > 10 * 60, weeklyTimeLeft <= 366 * 86_400 else { return [] }

        // Bucket reset timestamp to the nearest hour so minor jitter in reported reset timestamps shares one dedupe key.
        let weeklyEpochHour = Int64((weeklyReset.timeIntervalSince1970 / 3600).rounded())
        var alerts: [Alert] = []

        // Rule 1: Both weekly and 5h windows are close to resetting with unused quota left.
        if let fiveHour, let fiveHourReset = fiveHour.resetsAt,
           let fiveHourRemaining = fiveHour.remainingPercent(at: now),
           fiveHourRemaining >= policy.dualMinFiveHourRemaining,
           weeklyRemaining >= policy.dualMinWeeklyRemaining {
            let fiveHourTimeLeft = fiveHourReset.timeIntervalSince(now)
            if fiveHourTimeLeft > 5 * 60,
               fiveHourTimeLeft <= policy.dualFiveHourHorizon,
               weeklyTimeLeft <= policy.dualWeeklyHorizon {
                let key = "dual-reset.\(weeklyEpochHour)"
                if !sentKeys.contains(key) {
                    let fiveMin = max(1, Int((fiveHourTimeLeft / 60).rounded()))
                    let weekHours = max(1, Int((weeklyTimeLeft / 3600).rounded()))
                    let r5 = Int(fiveHourRemaining.rounded())
                    let r7 = Int(weeklyRemaining.rounded())
                    alerts.append(Alert(
                        kind: .dualResetApproaching,
                        dedupeKey: key,
                        title: "Codex 额度即将重置，仍有余量未用完",
                        body: "5 小时窗口剩 \(r5)%（约 \(fiveMin) 分钟后重置），周限额剩 \(r7)%（约 \(weekHours) 小时后重置），可趁重置前安排任务。"
                    ))
                }
            }
        }

        // Rule 2: Remaining weekly quota needs multiple consecutive 5-hour resets to consume and weekly reset is approaching.
        if weeklyRemaining >= policy.multiCycleMinWeeklyRemaining,
           policy.weeklyPercentPerFiveHourCycle > 0 {
            let neededCycles = Int(ceil(weeklyRemaining / policy.weeklyPercentPerFiveHourCycle))
            if neededCycles >= 2 {
                let fiveHourSeconds = Double(max(60, fiveHour?.durationMinutes ?? 300)) * 60
                // Trigger when remaining weekly time is within (neededCycles + 1) * 5h (at least 24h)
                let warningHorizon = max(policy.multiCycleMinLeadTime, Double(neededCycles + 1) * fiveHourSeconds)
                if weeklyTimeLeft <= warningHorizon, weeklyTimeLeft > 15 * 60 {
                    let key = "multi-cycle.\(weeklyEpochHour)"
                    if !sentKeys.contains(key) {
                        let r7 = Int(weeklyRemaining.rounded())
                        let hoursLeft = max(1, Int((weeklyTimeLeft / 3600).rounded()))
                        alerts.append(Alert(
                            kind: .weeklyNeedsMultiCycles,
                            dedupeKey: key,
                            title: "周额度余量较多，需多轮 5 小时窗口用完",
                            body: "周限额还剩 \(r7)%（预计需连续 \(neededCycles) 轮 5 小时重置才能用完），距离周重置仅剩约 \(hoursLeft) 小时，建议尽早分段使用。"
                        ))
                    }
                }
            }
        }

        return alerts
    }
}
