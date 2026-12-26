import SwiftUI
import FillCore

struct HomeWorkspace: View {
    @Environment(AppStore.self) private var store
    @Environment(FolderSyncService.self) private var sync
    #if os(macOS)
    @Environment(CodexMonitorStore.self) private var monitor
    @Environment(AntigravityMonitorStore.self) private var antigravity
    @Environment(ClaudeCodeMonitorStore.self) private var claudeCode
    @Environment(GeminiCLIMonitorStore.self) private var geminiCLI
    @Environment(CursorMonitorStore.self) private var cursorMonitor
    @Environment(AgentVisibilityPreferences.self) private var agentVisibility
    @Environment(AgentBridgeMonitorStore.self) private var agentBridge
    @Environment(ThirdPartyAgentPricingStore.self) private var thirdPartyPricing
    @Environment(TelemetryHub.self) private var telemetryHub
    @Environment(CodexQuotaHistoryStore.self) private var history
    @Environment(MultiAccountStore.self) private var multiAccount
    @Environment(GitHubCardPublisherStore.self) private var githubCards
    @Environment(\.fillJumpToTab) private var jumpToTab
    #endif

    let now: Date
    let width: CGFloat
    let onOpenQuota: () -> Void
    var onOpenTrends: (() -> Void)? = nil

    var body: some View {
        #if os(macOS)
        PageSnapshot(refreshID: now, read: workspaceReadout) { readout in
            MacWorkspaceOverview(
                width: width,
                agentCards: readout.cards,
                heatmapObservations: readout.observations,
                heatmapUsages: readout.usages,
                dailyRhythm: readout.dailyRhythm,
                now: readout.capturedAt,
                liveActiveCount: readout.progress.totalActiveCount,
                liveStatus: readout.status,
                liveDetail: readout.detail,
                liveActive: readout.active,
                liveNeedsAttention: readout.attention,
                liveActivityKind: readout.progress.latestActivityKind,
                liveStepCount: readout.steps,
                liveStartedAt: readout.startedAt,
                primaryActiveSource: readout.progress.activeSources.first,
                onManageMultiAccounts: { source in
                    multiAccount.selectedProvider = source == .antigravity ? .antigravity : .codex
                    jumpToTab?(ModuleLibrary.shared.accounts ? 11 : 3)
                },
                onOpenQuota: onOpenQuota,
                onOpenTrends: onOpenTrends,
                onRefreshAgent: { source in await refreshAgent(source) }
            )
        }
        #else
        MobileQuotaSummary(usage: sync.sharedUsage, now: now, lastSync: sync.lastSynced,
                           connected: sync.folderName != nil, open: onOpenQuota)
        #endif
    }

    #if os(macOS)
    private func refreshAgent(_ source: DevTaskSource) async {
        switch source {
        case .antigravity:
            await antigravity.refresh()
        case .codex:
            async let logs: Void = monitor.refresh()
            await monitor.refreshAccountQuota(force: true)
            await logs
        case .claudeCode:
            await claudeCode.refresh()
        case .geminiCLI:
            await geminiCLI.refresh()
        case .cursor:
            await cursorMonitor.refresh()
        case .thirdParty:
            await agentBridge.refresh()
        }
    }

    private struct WorkspaceReadout {
        let capturedAt: Date
        let cards: [OverviewAgentCardModel]
        let observations: [CodexQuotaObservation]
        let usages: [Usage]
        let dailyRhythm: [OverviewDailyRhythmPoint]
        let progress: DevLiveProgressSnapshot
        let status: String
        let detail: String?
        let active: Bool
        let attention: Bool
        let steps: Int
        let startedAt: Date?
    }

    private func workspaceReadout() -> WorkspaceReadout {
        let quotaNow = Date()
        let quota = monitor.workspaceQuota(syncedUsage: sync.sharedUsage, now: quotaNow)
        let tasks = liveProgressStatus
        let session = primaryActiveSessionMeta(at: quotaNow)
        let rhythm = buildDailyRhythm(now: quotaNow)
        return WorkspaceReadout(
            capturedAt: quotaNow,
            cards: buildEnabledAgentCards(quota: quota, quotaNow: quotaNow),
            observations: history.observations, usages: store.usage,
            dailyRhythm: rhythm,
            progress: telemetryHub.progress,
            status: tasks.status, detail: tasks.detail, active: tasks.active, attention: tasks.attention,
            steps: session.steps, startedAt: session.startedAt
        )
    }

