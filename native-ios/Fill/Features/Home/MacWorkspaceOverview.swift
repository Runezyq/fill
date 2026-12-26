#if os(macOS)
import SwiftUI
import FillCore

// MARK: - Agent rows and details

struct OverviewMetricSlot: Equatable {
    let label: String
    let value: String
    let detail: String?
    let warning: Bool
}

struct OverviewDailyRhythmPoint: Identifiable {
    let date: Date
    let dayKey: String
    let tokens: Int64
    var id: String { dayKey }
}

struct OverviewAgentCardModel: Identifiable {
    let source: DevTaskSource
    let displayName: String
    let isConnected: Bool
    let isActive: Bool
    let needsAttention: Bool
    let statusBadge: String
    let statusDetail: String?
    var activeStageLabel: String? = nil
    var activeStageSymbol: String? = nil
    var activeStepCount: Int = 0
    var activeStartedAt: Date? = nil
    let firstRemainingFraction: Double?
    let secondRemainingFraction: Double?
    var firstResetAt: Date? = nil
    var secondResetAt: Date? = nil
    let primarySlot: OverviewMetricSlot
    let secondarySlot: OverviewMetricSlot?
    var antigravityReport: AntigravityQuotaReport? = nil
    var usageSummary: String? = nil
    var todayMetricLabel: String? = nil
    let stamp: String?
    var accountCount: Int = 0

    var id: String { source.rawValue }
}

// MARK: - Pool Projection Model

private struct QuotaPoolItem: Identifiable, Equatable {
    let id: String
    let cardID: String
    let source: DevTaskSource
    let agentName: String
    let poolTitle: String
    let windowBadge: String
    let remainingPercent: Double?
    let primaryResetEntry: QuotaResetEntry
    let secondaryResetEntry: QuotaResetEntry?
    let accountCount: Int
    let todaySummary: String?
}

private enum OverviewPanel: Hashable, CaseIterable {
    case quota
    case usage
    case sources
}

// MARK: - Horizontal-First Porcelain Instrument Overview (Zero Hollow Boxes, Zero Cramped Columns)

struct MacWorkspaceOverview: View {
    let width: CGFloat
    let agentCards: [OverviewAgentCardModel]
    let heatmapObservations: [CodexQuotaObservation]
    let heatmapUsages: [Usage]
    var dailyRhythm: [OverviewDailyRhythmPoint] = []
    let now: Date
    let liveActiveCount: Int
    let liveStatus: String
    let liveDetail: String?
    let liveActive: Bool
    let liveNeedsAttention: Bool
    var liveActivityKind: CodexActivity.Kind? = nil
    var liveStepCount: Int = 0
    var liveStartedAt: Date? = nil
    let primaryActiveSource: DevTaskSource?
    var onManageMultiAccounts: (DevTaskSource) -> Void = { _ in }
    let onOpenQuota: () -> Void
    let onOpenTrends: (() -> Void)?
    var onRefreshAgent: (DevTaskSource) async -> Void = { _ in }

    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    @State private var expandedSource: String?
    @State private var hoveredPoolID: String?
    @State private var refreshingAgents: Set<String> = []
    @State private var overviewPanel: OverviewPanel = .quota
    @State private var panelPulse = 0
    @State private var attentionPulse = 0
    @State private var refillPulse = 0
    @State private var actionFeedback: String?

    private var hairline: Color {
        BrandPalette.hairline(increasedContrast: contrast == .increased)
    }

