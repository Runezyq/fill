#if os(macOS)
import SwiftUI
import FillCore

/// Calm, flat Porcelain Control-Center Menu Bar Popover aligned with DESIGN.md:
/// - Zero redundant standby boxes (single clean status header)
/// - Unified scannable quota rows with CapsuleQuotaMeter + exact reset timestamps
/// - Hides noisy zero-usage third-party rows; collapses idle display selector into compact bottom strip
struct LiveCapsulePopoverView: View {
    let model: LiveIslandStatusItemController.PopoverModel
    let onFocusHost: (DevTaskSource) -> Void
    let onSendPrompt: (DevTaskSource, String) -> AgentQuickDispatch.Outcome?
    let onOpenDashboard: () -> Void
    let onRefresh: () -> Void
    let onOpenSettings: () -> Void
    var onOpenAccounts: (ManagedAccountProvider) -> Void = { _ in }
    var onQuitApp: () -> Void = {}
    var onSetIdleBehavior: (DynamicIslandPreferences.IdleBehavior) -> Void = { _ in }

    @AppStorage(AppLocalization.storageKey) private var appLanguage = "system"
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var refreshing = false
    @State private var refreshPulse = 0
    @State private var attentionPulse = 0
    @State private var copiedBotStatus = false

    private var hairline: Color {
        BrandPalette.hairline(increasedContrast: contrast == .increased)
    }

    private var activeSessions: [LiveIslandStatusItemController.SessionItem] {
        model.sessions.filter {
            [.running, .waitingForApproval, .waitingForInput].contains($0.phase) || $0.needsApprovalOrElevation
        }
    }

    private var attentionSessions: [LiveIslandStatusItemController.SessionItem] {
        activeSessions.filter { $0.needsApprovalOrElevation }
    }

    private var runningOnlySessions: [LiveIslandStatusItemController.SessionItem] {
        activeSessions.filter { !$0.needsApprovalOrElevation }
    }

    private var idleSelection: Binding<DynamicIslandPreferences.IdleBehavior> {
        Binding(
            get: { model.idleBehavior },
            set: { onSetIdleBehavior($0) }
        )
    }