    private func buildDailyRhythm(now evalNow: Date) -> [OverviewDailyRhythmPoint] {
        let input = GitHubCardDataSource(
            store: store,
            publisher: githubCards,
            codexMonitor: monitor,
            antigravityMonitor: antigravity,
            claudeCodeMonitor: claudeCode,
            geminiCLIMonitor: geminiCLI,
            cursorMonitor: cursorMonitor,
            agentBridge: agentBridge,
            thirdPartyPricing: thirdPartyPricing,
            agentVisibility: agentVisibility
        ).currentInput
        let calendar = Calendar.current
        let records = OverviewUsage.records(
            input: input,
            local: githubCards.cachedDeviceLedger,
            others: githubCards.cachedOtherLedgers,
            now: evalNow,
            calendar: calendar
        )
        let byDay = Dictionary(records.map { ($0.date, $0.total) }, uniquingKeysWith: { max($0, $1) })
        let todayStart = calendar.startOfDay(for: evalNow)
        return (0..<14).reversed().compactMap { offset in
            guard let date = calendar.date(byAdding: .day, value: -offset, to: todayStart) else { return nil }
            let key = DateCodec.day(date)
            return OverviewDailyRhythmPoint(date: date, dayKey: key, tokens: byDay[key] ?? 0)
        }
    }

    private func buildEnabledAgentCards(quota: CodexWorkspaceQuota, quotaNow: Date) -> [OverviewAgentCardModel] {
        let enabled = agentVisibility.enabledSources
        let reports = telemetryHub.thirdPartyReports
        let sources = enabled.isEmpty && reports.isEmpty && !agentVisibility.usesExplicitMonitoring ? [.codex, .antigravity] : enabled
        let builtIn = sources.compactMap { source -> OverviewAgentCardModel? in
            switch source {
            case .codex: return makeCodexCard(quota: quota, now: quotaNow)
            case .antigravity: return makeAntigravityCard(now: quotaNow)
            case .claudeCode: return makeClaudeCodeCard()
            case .geminiCLI: return makeGeminiCLICard()
            case .cursor: return makeCursorCard()
            case .thirdParty: return nil
            }
        }
        return builtIn + reports.map(makeThirdPartyCard)
    }

    private func makeThirdPartyCard(_ report: AgentBridgeReport) -> OverviewAgentCardModel {
        let active = report.activeSessions(at: now)
        let attention = active.first { $0.phase(at: now) != .running }
        let session = attention ?? active.first
        let phase = session?.phase(at: now) ?? report.sessions.first?.phase(at: now) ??
            (report.providesSessionStatus ? .quiet : .unknown)
        let windows = report.quotaWindows
        let quota = windows.first { $0.isCurrent(at: now) } ?? windows.first
        let usage: OverviewMetricSlot? = report.usage(for: now).map { today in
            let compactDetail = AgentBridgeUsageLabels.compactTokensAndRequests(today)
            if let resolved = thirdPartyPricing.resolveDayCost(
                usage: today,
                report: report,
                catalog: store.catalog,
                settings: store.settings
            ) {
                let modelNote = resolved.modelLabel.map { "\($0) · \(compactDetail)" } ?? compactDetail
                return OverviewMetricSlot(
                    label: "今日花费",
                    value: AgentBridgeUsageLabels.formattedCost(resolved, settings: store.settings),
                    detail: modelNote,
                    warning: false
                )
            }
            return OverviewMetricSlot(
                label: "今日花费",
                value: "—",
                detail: "未设单价 · \(compactDetail)",
                warning: false
            )
        }
        let ratio = quota.flatMap { $0.isCurrent(at: now) ? $0.remainingRatio : nil }
        let secondQuota = windows.first { $0.id != quota?.id }
        let unavailable = OverviewMetricSlot(label: "今日花费", value: "—", detail: "本机暂无今日用量", warning: false)
        let historyStatus = now.timeIntervalSince(report.updatedAt) <= 300 ? "最近活跃" : "已读取本机记录"

        return OverviewAgentCardModel(
            source: report.source,
            displayName: report.displayName,
            isConnected: true,
            isActive: session != nil,
            needsAttention: attention != nil,
            statusBadge: phase == .unknown ? historyStatus : DashboardTaskLabels.phase(phase),
            statusDetail: nil,
            activeStageLabel: session?.activities.last?.kind.capsuleLabel,
            activeStageSymbol: session?.activities.last.map { Self.stageSymbol(kind: $0.kind, needsAttention: attention != nil) },
            activeStepCount: 0,
            activeStartedAt: session?.startedAt,
            firstRemainingFraction: ratio,
            secondRemainingFraction: nil,
            primarySlot: quota.map(bridgeQuotaSlot) ?? usage ?? unavailable,
            secondarySlot: quota == nil ? nil : usage ?? secondQuota.map(bridgeQuotaSlot),
            stamp: AgentBridgeUsageLabels.recordTime(report.updatedAt, now: now)
        )
    }