    private var quotaPools: [QuotaPoolItem] {
        var items: [QuotaPoolItem] = []
        for card in agentCards {
            if let report = card.antigravityReport {
                let state = report.at(now)
                for pool in state.pools.prefix(2) {
                    let fiveSample = pool.fiveHour.current
                    let weekSample = pool.weekly.current
                    let fiveEntry = QuotaResetEntry(
                        id: "antigravity:\(pool.id):5h",
                        agent: "Antigravity",
                        pool: pool.title,
                        window: "5h",
                        remainingPercent: fiveSample?.remaining,
                        resetsAt: fiveSample?.resetsAt,
                        now: now
                    )
                    let weekEntry = QuotaResetEntry(
                        id: "antigravity:\(pool.id):7d",
                        agent: "Antigravity",
                        pool: pool.title,
                        window: "7d",
                        remainingPercent: weekSample?.remaining,
                        resetsAt: weekSample?.resetsAt,
                        now: now
                    )
                    let preferWeekly: Bool = {
                        if let w = weekSample?.remaining, w <= 0.5 { return true }
                        if fiveSample?.remaining == nil && weekSample?.remaining != nil { return true }
                        if let f = fiveSample?.remaining, let w = weekSample?.remaining { return w < f }
                        return false
                    }()
                    let primary = preferWeekly ? weekEntry : fiveEntry
                    let secondary: QuotaResetEntry? = {
                        let other = preferWeekly ? fiveEntry : weekEntry
                        return (other.remainingPercent != nil || other.resetsAt != nil) ? other : nil
                    }()
                    items.append(QuotaPoolItem(
                        id: "agy-\(pool.id)",
                        cardID: card.id,
                        source: .antigravity,
                        agentName: "Antigravity",
                        poolTitle: pool.title,
                        windowBadge: preferWeekly ? "7 天" : "5 小时",
                        remainingPercent: primary.remainingPercent,
                        primaryResetEntry: primary,
                        secondaryResetEntry: secondary,
                        accountCount: card.accountCount,
                        todaySummary: card.todayMetricLabel
                    ))
                }
            } else if card.source == .codex && (card.firstRemainingFraction != nil || card.secondRemainingFraction != nil || card.isConnected) {
                let fivePct = card.firstRemainingFraction.map { $0 * 100 }
                let weekPct = card.secondRemainingFraction.map { $0 * 100 }
                let fiveEntry = QuotaResetEntry(
                    id: "codex:default:5h",
                    agent: "Codex",
                    pool: "Default",
                    window: "5h",
                    remainingPercent: fivePct,
                    resetsAt: card.firstResetAt,
                    now: now
                )
                let weekEntry = QuotaResetEntry(
                    id: "codex:default:7d",
                    agent: "Codex",
                    pool: "Default",
                    window: "7d",
                    remainingPercent: weekPct,
                    resetsAt: card.secondResetAt,
                    now: now
                )
                let preferWeekly: Bool = {
                    if let w = weekPct, w <= 0.5 { return true }
                    if fivePct == nil && weekPct != nil { return true }
                    if let f = fivePct, let w = weekPct { return w < f }
                    return false
                }()
                let primary = preferWeekly ? weekEntry : fiveEntry
                let secondary: QuotaResetEntry? = {
                    let other = preferWeekly ? fiveEntry : weekEntry
                    return (other.remainingPercent != nil || other.resetsAt != nil) ? other : nil
                }()
                let winBadge = preferWeekly ? (fivePct == nil ? "7 天（5h 待更新）" : "7 天") : "5 小时"
                items.append(QuotaPoolItem(
                    id: "codex-main",
                    cardID: card.id,
                    source: .codex,
                    agentName: card.displayName,
                    poolTitle: "",
                    windowBadge: winBadge,
                    remainingPercent: primary.remainingPercent,
                    primaryResetEntry: primary,
                    secondaryResetEntry: secondary,
                    accountCount: card.accountCount,
                    todaySummary: card.todayMetricLabel
                ))
            } else if let first = card.firstRemainingFraction {
                let entry = QuotaResetEntry(
                    id: "\(card.id):primary",
                    agent: card.displayName,
                    pool: "Default",
                    window: card.primarySlot.label,
                    remainingPercent: first * 100,
                    resetsAt: card.firstResetAt,
                    now: now
                )
                items.append(QuotaPoolItem(
                    id: card.id,
                    cardID: card.id,
                    source: card.source,
                    agentName: card.displayName,
                    poolTitle: "",
                    windowBadge: card.primarySlot.label,
                    remainingPercent: first * 100,
                    primaryResetEntry: entry,
                    secondaryResetEntry: nil,
                    accountCount: card.accountCount,
                    todaySummary: card.todayMetricLabel
                ))
            }
        }
        return items
    }

    private var usageOnlyCards: [OverviewAgentCardModel] {
        let poolCardIDs = Set(quotaPools.map(\.cardID))
        return agentCards.filter { !poolCardIDs.contains($0.id) }
    }

    private var tightestPool: QuotaPoolItem? {
        quotaPools
            .filter { $0.remainingPercent != nil }
            .min { ($0.remainingPercent ?? 999) < ($1.remainingPercent ?? 999) }
            ?? quotaPools.first
    }

    private var primaryRemaining: Double? { tightestPool?.remainingPercent }

    private var panelSelection: Binding<OverviewPanel> {
        Binding(
            get: { overviewPanel },
            set: { switchOverviewPanel($0) }
        )
    }

    private func switchOverviewPanel(_ next: OverviewPanel, selecting sourceID: String? = nil) {
        withAnimation(FillMotion.panel(reduceMotion: reduceMotion)) {
            if let sourceID { expandedSource = sourceID }
            overviewPanel = next
            panelPulse &+= 1
        }
    }

    private func refresh(_ card: OverviewAgentCardModel) {
        guard !refreshingAgents.contains(card.id) else { return }
        refreshingAgents.insert(card.id)
        Task {
            await onRefreshAgent(card.source)
            await MainActor.run {
                _ = refreshingAgents.remove(card.id)
            }
        }
    }

