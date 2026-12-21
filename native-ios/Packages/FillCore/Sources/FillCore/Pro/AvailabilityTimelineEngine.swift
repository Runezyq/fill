import Foundation

public enum AvailabilityLevel: String, Codable, Equatable, Sendable {
    case abundant
    case moderate
    case low
    case exhausted
    case untracked

    public var label: String {
        switch self {
        case .abundant: return "充裕"
        case .moderate: return "可用"
        case .low: return "紧张"
        case .exhausted: return "已用尽"
        case .untracked: return "未设周期"
        }
    }
}

public struct AvailabilityToolSlot: Identifiable, Equatable, Sendable {
    public var id: String
    public var name: String
    public var symbol: String
    public var connected: Bool
    public var level: AvailabilityLevel
    /// Composite availability score in 0...100 used to rank the best tool right now.
    public var score: Double
    public var fiveHourProgress: Double?
    public var fiveHourLabel: String
    public var fiveHourResetAt: Date?
    public var weeklyProgress: Double?
    public var weeklyLabel: String
    public var weeklyResetAt: Date?
    public var nextUsefulRecoveryAt: Date?
    public var summaryLine: String

    public init(
        id: String,
        name: String,
        symbol: String,
        connected: Bool,
        level: AvailabilityLevel,
        score: Double,
        fiveHourProgress: Double?,
        fiveHourLabel: String,
        fiveHourResetAt: Date?,
        weeklyProgress: Double?,
        weeklyLabel: String,
        weeklyResetAt: Date?,
        nextUsefulRecoveryAt: Date?,
        summaryLine: String
    ) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.connected = connected
        self.level = level
        self.score = score
        self.fiveHourProgress = fiveHourProgress
        self.fiveHourLabel = fiveHourLabel
        self.fiveHourResetAt = fiveHourResetAt
        self.weeklyProgress = weeklyProgress
        self.weeklyLabel = weeklyLabel
        self.weeklyResetAt = weeklyResetAt
        self.nextUsefulRecoveryAt = nextUsefulRecoveryAt
        self.summaryLine = summaryLine
    }
}

public struct AvailabilityResetMilestone: Identifiable, Equatable, Sendable {
    public var id: String
    public var toolID: String
    public var toolName: String
    public var symbol: String
    public var windowLabel: String
    public var resetsAt: Date
    public var hoursFromNow: Double
    public var isRecoveryPoint: Bool
    public var accountAlias: String?
    public var accountTone: AccountAccentTone?
    public var isSwitchPoint: Bool
    public var detail: String?

    public init(
        id: String,
        toolID: String,
        toolName: String,
        symbol: String,
        windowLabel: String,
        resetsAt: Date,
        hoursFromNow: Double,
        isRecoveryPoint: Bool,
        accountAlias: String? = nil,
        accountTone: AccountAccentTone? = nil,
        isSwitchPoint: Bool = false,
        detail: String? = nil
    ) {
        self.id = id
        self.toolID = toolID
        self.toolName = toolName
        self.symbol = symbol
        self.windowLabel = windowLabel
        self.resetsAt = resetsAt
        self.hoursFromNow = hoursFromNow
        self.isRecoveryPoint = isRecoveryPoint
        self.accountAlias = accountAlias
        self.accountTone = accountTone
        self.isSwitchPoint = isSwitchPoint
        self.detail = detail
    }
}

public struct AvailabilityTimelineSnapshot: Equatable, Sendable {
    public var generatedAt: Date
    public var tools: [AvailabilityToolSlot]
    public var recommendedTool: AvailabilityToolSlot?
    public var milestones: [AvailabilityResetMilestone]

    /// The timeline is ordered by date and includes suggestions to switch accounts.
    /// Only a future reset belongs in the countdown above it.
    public var nextReset: AvailabilityResetMilestone? {
        milestones.first { !$0.isSwitchPoint && $0.resetsAt > generatedAt }
    }

    public init(
        generatedAt: Date,
        tools: [AvailabilityToolSlot],
        recommendedTool: AvailabilityToolSlot?,
        milestones: [AvailabilityResetMilestone]
    ) {
        self.generatedAt = generatedAt
        self.tools = tools
        self.recommendedTool = recommendedTool
        self.milestones = milestones
    }
}