    private func bridgeQuotaSlot(_ window: AgentBridgeReport.QuotaWindow) -> OverviewMetricSlot {
        OverviewMetricSlot(
            label: window.label,
            value: AgentBridgeUsageLabels.quotaValue(window),
            detail: AgentBridgeUsageLabels.quotaDetail(window, now: now),
            warning: window.isCurrent(at: now) && (window.remainingRatio ?? 1) <= 0.2
        )
    }

    private func makeCodexCard(quota: CodexWorkspaceQuota, now: Date) -> OverviewAgentCardModel {
        let activeSessions = (monitor.snapshot?.sessions ?? []).filter {
            [.running, .waitingForApproval, .waitingForInput].contains($0.phase(at: now))
        }
        let needsAttention = activeSessions.contains { $0.phase(at: now) == .waitingForApproval || $0.phase(at: now) == .waitingForInput }
        let latestActive = activeSessions.first
        let isActive = !activeSessions.isEmpty

        if let spend = monitor.billing.spend {
            let over = spend.threshold.map { (spend.amount ?? 0) >= $0 } ?? false
            return OverviewAgentCardModel(
                source: .codex, displayName: "Codex · \(spend.route.name)",
                isConnected: monitor.hasHealthyLog, isActive: isActive, needsAttention: needsAttention,
                statusBadge: monitor.issue != nil ? "日志读取暂停" : (isActive ? "API · 任务进行中" : "API · 按量计费"),
                statusDetail: latestActive?.activities.last?.detail ?? (spend.partial ? "仅含可核对的部分日志" : "本机今日用量"),
                activeStageLabel: needsAttention ? "等待处理" : latestActive?.activities.last?.kind.capsuleLabel,
                activeStageSymbol: Self.stageSymbol(kind: latestActive?.activities.last?.kind, needsAttention: needsAttention),
                activeStepCount: latestActive?.activities.count ?? 0, activeStartedAt: latestActive?.startedAt,
                firstRemainingFraction: nil, secondRemainingFraction: nil,
                primarySlot: .init(label: "今日 Token", value: spend.tokenLabel, detail: spend.tokens?.formatted(), warning: false),
                secondarySlot: .init(label: "今日花费", value: spend.amountLabel, detail: spend.source.rawValue, warning: over),
                stamp: monitor.snapshot.map { WorkspaceUsageLabel.time($0.scannedAt, now: now) })
        }
        let fiveRemaining = quota.fiveHour?.remainingInCurrentWindow(at: now)
        let weeklyRemaining = quota.weekly?.remainingInCurrentWindow(at: now)
        let timing = QuotaUsabilityResolver.resolve(quota.usabilityReadings(at: now), at: now)
        let weeklyExhausted = timing.exhausted.contains(.weekly)
        let fiveReset = timing.resets.first { $0.window == .fiveHour }?.at
        let weekReset = timing.resets.first { $0.window == .weekly }?.at
        let fiveHourSlot = weeklyExhausted && fiveReset == nil ? waitingForWeeklyReset
            : quotaSlot(label: "5 小时剩余", quota: quota.fiveHour, resetAt: fiveReset, readIssue: monitor.issue, now: now)
        let weeklySlot = quotaSlot(label: weeklyExhausted ? "7 天剩余（已用尽）" : "7 天剩余", quota: quota.weekly,
                                   resetAt: weekReset, readIssue: monitor.issue, now: now)

        let stamp = quota.fiveHour.map { WorkspaceUsageLabel.observation($0.observedAt, now: now) }
            ?? quota.weekly.map { WorkspaceUsageLabel.observation($0.observedAt, now: now) }
            ?? monitor.snapshot.map { "\(WorkspaceUsageLabel.time($0.scannedAt, now: now)) 刷新" }

        let badge: String
        if needsAttention {
            badge = "等待审批处理"
        } else if monitor.issue != nil && quota.fiveHour == nil && quota.weekly == nil {
            badge = "读取失败 · 请核对原客户端"
        } else if isActive {
            badge = activeSessions.count > 1 ? "\(activeSessions.count) 项任务运行中" : "任务运行中"
        } else if monitor.hasHealthyLog {
            badge = "已连接 · 待命中"
        } else {
            badge = "未连接"
        }

        let detail = latestActive?.activities.last?.detail
            ?? latestActive?.title
            ?? (monitor.issue != nil ? "日志读取异常，请回 Codex 核对或点击刷新" : nil)
            ?? (weeklyExhausted ? "7 天额度已用尽，等待重置后恢复" : nil)

        let codexTodayTokens: Int64 = {
            let todayKey = DateCodec.day(now)
            return (monitor.snapshot?.usageSessions ?? [])
                .flatMap(\.dailyUsage)
                .filter { DateCodec.day($0.day) == todayKey }
                .reduce(Int64(0)) { $0 + $1.total }
        }()
        let codexTodayLabel: String? = codexTodayTokens > 0
            ? AntigravityQuotaBridgeSnapshot.formatTokens(codexTodayTokens)
            : nil

        return OverviewAgentCardModel(
            source: .codex,
            displayName: "Codex",
            isConnected: monitor.hasHealthyLog || quota.fiveHour != nil || quota.weekly != nil,
            isActive: isActive,
            needsAttention: needsAttention,
            statusBadge: badge,
            statusDetail: detail,
            activeStageLabel: needsAttention ? "等待审批" : (latestActive?.activities.last?.kind.capsuleLabel ?? (isActive ? "执行中" : nil)),
            activeStageSymbol: Self.stageSymbol(kind: latestActive?.activities.last?.kind, needsAttention: needsAttention),
            activeStepCount: latestActive?.activities.count ?? 0,
            activeStartedAt: latestActive?.startedAt,
            firstRemainingFraction: weeklyExhausted ? nil : fiveRemaining.map { $0 / 100 },
            secondRemainingFraction: weeklyRemaining.map { $0 / 100 },
            firstResetAt: fiveReset,
            secondResetAt: weekReset,
            primarySlot: fiveHourSlot,
            secondarySlot: weeklySlot,
            todayMetricLabel: codexTodayLabel,
            stamp: stamp,
            accountCount: ModuleLibrary.shared.accounts ? multiAccount.profiles(for: .codex).count : 0
        )
    }

