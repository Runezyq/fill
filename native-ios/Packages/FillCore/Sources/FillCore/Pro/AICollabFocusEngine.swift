import Foundation

public struct CollabAgentMetric: Identifiable, Equatable, Sendable {
    public var id: String { source.rawValue }
    public var source: DevTaskSource
    public var activeSessions: Int
    public var estimatedMinutes: Int

    public init(source: DevTaskSource, activeSessions: Int, estimatedMinutes: Int) {
        self.source = source
        self.activeSessions = activeSessions
        self.estimatedMinutes = estimatedMinutes
    }
}

public struct AICollabFocusSnapshot: Equatable, Sendable {
    public var activeParallelAgents: Int
    public var waitingApprovalCount: Int
    public var longestApprovalWaitSeconds: TimeInterval
    public var approvalOverdue: Bool
    public var todaySessions: Int
    public var totalAIMinutesToday: Int
    public var parallelSavedMinutes: Int
    public var efficiencyMultiplier: Double
    public var agentMetrics: [CollabAgentMetric]

    public init(
        activeParallelAgents: Int,
        waitingApprovalCount: Int,
        longestApprovalWaitSeconds: TimeInterval,
        approvalOverdue: Bool,
        todaySessions: Int,
        totalAIMinutesToday: Int,
        parallelSavedMinutes: Int,
        efficiencyMultiplier: Double,
        agentMetrics: [CollabAgentMetric]
    ) {
        self.activeParallelAgents = activeParallelAgents
        self.waitingApprovalCount = waitingApprovalCount
        self.longestApprovalWaitSeconds = longestApprovalWaitSeconds
        self.approvalOverdue = approvalOverdue
        self.todaySessions = todaySessions
        self.totalAIMinutesToday = totalAIMinutesToday
        self.parallelSavedMinutes = parallelSavedMinutes
        self.efficiencyMultiplier = efficiencyMultiplier
        self.agentMetrics = agentMetrics
    }
}

/// Pure engine for Mode 6 (AI Collaboration Focus Companion).
public enum AICollabFocusEngine {
    public static func analyze(
        sessions: [WorkDigestSessionInput],
        activeRunningCount: Int,
        waitingApprovalStartDates: [Date],
        approvalOverdueThresholdSeconds: TimeInterval = 180,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> AICollabFocusSnapshot {
        let startOfToday = calendar.startOfDay(for: now)
        let todaySessions = sessions.filter { item in
            let ref = item.lastActivityAt ?? item.startedAt ?? .distantPast
            return ref >= startOfToday
        }

        var countBySource: [DevTaskSource: Int] = [:]
        var minsBySource: [DevTaskSource: Int] = [:]

        for item in todaySessions {
            countBySource[item.source, default: 0] += 1
            let mins: Int
            if let s = item.startedAt, let e = item.lastActivityAt, e > s {
                mins = max(2, min(Int(e.timeIntervalSince(s) / 60.0), 180))
            } else {
                mins = max(5, min(item.activityCount * 2, 45))
            }
            minsBySource[item.source, default: 0] += mins
        }

        let metrics = DevTaskSource.allCases.compactMap { src -> CollabAgentMetric? in
            guard let count = countBySource[src], count > 0 else { return nil }
            return CollabAgentMetric(source: src, activeSessions: count, estimatedMinutes: minsBySource[src] ?? 5)
        }.sorted { lhs, rhs in
            if lhs.estimatedMinutes != rhs.estimatedMinutes { return lhs.estimatedMinutes > rhs.estimatedMinutes }
            return lhs.activeSessions > rhs.activeSessions
        }

        let totalAIMins = metrics.reduce(0) { $0 + $1.estimatedMinutes }
        let distinctSources = max(metrics.count, 1)
        // Conservative estimate of wall-clock time saved when running multiple agents/sessions in parallel.
        let parallelFactor = distinctSources >= 2 ? 0.35 : (todaySessions.count >= 4 ? 0.22 : 0.12)
        let savedMins = Int((Double(totalAIMins) * parallelFactor).rounded())
        let humanBase = max(Double(totalAIMins - savedMins), 1.0)
        let multiplier = totalAIMins > 0 ? min(max(Double(totalAIMins) / humanBase, 1.0), 4.0) : 1.0

        let longestWait = waitingApprovalStartDates
            .map { max(0, now.timeIntervalSince($0)) }
            .max() ?? 0
        let overdue = !waitingApprovalStartDates.isEmpty && longestWait >= max(approvalOverdueThresholdSeconds, 15)

        return AICollabFocusSnapshot(
            activeParallelAgents: max(activeRunningCount, 0),
            waitingApprovalCount: waitingApprovalStartDates.count,
            longestApprovalWaitSeconds: longestWait,
            approvalOverdue: overdue,
            todaySessions: todaySessions.count,
            totalAIMinutesToday: totalAIMins,
            parallelSavedMinutes: savedMins,
            efficiencyMultiplier: multiplier,
            agentMetrics: metrics
        )
    }
}
