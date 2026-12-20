import Foundation

/// Privacy-safe cross-device Live Activity sync payload (Mac -> CloudKit/APNs -> iPhone Lock Screen / Dynamic Island).
/// Pre-built in 2.5 GA so 2.6 CloudKit & ActivityKit remote sync can plug in with zero schema churn.
/// Strictly excludes chat content, prompts, commands, file paths, or source code.
public struct RemoteLiveActivityPayload: Codable, Equatable, Sendable {
    public static let currentSchemaVersion = 1

    public let schemaVersion: Int
    public let updatedAt: Date
    public let isActive: Bool
    public let activeCount: Int
    public let headline: String
    public let activeSources: [DevTaskSource]
    public let turnStartedAt: Date?
    public let codexFiveHourPercent: Double?
    public let codexWeeklyPercent: Double?
    public let needsAttention: Bool

    public init(
        schemaVersion: Int = RemoteLiveActivityPayload.currentSchemaVersion,
        updatedAt: Date,
        isActive: Bool,
        activeCount: Int,
        headline: String,
        activeSources: [DevTaskSource],
        turnStartedAt: Date?,
        codexFiveHourPercent: Double?,
        codexWeeklyPercent: Double?,
        needsAttention: Bool
    ) {
        self.schemaVersion = schemaVersion
        self.updatedAt = updatedAt
        self.isActive = isActive
        self.activeCount = activeCount
        self.headline = headline
        self.activeSources = activeSources
        self.turnStartedAt = turnStartedAt
        self.codexFiveHourPercent = codexFiveHourPercent
        self.codexWeeklyPercent = codexWeeklyPercent
        self.needsAttention = needsAttention
    }

    public static func from(
        progress: DevLiveProgressSnapshot,
        turnStartedAt: Date? = nil,
        now: Date = Date()
    ) -> RemoteLiveActivityPayload {
        let phase = progress.activeTaskState?.phase
        let needsAttention = (phase == .waitingForApproval || phase == .waitingForInput)
        let fivePct = progress.statusSummary.fiveHour.flatMap { $0.isCurrent ? $0.observation.remaining : nil }
        let weekPct = progress.statusSummary.weekly.flatMap { $0.isCurrent ? $0.observation.remaining : nil }

        return RemoteLiveActivityPayload(
            updatedAt: now,
            isActive: progress.isActive,
            activeCount: progress.totalActiveCount,
            headline: progress.activityStepLabel,
            activeSources: progress.activeSources,
            turnStartedAt: progress.isActive ? turnStartedAt : nil,
            codexFiveHourPercent: fivePct,
            codexWeeklyPercent: weekPct,
            needsAttention: needsAttention
        )
    }

    public func isStale(at now: Date, ttlSeconds: TimeInterval = 300) -> Bool {
        now.timeIntervalSince(updatedAt) > max(30, ttlSeconds)
    }
}