    private func makeAntigravityCard(now evalNow: Date) -> OverviewAgentCardModel {
        let snapshot = antigravity.snapshot
        let activeSessions = (snapshot?.sessions ?? []).filter {
            [.running, .waitingForApproval, .waitingForInput].contains($0.phase(at: evalNow))
        }
        let needsAttention = activeSessions.contains { $0.phase(at: evalNow) == .waitingForApproval || $0.phase(at: evalNow) == .waitingForInput }
        let latestActive = activeSessions.first
        let isActive = !activeSessions.isEmpty

        let bridge = snapshot?.quotaBridge
        let report = antigravity.report(at: evalNow)
        let quota = AntigravityLiveQuota(report: report, now: evalNow)
        let active = quota.pools.first { $0.id == quota.activePoolID }?.readings ?? .init()

        let day = DateCodec.day(evalNow)
        let nativeToday = snapshot?.dailyTokenUsage.first { $0.date == day }
        let bridgeDay = bridge?.dailyUsage?.first { $0.date == day }
        let bridgeToday = bridge?.updatedAt.map { Calendar.current.isDate($0, inSameDayAs: evalNow) } == true
            ? bridge?.todayUsage : nil
        let todayTotal = max(bridgeDay?.effectiveTotalTokens ?? bridgeToday?.effectiveTotalTokens ?? 0,
                             nativeToday?.effectiveTotalTokens ?? 0)
        let todayReqs = max(bridgeDay?.requests ?? bridgeToday?.requests ?? 0, nativeToday?.requests ?? 0)
        let tokens = AntigravityQuotaBridgeSnapshot.formatTokens(todayTotal)
        let usageSummary: String? = todayTotal <= 0 ? nil : AppLocalization.isEnglish()
            ? "Today \(tokens) tokens · \(todayReqs) \(todayReqs == 1 ? "call" : "calls")"
            : "今日 \(tokens) Token · \(todayReqs) 次调用"

        let hasDirectQuota = !quota.pools.isEmpty || bridge?.hasAnyUsage == true
        let connected = antigravity.hasHealthyLog || hasDirectQuota
        let activeLabel = AppLocalization.isEnglish() ? "\(activeSessions.count) active" : "活跃会话 \(activeSessions.count)"
        let badge: String
        if needsAttention {
            badge = "等待你确认 · \(activeLabel)"
        } else if hasDirectQuota {
            badge = "本机直读 · \(activeLabel)"
        } else if connected {
            badge = "本地只读 · \(activeLabel)"
        } else {
            badge = "未连接"
        }

        let primarySlot = OverviewMetricSlot(label: "模型额度", value: "查看分组", detail: nil, warning: false)
        return OverviewAgentCardModel(
            source: .antigravity,
            displayName: "Antigravity",
            isConnected: connected,
            isActive: isActive,
            needsAttention: needsAttention,
            statusBadge: badge,
            statusDetail: latestActive?.activities.last?.detail ?? latestActive?.title,
            activeStageLabel: needsAttention ? "待你确认" : (latestActive?.activities.last?.kind.capsuleLabel ?? (isActive ? "处理中" : nil)),
            activeStageSymbol: Self.stageSymbol(kind: latestActive?.activities.last?.kind, needsAttention: needsAttention),
            activeStepCount: latestActive?.activities.count ?? 0,
            activeStartedAt: latestActive?.startedAt,
            firstRemainingFraction: active.fiveHour.map { $0.remaining / 100 },
            secondRemainingFraction: active.weekly.map { $0.remaining / 100 },
            primarySlot: primarySlot,
            secondarySlot: nil,
            antigravityReport: report,
            usageSummary: usageSummary,
            todayMetricLabel: todayTotal > 0 ? tokens : nil,
            stamp: nil,
            accountCount: ModuleLibrary.shared.accounts ? multiAccount.profiles(for: .antigravity).count : 0
        )
    }

