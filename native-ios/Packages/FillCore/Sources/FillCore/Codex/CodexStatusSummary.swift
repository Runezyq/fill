import Foundation

/// A small, transcript-free projection for the menu bar and system activity. Progress is indeterminate,
/// because Codex telemetry does not provide a reliable task completion percentage.
public struct CodexStatusSummary: Equatable, Sendable {
    /// The entire task payload for a system activity. No session identity or quota travels with it.
    public struct ActiveTaskState: Codable, Hashable, Sendable {
        public enum Phase: String, Codable, Hashable, Sendable {
            case running, waitingForApproval, waitingForInput
        }

        public let phase: Phase
        public let taskCount: Int

        public var description: String {
            switch phase {
            case .running: return taskCount > 1 ? "\(taskCount) 个任务活动中" : "任务活动中"
            case .waitingForApproval: return "等待审批"
            case .waitingForInput: return "等待回复"
            }
        }
    }

    public struct QuotaReading: Equatable, Sendable {
        public enum Source: Equatable, Sendable { case account, sessionLog }

        public let observation: SharedUsageSummary.Codex
        public let durationMinutes: Int
        public let source: Source
        public let validUntil: Date
        public let isCurrent: Bool
    }

    public let remainingPercent: Double?
    public let windowMinutes: Int?
    public let phase: CodexTaskPhase
    public let activeTasks: Int
    public let fiveHour: QuotaReading?
    public let weekly: QuotaReading?
    public var hasFiveHourWindow: Bool { fiveHour != nil }

    public var activeTaskState: ActiveTaskState? {
        guard activeTasks > 0 else { return nil }
        let activePhase: ActiveTaskState.Phase
        switch phase {
        case .running: activePhase = .running
        case .waitingForApproval: activePhase = .waitingForApproval
        case .waitingForInput: activePhase = .waitingForInput
        case .completed, .stopped, .quiet, .unknown: return nil
        }
        return ActiveTaskState(phase: activePhase, taskCount: activeTasks)
    }

    public var taskDescription: String {
        if let activeTaskState { return activeTaskState.description }
        switch phase {
        case .completed: return "最近任务已完成"
        case .stopped: return "最近任务已停止"
        case .quiet: return "暂无新活动"
        case .unknown, .running, .waitingForApproval, .waitingForInput: return "等待任务活动"
        }
    }

