import Foundation

/// Built-in providers that support multi-account tracking and switch guidance.
public enum ManagedAccountProvider: String, Codable, CaseIterable, Identifiable, Sendable {
    case codex
    case antigravity

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .codex: return "Codex"
        case .antigravity: return "Antigravity"
        }
    }

    public var devTaskSource: DevTaskSource {
        switch self {
        case .codex: return .codex
        case .antigravity: return .antigravity
        }
    }

    public var symbolName: String {
        devTaskSource.symbolName
    }
}

/// User-selectable switch recommendation strategy.
public enum AccountSwitchStrategy: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Earliest Deadline First (EDF): use accounts whose 7d quota is about to expire first,
    /// and switch ahead of exhaustion.
    case preventWaste
    /// Keep using the primary account until near exhaustion, using secondary accounts as fallback.
    case primaryFirst
    /// Display per-account remaining quota and reset times without urging switches.
    case passiveOnly

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .preventWaste: return "快过期先用"
        case .primaryFirst: return "优先使用星标账号"
        case .passiveOnly: return "只看不催"
        }
    }

    public var subtitle: String {
        switch self {
        case .preventWaste: return "哪个账号的 7 天额度快到期且还有余量，就先提醒用它，避免额度白白过期"
        case .primaryFirst: return "星标账号的可用额度不足时，提醒切换到其他账号"
        case .passiveOnly: return "只显示每个账号剩多少和几点重置，不主动催你换号"
        }
    }
}

/// User-selectable policy when switching Codex while tasks or desktop app are active.
public enum CodexSwitchInterruptPolicy: String, Codable, CaseIterable, Identifiable, Sendable {
    /// Prompt for confirmation when active tasks exist, then gracefully quit and relaunch desktop app.
    case confirmAndRestartApp
    /// Strictly block switching whenever any Codex task is active.
    case blockWhenBusy
    /// Swap CLI credentials file only without quitting/restarting the desktop app.
    case cliOnlyNoAppRestart

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .confirmAndRestartApp: return "先问再重开"
        case .blockWhenBusy: return "忙时不让切"
        case .cliOnlyNoAppRestart: return "不重开窗口"
        }
    }

    public var subtitle: String {
        switch self {
        case .confirmAndRestartApp: return "如果有任务正在跑会先弹窗问你；你确认后自动退出并重开 Codex 完成换号"
        case .blockWhenBusy: return "只要还有正在运行的 Codex 任务，就先拦住不切，避免误打断"
        case .cliOnlyNoAppRestart: return "只换后台账号状态，不关正在开的桌面窗口（需要你稍后手动重开软件生效）"
        }
    }
}

/// Semantic accent color assigned to each account profile for visual distinction across views.
public enum AccountAccentTone: String, Codable, CaseIterable, Identifiable, Sendable {
    case blue
    case teal
    case amber
    case purple
    case coral
    case slate

    public var id: String { rawValue }

    public var label: String {
        switch self {
        case .blue: return "静谧蓝"
        case .teal: return "松针青"
        case .amber: return "暖琥珀"
        case .purple: return "暮山紫"
        case .coral: return "珊瑚橙"
        case .slate: return "石墨灰"
        }
    }

    public static func defaultTone(forIndex index: Int) -> AccountAccentTone {
        let palette: [AccountAccentTone] = [.blue, .teal, .amber, .purple, .coral, .slate]
        return palette[abs(index) % palette.count]
    }
}

/// Distinguishes directly observed quota values from inferred post-reset values.
public enum AccountQuotaObservationSource: String, Codable, Equatable, Sendable {
    case live
    case inferred
}

/// Persisted quota observation for a single window (5h or 7d).
public struct AccountWindowSnapshot: Codable, Equatable, Sendable {
    public var remainingPercent: Double
    public var resetsAt: Date?
    public var observedAt: Date
    public var source: AccountQuotaObservationSource

    public init(
        remainingPercent: Double,
        resetsAt: Date?,
        observedAt: Date,
        source: AccountQuotaObservationSource = .live
    ) {
        self.remainingPercent = min(max(remainingPercent, 0), 100)
        self.resetsAt = resetsAt
        self.observedAt = observedAt
        self.source = source
    }

    public var usedPercent: Double {
        max(0, min(100, 100 - remainingPercent))
    }
}

/// Persisted quota snapshot for a model pool (e.g. "codex", "gemini", "3p").
public struct AccountQuotaPoolSnapshot: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var fiveHour: AccountWindowSnapshot?
    public var weekly: AccountWindowSnapshot?

    public init(id: String, fiveHour: AccountWindowSnapshot? = nil, weekly: AccountWindowSnapshot? = nil) {
        self.id = id
        self.fiveHour = fiveHour
        self.weekly = weekly
    }

    public var title: String {
        switch id {
        case "codex": return "Codex"
        case "gemini": return "Gemini"
        case "3p": return "Claude / GPT"
        case "claude": return "Claude"
        case "gpt": return "GPT"
        default: return id
        }
    }
}