/// Aggregates live quota pools and ledger schedules into an availability calendar.
public enum AvailabilityTimelineEngine {
    public static func build(
        codexQuota: CodexWorkspaceQuota,
        codexConnected: Bool,
        antigravityConnected: Bool,
        claudeCodeConnected: Bool,
        accounts: [Account],
        antigravityAccountQuota: AntigravityAccountQuotaSnapshot? = nil,
        antigravityQuotaBridge: AntigravityQuotaBridgeSnapshot? = nil,
        antigravityReport: AntigravityQuotaReport? = nil,
        visibleSources: Set<DevTaskSource> = [.codex, .antigravity, .claudeCode],
        multiAccounts: [ResolvedManagedAccount] = [],
        switchRecommendations: [AccountSwitchRecommendation] = [],
        now: Date = Date()
    ) -> AvailabilityTimelineSnapshot {
        var tools: [AvailabilityToolSlot] = []
        var milestones: [AvailabilityResetMilestone] = []

        if visibleSources.contains(.codex) {
            tools.append(buildLiveSlot(id: "codex", name: "Codex", symbol: DevTaskSource.codex.symbolName,
                readings: codexQuota.usabilityReadings(at: now), connected: codexConnected, now: now, milestones: &milestones))
        }
        var incompletePools = Set<String>()
        if visibleSources.contains(.antigravity), let report = antigravityReport?.at(now) {
            for pool in report.pools {
                let id = "antigravity-" + pool.id
                var slot = buildLiveSlot(id: id, name: "Antigravity · " + pool.title,
                    symbol: DevTaskSource.antigravity.symbolName, readings: pool.readings,
                    connected: antigravityConnected, now: now, milestones: &milestones)
                func label(_ cell: AntigravityQuotaReport.Cell) -> String {
                    guard let sample = cell.sample else { return "未上报" }
                    return (cell.lastKnown ? "上次 " : "") + AntigravityQuotaReport.percent(sample.remaining)
                }
                slot.fiveHourLabel = label(pool.fiveHour)
                slot.weeklyLabel = label(pool.weekly)
                slot.fiveHourProgress = pool.fiveHour.current.map { $0.remaining / 100 }
                if let issue = pool.fiveHour.issue ?? pool.weekly.issue {
                    incompletePools.insert(id)
                    if slot.level != .exhausted { slot.level = .untracked }
                    slot.summaryLine = issue.message
                    slot.score = 0
                } else if slot.level != .exhausted {
                    slot.summaryLine = "5 小时剩余 \(slot.fiveHourLabel) · 7 天剩余 \(slot.weeklyLabel)"
                }
                tools.append(slot)
            }
        } else if visibleSources.contains(.antigravity) {
            let quota = AntigravityLiveQuota(account: antigravityAccountQuota, bridge: antigravityQuotaBridge, now: now)
            let symbol = DevTaskSource.antigravity.symbolName
            if quota.pools.isEmpty {
                tools.append(buildScheduleSlot(id: "antigravity", name: "Antigravity", symbol: symbol,
                    connected: antigravityConnected, accounts: accounts.filter { $0.localQuotaSource == .antigravity },
                    now: now, milestones: &milestones))
            } else {
                for pool in quota.pools {
                    let name = pool.id == "antigravity" ? "Antigravity" : "Antigravity · \(pool.title)"
                    let id = quota.pools.count == 1 ? "antigravity" : "antigravity-\(pool.id)"
                    tools.append(buildLiveSlot(id: id, name: name, symbol: symbol, readings: pool.readings,
                        connected: antigravityConnected, now: now, milestones: &milestones))
                }
            }
        }
        if visibleSources.contains(.claudeCode) {
            let claudeAccounts = accounts.filter {
                $0.provider == "claude"
                    || $0.name.localizedCaseInsensitiveContains("claude")
            }
            tools.append(buildScheduleSlot(
                id: "claude-code", name: "Claude Code", symbol: DevTaskSource.claudeCode.symbolName,
                connected: claudeCodeConnected, accounts: claudeAccounts, now: now, milestones: &milestones
            ))
        }

        // Rank recommended tool: prioritize non-exhausted highest score, breaking ties by connected status.
        let recommended = tools
            .filter { !incompletePools.contains($0.id) && $0.level != .exhausted && ($0.connected || $0.score > 0) }
            .sorted { lhs, rhs in
                if abs(lhs.score - rhs.score) > 0.5 { return lhs.score > rhs.score }
                if lhs.connected != rhs.connected { return lhs.connected }
                return lhs.id < rhs.id
            }
            .first

        // Overlay per-account reset ticks and recommended switch points when multi-account profiles exist.
        appendMultiAccountMilestones(
            multiAccounts: multiAccounts,
            switchRecommendations: switchRecommendations,
            visibleSources: visibleSources,
            now: now,
            milestones: &milestones
        )

        milestones.sort { lhs, rhs in
            if lhs.resetsAt != rhs.resetsAt { return lhs.resetsAt < rhs.resetsAt }
            return lhs.id < rhs.id
        }

        return AvailabilityTimelineSnapshot(
            generatedAt: now,
            tools: tools,
            recommendedTool: recommended,
            milestones: milestones
        )
    }

