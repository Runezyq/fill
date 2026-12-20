#if os(macOS) && TOKENFIELD_MAC_LIVE_ACTIVITY
import ActivityKit
import Foundation
import TokenfieldCore

@available(macOS 27.3, *)
struct CodexActivityAttributes: ActivityAttributes {
    struct ContentState: Codable, Hashable, Sendable {
        enum Phase: String, Codable, Hashable, Sendable {
            case standby
            case running
            case waitingForApproval
            case waitingForInput
            case completed
        }

        let phase: Phase
        let taskCount: Int
        let sourceLabel: String
        let stepLabel: String

        static func standby(connectedSources: String) -> ContentState {
            ContentState(
                phase: .standby,
                taskCount: 0,
                sourceLabel: connectedSources.isEmpty ? "盏 · Fill" : connectedSources,
                stepLabel: "待命"
            )
        }

        static func completed(sourceLabel: String) -> ContentState {
            ContentState(
                phase: .completed,
                taskCount: 0,
                sourceLabel: sourceLabel.isEmpty ? "开发任务" : sourceLabel,
                stepLabel: "已完成"
            )
        }

        static func active(from progress: DevLiveProgressSnapshot) -> ContentState? {
            guard let state = progress.activeTaskState else { return nil }
            let mappedPhase: Phase
            switch state.phase {
            case .running: mappedPhase = .running
            case .waitingForApproval: mappedPhase = .waitingForApproval
            case .waitingForInput: mappedPhase = .waitingForInput
            }
            let shortStep: String
            switch state.phase {
            case .waitingForApproval: shortStep = "待审批"
            case .waitingForInput: shortStep = "待回复"
            case .running:
                shortStep = progress.latestActivityKind?.capsuleLabel
                    ?? (state.taskCount > 1 ? "\(state.taskCount) 任务中" : "执行中")
            }
            return ContentState(
                phase: mappedPhase,
                taskCount: state.taskCount,
                sourceLabel: progress.sourceHeadline,
                stepLabel: shortStep
            )
        }
    }
}
#endif