    private func refreshAllAgents() {
        for card in agentCards { refresh(card) }
    }

    private func flashFeedback(_ text: String) {
        withAnimation(FillMotion.interactive(reduceMotion: reduceMotion)) {
            actionFeedback = text
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.2))
            if actionFeedback == text {
                withAnimation(FillMotion.gentleFade) {
                    actionFeedback = nil
                }
            }
        }
    }

    // MARK: - Body: Full-Bleed Fluid 2-Band Porcelain Workspace (Fills 100% Safe Canvas)

    var body: some View {
        let deckWidth = width
        GeometryReader { proxy in
            let availH = max(360, proxy.size.height)
            let gap = FillDesignTokens.space5
            let headerH: CGFloat = 34
            let bottomBandH = BentoGrid.clamp(availH * 0.34, min: 156, max: 248)
            let mainBandH = max(220, availH - headerH - bottomBandH - gap * 2)
            let subPanelH = max(160, mainBandH - 44)

            VStack(alignment: .leading, spacing: gap) {
                if !ModuleLibrary.shared.needsQuotas {
                    ModuleLibraryButton(introduction: true)
                }
                if ModuleLibrary.shared.spending {
                    SharedUsageNotices()
                }

                // Top 1-line utility strip directly on canvas
                topUtilityStrip

                // Band 1: Full-width Primary Flat Instrument Card (fills upper ~62%)
                mainPanelBand(deckWidth: deckWidth, bandH: mainBandH, subPanelH: subPanelH)

                // Band 2: Full-width Unified Hairline-Split Bottom Strip (fills lower ~34%)
                bottomTwinBand(deckWidth: deckWidth, height: bottomBandH)
            }
            .frame(width: deckWidth, height: availH, alignment: .topLeading)
        }
        .onChange(of: primaryRemaining) { old, new in
            if let old, let new, new > old + 0.5 { refillPulse &+= 1 }
        }
        .onChange(of: liveNeedsAttention) { _, attention in
            if attention { attentionPulse &+= 1; panelPulse &+= 1 }
        }
        #if DEBUG
        .onAppear {
            if Bundle.main.bundleIdentifier == "app.fill.quota.localrun" {
                switch ProcessInfo.processInfo.environment["FILL_PREVIEW_SUBTAB"] {
                case "usage": overviewPanel = .usage
                case "sources": overviewPanel = .sources
                default: break
                }
            }
        }
        #endif
    }

    // MARK: - Top Inline Utility Strip (Directly on Canvas, Zero Box Chrome)

    private var topUtilityStrip: some View {
        HStack(alignment: .center, spacing: 10) {
            CohesiveSegmentedBar(
                items: [
                    .init(OverviewPanel.quota, "额度"),
                    .init(OverviewPanel.usage, "用量"),
                    .init(OverviewPanel.sources, "来源")
                ],
                selection: panelSelection,
                expandsHorizontally: false,
                label: "概览面板",
                compact: true
            )
            .fixedSize()

            if ModuleLibrary.shared.activity && liveActive {
                liveInlinePill
            }

            Spacer(minLength: 8)

            if let feedback = actionFeedback {
                Text(verbatim: feedback)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(BrandPalette.ink)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 3)
                    .background(Color.primary.opacity(0.06), in: Capsule())
                    .transition(.opacity)
            }

            Button {
                NotificationCenter.default.post(name: .fillOpenAgentHub, object: nil)
            } label: {
                Label("Agent 联动", systemImage: "sparkles")
            }
            .buttonStyle(ContinuumGlassButtonStyle(size: .small))

            Button(action: refreshAllAgents) {
                Group {
                    if refreshingAgents.isEmpty {
                        Image(systemName: "arrow.clockwise").font(.caption.weight(.semibold))
                    } else {
                        WaterRefreshGlyph(isRefreshing: true, tint: BrandPalette.ink, fontSize: 11)
                    }
                }
                .frame(width: 14)
            }
            .buttonStyle(ContinuumGlassButtonStyle(size: .small))
            .disabled(refreshingAgents.count >= max(1, agentCards.count))
            .help("刷新全部")
            .accessibilityLabel("刷新全部")
            .accessibilityIdentifier("overview.refresh-all")
        }
        .frame(height: 34)
    }

    // MARK: - Compact Inline Summary Header Inside Main Card

    private var inlineQuotaSummaryRow: some View {
        let hero = tightestPool
        let pct = hero?.remainingPercent
        let en = AppLocalization.isEnglish()
        let quotaTone = BrandPalette.quotaColor(for: pct)
        let statusTone: Color = liveNeedsAttention ? BrandPalette.quotaCritical : quotaTone
        let isUrgent = liveNeedsAttention || (pct ?? 100) < 40
        let poeticState = PorcelainCopy.waterState(for: pct, english: en)
        let summaryLabel: String = {
            if liveNeedsAttention {
                return en ? "Waiting for approval · \(liveStatus)" : "等待审批 · \(AppLocalization.localize(liveStatus))"
            }
            if let hero, let pct {
                let poolPart = hero.poolTitle.isEmpty ? "" : " \(hero.poolTitle)"
                return en
                    ? "Tightest · \(hero.agentName)\(poolPart) \(Int(pct.rounded()))% · \(poeticState)"
                    : "最紧水位 · \(hero.agentName)\(poolPart) · \(poeticState)"
            }
            return en ? "Local AI Quota" : "本机订阅额度"
        }()

        return HStack(spacing: 10) {
            FillMark(remaining: pct, interactive: true)
                .foregroundStyle(isUrgent ? statusTone : BrandPalette.brandInk)
                .frame(width: 22, height: 22)

            Text(verbatim: summaryLabel)
                .font(.callout.weight(.medium))
                .foregroundStyle(isUrgent ? statusTone : BrandPalette.ink)
                .lineLimit(1)

            Spacer(minLength: 8)

            Text(overviewPanel == .quota
                 ? (en ? "Measured to the rim, quiet till reset" : "满盏有数，静候回流")
                 : "\(agentCards.count) 项来源")
                .font(.caption)
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
        .padding(.bottom, 2)
    }

    @ViewBuilder
    private var liveInlinePill: some View {
        let tone = liveNeedsAttention ? BrandPalette.quotaCritical : BrandPalette.ink
        Button {
            if let source = primaryActiveSource, !source.isThirdParty, HostAppActivator.activate(source: source) {
                return
            }
            onOpenQuota()
        } label: {
            HStack(spacing: 6) {
                ContinuumPulseDot(color: tone, active: true, dotSize: 6)
                Text(verbatim: AppLocalization.localize(liveNeedsAttention ? "待确认" : liveStatus))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(tone)
                    .lineLimit(1)
                Image(systemName: "arrow.up.forward")
                    .font(.system(size: 9, weight: .semibold))
                    .foregroundStyle(tone.opacity(0.75))
            }
            .padding(.horizontal, 11)
            .padding(.vertical, 6)
            .background(
                Capsule(style: .continuous)
                    .fill(liveNeedsAttention ? BrandPalette.quotaCritical.opacity(0.12) : Color.primary.opacity(scheme == .dark ? 0.08 : 0.05))
            )
        }
        .buttonStyle(WorkspacePressStyle())
        .accessibilityIdentifier("home.live-progress")
    }

    // MARK: - Band 1: Full-Width Main Flat Surface (Fills Assigned Vertical Share Cleanly)

    private func mainPanelBand(deckWidth: CGFloat, bandH: CGFloat, subPanelH: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            if overviewPanel == .quota {
                inlineQuotaSummaryRow
                Rectangle().fill(hairline).frame(height: 1)
            }

            Group {
                switch overviewPanel {
                case .quota:
                    quotaRowsBody
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                case .usage:
                    OverviewHistory(
                        now: now,
                        width: max(320, deckWidth - 40),
                        onOpen: onOpenQuota,
                        compact: true,
                        availableHeight: subPanelH
                    )
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    .accessibilityIdentifier("overview.panel.usage")
                case .sources:
                    sourcesStageBody(panelWidth: max(320, deckWidth - 40))
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
            }
            .transition(FillMotion.contentSwap(reduceMotion: reduceMotion))
        }
        .padding(FillDesignTokens.space5)
        .frame(width: deckWidth, height: bandH, alignment: .topLeading)
        .background { ReadingSurface(radius: InstrumentMetrics.stageRadius, emphasized: true) }
        .waterRipple(trigger: panelPulse, cornerRadius: InstrumentMetrics.stageRadius)
    }

    private var quotaRowsBody: some View {
        VStack(alignment: .leading, spacing: 0) {
            if quotaPools.isEmpty {
                HStack(spacing: 12) {
                    Text("尚未读取到订阅额度池，连接 Antigravity 或 Codex 后自动列出各窗口余量与重置时刻。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 8)
                    Button("打开账号连接", action: onOpenQuota)
                        .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                }
                .padding(.vertical, 18)
            } else {
                ForEach(Array(quotaPools.enumerated()), id: \.element.id) { index, pool in
                    if index > 0 {
                        Rectangle().fill(hairline).frame(height: 1)
                    }
                    spaciousPoolRow(pool)
                }
            }

            if !usageOnlyCards.isEmpty {
                Spacer(minLength: 4)
                Rectangle().fill(hairline).frame(height: 1)
                HStack(spacing: 10) {
                    Text("按量 / 日志来源")
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    ForEach(usageOnlyCards.prefix(4)) { card in
                        Button {
                            switchOverviewPanel(.sources, selecting: card.id)
                        } label: {
                            HStack(spacing: 6) {
                                ToolMark(id: card.id, size: 15)
                                Text(verbatim: card.displayName)
                                    .font(.caption.weight(.medium))
                                    .foregroundStyle(.secondary)
                                Text(verbatim: AppLocalization.localize(card.todayMetricLabel ?? card.primarySlot.value))
                                    .font(.caption.weight(.semibold).monospacedDigit())
                                    .foregroundStyle(BrandPalette.ink)
                            }
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(Color.primary.opacity(scheme == .dark ? 0.05 : 0.035), in: Capsule())
                        }
                        .buttonStyle(WorkspacePressStyle())
                    }
                    Spacer(minLength: 0)
                }
                .padding(.top, 10)
            }
        }
        .accessibilityIdentifier("overview.panel.quota")
    }

    private func spaciousPoolRow(_ pool: QuotaPoolItem) -> some View {
        let pct = pool.remainingPercent
        let isUrgent = (pct ?? 100) < 40
        let tone = BrandPalette.quotaColor(for: pct)
        let entry = pool.primaryResetEntry
        let hasFutureReset = entry.resetsAt.map { $0 > now } == true
        let isExpiredReset = entry.resetsAt != nil && !hasFutureReset
        let resetClock = hasFutureReset ? formattedResetMoment(entry.resetsAt) : nil
        let countdownText = hasFutureReset ? formattedCountdown(entry.resetsAt) : nil
        let isHovered = hoveredPoolID == pool.id
        let matchingCard = agentCards.first(where: { $0.id == pool.cardID })

        return HStack(alignment: .center, spacing: 16) {
            // Column 1: Identity + Progress Rail (generous width)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    ToolMark(id: pool.cardID, size: 17)
                    Text(verbatim: pool.agentName)
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(BrandPalette.ink)
                        .lineLimit(1)
                    if !pool.poolTitle.isEmpty {
                        Text(verbatim: "· \(pool.poolTitle)")
                            .font(.callout)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                    Text(verbatim: "· \(pool.windowBadge)")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
                CapsuleQuotaMeter(remaining: pct, height: 5)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            // Column 2: Bold Primary Percentage + Exact Reset Clock
            VStack(alignment: .trailing, spacing: 2) {
                Text(verbatim: pct.map { "\(Int($0.rounded()))%" } ?? "待更新")
                    .font(.system(size: 20, weight: .bold).monospacedDigit())
                    .foregroundStyle(isUrgent ? tone : BrandPalette.ink)
                    .lineLimit(1)
                if let resetClock {
                    let sub = countdownText.map { "\(resetClock) · \($0)" } ?? resetClock
                    Text(verbatim: sub)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                } else {
                    Text(isExpiredReset ? "已过期 · 点刷新更新" : "重置时间待上报")
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            .frame(minWidth: 164, alignment: .trailing)

            // Column 3: Apple HIG Progressive Disclosure — ONE quiet menu button per row (no 9-pill clutter!)
            Group {
                if hasFutureReset {
                    Menu {
                        Button("加入 Things 3") {
                            if QuotaResetAgentBridge.openInThings3(entry) {
                                flashFeedback("已打开 Things 3")
                            } else {
                                flashFeedback("未检测到 Things 3")
                            }
                        }
                        Button("发送到 Apple 提醒事项") {
                            if QuotaResetAgentBridge.queueReminderSync(entry) {
                                flashFeedback("已发送至提醒事项")
                            }
                        }
                        Button("生成日历提醒") {
                            if QuotaResetAgentBridge.openCalendarReminder(entry) {
                                flashFeedback("已生成日历提醒")
                            }
                        }
                        Divider()
                        Button("复制给 Dots / Muse / Bot") {
                            if QuotaResetAgentBridge.copyForPersonalAgent(entry) {
                                flashFeedback("已复制给 Bot")
                            }
                        }
                    } label: {
                        HStack(spacing: 4) {
                            Image(systemName: "bell.badge.plus")
                                .font(.caption2.weight(.semibold))
                            Text("提醒")
                                .font(.caption.weight(.medium))
                        }
                        .foregroundStyle(isUrgent ? tone : BrandPalette.ink)
                    } primaryAction: {
                        switch QuotaResetAgentBridge.autoSyncTarget {
                        case .reminders:
                            if QuotaResetAgentBridge.queueReminderSync(entry) {
                                flashFeedback("已发送至提醒事项")
                            }
                        case .calendar:
                            if QuotaResetAgentBridge.openCalendarReminder(entry) {
                                flashFeedback("已生成日历提醒")
                            }
                        default:
                            if QuotaResetAgentBridge.openInThings3(entry) {
                                flashFeedback("已打开 Things 3")
                            } else if QuotaResetAgentBridge.queueReminderSync(entry) {
                                flashFeedback("已发送至提醒事项")
                            }
                        }
                    }
                    .menuStyle(.borderlessButton)
                    .tint(isUrgent ? tone : BrandPalette.ink)
                    .fixedSize()
                    .padding(.horizontal, 10)
                    .frame(height: 28)
                    .background(
                        Capsule(style: .continuous)
                            .fill(isUrgent ? tone.opacity(scheme == .dark ? 0.16 : 0.10) : Color.primary.opacity(scheme == .dark ? 0.08 : 0.045))
                    )
                    .overlay(
                        Capsule(style: .continuous)
                            .strokeBorder(isUrgent ? tone.opacity(0.32) : hairline, lineWidth: 1)
                    )
                } else if let card = matchingCard {
                    Button {
                        refresh(card)
                    } label: {
                        HStack(spacing: 4) {
                            WaterRefreshGlyph(isRefreshing: refreshingAgents.contains(card.id), tint: BrandPalette.ink, fontSize: 10)
                            Text("刷新")
                        }
                    }
                    .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                    .disabled(refreshingAgents.contains(card.id))
                    .fixedSize()
                    .accessibilityIdentifier("overview.panel.refresh." + card.source.rawValue)
                }
            }
            .frame(minWidth: 82, alignment: .trailing)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 14)
        .background(
            RoundedRectangle(cornerRadius: 11, style: .continuous)
                .fill(isHovered ? Color.primary.opacity(scheme == .dark ? 0.045 : 0.026) : Color.clear)
        )
        .onHover { hovering in
            hoveredPoolID = hovering ? pool.id : (hoveredPoolID == pool.id ? nil : hoveredPoolID)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("home.agent.\(pool.source.rawValue)")
    }

    // MARK: - Band 2: Unified Single-Surface Hairline-Split Strip (14-Day Rhythm | Live Sync)

    private func bottomTwinBand(deckWidth: CGFloat, height: CGFloat) -> some View {
        let usable = max(1, deckWidth - 1)
        let leftW = usable * 0.60
        let rightW = usable - leftW

        return HStack(alignment: .top, spacing: 0) {
            rhythmCard
                .frame(width: leftW, height: height, alignment: .topLeading)
            Rectangle()
                .fill(hairline)
                .frame(width: 1, height: max(40, height - 32))
                .padding(.vertical, 16)
            personalAgentSyncCard
                .frame(width: rightW, height: height, alignment: .topLeading)
        }
        .frame(width: deckWidth, height: height, alignment: .topLeading)
        .background { ReadingSurface(radius: InstrumentMetrics.stageRadius, emphasized: false) }
    }

    private var rhythmCard: some View {
        let activeDays = dailyRhythm.filter { $0.tokens > 0 }
        let peakPoint = activeDays.max(by: { $0.tokens < $1.tokens })
        let maxTokens = max(Int64(1), peakPoint?.tokens ?? 1)
        let todayTokens = dailyRhythm.last?.tokens ?? 0

        return VStack(alignment: .leading, spacing: 10) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("近 14 日节律")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(BrandPalette.ink)
                Text(verbatim: todayTokens > 0 ? "今日 \(AntigravityQuotaBridgeSnapshot.formatTokens(todayTokens))" : "今日待命")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                if let onOpenTrends {
                    Button {
                        onOpenTrends()
                    } label: {
                        HStack(spacing: 3) {
                            Text(verbatim: "\(activeDays.count) 天活跃")
                            Image(systemName: "chevron.right").font(.system(size: 9, weight: .semibold))
                        }
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                } else {
                    Text(verbatim: "\(activeDays.count) 天活跃")
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                }
            }

            if activeDays.isEmpty {
                Text("开始使用本地编程 Agent 后，这里会自动记录近 14 日 Token 波动。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            } else {
                GeometryReader { barProxy in
                    let barAreaH = max(48, barProxy.size.height)
                    HStack(alignment: .bottom, spacing: 6) {
                        ForEach(dailyRhythm) { point in
                            let ratio = point.tokens > 0 ? max(0.14, min(1.0, Double(point.tokens) / Double(maxTokens))) : 0.08
                            let isPeak = point.id == peakPoint?.id
                            RoundedRectangle(cornerRadius: 3.5, style: .continuous)
                                .fill(
                                    point.tokens > 0
                                        ? (isPeak ? BrandPalette.ink : BrandPalette.ink.opacity(0.24 + ratio * 0.42))
                                        : Color.primary.opacity(scheme == .dark ? 0.10 : 0.08)
                                )
                                .frame(maxWidth: .infinity)
                                .frame(height: max(6, CGFloat(ratio) * barAreaH))
                                .help("\(point.dayKey)：\(AntigravityQuotaBridgeSnapshot.formatTokens(point.tokens)) Token")
                        }
                    }
                    .frame(width: barProxy.size.width, height: barAreaH, alignment: .bottom)
                }
                .frame(maxHeight: .infinity)
            }
        }
        .padding(FillDesignTokens.space5)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var personalAgentSyncCard: some View {
        let liveHeadline: String = {
            if liveActive {
                let d = liveDetail.map { " · \(AppLocalization.localize($0))" } ?? ""
                return AppLocalization.localize(liveStatus) + d
            }
            return "本地编码 Agent 当前待命中"
        }()

        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) {
                ContinuumPulseDot(
                    color: liveNeedsAttention ? BrandPalette.quotaCritical : (liveActive ? BrandPalette.signal : Color.secondary.opacity(0.45)),
                    active: liveActive,
                    dotSize: 6.5
                )
                Text("实时进度与联动")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(BrandPalette.ink)
                Spacer(minLength: 4)
            }

            Text(verbatim: liveHeadline)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)

            Spacer(minLength: 0)

            HStack(spacing: 8) {
                Button {
                    NotificationCenter.default.post(name: .fillOpenAgentHub, object: nil)
                } label: {
                    Text("自动同步设置")
                }
                .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                .fixedSize()

                Button {
                    if QuotaResetAgentBridge.copyLiveProgressForPersonalAgent() {
                        flashFeedback("已复制实时进度给 Bot")
                    }
                } label: {
                    Text("复制给 Bot")
                }
                .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                .fixedSize()
            }
        }
        .padding(FillDesignTokens.space5)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    // MARK: - Sources Sub-Panel inside Band 2

    private func sourcesStageBody(panelWidth: CGFloat) -> some View {
        let selectedCard = agentCards.first(where: { $0.id == expandedSource }) ?? agentCards.first
        return Group {
            if agentCards.isEmpty {
                Text("尚未连接本机 Agent。")
                    .font(.callout).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            } else {
                HStack(alignment: .top, spacing: 16) {
                    AdaptiveListBox(minRow: 42, maxRow: 52, spacing: 4) {
                        ForEach(agentCards) { card in
                            let selected = card.id == selectedCard?.id
                            Button {
                                withAnimation(FillMotion.selection(reduceMotion: reduceMotion)) {
                                    expandedSource = card.id
                                    panelPulse &+= 1
                                }
                            } label: {
                                HStack(spacing: 8) {
                                    ToolMark(id: card.id, size: 20)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(verbatim: card.displayName)
                                            .font(.callout.weight(selected ? .semibold : .medium))
                                            .foregroundStyle(BrandPalette.ink)
                                            .lineLimit(1)
                                        Text(verbatim: AppLocalization.localize(card.statusBadge))
                                            .font(.caption2)
                                            .foregroundStyle(card.needsAttention ? BrandPalette.quotaCritical : .secondary)
                                            .lineLimit(1)
                                    }
                                    Spacer(minLength: 4)
                                }
                                .padding(.horizontal, 10)
                                .padding(.trailing, 26)
                                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                                .background(
                                    RoundedRectangle(cornerRadius: 10, style: .continuous)
                                        .fill(selected ? Color.primary.opacity(scheme == .dark ? 0.085 : 0.05) : Color.clear)
                                )
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .overlay(alignment: .trailing) {
                                Button { refresh(card) } label: {
                                    WaterRefreshGlyph(
                                        isRefreshing: refreshingAgents.contains(card.id),
                                        tint: BrandPalette.ink,
                                        fontSize: 10
                                    )
                                    .frame(width: 22, height: 22)
                                }
                                .buttonStyle(WorkspacePressStyle())
                                .disabled(refreshingAgents.contains(card.id))
                                .accessibilityIdentifier("overview.refresh.row." + card.source.rawValue)
                                .padding(.trailing, 4)
                            }
                            .accessibilityIdentifier("overview.agent." + card.id)
                            .accessibilityValue(selected ? "已展开" : "已折叠")
                        }
                    }
                    .frame(width: max(220, panelWidth * 0.36), alignment: .topLeading)
                    .frame(maxHeight: .infinity, alignment: .topLeading)

                    Rectangle().fill(hairline).frame(width: 1)

                    if let card = selectedCard {
                        sourceDetailColumn(card)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                    }
                }
            }
        }
        .accessibilityIdentifier("overview.panel.sources")
    }

    private func sourceDetailColumn(_ card: OverviewAgentCardModel) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 10) {
                ToolMark(id: card.id, size: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: card.displayName)
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(BrandPalette.ink)
                    Text(verbatim: AppLocalization.localize(card.statusBadge))
                        .font(.caption)
                        .foregroundStyle(card.needsAttention ? BrandPalette.quotaCritical : .secondary)
                }
                Spacer(minLength: 6)
                Button { refresh(card) } label: {
                    WaterRefreshGlyph(isRefreshing: refreshingAgents.contains(card.id), tint: BrandPalette.ink, fontSize: 11)
                }
                .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                .accessibilityIdentifier("overview.refresh." + card.source.rawValue)
            }

            Rectangle().fill(hairline).frame(height: 1)

            if let report = card.antigravityReport {
                let state = report.at(now)
                VStack(alignment: .leading, spacing: 12) {
                    ForEach(state.pools.prefix(2)) { pool in
                        let five = pool.fiveHour.current?.remaining
                        let week = pool.weekly.current?.remaining
                        VStack(alignment: .leading, spacing: 5) {
                            HStack {
                                Text(verbatim: pool.title).font(.callout.weight(.medium)).foregroundStyle(BrandPalette.ink)
                                Spacer()
                                Text(verbatim: "5h \(five.map { "\(Int($0.rounded()))%" } ?? "—") · 7d \(week.map { "\(Int($0.rounded()))%" } ?? "—")")
                                    .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                            }
                            CapsuleQuotaMeter(remaining: [five, week].compactMap { $0 }.min(), height: 5)
                        }
                    }
                }
            } else {
                CraftMetricStrip(items: [
                    .init(card.primarySlot.label, value: card.primarySlot.value, detail: card.primarySlot.detail,
                          tone: card.primarySlot.warning ? BrandPalette.quotaCritical : BrandPalette.ink)
                ] + (card.secondarySlot.map {
                    [.init($0.label, value: $0.value, detail: $0.detail, tone: $0.warning ? BrandPalette.quotaCritical : BrandPalette.ink)]
                } ?? []))
            }

            if let usageSummary = card.usageSummary {
                Text(verbatim: AppLocalization.localize(usageSummary))
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 0)

            HStack(spacing: 8) {
                if card.accountCount > 1 {
                    Button { onManageMultiAccounts(card.source) } label: {
                        Label("查看 \(card.accountCount) 个账号", systemImage: "person.2")
                    }
                    .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                }
                Button {
                    if !card.source.isThirdParty, HostAppActivator.activate(source: card.source) { return }
                    onOpenQuota()
                } label: {
                    Label(card.isActive ? "切到窗口" : "打开活动看板", systemImage: "arrow.up.forward")
                }
                .buttonStyle(ContinuumGlassButtonStyle(size: .small))
            }
        }
    }

    // MARK: - Formatting Helpers

    private func formattedResetMoment(_ date: Date?) -> String? {
        guard let date else { return nil }
        let cal = Calendar.current
        let timeStr = date.formatted(.dateTime.hour(.twoDigits(amPM: .omitted)).minute(.twoDigits))
        if cal.isDateInToday(date) { return "今天 \(timeStr)" }
        if cal.isDateInTomorrow(date) { return "明天 \(timeStr)" }
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "zh_CN")
        fmt.dateFormat = "M月d日 HH:mm"
        return fmt.string(from: date)
    }

    private func formattedCountdown(_ date: Date?) -> String? {
        guard let date, date > now else { return nil }
        let seconds = Int(date.timeIntervalSince(now))
        let days = seconds / 86_400
        let hours = (seconds % 86_400) / 3600
        let mins = (seconds % 3600) / 60
        if days > 0 { return "\(days) 天 \(hours) 时后" }
        if hours > 0 { return String(format: "%02d:%02d 后", hours, mins) }
        return "\(max(1, mins)) 分钟后"
    }
}

// MARK: - Empty ledger

struct MacEmptyLedger: View {
    let onAdd: () -> Void

    var body: some View {
        ContinuumCard(padding: 22, cornerRadius: 18) {
            HStack(alignment: .center, spacing: 16) {
                WorkspaceVesselEmblem(page: 1, size: 36)
                VStack(alignment: .leading, spacing: 4) {
                    Text("还没有订阅与余额记录")
                        .font(.headline)
                        .foregroundStyle(BrandPalette.ink)
                        .accessibilityAddTraits(.isHeader)
                    Text("添加常用的 AI 订阅或按量余额，随时掌握本月支出与下次续费日期。")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 12)
                addButton
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var addButton: some View {
        Button(action: onAdd) {
            Label("添加服务", systemImage: "plus")
        }
        .buttonStyle(ContinuumGlassButtonStyle(prominent: true))
        .accessibilityIdentifier("home.empty-add-account")
    }
}
#endif