/// Non-sensitive profile for one managed account slot.
/// Never stores emails, access tokens, or refresh tokens — only a local salted HMAC fingerprint.
public struct ManagedAccountProfile: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var provider: ManagedAccountProvider
    public var alias: String
    public var tone: AccountAccentTone
    public var isPrimary: Bool
    /// When enabled, the user also consumes this account on web/mobile/another Mac,
    /// so inactive quota estimates are marked low-confidence.
    public var usedElsewhere: Bool
    /// Whether the local non-sandbox helper vault holds a restorable snapshot for this Codex account.
    public var hasVaultSnapshot: Bool
    public var addedAt: Date
    public var lastActiveAt: Date?
    public var lastSyncedAt: Date?
    public var pools: [AccountQuotaPoolSnapshot]
    /// EWMA burn rate (percentage points of 5h quota consumed per hour).
    public var recentBurnRatePerHour: Double?

    public init(
        id: String,
        provider: ManagedAccountProvider,
        alias: String,
        tone: AccountAccentTone = .blue,
        isPrimary: Bool = false,
        usedElsewhere: Bool = false,
        hasVaultSnapshot: Bool = false,
        addedAt: Date = Date(),
        lastActiveAt: Date? = nil,
        lastSyncedAt: Date? = nil,
        pools: [AccountQuotaPoolSnapshot] = [],
        recentBurnRatePerHour: Double? = nil
    ) {
        self.id = id
        self.provider = provider
        self.alias = alias
        self.tone = tone
        self.isPrimary = isPrimary
        self.usedElsewhere = usedElsewhere
        self.hasVaultSnapshot = hasVaultSnapshot
        self.addedAt = addedAt
        self.lastActiveAt = lastActiveAt
        self.lastSyncedAt = lastSyncedAt
        self.pools = pools
        self.recentBurnRatePerHour = recentBurnRatePerHour
    }

    /// True if this slot was created manually before helper fingerprint discovery.
    public var isManualSlot: Bool {
        id.hasPrefix("slot-")
    }
}

/// Recorded account switch event (triggered inside Fill or detected externally).
public struct AccountSwitchEvent: Codable, Equatable, Identifiable, Sendable {
    // Retain the original label on disk. One older label must not make
    // an otherwise readable account file fail to decode.
    public struct Origin: RawRepresentable, Codable, Equatable, Sendable {
        public let rawValue: String
        public init(rawValue: String) { self.rawValue = rawValue }
        public static let fill = Self(rawValue: FillStorage.current.key)
        public static let external = Self(rawValue: "external")
    }

    public var id: UUID
    public var provider: ManagedAccountProvider
    public var fromAccountID: String?
    public var toAccountID: String
    public var at: Date
    public var origin: Origin

    public init(
        id: UUID = UUID(),
        provider: ManagedAccountProvider,
        fromAccountID: String?,
        toAccountID: String,
        at: Date = Date(),
        origin: Origin
    ) {
        self.id = id
        self.provider = provider
        self.fromAccountID = fromAccountID
        self.toAccountID = toAccountID
        self.at = at
        self.origin = origin
    }
}

/// All user-configurable multi-account preferences.
public struct MultiAccountPreferences: Codable, Equatable, Sendable {
    public var strategy: AccountSwitchStrategy
    public var codexInterruptPolicy: CodexSwitchInterruptPolicy
    public var helperEnabled: Bool
    public var allowCodexQuickSwitch: Bool
    public var allowAntigravityGuidedSwitch: Bool
    public var exhaustionLeadMinutes: Int
    public var wasteGuardWindowHours: Double
    public var wasteGuardMinRemainingPercent: Double
    public var antiFlapCooldownMinutes: Int

    public init(
        strategy: AccountSwitchStrategy = .preventWaste,
        codexInterruptPolicy: CodexSwitchInterruptPolicy = .confirmAndRestartApp,
        helperEnabled: Bool = false,
        allowCodexQuickSwitch: Bool = true,
        allowAntigravityGuidedSwitch: Bool = true,
        exhaustionLeadMinutes: Int = 20,
        wasteGuardWindowHours: Double = 24,
        wasteGuardMinRemainingPercent: Double = 40,
        antiFlapCooldownMinutes: Int = 15
    ) {
        self.strategy = strategy
        self.codexInterruptPolicy = codexInterruptPolicy
        self.helperEnabled = helperEnabled
        self.allowCodexQuickSwitch = allowCodexQuickSwitch
        self.allowAntigravityGuidedSwitch = allowAntigravityGuidedSwitch
        self.exhaustionLeadMinutes = max(5, min(exhaustionLeadMinutes, 120))
        self.wasteGuardWindowHours = max(2, min(wasteGuardWindowHours, 120))
        self.wasteGuardMinRemainingPercent = max(10, min(wasteGuardMinRemainingPercent, 90))
        self.antiFlapCooldownMinutes = max(0, min(antiFlapCooldownMinutes, 120))
    }

    public var auditContext: AccountHelperAuditContext {
        AccountHelperAuditContext(
            helperEnabled: helperEnabled,
            allowCodexQuickSwitch: helperEnabled && allowCodexQuickSwitch,
            allowAntigravityGuidedSwitch: helperEnabled && allowAntigravityGuidedSwitch
        )
    }
}

/// Dynamic context passed into DataTransparencyAudit so read/write disclosures always match live settings.
public struct AccountHelperAuditContext: Equatable, Sendable {
    public static let disabled = AccountHelperAuditContext(
        helperEnabled: false,
        allowCodexQuickSwitch: false,
        allowAntigravityGuidedSwitch: false
    )

    public var helperEnabled: Bool
    public var allowCodexQuickSwitch: Bool
    public var allowAntigravityGuidedSwitch: Bool

    public init(
        helperEnabled: Bool,
        allowCodexQuickSwitch: Bool,
        allowAntigravityGuidedSwitch: Bool
    ) {
        self.helperEnabled = helperEnabled
        self.allowCodexQuickSwitch = allowCodexQuickSwitch
        self.allowAntigravityGuidedSwitch = allowAntigravityGuidedSwitch
    }
}
