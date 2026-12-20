import Foundation

/// Composable workspace modes available in Fill 2.9 / 3.0+.
public enum WorkspaceMode: String, CaseIterable, Identifiable, Codable, Sendable {
    case coreMonitoring = "core-monitoring"
    case billingPlanning = "billing-planning"
    case proWorkspace = "pro-workspace"
    case automationSentinel = "automation-sentinel"
    case apiBudget = "api-budget"
    case focusCompanion = "focus-companion"
    case teamStudio = "team-studio"

    public var id: String { rawValue }

    public var isLockedCore: Bool { self == .coreMonitoring }

    public var isTeamMode: Bool { self == .teamStudio }

    public var storageKey: String {
        switch self {
        case .coreMonitoring: return "features.core-monitoring.enabled.v1"
        case .billingPlanning: return "features.billing-planning.enabled.v1"
        case .proWorkspace: return "features.pro-workspace.enabled.v1"
        case .automationSentinel: return "features.automation-sentinel.enabled.v1"
        case .apiBudget: return "features.api-budget.enabled.v1"
        case .focusCompanion: return "features.focus-companion.enabled.v1"
        case .teamStudio: return "features.team-studio.enabled.v1"
        }
    }

    public var title: String {
        switch self {
        case .coreMonitoring: return "核心监测与额度规划"
        case .billingPlanning: return "订阅账单与价格规划"
        case .proWorkspace: return "效率复盘与算力排班"
        case .automationSentinel: return "自动化与哨兵通知"
        case .apiBudget: return "API 按量预算中心"
        case .focusCompanion: return "AI 协同专注模式"
        case .teamStudio: return "团队 / 工作室成本看板"
        }
    }

    public var subtitle: String {
        switch self {
        case .coreMonitoring:
            return "5 源 Agent 实时进度、菜单栏灵动胶囊、5h/7d 双弧额度环与防浪费提醒"
        case .billingPlanning:
            return "记录 AI 会员与余额账本、CNY/USD/JPY 多币种汇总、费用对比与月度账单"
        case .proWorkspace:
            return "算力日历推荐、12 周消耗热力图、订阅 ROI 体检与脱敏复盘图片/MD 导出"
        case .automationSentinel:
            return "手机推送哨兵（Bark/飞书/钉钉/企微）、Apple 快捷指令钩子与开放只读插件"
        case .apiBudget:
            return "直连 DeepSeek/OpenRouter/硅基流动/Kimi 余额、燃尽率与月底红线预警"
        case .focusCompanion:
            return "人机协同番茄钟、等待审批超时轻提醒、每日人机并行效率比与 PNG 分享卡"
        case .teamStudio:
            return "按成员与项目分摊 AI 成本、闲置席位回收提醒、财务报销 CSV 与脱敏月报"
        }
    }

    public var symbol: String {
        switch self {
        case .coreMonitoring: return "waveform.path.ecg"
        case .billingPlanning: return "doc.richtext"
        case .proWorkspace: return "sparkles.rectangle.stack"
        case .automationSentinel: return "bolt.badge.automatic"
        case .apiBudget: return "gauge.with.dots.needle.67percent"
        case .focusCompanion: return "timer"
        case .teamStudio: return "person.3.sequence"
        }
    }
}

/// One-click scene presets for the onboarding & Settings mode selector.
public enum WorkspaceModePreset: String, CaseIterable, Identifiable, Sendable {
    case minimal = "minimal"
    case fullDeveloper = "full-developer"
    case billingFocus = "billing-focus"
    case teamStudio = "team-studio"

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .minimal: return "极简监测"
        case .fullDeveloper: return "全能开发者"
        case .billingFocus: return "订阅精算"
        case .teamStudio: return "团队 / 工作室"
        }
    }

    public var caption: String {
        switch self {
        case .minimal: return "仅保留实时进度与额度环"
        case .fullDeveloper: return "全开 6 大个人模式，高效排班与专注"
        case .billingFocus: return "核心监测 + 订阅账单 + API 预算"
        case .teamStudio: return "全功能 + 团队成本分摊与席位回收"
        }
    }

    public var enabledModes: Set<WorkspaceMode> {
        switch self {
        case .minimal:
            return [.coreMonitoring]
        case .fullDeveloper:
            return Set(WorkspaceMode.allCases.filter { !$0.isTeamMode })
        case .billingFocus:
            return [.coreMonitoring, .billingPlanning, .apiBudget]
        case .teamStudio:
            return Set(WorkspaceMode.allCases)
        }
    }
}
