import Foundation

/// The newest reading for each Codex window shown in Overview and the availability calendar.
public struct CodexWorkspaceQuota: Equatable, Sendable {
    public enum Origin: Sendable { case session, account, synced }
    public let fiveHourOrigin: Origin?
    public let weeklyOrigin: Origin?
    public let fiveHour: SharedUsageSummary.Codex?
    public let weekly: SharedUsageSummary.Codex?

    public init(
        report: CodexQuotaSnapshot? = nil,
        accountUsage: SharedUsageSummary = .init(),
        syncedUsage: SharedUsageSummary = .init(),
        now: Date
    ) {
        func logReading(minutes: Int) -> SharedUsageSummary.Codex? {
            guard let report, report.limitID == nil || report.limitID == "codex",
                  let window = [report.primary, report.secondary].compactMap({ $0 })
                    .first(where: { $0.durationMinutes == minutes }) else { return nil }
            return .init(remaining: 100 - window.usedPercent, resetsAt: window.resetsAt, observedAt: report.reportedAt)
        }

        // Carry the winning source with the value. Preserve the existing candidate order
        // (including ties) so attaching provenance cannot change a displayed percentage.
        typealias Reading = SharedUsageSummary.Codex
        func freshest(_ candidates: (Reading?, Origin)...) -> (Reading?, Origin?) {
            var best: (Reading?, Origin?) = (nil, nil)
            for (value, origin) in candidates {
                guard let value, value.observedAt.timeIntervalSince1970.isFinite, value.observedAt <= now,
                      value.remaining.isFinite, (0...100).contains(value.remaining) else { continue }
                if let current = best.0, current.observedAt >= value.observedAt { continue }
                best = (value, origin)
            }
            return best
        }

        (fiveHour, fiveHourOrigin) = freshest((syncedUsage.codex, .synced), (accountUsage.codex, .account),
                                               (logReading(minutes: 300), .session))
        (weekly, weeklyOrigin) = freshest((syncedUsage.codexWeekly, .synced), (accountUsage.codexWeekly, .account),
                                          (logReading(minutes: 10_080), .session))
    }

    public func usabilityReadings(at now: Date) -> QuotaUsabilityResolver.Readings {
        func reading(_ quota: SharedUsageSummary.Codex?) -> QuotaUsabilityResolver.Reading? {
            guard let quota, quota.remaining == 0 || quota.remainingInCurrentWindow(at: now) != nil else { return nil }
            return quota.usabilityReading
        }
        return .init(fiveHour: reading(fiveHour), weekly: reading(weekly))
    }
}

public extension SharedUsageSummary.Codex {
    /// A known reset bounds the usable window even if the client has gone quiet.
    /// Readings without a reset still need a recent report.
    func remainingInCurrentWindow(at now: Date) -> Double? {
        let expiry = resetsAt ?? observedAt.addingTimeInterval(CodexQuotaSnapshot.maximumReportAge)
        return observedAt <= now && now < expiry ? remaining : nil
    }
}