    private var waitingForWeeklyReset: OverviewMetricSlot {
        .init(label: "5 小时剩余", value: "待周重置", detail: "7 天额度已用尽", warning: true)
    }

    private func makeClaudeCodeCard() -> OverviewAgentCardModel {
        let sessions = claudeCode.snapshot?.sessions ?? []
        let activeSessions = sessions.filter { [.running, .waitingForApproval, .waitingForInput].contains($0.phase(at: now)) }
        let needsAttention = activeSessions.contains { $0.phase(at: now) == .waitingForApproval || $0.phase(at: now) == .waitingForInput }
        let todayKey = DateCodec.day(now)
        let todayUsage = claudeCode.snapshot?.dailyTokenUsage.first(where: { $0.date == todayKey })
        let totalAll = (claudeCode.snapshot?.dailyTokenUsage ?? []).reduce(Int64(0)) { $0 + $1.effectiveTotalTokens }

        let primarySlot: OverviewMetricSlot
        if claudeCode.issue != nil && todayUsage == nil {
            primarySlot = OverviewMetricSlot(
                label: "今日 Token",
                value: "读取失败",
                detail: "日志读取异常 · 请核对目录权限",
                warning: true
            )
        } else {
            primarySlot = OverviewMetricSlot(
                label: "今日 Token",
                value: todayUsage.map { AntigravityQuotaBridgeSnapshot.formatTokens($0.effectiveTotalTokens) } ?? (claudeCode.hasHealthyLog ? "0" : "—"),
                detail: todayUsage.map { "\($0.requests) 次请求 · 自动去重" } ?? (claudeCode.hasHealthyLog ? "今日暂无消耗" : "未检测到日志"),
                warning: false
            )
        }
        let secondarySlot = OverviewMetricSlot(
            label: "累计日志",
            value: totalAll > 0 ? AntigravityQuotaBridgeSnapshot.formatTokens(totalAll) : "\(sessions.count) 会话",
            detail: sessions.first?.model ?? "本地只读统计",
            warning: false
        )

        let badge = needsAttention
            ? "等待交互确认"
            : (activeSessions.isEmpty ? (claudeCode.hasHealthyLog ? "已连接 · 待命中" : "未连接") : "\(activeSessions.count) 项任务运行中")

        return OverviewAgentCardModel(
            source: .claudeCode,
            displayName: "Claude Code",
            isConnected: claudeCode.hasHealthyLog,
            isActive: !activeSessions.isEmpty,
            needsAttention: needsAttention,
            statusBadge: badge,
            statusDetail: activeSessions.first?.activities.last?.detail ?? activeSessions.first?.title,
            firstRemainingFraction: nil,
            secondRemainingFraction: nil,
            primarySlot: primarySlot,
            secondarySlot: secondarySlot,
            stamp: claudeCode.hasHealthyLog ? "~/.claude/projects" : nil
        )
    }

