#if os(macOS)
import SwiftUI
import TokenfieldCore

/// Native macOS Menu Bar Popover aligned with macOS Control Center / System Settings typography:
/// uses standard semantic SwiftUI text styles (.headline / .body / .callout / .subheadline / .caption)
/// so sizing matches every native macOS system app automatically.
struct LiveCapsulePopoverView: View {
    let model: LiveIslandStatusItemController.PopoverModel
    let onFocusHost: (DevTaskSource) -> Void
    let onSendPrompt: (DevTaskSource, String) -> AgentQuickDispatch.Outcome?
    let onOpenDashboard: () -> Void
    let onRefresh: () -> Void
    let onOpenSettings: () -> Void
    var onSwitchAccount: (ManagedAccountProvider, String?) -> Void = { _, _ in }
    var onQuitApp: () -> Void = {}

    @AppStorage(AppLocalization.storageKey) private var appLanguage = "system"
    @Environment(\.colorScheme) private var scheme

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

    var body: some View {
        VStack(alignment: .leading, spacing: 11) {
            headerBar

            if !attentionSessions.isEmpty {
                VStack(alignment: .leading, spacing: 8) {
                    ForEach(attentionSessions) { item in
                        attentionCard(item)
                    }
                }
            }

            if !runningOnlySessions.isEmpty {
                VStack(alignment: .leading, spacing: 7) {
                    ForEach(runningOnlySessions) { item in
                        activeTaskCard(item)
                    }
                }
            } else if attentionSessions.isEmpty {
                standbyCard
            }

            if let spend = model.apiSpend {
                Divider()
                VStack(alignment: .leading, spacing: 5) {
                    HStack {
                        Text("Codex · \(spend.route.name)").font(.subheadline.weight(.semibold)).lineLimit(1)
                        Spacer(minLength: 6)
                        Text("今日 · \(spend.source.rawValue)").font(.caption).foregroundStyle(.secondary)
                    }
                    HStack {
                        Text("\(spend.tokenLabel) Token")
                        Spacer()
                        Text(spend.amountLabel).fontWeight(.semibold)
                    }.monospacedDigit()
                }
            }
            ForEach(model.notices) { notice in
                Label(notice.text, systemImage: "bell.badge.fill")
                    .font(.caption).foregroundStyle(.orange).fixedSize(horizontal: false, vertical: true)
            }
            if hasQuotaSection {
                Divider()
                quotaStrip
            }

            if !model.multiAccountGroups.isEmpty {
                Divider()
                multiAccountSection
            }

            if !model.thirdPartyReports.isEmpty {
                Divider()
                TimelineView(.periodic(from: .now, by: 20)) { timeline in
                    thirdPartyQuotaStrip(now: timeline.date)
                }
            }

            Divider()

            footerBar
        }
        .padding(14)
        .frame(width: 356)
    }

    // MARK: - Header

    private var headerBar: some View {
        let count = activeSessions.count
        let hasAlert = !attentionSessions.isEmpty
        let tone: Color = hasAlert ? BrandPalette.warning : (count > 0 ? BrandPalette.accent : Color.secondary)

        return HStack(alignment: .center, spacing: 8) {
            ContinuumPulseDot(color: tone, active: count > 0, dotSize: 6.5)

            VStack(alignment: .leading, spacing: 1.5) {
                Text(headerTitle(count: count, hasAlert: hasAlert))
                    .font(.headline)
                    .foregroundStyle(.primary)
                if count == 0 || !activeSessions.contains(where: { $0.source.isThirdParty }) {
                    Text(AppLocalization.localize(count > 0 ? "点击任务可直接切回对应窗口" : "已连接 \(model.connectedSources)"))
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
            }

            Spacer(minLength: 6)

            if count > 0 {
                Text("\(count) 项")
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(tone)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3)
                    .background(tone.opacity(0.13), in: Capsule())
            }
        }
    }

    private func headerTitle(count: Int, hasAlert: Bool) -> LocalizedStringKey {
        if hasAlert { return "有待审批或权限请求" }
        if count > 1 { return "多项任务进行中" }
        if count == 1 { return "当前任务" }
        return "暂无进行中的任务"
    }