    public static func make(snapshot: CodexMonitorSnapshot?, connected: Bool,
                            accountUsage: SharedUsageSummary = .init(),
                            antigravitySnapshot: AntigravityMonitorSnapshot? = nil,
                            antigravityConnected: Bool = false,
                            claudeCodeSnapshot: ClaudeCodeMonitorSnapshot? = nil,
                            claudeCodeConnected: Bool = false,
                            geminiCLISnapshot: ExternalAgentMonitorSnapshot? = nil,
                            geminiCLIConnected: Bool = false,
                            cursorSnapshot: ExternalAgentMonitorSnapshot? = nil,
                            cursorConnected: Bool = false,
                            now: Date) -> Self {
        let sessions = (connected ? snapshot?.sessions ?? [] : []).filter { ($0.lastActivityAt ?? .distantPast) <= now }
        let agySessions = (antigravityConnected ? antigravitySnapshot?.sessions ?? [] : [])
            .filter { ($0.lastActivityAt ?? .distantPast) <= now.addingTimeInterval(30) }
        let claudeSessions = (claudeCodeConnected ? claudeCodeSnapshot?.sessions ?? [] : [])
            .filter { ($0.lastActivityAt ?? .distantPast) <= now.addingTimeInterval(30) }
        let geminiSessions = (geminiCLIConnected ? geminiCLISnapshot?.sessions ?? [] : [])
            .filter { ($0.lastActivityAt ?? .distantPast) <= now.addingTimeInterval(30) }
        let cursorSessions = (cursorConnected ? cursorSnapshot?.sessions ?? [] : [])
            .filter { ($0.lastActivityAt ?? .distantPast) <= now.addingTimeInterval(30) }

        let codexPhases = sessions.map { (phase: $0.phase(at: now), at: $0.lastActivityAt ?? .distantPast) }
        let agyPhases = agySessions.map { (phase: $0.phase(at: now), at: $0.lastActivityAt ?? .distantPast) }
        let claudePhases = claudeSessions.map { (phase: $0.phase(at: now), at: $0.lastActivityAt ?? .distantPast) }
        let geminiPhases = geminiSessions.map { (phase: $0.phase(at: now), at: $0.lastActivityAt ?? .distantPast) }
        let cursorPhases = cursorSessions.map { (phase: $0.phase(at: now), at: $0.lastActivityAt ?? .distantPast) }
        let allEntries = codexPhases + agyPhases + claudePhases + geminiPhases + cursorPhases
        let running = allEntries.filter { [.running, .waitingForApproval, .waitingForInput].contains($0.phase) }
        let latest = allEntries.max { $0.at < $1.at }
        let phase: CodexTaskPhase = running.contains { $0.phase == .waitingForApproval } ? .waitingForApproval
            : running.contains { $0.phase == .waitingForInput } ? .waitingForInput
            : running.isEmpty ? (latest?.phase ?? .unknown) : .running
        func reading(_ observation: SharedUsageSummary.Codex, minutes: Int, source: QuotaReading.Source) -> QuotaReading? {
            guard observation.observedAt.timeIntervalSince1970.isFinite, observation.observedAt <= now,
                  observation.remaining.isFinite, (0...100).contains(observation.remaining),
                  observation.resetsAt?.timeIntervalSince1970.isFinite != false else { return nil }
            let expires = observation.observedAt.addingTimeInterval(CodexQuotaSnapshot.maximumReportAge)
            let validUntil = min(expires, observation.resetsAt ?? expires)
            return .init(observation: observation, durationMinutes: minutes, source: source,
                         validUntil: validUntil, isCurrent: now < validUntil)
        }
        var logs: [QuotaReading] = []
        if connected, let quota = snapshot?.quota, quota.limitID == nil || quota.limitID == "codex" {
            logs = [quota.primary, quota.secondary].compactMap { window in
                guard let window, (1...525_600).contains(window.durationMinutes) else { return nil }
                return reading(.init(remaining: 100 - window.usedPercent, resetsAt: window.resetsAt,
                                     observedAt: quota.reportedAt), minutes: window.durationMinutes, source: .sessionLog)
            }
        }
        func best(_ account: SharedUsageSummary.Codex?, minutes: Int) -> QuotaReading? {
            let fromLog = logs.filter { $0.durationMinutes == minutes }.min { $0.observation.remaining < $1.observation.remaining }
            let fromAccount = account.flatMap { reading($0, minutes: minutes, source: .account) }
            guard let fromAccount, let fromLog else { return fromAccount ?? fromLog }
            if fromAccount.isCurrent != fromLog.isCurrent { return fromAccount.isCurrent ? fromAccount : fromLog }
            return fromAccount.observation.observedAt >= fromLog.observation.observedAt ? fromAccount : fromLog
        }
        let fiveHour = best(accountUsage.codex, minutes: 300)
        let weekly = best(accountUsage.codexWeekly, minutes: 10_080)
        let windows = logs.filter { $0.durationMinutes != 300 && $0.durationMinutes != 10_080 } +
            [fiveHour, weekly].compactMap { $0 }
        let limiting = windows.filter(\.isCurrent).min {
            ($0.observation.remaining, $0.durationMinutes) < ($1.observation.remaining, $1.durationMinutes)
        }
        return .init(remainingPercent: limiting?.observation.remaining, windowMinutes: limiting?.durationMinutes,
                     phase: phase, activeTasks: running.count, fiveHour: fiveHour, weekly: weekly)
    }
}