    private func makeGeminiCLICard() -> OverviewAgentCardModel {
        let sessions = geminiCLI.snapshot?.sessions ?? []
        let activeSessions = sessions.filter { [.running, .waitingForApproval, .waitingForInput].contains($0.phase(at: now)) }
        let needsAttention = activeSessions.contains { $0.phase(at: now) == .waitingForApproval || $0.phase(at: now) == .waitingForInput }
        let todayKey = DateCodec.day(now)
        let todayUsage = geminiCLI.snapshot?.dailyTokenUsage.first(where: { $0.date == todayKey })
        let totalAll = (geminiCLI.snapshot?.dailyTokenUsage ?? []).reduce(Int64(0)) { $0 + $1.effectiveTotalTokens }

        let primarySlot: OverviewMetricSlot
        if geminiCLI.issue != nil && todayUsage == nil {
            primarySlot = OverviewMetricSlot(
                label: "今日 Token",
                value: "读取失败",
                detail: "日志读取异常 · 请核对目录权限",
                warning: true
            )
        } else {
            primarySlot = OverviewMetricSlot(
                label: "今日 Token",
                value: todayUsage.map { AntigravityQuotaBridgeSnapshot.formatTokens($0.effectiveTotalTokens) } ?? (geminiCLI.hasHealthyLog ? "0" : "—"),
                detail: todayUsage.map { "\($0.requests) 次响应 · 含缓存/思考" } ?? (geminiCLI.hasHealthyLog ? "今日暂无消耗" : "未检测到日志"),
                warning: false
            )
        }
        let secondarySlot = OverviewMetricSlot(
            label: "累计日志",
            value: totalAll > 0 ? AntigravityQuotaBridgeSnapshot.formatTokens(totalAll) : "\(sessions.count) 会话",
            detail: todayUsage?.model ?? "本地只读统计",
            warning: false
        )

        let badge = needsAttention
            ? "等待你确认"
            : (activeSessions.isEmpty ? (geminiCLI.hasHealthyLog ? "已连接 · 待命中" : "未连接") : "\(activeSessions.count) 项任务运行中")

        return OverviewAgentCardModel(
            source: .geminiCLI,
            displayName: "Gemini CLI",
            isConnected: geminiCLI.hasHealthyLog,
            isActive: !activeSessions.isEmpty,
            needsAttention: needsAttention,
            statusBadge: badge,
            statusDetail: activeSessions.first?.activities.last?.detail ?? activeSessions.first?.title,
            firstRemainingFraction: nil,
            secondRemainingFraction: nil,
            primarySlot: primarySlot,
            secondarySlot: secondarySlot,
            stamp: geminiCLI.hasHealthyLog ? "~/.gemini/tmp" : nil
        )
    }

    private func makeCursorCard() -> OverviewAgentCardModel {
        let sessions = cursorMonitor.snapshot?.sessions ?? []
        let activeSessions = sessions.filter { [.running, .waitingForApproval, .waitingForInput].contains($0.phase(at: now)) }
        let primarySlot = OverviewMetricSlot(
            label: "活跃工作区",
            value: "\(activeSessions.count)",
            detail: activeSessions.first?.workspaceName ?? (cursorMonitor.hasHealthyLog ? "暂无活跃编辑" : "未检测到工作区"),
            warning: false
        )
        let secondarySlot = OverviewMetricSlot(
            label: "已发现工作区",
            value: "\(sessions.count)",
            detail: "只读状态元数据",
            warning: false
        )
        let badge = activeSessions.isEmpty
            ? (cursorMonitor.hasHealthyLog ? "已连接 · 静默中" : "未连接")
            : "工作区协作中"

        return OverviewAgentCardModel(
            source: .cursor,
            displayName: "Cursor",
            isConnected: cursorMonitor.hasHealthyLog,
            isActive: !activeSessions.isEmpty,
            needsAttention: false,
            statusBadge: badge,
            statusDetail: activeSessions.first?.activities.last?.detail,
            firstRemainingFraction: nil,
            secondRemainingFraction: nil,
            primarySlot: primarySlot,
            secondarySlot: secondarySlot,
            stamp: cursorMonitor.hasHealthyLog ? "本地工作区" : nil
        )
    }

