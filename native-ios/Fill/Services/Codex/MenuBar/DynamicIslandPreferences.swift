#if os(macOS)
import Foundation
import Observation
import FillCore

/// Applies to the collapsed menu item only. The popover and notification delivery
/// keep the complete readings even when the menu bar shows just the tasks.
struct CapsuleDisplay: Equatable {
    struct Segment: Equatable {
        let symbolName: String?
        var label: String
        var brand: AgentIdentity? = nil
        var showsVessel = false
        var remaining: Double?
    }

    let activityOnly: Bool

    func actionLabel(phase: CodexTaskPhase, latestKind: CodexActivity.Kind?, isElevation: Bool) -> String {
        if isElevation { return activityOnly ? "等待授权" : "提权" }
        switch phase {
        case .waitingForApproval: return activityOnly ? "待审批" : "审批"
        case .waitingForInput: return activityOnly ? "待回复" : "回复"
        default: break
        }
        if activityOnly, let stage = latestKind?.capsuleLabel { return stage }
        switch latestKind {
        case .command: return "命令"
        case .fileChange: return "改码"
        case .tool: return "工具"
        case .thinking: return "思考"
        case .message: return "回复"
        case .compaction: return "整理"
        case .started: return "启动"
        default: return "运行"
        }
    }

    /// Retain short labels such as a time or +N. Share only the remaining
    /// space among long task names, including localized action descriptions.
    static func labelWidths(_ ideal: [CGFloat], within available: CGFloat) -> [CGFloat] {
        guard ideal.reduce(0, +) > available else { return ideal }
        var result = ideal
        var free = max(0, available)
        for (rank, index) in ideal.indices.sorted(by: { ideal[$0] < ideal[$1] }).enumerated() {
            let share = floor(free / CGFloat(ideal.count - rank))
            result[index] = min(ideal[index], share)
            free -= result[index]
        }
        return result
    }

    func keepsNoticeVisible(hasNotice: Bool) -> Bool { !activityOnly && hasNotice }

    func segments(tasks: [Segment], fallback: Segment, standby: Bool, remaining: Double?,
                  switchHint: String?, hasNotice: Bool) -> [Segment] {
        let limit = 4
        // A count and a switch hint include their own glyph. Give them no icon slot.
        if tasks.count > limit {
            let visible = limit - 1
            return Array(tasks.prefix(visible)) + [Segment(symbolName: nil, label: "+\(tasks.count - visible)")]
        }
        var items = tasks.isEmpty ? [fallback] : tasks
        guard !activityOnly else { return items }
        if standby {
            let text = remaining.map { String(Int($0.rounded())) + "%" } ?? fallback.label
            items[0] = Segment(symbolName: "drop", label: text, showsVessel: true, remaining: remaining)
        }
        if let hint = switchHint, !hint.isEmpty, items.count < limit {
            items.append(Segment(symbolName: nil, label: hint))
        }
        if hasNotice && items.count < limit {
            items.append(Segment(symbolName: "bell.badge.fill", label: "用量提醒"))
        }
        return items
    }
}

@MainActor @Observable
final class DynamicIslandPreferences {
    enum Mode: String { case menuBarCapsule, disabled }

    enum IdleBehavior: String, CaseIterable, Identifiable {
        case compactVessel
        case keepExpanded
        case hide

        var id: String { rawValue }

        var title: String {
            switch self {
            case .compactVessel: "收成小盏"
            case .keepExpanded: "保持展开"
            case .hide: "完全隐藏"
            }
        }

        var englishTitle: String {
            switch self {
            case .compactVessel: "Compact vessel"
            case .keepExpanded: "Stay expanded"
            case .hide: "Hide"
            }
        }

        var summary: String {
            switch self {
            case .compactVessel: "全部 Agent 空闲 \(DynamicIslandPreferences.idleHideDelaySeconds) 秒后收拢为最小化小盏图标，保留水位与点击详情，有新任务时自动展开。"
            case .keepExpanded: "空闲时继续在菜单栏保留胶囊与剩余额度摘要，不自动收拢或隐藏。"
            case .hide: "全部 Agent 空闲 \(DynamicIslandPreferences.idleHideDelaySeconds) 秒后隐藏菜单栏项，有新任务、待审批或待回复时重新出现。"
            }
        }

        var englishSummary: String {
            switch self {
            case .compactVessel: "Shrinks to a minimal vessel icon after \(DynamicIslandPreferences.idleHideDelaySeconds)s idle, expanding automatically when a task starts."
            case .keepExpanded: "Keeps the full capsule and remaining quota visible even when all agents are idle."
            case .hide: "Hides the menu bar item after \(DynamicIslandPreferences.idleHideDelaySeconds)s idle until a new task or approval arrives."
            }
        }
    }

    private let defaults: UserDefaults
    private let modeKey = "dynamic-island.capsule-mode.v4"
    private static let activityOnlyKey = "dynamic-island.activity-only.v1"
    private static let autoHideKey = "dynamic-island.auto-hide-when-idle.v1"
    private static let idleBehaviorKey = "dynamic-island.idle-behavior.v1"
    nonisolated static let idleHideDelaySeconds = 30

    var mode: Mode {
        didSet {
            guard oldValue != mode else { return }
            defaults.set(mode.rawValue, forKey: modeKey)
            onChange?()
        }
    }

    var idleBehavior: IdleBehavior {
        didSet {
            guard oldValue != idleBehavior else { return }
            defaults.set(idleBehavior.rawValue, forKey: Self.idleBehaviorKey)
            defaults.set(idleBehavior != .keepExpanded, forKey: Self.autoHideKey)
            onChange?()
        }
    }

    var autoHideWhenIdle: Bool {
        get { idleBehavior != .keepExpanded }
        set { idleBehavior = newValue ? .compactVessel : .keepExpanded }
    }

    var activityOnly: Bool {
        didSet {
            guard oldValue != activityOnly else { return }
            defaults.set(activityOnly, forKey: Self.activityOnlyKey)
            onChange?()
        }
    }

    var statusText = "正在准备菜单栏…"

    @ObservationIgnored var onChange: (() -> Void)?
    @ObservationIgnored var onPreview: (() -> Void)?

    func previewIsland() {
        onPreview?()
    }

    var isEnabled: Bool {
        get { mode != .disabled }
        set { mode = newValue ? .menuBarCapsule : .disabled }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.activityOnly = defaults.bool(forKey: Self.activityOnlyKey)
        if let raw = defaults.string(forKey: Self.idleBehaviorKey),
           let stored = IdleBehavior(rawValue: raw) {
            self.idleBehavior = stored
        } else if defaults.object(forKey: Self.autoHideKey) != nil && !defaults.bool(forKey: Self.autoHideKey) {
            self.idleBehavior = .keepExpanded
        } else {
            // New installs and legacy users who enabled idle auto-hide default to the compact vessel.
            self.idleBehavior = .compactVessel
        }
        // Only an explicit opt-out disables the capsule. Retired modes keep the migrated default.
        self.mode = defaults.string(forKey: modeKey) == Mode.disabled.rawValue ? .disabled : .menuBarCapsule
    }
}
#endif