    // MARK: - Approval & Elevation Alert Card

    private func attentionCard(_ item: LiveIslandStatusItemController.SessionItem) -> some View {
        Button {
            openTask(item)
        } label: {
            VStack(alignment: .leading, spacing: 7) {
                HStack(alignment: .center, spacing: 6) {
                    Image(systemName: item.isPrivilegeElevation ? "lock.shield.fill" : "exclamationmark.triangle.fill")
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(BrandPalette.warning)

                    Text(item.source.displayName)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BrandPalette.warning)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(BrandPalette.warning.opacity(0.14), in: Capsule())

                    Text(item.isPrivilegeElevation ? "请求管理员权限" : (item.phase == .waitingForApproval ? "等待审批" : "等待回复"))
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BrandPalette.warning)

                    Spacer(minLength: 4)

                    HStack(spacing: 3) {
                        Text(item.source.isThirdParty ? LocalizedStringKey("详情") : "去处理")
                        Image(systemName: "arrow.up.forward")
                            .font(.caption2.weight(.bold))
                    }
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 8)
                    .padding(.vertical, 3.5)
                    .background(BrandPalette.warning, in: Capsule())
                }

                if !item.source.isThirdParty {
                    Text(item.title)
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                }

                Text(AppLocalization.localize(item.permissionSummary ?? item.detail))
                    .font(.callout)
                    .foregroundStyle(.primary.opacity(0.86))
                    .fixedSize(horizontal: false, vertical: true)
                    .lineLimit(3)
            }
            .padding(11)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                BrandPalette.warning.opacity(scheme == .dark ? 0.15 : 0.10),
                in: RoundedRectangle(cornerRadius: 12, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(BrandPalette.warning.opacity(0.40), lineWidth: 1)
            )
            .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(item.source.isThirdParty ? AppLocalization.tr("打开实时进度") : "点击直接切回 \(item.source.displayName) 审批或授权")
    }

    // MARK: - Running Task Card

    private func activeTaskCard(_ item: LiveIslandStatusItemController.SessionItem) -> some View {
        Button {
            openTask(item)
        } label: {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .center, spacing: 6) {
                    ToolMark(id: item.source.rawValue, size: 18)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(BrandPalette.accent)

                    Text(item.source.displayName)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(BrandPalette.accent)

                    if !item.source.isThirdParty {
                        Text("·")
                            .foregroundStyle(.tertiary)

                        Text(item.title)
                            .font(.body.weight(.semibold))
                            .foregroundStyle(.primary)
                            .lineLimit(1)
                    }

                    Spacer(minLength: 4)

                    if let elapsed = elapsedText(for: item, now: Date()) {
                        Text(elapsed)
                            .font(.caption)
                            .monospacedDigit()
                            .foregroundStyle(.secondary)
                    }
                }

                HStack(alignment: .center, spacing: 8) {
                    ContinuumWaveBars(color: BrandPalette.accent, active: true, barHeight: 10)

                    Text(AppLocalization.localize(item.detail))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                        .fixedSize(horizontal: false, vertical: true)

                    Spacer(minLength: 4)

                    Image(systemName: "arrow.up.forward.circle.fill")
                        .font(.body)
                        .foregroundStyle(BrandPalette.accent.opacity(0.85))
                }
            }
            .padding(10)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(
                Color.primary.opacity(scheme == .dark ? 0.08 : 0.045),
                in: RoundedRectangle(cornerRadius: 11, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 11, style: .continuous)
                    .strokeBorder(Color.primary.opacity(scheme == .dark ? 0.13 : 0.07), lineWidth: 0.75)
            )
            .contentShape(RoundedRectangle(cornerRadius: 11, style: .continuous))
        }
        .buttonStyle(.plain)
        .help(item.source.isThirdParty ? AppLocalization.tr("打开实时进度") : "点击切回 \(item.source.displayName) 窗口")
    }

    private var standbyCard: some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(BrandPalette.accent.opacity(0.12))
                    .frame(width: 28, height: 28)
                Image(systemName: "checkmark.circle.fill")
                    .font(.body)
                    .foregroundStyle(BrandPalette.accent)
            }
            VStack(alignment: .leading, spacing: 2) {
                Text("当前没有运行中的任务")
                    .font(.body.weight(.medium))
                    .foregroundStyle(.primary)
                Text("有新任务或审批请求时会自动亮起提醒。")
                    .font(.subheadline)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .padding(10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(
            Color.primary.opacity(scheme == .dark ? 0.07 : 0.04),
            in: RoundedRectangle(cornerRadius: 11, style: .continuous)
        )
    }

    // MARK: - Quota Strip

    private var hasQuotaSection: Bool {
        model.fiveHourRemaining != nil
            || model.weeklyRemaining != nil
            || model.antigravityReport != nil
    }

    private var quotaStrip: some View {
        let weeklyExhausted = model.weeklyRemaining.map { $0 <= 0 } ?? false
        return VStack(spacing: 6) {
            if weeklyExhausted {
                quotaChip(title: "Codex 5 小时剩余额度", value: "待周重置", warning: true)
            } else if let five = model.fiveHourRemaining {
                quotaChip(title: "Codex 5 小时剩余额度", value: "\(Int(five.rounded()))%", remaining: five, warning: five <= 20)
            }
            if let weekly = model.weeklyRemaining {
                quotaChip(title: "Codex 7 天剩余额度", value: "\(Int(weekly.rounded()))%", remaining: weekly, warning: weekly <= 20)
            }
            if let report = model.antigravityReport {
                AntigravityQuotaPanel(report: report, mode: .popover)
                    .padding(.top, 4)
            }
        }
    }

    private func quotaChip(title: LocalizedStringKey, value: String, remaining: Double? = nil, warning: Bool) -> some View {
        HStack(spacing: 8) {
            FillMark(remaining: remaining)
                .frame(width: 22, height: 22)
                .foregroundStyle(warning ? BrandPalette.warning : .primary)
            Text(title)
                .font(.subheadline)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
            Text(verbatim: value)
                .font(.headline)
                .monospacedDigit()
                .foregroundStyle(warning ? BrandPalette.warning : .primary)
                .fixedSize()
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(
            Color.primary.opacity(scheme == .dark ? 0.08 : 0.045),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
        .accessibilityElement(children: .combine)
    }

    private var multiAccountSection: some View {
        let now = Date()
        return VStack(alignment: .leading, spacing: 8) {
            ForEach(model.multiAccountGroups) { group in
                VStack(alignment: .leading, spacing: 5) {
                    HStack(spacing: 6) {
                        ToolMark(id: group.provider.rawValue, size: 18)
                            .font(.caption.weight(.semibold))
                            .foregroundStyle(BrandPalette.accent)
                        Text("\(group.provider.displayName) 多账号")
                            .font(.caption.weight(.semibold))
                        Spacer()
                        if let rec = group.recommendation, rec.urgentWithinOneHour, let at = rec.recommendedAt {
                            Text("⇄ \(MultiAccountAdvisorEngine.shortClock(at, now: now))")
                                .font(.caption2.weight(.semibold).monospacedDigit())
                                .foregroundStyle(BrandPalette.warning)
                        }
                    }

                    ForEach(group.accounts) { account in
                        HStack(spacing: 6) {
                            Circle()
                                .fill(account.tone.swiftUIColor)
                                .frame(width: 6, height: 6)
                            Text(account.alias)
                                .font(.caption.weight(account.isActive ? .semibold : .regular))
                                .lineLimit(1)
                            if account.isActive {
                                Text("当前")
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(account.tone.swiftUIColor)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(account.tone.swiftUIColor.opacity(0.13), in: Capsule())
                            }
                            Spacer(minLength: 4)
                            Text(account.fiveHour.map { "5h \(Int($0.remainingPercent.rounded()))%" } ?? "5h —")
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                            if let reset = account.nextResetAt {
                                Text(MultiAccountAdvisorEngine.shortClock(reset, now: now))
                                    .font(.caption2.monospacedDigit())
                                    .foregroundStyle(.tertiary)
                            }
                            if !account.isActive && group.canQuickSwitch {
                                Button("切换") {
                                    onSwitchAccount(group.provider, account.id)
                                }
                                .buttonStyle(.bordered)
                                .controlSize(.mini)
                                .disabled(group.isSwitching)
                            }
                        }
                    }

                    if let rec = group.recommendation {
                        Text(rec.headline)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                    }
                }
                .padding(.horizontal, 9)
                .padding(.vertical, 7)
                .background(
                    Color.primary.opacity(scheme == .dark ? 0.08 : 0.045),
                    in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                )
            }
        }
    }

    private func thirdPartyQuotaStrip(now: Date) -> some View {
        Button(action: onOpenDashboard) {
            VStack(alignment: .leading, spacing: 7) {
                ForEach(Array(model.thirdPartyReports.prefix(3))) { report in
                    HStack(spacing: 6) {
                        Text(report.displayName).fontWeight(.medium)
                        Spacer(minLength: 4)
                        if let spend = model.thirdPartyTodaySpendLabels[report.id] {
                            Text("今日 \(spend)")
                                .fontWeight(.semibold)
                                .foregroundStyle(BrandPalette.accent)
                                .monospacedDigit()
                        } else if let quota = report.quotaWindows.first(where: { $0.isCurrent(at: now) }) {
                            Text(quota.label).foregroundStyle(.secondary)
                            Text(AgentBridgeUsageLabels.quotaValue(quota)).monospacedDigit()
                        } else if let today = report.usage(for: now) {
                            Text(AgentBridgeUsageLabels.compactTokensAndRequests(today)).monospacedDigit()
                        } else if !report.quotaWindows.isEmpty {
                            Text("上次额度 · 待更新").foregroundStyle(.secondary)
                        } else {
                            Text("本机暂无今日用量").foregroundStyle(.secondary)
                        }
                        Image(systemName: "chevron.right").foregroundStyle(.tertiary)
                    }
                    .lineLimit(1)
                }
                if model.thirdPartyReports.count > 3 {
                    Text("查看全部第三方 Agent")
                        .foregroundStyle(BrandPalette.accent)
                }
            }
            .font(.caption)
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("agent-bridge.menu-bar-usage")
    }

    // MARK: - Footer

    private var footerBar: some View {
        Group {
            if #available(macOS 26.0, *) {
                GlassEffectContainer(spacing: 6) {
                    HStack(spacing: 7) {
                        Button(action: onOpenDashboard) {
                            Label("打开主界面", systemImage: "house")
                                .font(.subheadline.weight(.medium))
                        }
                        .buttonStyle(.glass)
                        .buttonBorderShape(.capsule)
                        .controlSize(.regular)

                        Spacer()

                        Button(action: onRefresh) {
                            Image(systemName: "arrow.clockwise")
                                .font(.subheadline)
                        }
                        .buttonStyle(.glass)
                        .buttonBorderShape(.capsule)
                        .controlSize(.small)
                        .help("刷新状态与额度")

                        Button(action: onOpenSettings) {
                            Image(systemName: "gearshape")
                                .font(.subheadline)
                        }
                        .buttonStyle(.glass)
                        .buttonBorderShape(.capsule)
                        .controlSize(.small)
                        .help("设置")

                        Button(action: onQuitApp) {
                            Image(systemName: "power")
                                .font(.subheadline)
                        }
                        .buttonStyle(.glass)
                        .buttonBorderShape(.capsule)
                        .controlSize(.small)
                        .help("退出 盏 · Fill")
                    }
                }
            } else {
                HStack(spacing: 7) {
                    Button(action: onOpenDashboard) {
                        Label("打开主界面", systemImage: "square.grid.2x2")
                            .font(.subheadline.weight(.medium))
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)

                    Spacer()

                    Button(action: onRefresh) {
                        Image(systemName: "arrow.clockwise")
                            .font(.subheadline)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("刷新状态与额度")

                    Button(action: onOpenSettings) {
                        Image(systemName: "gearshape")
                            .font(.subheadline)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("设置")

                    Button(action: onQuitApp) {
                        Image(systemName: "power")
                            .font(.subheadline)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.small)
                    .help("退出 盏 · Fill")
                }
            }
        }
    }

    // MARK: - Helpers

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