    private func quotaSlot(label: String, quota: SharedUsageSummary.Codex?, resetAt: Date?, readIssue: String?, now: Date) -> OverviewMetricSlot {
        guard let quota else {
            if readIssue != nil {
                return OverviewMetricSlot(label: label, value: "读取失败", detail: "请回原客户端核对或刷新", warning: true)
            }
            return OverviewMetricSlot(label: label, value: "—", detail: "暂无最新上报", warning: false)
        }
        let remaining = quota.remainingInCurrentWindow(at: now)
        let expired = remaining == nil && quota.resetsAt != nil
        let detail: String
        if expired {
            detail = "周期已过 · 待更新"
        } else if remaining == nil {
            detail = "暂无最新上报"
        } else if remaining == 0, let reset = resetAt {
            detail = "已用尽 · 预计 \(WorkspaceUsageLabel.time(reset, now: now)) 重置"
        } else if remaining == 0 {
            detail = "额度已用尽"
        } else if let reset = resetAt {
            detail = "预计 \(WorkspaceUsageLabel.time(reset, now: now)) 重置"
        } else {
            detail = "重置时间待上报"
        }
        let value = WorkspaceUsageLabel.percent(quota.remaining)
        return OverviewMetricSlot(
            label: label,
            value: expired ? "待更新" : (remaining == nil ? "—" : value),
            detail: detail,
            warning: !expired && (remaining ?? 100) < 15
        )
    }

    private var liveProgressStatus: (status: String, detail: String?, active: Bool, attention: Bool) {
        let progress = telemetryHub.progress
        if let state = progress.activeTaskState {
            let needsAttention = state.phase == .waitingForApproval || state.phase == .waitingForInput
            return (progress.sourceHeadline, progress.latestActivityDetail ?? progress.activityStepLabel, true, needsAttention)
        }
        let label = telemetryHub.connectedSourcesLabel
        let detail = label.isEmpty
            ? "未连接本机开发软件"
            : "已接入 \(label)"
        return (progress.statusSummary.taskDescription, detail, false, false)
    }

    private func primaryActiveSessionMeta(at now: Date) -> (steps: Int, startedAt: Date?) {
        let activePhases: [CodexTaskPhase] = [.running, .waitingForApproval, .waitingForInput]
        if let agy = antigravity.snapshot?.sessions.first(where: { activePhases.contains($0.phase(at: now)) }) {
            return (agy.activities.count, agy.startedAt)
        }
        if let cdx = monitor.snapshot?.sessions.first(where: { activePhases.contains($0.phase(at: now)) }) {
            return (cdx.activities.count, cdx.startedAt)
        }
        if let cl = claudeCode.snapshot?.sessions.first(where: { activePhases.contains($0.phase(at: now)) }) {
            return (cl.activities.count, cl.startedAt)
        }
        if let gm = geminiCLI.snapshot?.sessions.first(where: { activePhases.contains($0.phase(at: now)) }) {
            return (gm.activities.count, gm.startedAt)
        }
        if let session = telemetryHub.thirdPartyReports.lazy.compactMap({ $0.activeSessions(at: now).first }).first {
            return (0, session.startedAt)
        }
        return (0, nil)
    }

    private static func stageSymbol(kind: CodexActivity.Kind?, needsAttention: Bool) -> String {
        if needsAttention { return "exclamationmark.triangle.fill" }
        switch kind {
        case .fileChange: return "doc.text"
        case .command: return "terminal"
        case .tool: return "wrench.and.screwdriver"
        case .thinking: return "sparkles"
        case .message: return "text.bubble"
        default: return "bolt.fill"
        }
    }
    #endif
}
