import Foundation

/// The newest reading for each Codex window shown in Overview and the availability calendar.
public struct CodexWorkspaceQuota: Equatable, Sendable {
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

        func freshest(_ candidates: SharedUsageSummary.Codex?...) -> SharedUsageSummary.Codex? {
            candidates.compactMap { $0 }.filter {
                $0.observedAt.timeIntervalSince1970.isFinite && $0.observedAt <= now
                    && $0.remaining.isFinite && (0...100).contains($0.remaining)
            }.max { $0.observedAt < $1.observedAt }
        }

        fiveHour = freshest(syncedUsage.codex, accountUsage.codex, logReading(minutes: 300))
        weekly = freshest(syncedUsage.codexWeekly, accountUsage.codexWeekly, logReading(minutes: 10_080))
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
