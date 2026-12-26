import Foundation

/// Display only. A level belongs to one named window, never an average or a task's progress.
public struct QuotaLevel: Equatable, Sendable {
    public let source: String
    public let weekly: Bool
    public let remaining: Double
    public let validUntil: Date

    public func current(at now: Date) -> Self? { now < validUntil ? self : nil }

    /// Prefer the active tool. There is no meaningful single level for two simultaneous tools.
    public static func select(summary: CodexStatusSummary, usingAPI: Bool,
                              report: AntigravityQuotaReport?, active: [DevTaskSource], now: Date) -> Self? {
        guard active.count < 2 else { return nil }
        if !usingAPI, active.isEmpty || active.first == .codex {
            if let result = codex(summary, at: now) { return result }
        }
        guard active.isEmpty || active.first == .antigravity, let state = report?.at(now) else { return nil }
        // Without an active family, only an unambiguous, single reporting pool can be summarized.
        let pools = state.pools.filter { pool in
            if let family = state.activeFamily { return pool.family == family }
            return pool.fiveHour.sample != nil || pool.weekly.sample != nil
        }
        guard pools.count == 1, let pool = pools.first else { return nil }
        return AntigravityQuotaReport.Window.allCases.compactMap { window -> Self? in
            guard let value = pool[window].current else { return nil }
            let expires = value.observedAt.addingTimeInterval(AntigravityQuotaReport.freshness)
            return Self(source: "Antigravity · " + pool.title, weekly: window == .weekly,
                        remaining: value.remaining, validUntil: min(expires, value.resetsAt ?? expires)).current(at: now)
        }.min(by: moreLimited)
    }

    public static func codex(_ summary: CodexStatusSummary, at now: Date) -> Self? {
        [summary.fiveHour, summary.weekly].compactMap { reading -> Self? in
            guard let reading, reading.isCurrent, reading.observation.observedAt <= now,
                  (0...100).contains(reading.observation.remaining) else { return nil }
            return Self(source: "Codex", weekly: reading.durationMinutes == 10_080,
                        remaining: reading.observation.remaining, validUntil: reading.validUntil).current(at: now)
        }.min(by: moreLimited)
    }

    private static func moreLimited(_ a: Self, _ b: Self) -> Bool {
        if a.remaining != b.remaining { return a.remaining < b.remaining }
        return !a.weekly && b.weekly
    }
}

/// The overview's single water level is the tightest remaining primary window
/// across every source that currently reports quota. Missing sources do not
/// dilute the reading; one exhausted source brings the whole vessel down.
public enum QuotaWaterLevel {
    public static func remaining(_ levels: [Double?]) -> Double? {
        let values = levels.compactMap { value -> Double? in
            guard let value, value.isFinite else { return nil }
            return min(max(value, 0), 100)
        }
        return values.min()
    }
}