    var body: some View {
        TimelineView(.periodic(from: .now, by: 20)) { timeline in
            let now = timeline.date
            VStack(alignment: .leading, spacing: FillDesignTokens.space4) {
                headerBar

                if !attentionSessions.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(attentionSessions) { item in
                            attentionCard(item)
                        }
                    }
                }

                if !runningOnlySessions.isEmpty {
                    VStack(alignment: .leading, spacing: 6) {
                        ForEach(runningOnlySessions) { item in
                            activeTaskRow(item, now: now)
                        }
                    }
                }

                if let spend = model.apiSpend {
                    Rectangle().fill(hairline).frame(height: 1)
                    HStack(spacing: 8) {
                        ToolMark(id: "codex", size: 15)
                        Text("Codex · \(spend.route.name)")
                            .font(.callout.weight(.medium))
                            .foregroundStyle(BrandPalette.ink)
                            .lineLimit(1)
                        Spacer(minLength: 4)
                        Text(spend.amountLabel)
                            .font(.callout.weight(.semibold).monospacedDigit())
                            .foregroundStyle(BrandPalette.ink)
                    }
                }

                ForEach(model.notices) { notice in
                    Label(notice.text, systemImage: "bell.badge.fill")
                        .font(.caption)
                        .foregroundStyle(BrandPalette.quotaTight)
                        .fixedSize(horizontal: false, vertical: true)
                }

                if hasQuotaSection {
                    Rectangle().fill(hairline).frame(height: 1)
                    unifiedQuotaSection(now: now)
                }

                let meaningfulThirdParty = activeThirdPartyReports(now: now)
                if !meaningfulThirdParty.isEmpty {
                    Rectangle().fill(hairline).frame(height: 1)
                    thirdPartySection(reports: meaningfulThirdParty, now: now)
                }

                Rectangle().fill(hairline).frame(height: 1)
                bottomControlBar
            }
            .padding(FillDesignTokens.space5)
            .frame(width: 344)
            .background(BrandPalette.paper.opacity(scheme == .dark ? 0.55 : 0.72))
        }
        .environment(\.locale, AppLocalization.locale(for: appLanguage))
        .waterRipple(trigger: refreshPulse, tint: BrandPalette.studioSky, cornerRadius: 16)
        .onChange(of: attentionSessions.map(\.id)) { old, new in
            if new.count > old.count { attentionPulse &+= 1 }
        }
        .onChange(of: refreshing) { _, active in
            if active { refreshPulse &+= 1 }
        }
    }

    // MARK: - Single-Row Header (No Duplicate Standby Box)

    private var headerBar: some View {
        let count = activeSessions.count
        let hasAlert = !attentionSessions.isEmpty
        let tone: Color = hasAlert ? BrandPalette.quotaCritical : (count > 0 ? BrandPalette.signal : Color.secondary.opacity(0.65))
        let subtitle: String = {
            if hasAlert { return "点击下方卡片可直接切回审批" }
            if count > 0 { return "点击任务直接切回对应窗口" }
            return StandbyWhisper.line(
                remaining: model.standbyRemaining,
                hadRecentActivity: model.lastFinishedAt.map { Date().timeIntervalSince($0) < 900 } ?? false
            )
        }()

        return HStack(alignment: .center, spacing: 10) {
            ContinuumPulseDot(color: tone, active: count > 0, dotSize: 7)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(headerTitle(count: count, hasAlert: hasAlert))
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(BrandPalette.ink)
                    if count > 0 {
                        Text("\(count)")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(hasAlert ? BrandPalette.quotaCritical : BrandPalette.ink)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(
                                (hasAlert ? BrandPalette.quotaCritical : Color.primary).opacity(0.10),
                                in: Capsule()
                            )
                    }
                }
                Text(verbatim: AppLocalization.localize(subtitle))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 6)

            Button(action: triggerRefresh) {
                WaterRefreshGlyph(isRefreshing: refreshing, tint: BrandPalette.ink, fontSize: 11)
                    .frame(width: 26, height: 26)
                    .background(Color.primary.opacity(scheme == .dark ? 0.08 : 0.05), in: Circle())
            }
            .buttonStyle(WorkspacePressStyle())
            .disabled(refreshing)
            .help("立即刷新状态与额度")
            .accessibilityLabel("立即刷新")
            .accessibilityIdentifier("menu-bar.refresh")

            Button(action: onOpenDashboard) {
                Text("主界面")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(BrandPalette.pillActiveInk)
                    .padding(.horizontal, 11)
                    .frame(height: 26)
                    .background(BrandPalette.pillActiveFill, in: Capsule())
            }
            .buttonStyle(WorkspacePressStyle())
        }
    }

    private func headerTitle(count: Int, hasAlert: Bool) -> LocalizedStringKey {
        if hasAlert { return "等待审批" }
        if count > 1 { return "多项任务进行中" }
        if count == 1 { return "任务进行中" }
        return "当前空闲"
    }

    // MARK: - Approval & Active Rows

    private func attentionCard(_ item: LiveIslandStatusItemController.SessionItem) -> some View {
        Button { openTask(item) } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Image(systemName: item.isPrivilegeElevation ? "lock.shield.fill" : "exclamationmark.triangle.fill")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BrandPalette.quotaCritical)
                    Text(verbatim: item.source.displayName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BrandPalette.quotaCritical)
                    Text(item.isPrivilegeElevation ? "请求权限" : (item.phase == .waitingForApproval ? "等待审批" : "等待回复"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    Spacer(minLength: 4)
                    Image(systemName: "arrow.up.forward")
                        .font(.caption2.weight(.bold))
                        .foregroundStyle(BrandPalette.quotaCritical)
                }
                Text(AppLocalization.localize(item.permissionSummary ?? item.detail))
                    .font(.caption)
                    .foregroundStyle(BrandPalette.ink)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                BrandPalette.quotaCritical.opacity(scheme == .dark ? 0.14 : 0.08),
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(BrandPalette.quotaCritical.opacity(0.32), lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
        .waterRipple(trigger: attentionPulse, tint: BrandPalette.quotaCritical, cornerRadius: 10)
    }

    private func activeTaskRow(_ item: LiveIslandStatusItemController.SessionItem, now: Date) -> some View {
        Button { openTask(item) } label: {
            HStack(alignment: .center, spacing: 8) {
                ToolMark(id: item.source.rawValue, size: 17)
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 5) {
                        Text(verbatim: item.source.displayName)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(BrandPalette.ink)
                        if !item.source.isThirdParty {
                            Text(verbatim: item.title)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                    Text(AppLocalization.localize(item.detail))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                if let elapsed = elapsedText(for: item, now: now) {
                    Text(verbatim: elapsed)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                }
                Image(systemName: "arrow.up.forward")
                    .font(.caption2.weight(.semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 8)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                Color.nativeCardBackground,
                in: RoundedRectangle(cornerRadius: 10, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .strokeBorder(hairline, lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    // MARK: - Unified Quota Pools (Antigravity + Codex on One Crisp Grid)

    private var hasQuotaSection: Bool {
        model.fiveHourRemaining != nil
            || model.weeklyRemaining != nil
            || model.antigravityReport != nil
            || !model.multiAccountGroups.isEmpty
    }

    private func unifiedQuotaSection(now: Date) -> some View {
        let agyState = model.antigravityReport?.at(now)
        let agyIssue = agyState?.problems.first
        let codexGroup = model.multiAccountGroups.first { $0.provider == .codex }

        return VStack(alignment: .leading, spacing: 10) {
            if let agyIssue {
                Label(agyIssue.message, systemImage: "info.circle")
                    .font(.caption2)
                    .foregroundStyle(BrandPalette.quotaTight)
                    .lineLimit(2)
            }

            if let agyState {
                ForEach(agyState.pools) { pool in
                    let five = pool.fiveHour.current
                    let week = pool.weekly.current
                    let preferWeekly: Bool = {
                        if let w = week?.remaining, w <= 0.5 { return true }
                        if five?.remaining == nil && week?.remaining != nil { return true }
                        if let f = five?.remaining, let w = week?.remaining { return w < f }
                        return false
                    }()
                    let chosen = preferWeekly ? week : five
                    let badge = preferWeekly ? "7 天" : "5 小时"
                    quotaRow(
                        toolID: "antigravity",
                        title: "Antigravity · \(pool.title)",
                        windowBadge: badge,
                        remaining: chosen?.remaining,
                        resetsAt: chosen?.resetsAt,
                        trailingMeta: nil,
                        now: now,
                        action: onOpenDashboard
                    )
                }
            }

            if model.fiveHourRemaining != nil || model.weeklyRemaining != nil || codexGroup != nil {
                let five = model.fiveHourRemaining
                let week = model.weeklyRemaining
                let preferWeekly: Bool = {
                    if let w = week, w <= 0.5 { return true }
                    if five == nil && week != nil { return true }
                    if let f = five, let w = week { return w < f }
                    return false
                }()
                let chosenVal = preferWeekly ? week : five
                let chosenReset = preferWeekly ? model.weeklyResetsAt : model.fiveHourResetsAt
                let badge = preferWeekly ? "7 天" : "5 小时"
                let accountTag = codexGroup.map { "\($0.count) 账号" }
                quotaRow(
                    toolID: "codex",
                    title: "Codex",
                    windowBadge: badge,
                    remaining: chosenVal,
                    resetsAt: chosenReset,
                    trailingMeta: accountTag,
                    now: now,
                    action: {
                        if codexGroup != nil { onOpenAccounts(.codex) } else { onOpenDashboard() }
                    }
                )
            }
        }
    }

    private func quotaRow(
        toolID: String,
        title: String,
        windowBadge: String,
        remaining: Double?,
        resetsAt: Date?,
        trailingMeta: String?,
        now: Date,
        action: @escaping () -> Void
    ) -> some View {
        let tone = BrandPalette.quotaColor(for: remaining)
        let isUrgent = (remaining ?? 100) < 40
        let resetText: String = {
            guard let resetsAt, resetsAt > now else { return remaining == nil ? "待更新" : "重置待上报" }
            let cal = Calendar.current
            if cal.isDateInToday(resetsAt) {
                return "今天 " + resetsAt.formatted(.dateTime.hour().minute())
            }
            return resetsAt.formatted(.dateTime.month().day().hour().minute())
        }()

        return Button(action: action) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    ToolMark(id: toolID, size: 15)
                    Text(verbatim: title)
                        .font(.callout.weight(.medium))
                        .foregroundStyle(BrandPalette.ink)
                        .lineLimit(1)
                    Text(verbatim: windowBadge)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                    if let trailingMeta {
                        Text(verbatim: "· \(trailingMeta)")
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 4)
                    Text(verbatim: remaining.map { "\(Int($0.rounded()))%" } ?? "—")
                        .font(.callout.weight(.bold).monospacedDigit())
                        .foregroundStyle(isUrgent ? tone : BrandPalette.ink)
                }

                HStack(alignment: .center, spacing: 10) {
                    CapsuleQuotaMeter(remaining: remaining, height: 4)
                    Text(verbatim: resetText)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .fixedSize()
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Active Third-Party Only (Hide Zero-Usage Clutter)

    private func activeThirdPartyReports(now: Date) -> [AgentBridgeReport] {
        model.thirdPartyReports.filter { report in
            model.thirdPartyTodaySpendLabels[report.id] != nil
                || report.quotaWindows.contains(where: { $0.isCurrent(at: now) })
                || report.usage(for: now) != nil
        }
    }

    private func thirdPartySection(reports: [AgentBridgeReport], now: Date) -> some View {
        Button(action: onOpenDashboard) {
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(reports.prefix(3))) { report in
                    HStack(spacing: 6) {
                        Text(report.displayName)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(BrandPalette.ink)
                        Spacer(minLength: 4)
                        if let spend = model.thirdPartyTodaySpendLabels[report.id] {
                            Text("今日 \(spend)")
                                .font(.caption.weight(.semibold).monospacedDigit())
                                .foregroundStyle(BrandPalette.ink)
                        } else if let quota = report.quotaWindows.first(where: { $0.isCurrent(at: now) }) {
                            Text(verbatim: "\(quota.label) \(AgentBridgeUsageLabels.quotaValue(quota))")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        } else if let today = report.usage(for: now) {
                            Text(AgentBridgeUsageLabels.compactTokensAndRequests(today))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        }
                        Image(systemName: "chevron.right")
                            .font(.caption2)
                            .foregroundStyle(.tertiary)
                    }
                    .lineLimit(1)
                }
            }
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("agent-bridge.menu-bar-usage")
    }

    // MARK: - Compact Single-Row Bottom Strip (Idle Mode Rail + Quiet Utility Icons)

    private var bottomControlBar: some View {
        HStack(spacing: 8) {
            CohesiveSegmentedBar(
                items: [
                    .init(DynamicIslandPreferences.IdleBehavior.compactVessel, "小盏"),
                    .init(.keepExpanded, "展开"),
                    .init(.hide, "隐藏")
                ],
                selection: idleSelection,
                expandsHorizontally: false,
                label: "菜单栏空闲显示",
                compact: true
            )
            .fixedSize()

            Spacer(minLength: 4)

            popoverIconButton(
                symbol: copiedBotStatus ? "checkmark" : "doc.on.clipboard",
                help: "复制当前 Agent 进度与重置时间给 Bot",
                action: {
                    if QuotaResetAgentBridge.copyLiveProgressForPersonalAgent() {
                        copiedBotStatus = true
                        Task { @MainActor in
                            try? await Task.sleep(for: .seconds(1.8))
                            copiedBotStatus = false
                        }
                    }
                }
            )
            popoverIconButton(symbol: "gearshape", help: "设置", action: onOpenSettings)
            popoverIconButton(symbol: "power", help: "退出 盏 · Fill", action: onQuitApp)
        }
    }

    private func popoverIconButton(symbol: String, help: LocalizedStringKey, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 12, weight: .medium))
                .foregroundStyle(Color.primary.opacity(0.80))
                .frame(width: 28, height: 28)
                .background(
                    Color.primary.opacity(scheme == .dark ? 0.08 : 0.05),
                    in: Circle()
                )
        }
        .buttonStyle(WorkspacePressStyle())
        .help(help)
    }

    // MARK: - Helpers

    private func triggerRefresh() {
        guard !refreshing else { return }
        refreshing = true
        onRefresh()
        Task { @MainActor in
            try? await Task.sleep(for: .milliseconds(680))
            refreshing = false
        }
    }

    private func openTask(_ item: LiveIslandStatusItemController.SessionItem) {
        if item.source.isThirdParty {
            onOpenDashboard()
        } else {
            onFocusHost(item.source)
        }
    }

    private func elapsedText(for item: LiveIslandStatusItemController.SessionItem, now: Date) -> String? {
        guard let start = item.startedAt else { return nil }
        let sec = max(0, Int(now.timeIntervalSince(start)))
        if sec < 60 { return "\(sec)s" }
        let mins = sec / 60
        let rem = sec % 60
        if mins < 60 { return "\(mins)m \(rem)s" }
        return "\(mins / 60)h \(mins % 60)m"
    }
}
#endif