    private static func buildLiveSlot(
        id: String,
        name: String,
        symbol: String,
        readings: QuotaUsabilityResolver.Readings,
        connected: Bool,
        now: Date,
        milestones: inout [AvailabilityResetMilestone]
    ) -> AvailabilityToolSlot {
        let fiveRem = readings.fiveHour?.remaining
        let weekRem = readings.weekly?.remaining
        let decision = QuotaUsabilityResolver.resolve(readings, at: now)
        let fiveReset = decision.resets.first { $0.window == .fiveHour }?.at
        let weekReset = decision.resets.first { $0.window == .weekly }?.at
        let nextRecovery = decision.recovery?.at
        let weeklyExhausted = decision.exhausted.contains(.weekly)

        let level: AvailabilityLevel
        let score: Double
        let summary: String

        if decision.isBlocked {
            level = .exhausted
            score = 0
            let limit = decision.exhausted.count == 2 ? "两个额度窗口已用尽" : (weeklyExhausted ? "周限额已用尽" : "5h 窗口已用尽")
            summary = nextRecovery.map { "\(limit)，预计 \(Schedule.countdown($0, now: now))后恢复" }
                ?? "\(limit)，等待最新额度上报"
        } else if let f = fiveRem, let w = weekRem {
            score = min(f, w * 0.85 + f * 0.15)
            level = score >= 50 ? .abundant : (score >= 20 ? .moderate : .low)
            summary = "5h 剩余 \(Int(f.rounded()))% · 7d 剩余 \(Int(w.rounded()))%"
        } else if let f = fiveRem {
            score = f
            level = f >= 50 ? .abundant : (f >= 20 ? .moderate : .low)
            summary = "5h 剩余 \(Int(f.rounded()))%"
        } else if let w = weekRem {
            score = w
            level = w >= 50 ? .abundant : (w >= 20 ? .moderate : .low)
            summary = "7d 剩余 \(Int(w.rounded()))%"
        } else {
            level = .untracked
            score = connected ? 35 : 0
            summary = connected ? "已连接本机，等待额度上报" : "未连接本机目录"
        }

        for event in decision.resets {
            let short = event.window == .fiveHour
            milestones.append(AvailabilityResetMilestone(
                id: "\(id)-\(short ? "5h" : "7d")",
                toolID: id,
                toolName: name,
                symbol: symbol,
                windowLabel: short ? "5h 重置" : "7d 周重置",
                resetsAt: event.at,
                hoursFromNow: event.at.timeIntervalSince(now) / 3600,
                isRecoveryPoint: event.isRecovery
            ))
        }

        return AvailabilityToolSlot(
            id: id,
            name: name,
            symbol: symbol,
            connected: connected || !readings.isEmpty,
            level: level,
            score: score,
            fiveHourProgress: weeklyExhausted && fiveReset == nil ? nil : fiveRem.map { $0 / 100 },
            fiveHourLabel: weeklyExhausted && fiveReset == nil ? "待周重置" : (fiveRem.map { "\(Int($0.rounded()))%" } ?? "--"),
            fiveHourResetAt: fiveReset,
            weeklyProgress: weekRem.map { $0 / 100 },
            weeklyLabel: weekRem.map { "\(Int($0.rounded()))%" } ?? "--",
            weeklyResetAt: weekReset,
            nextUsefulRecoveryAt: nextRecovery,
            summaryLine: summary
        )
    }

