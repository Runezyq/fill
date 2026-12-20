#if os(macOS)
import Foundation
import Observation

@MainActor @Observable
final class DynamicIslandPreferences {
    enum Mode: String, CaseIterable {
        case menuBarCapsule
        case menuBarOnTask
        case systemLiveActivity
        case disabled

        var title: String {
            switch self {
            case .menuBarCapsule: return "菜单栏胶囊（推荐）"
            case .menuBarOnTask: return "仅任务时胶囊"
            case .systemLiveActivity: return "系统实时活动"
            case .disabled: return "关闭"
            }
        }

        var shortTitle: String {
            switch self {
            case .menuBarCapsule: return "常驻胶囊"
            case .menuBarOnTask: return "任务胶囊"
            case .systemLiveActivity: return "系统活动"
            case .disabled: return "停用"
            }
        }

        var detail: String {
            switch self {
            case .menuBarCapsule:
                return "使用原生加宽菜单栏胶囊（NSStatusItem），自动显示在 Bartender 7 的「新项目在此处」（> 右侧常驻可见），点击展开实时进度与额度面板，不会触发 Bartender 隐藏栏。"
            case .menuBarOnTask:
                return "仅在 Antigravity 或 Codex 执行任务及刚完成时显示菜单栏灵动胶囊，空闲后自动收起。"
            case .systemLiveActivity:
                return "调用 macOS 系统原生 ActivityKit 实时活动（未启用 Bartender 时可用）。"
            case .disabled:
                return "关闭顶部灵动胶囊与系统实时活动。"
            }
        }
    }

    private let defaults: UserDefaults
    private let modeKey = "dynamic-island.capsule-mode.v4"
    private static let autoHideKey = "dynamic-island.auto-hide-when-idle.v1"
    static let idleHideDelaySeconds = 30

    var mode: Mode {
        didSet {
            defaults.set(mode.rawValue, forKey: modeKey)
            onChange?()
        }
    }

    var autoHideWhenIdle: Bool {
        didSet {
            defaults.set(autoHideWhenIdle, forKey: Self.autoHideKey)
            onChange?()
        }
    }

    var isNativeActive = false
    var areSystemActivitiesEnabled = true
    var statusText = "正在初始化菜单栏灵动胶囊…"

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
        self.autoHideWhenIdle = defaults.object(forKey: Self.autoHideKey) == nil
            || defaults.bool(forKey: Self.autoHideKey)
        if let raw = defaults.string(forKey: modeKey), let saved = Mode(rawValue: raw) {
            // Migrate retired modes (menuBarOnTask / systemLiveActivity) to the reliable menuBarCapsule.
            self.mode = (saved == .disabled) ? .disabled : .menuBarCapsule
        } else {
            self.mode = .menuBarCapsule
        }
    }
}
#endif
