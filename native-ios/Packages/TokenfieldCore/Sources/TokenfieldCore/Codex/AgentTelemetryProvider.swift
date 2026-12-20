import Foundation

/// Unified, privacy-safe session projection shared by all local coding agent adapters
/// (Antigravity, Codex, Claude Code, and future 2.0 plugins).
public struct AgentSessionSummary: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let source: DevTaskSource
    public let title: String
    public let workspaceName: String?
    public let model: String?
    public let stepCount: Int
    public let startedAt: Date?
    public let lastActivityAt: Date?
    public let activities: [CodexActivity]
    private let recordedPhase: CodexTaskPhase
    private let quietTimeout: TimeInterval

    public var scopedID: String { "\(source.rawValue)-\(id)" }

    public init(
        id: String,
        source: DevTaskSource,
        title: String,
        workspaceName: String? = nil,
        model: String? = nil,
        stepCount: Int = 0,
        startedAt: Date? = nil,
        lastActivityAt: Date? = nil,
        activities: [CodexActivity] = [],
        phase: CodexTaskPhase = .unknown,
        quietTimeout: TimeInterval = 120
    ) {
        self.id = id
        self.source = source
        self.title = title
        self.workspaceName = workspaceName
        self.model = model
        self.stepCount = stepCount
        self.startedAt = startedAt
        self.lastActivityAt = lastActivityAt
        self.activities = activities
        self.recordedPhase = phase
        self.quietTimeout = quietTimeout
    }

    public func phase(at now: Date) -> CodexTaskPhase {
        if recordedPhase == .running, let lastActivityAt, now.timeIntervalSince(lastActivityAt) > quietTimeout {
            return .quiet
        }
        return recordedPhase
    }

    public func isActive(at now: Date) -> Bool {
        [.running, .waitingForApproval, .waitingForInput].contains(phase(at: now))
    }

    /// Formats elapsed session runtime in concise Chinese (e.g. `已运行 42 秒`, `已运行 15 分 08 秒`, `已运行 2 小时 18 分`).
    public static func formatElapsedDuration(from start: Date, to end: Date, prefix: String = "已运行") -> String {
        let totalSeconds = max(0, Int(end.timeIntervalSince(start)))
        let days = totalSeconds / 86_400
        let hours = (totalSeconds % 86_400) / 3_600
        let minutes = (totalSeconds % 3_600) / 60
        let seconds = totalSeconds % 60

        if days > 0 {
            return hours > 0 ? "\(prefix) \(days) 天 \(hours) 小时" : "\(prefix) \(days) 天"
        }
        if hours > 0 {
            return "\(prefix) \(hours) 小时 \(minutes) 分"
        }
        if minutes > 0 {
            return seconds > 0 ? "\(prefix) \(minutes) 分 \(seconds) 秒" : "\(prefix) \(minutes) 分"
        }
        return "\(prefix) \(max(1, seconds)) 秒"
    }
}

/// Plugin contract for read-only local agent telemetry providers.
public protocol AgentTelemetryProvider: Sendable {
    var source: DevTaskSource { get }
    func readSessionSummaries(now: Date) async throws -> [AgentSessionSummary]
}

public extension AntigravitySessionSnapshot {
    var agentSummary: AgentSessionSummary {
        AgentSessionSummary(
            id: id,
            source: .antigravity,
            title: title,
            workspaceName: workspaceName,
            model: nil,
            stepCount: stepCount,
            startedAt: startedAt,
            lastActivityAt: lastActivityAt,
            activities: activities,
            phase: phase(at: lastActivityAt ?? Date()),
            quietTimeout: 180
        )
    }
}

public extension CodexSessionSnapshot {
    var agentSummary: AgentSessionSummary {
        AgentSessionSummary(
            id: id,
            source: .codex,
            title: title,
            workspaceName: project.map { URL(fileURLWithPath: $0).lastPathComponent },
            model: model,
            stepCount: activities.count,
            startedAt: startedAt,
            lastActivityAt: lastActivityAt,
            activities: activities,
            phase: phase(at: lastActivityAt ?? Date()),
            quietTimeout: 90
        )
    }
}