    private static func buildScheduleSlot(
        id: String,
        name: String,
        symbol: String,
        connected: Bool,
        accounts: [Account],
        now: Date,
        milestones: inout [AvailabilityResetMilestone]
    ) -> AvailabilityToolSlot {
        let fiveAcc = accounts.first { $0.resetKind == .hours }
        let weekAcc = accounts.first { $0.weeklyResetAnchor != nil || $0.resetKind == .weekly } ?? accounts.first { $0.resetKind == .monthly }

        let fiveReset = fiveAcc.flatMap { Schedule.nextReset($0, now: now) }
        let weekReset = weekAcc.flatMap { acc -> Date? in
            if let weekly = Schedule.nextWeeklyReset(acc, now: now) { return weekly }
            return acc.resetKind == .monthly ? Schedule.nextReset(acc, now: now) : nil
        }

        let fiveProgress: Double? = fiveReset.flatMap { reset in
            let period = max((fiveAcc?.resetHours ?? 5) * 3600, 60)
            return min(max(reset.timeIntervalSince(now) / period, 0), 1)
        }
        let weekProgress: Double? = weekReset.flatMap { reset in
            let isWeekly = (weekAcc?.weeklyResetAnchor != nil) || (weekAcc?.resetKind == .weekly)
            let period: TimeInterval = isWeekly ? (7 * 86400) : (30 * 86400)
            return min(max(reset.timeIntervalSince(now) / period, 0), 1)
        }

        if let fiveReset, fiveReset > now {
            milestones.append(AvailabilityResetMilestone(
                id: "\(id)-5h",
                toolID: id,
                toolName: name,
                symbol: symbol,
                windowLabel: "5h 重置",
                resetsAt: fiveReset,
                hoursFromNow: fiveReset.timeIntervalSince(now) / 3600,
                isRecoveryPoint: false
            ))
        }
        if let weekReset, weekReset > now {
            let label = weekAcc?.resetKind == .weekly ? "7d 周重置" : "月重置"
            milestones.append(AvailabilityResetMilestone(
                id: "\(id)-7d",
                toolID: id,
                toolName: name,
                symbol: symbol,
                windowLabel: label,
                resetsAt: weekReset,
                hoursFromNow: weekReset.timeIntervalSince(now) / 3600,
                isRecoveryPoint: false
            ))
        }

        let level: AvailabilityLevel
        let score: Double
        let summary: String

        if fiveReset != nil || weekReset != nil {
            level = connected ? .abundant : .moderate
            // Slight preference to connected real-time sources; never outranks abundant real-quota Codex unless Codex is low.
            score = connected ? 62 : 45
            if let fiveReset {
                summary = "已追踪周期 · 5h 窗口 \(Schedule.countdown(fiveReset, now: now))后重置"
            } else if let weekReset {
                summary = "已追踪周期 · \(Schedule.countdown(weekReset, now: now))后重置"
            } else {
                summary = "已配置订阅周期"
            }
        } else if connected {
            level = .moderate
            score = 50
            summary = "已实时接入，点击可导入重置周期"
        } else {
            level = .untracked
            score = 0
            summary = "未连接目录，未配置重置周期"
        }

        return AvailabilityToolSlot(
            id: id,
            name: name,
            symbol: symbol,
            connected: connected,
            level: level,
            score: score,
            fiveHourProgress: fiveProgress,
            fiveHourLabel: fiveReset.map { Schedule.countdown($0, now: now) } ?? "未设",
            fiveHourResetAt: fiveReset,
            weeklyProgress: weekProgress,
            weeklyLabel: weekReset.map { Schedule.countdown($0, now: now) } ?? "未设",
            weeklyResetAt: weekReset,
            nextUsefulRecoveryAt: nil,
            summaryLine: summary
        )
    }

    private static func appendMultiAccountMilestones(
        multiAccounts: [ResolvedManagedAccount],
        switchRecommendations: [AccountSwitchRecommendation],
        visibleSources: Set<DevTaskSource>,
        now: Date,
        milestones: inout [AvailabilityResetMilestone]
    ) {
        let grouped = Dictionary(grouping: multiAccounts, by: \.provider)
        for (provider, items) in grouped {
            guard visibleSources.contains(provider.devTaskSource), items.count >= 2 else { continue }
            // Tag existing active-tool milestones with the active account alias & color if available.
            if let active = items.first(where: \.isActive) {
                let prefix = provider.rawValue
                for idx in milestones.indices where milestones[idx].toolID == prefix || milestones[idx].toolID.hasPrefix("\(prefix)-") {
                    if milestones[idx].accountAlias == nil {
                        milestones[idx].accountAlias = active.alias
                        milestones[idx].accountTone = active.tone
                    }
                }
            }
            // Append inactive accounts' known future reset points so all accounts appear on the unified timeline.
            for account in items where !account.isActive {
                for pool in account.pools {
                    let poolSuffix = (provider == .antigravity && account.pools.count > 1) ? " · \(pool.title)" : ""
                    if let five = pool.fiveHour, let resetAt = five.resetsAt, resetAt > now {
                        milestones.append(AvailabilityResetMilestone(
                            id: "acct-\(provider.rawValue)-\(account.id)-\(pool.id)-5h",
                            toolID: "\(provider.rawValue)-\(account.id)",
                            toolName: "\(provider.displayName)\(poolSuffix)",
                            symbol: provider.symbolName,
                            windowLabel: "5h 重置",
                            resetsAt: resetAt,
                            hoursFromNow: resetAt.timeIntervalSince(now) / 3600,
                            isRecoveryPoint: five.isExhausted,
                            accountAlias: account.alias,
                            accountTone: account.tone
                        ))
                    }
                    if let week = pool.weekly, let resetAt = week.resetsAt, resetAt > now {
                        milestones.append(AvailabilityResetMilestone(
                            id: "acct-\(provider.rawValue)-\(account.id)-\(pool.id)-7d",
                            toolID: "\(provider.rawValue)-\(account.id)",
                            toolName: "\(provider.displayName)\(poolSuffix)",
                            symbol: provider.symbolName,
                            windowLabel: "7d 周重置",
                            resetsAt: resetAt,
                            hoursFromNow: resetAt.timeIntervalSince(now) / 3600,
                            isRecoveryPoint: week.isExhausted,
                            accountAlias: account.alias,
                            accountTone: account.tone
                        ))
                    }
                }
            }
        }

        // Overlay recommended switch points (dashed milestones on the timeline).
        for rec in switchRecommendations {
            guard visibleSources.contains(rec.provider.devTaskSource),
                  let at = rec.recommendedAt,
                  let targetAlias = rec.targetAlias,
                  rec.kind != .passiveReference else { continue }
            let targetTone = multiAccounts.first(where: { $0.id == rec.targetAccountID })?.tone
            let clampedAt = max(now, at)
            milestones.append(AvailabilityResetMilestone(
                id: "switch-\(rec.provider.rawValue)-\(rec.targetAccountID ?? "next")",
                toolID: "switch-\(rec.provider.rawValue)",
                toolName: rec.provider.displayName,
                symbol: "arrow.left.arrow.right",
                windowLabel: "切至此号",
                resetsAt: clampedAt,
                hoursFromNow: clampedAt.timeIntervalSince(now) / 3600,
                isRecoveryPoint: rec.kind == .preventExhaustion || rec.kind == .preventWaste,
                accountAlias: targetAlias,
                accountTone: targetTone,
                isSwitchPoint: true,
                detail: rec.reason
            ))
        }
    }
}
