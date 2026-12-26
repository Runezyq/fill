#if os(macOS)
import SwiftUI
import FillCore

struct MultiAccountWorkspaceView: View {
    @Environment(MultiAccountStore.self) private var multiAccount
    @Environment(CodexMonitorStore.self) private var monitor

    @State private var showingPreferences = false
    @State private var removing: ManagedAccountProfile?
    @State private var selectedAccountID: String?
    @State private var resetFeedback: String?

    private var resetDates: [Date] {
        multiAccount.profiles.filter { $0.provider == multiAccount.selectedProvider }
            .flatMap { $0.pools }
            .flatMap { [$0.fiveHour?.resetsAt, $0.weekly?.resetsAt].compactMap { $0 } }
    }

    var body: some View {
        @Bindable var store = multiAccount
        FixedWorkspacePane(headerHeight: 34) {
            WorkspaceActionStrip {
                AgentSegments(
                    items: [.init(value: ManagedAccountProvider.codex, label: "Codex", image: NSImage(named: CodexLogo.currentAsset)),
                            .init(value: .antigravity, label: "Antigravity", image: NSImage(named: AgentIdentity.antigravity.asset))],
                    selection: $store.selectedProvider)
                    .accessibilityLabel("账号类型")
                    .fixedSize(horizontal: true, vertical: false)
                    .accessibilityIdentifier("accounts.provider")
            } trailing: {
                Button {
                    multiAccount.refreshAllAccountQuotas()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .frame(width: 14)
                        .symbolEffect(.pulse, isActive: multiAccount.isRefreshingQuotas)
                }
                .buttonStyle(ContinuumGlassButtonStyle(prominent: false, size: .small))
                .disabled(multiAccount.isRefreshingQuotas || multiAccount.isSwitching)
                .accessibilityLabel("刷新全部额度").help("刷新全部额度")
                .accessibilityIdentifier("multi-account.refresh-all")

                Button {
                    showingPreferences = true
                } label: {
                    Label("切换设置", systemImage: "slider.horizontal.3")
                }
                .buttonStyle(ContinuumGlassButtonStyle(prominent: false, size: .small))
                .accessibilityIdentifier("multi-account.open-preferences")
            }
        } content: { width, height in
            PageTimeline(interval: 30, boundaries: resetDates) { tick in
                let now = max(tick, Date())
                VStack(alignment: .leading, spacing: 10) {
                    if let feedback = multiAccount.lastFeedback {
                        feedbackStrip(feedback)
                    }
                    if let drift = multiAccount.lastDriftWarning {
                        warningStrip(drift)
                    }

                    WorkspaceDestination(multiAccount.selectedProvider) { active in
                        providerSection(active, width: width, height: height, now: now)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                }
                .frame(width: width, height: height, alignment: .topLeading)
            }
        }
        .onPageActivity(initial: true) { active in
            multiAccount.setAccountPageVisible(active)
        }
        #if DEBUG
        .onAppear {
            if Bundle.main.bundleIdentifier == "app.fill.quota.localrun",
               ProcessInfo.processInfo.environment["FILL_PREVIEW_SUBTAB"] == "antigravity" {
                multiAccount.selectedProvider = .antigravity
            }
        }
        #endif
        .workspaceSheet(isPresented: $showingPreferences) {
            MultiAccountPreferencesSheet()
        }
        .confirmationDialog("从本机移除此账号？", isPresented: Binding(
            get: { removing != nil }, set: { if !$0 { removing = nil } }
        ), presenting: removing) { profile in
            Button("移除本机记录", role: .destructive) { multiAccount.removeAccount(id: profile.id) }
            Button("取消", role: .cancel) {}
        } message: { profile in
            Text(verbatim: multiAccount.accountCaption(profile) + "\n" + AppLocalization.localize("仅删除盏中保存的登录记录和切换凭据。"))
        }
    }

    @ViewBuilder
    private func providerSection(_ provider: ManagedAccountProvider, width: CGFloat, height: CGFloat, now: Date) -> some View {
        let deckWidth = width
        let usableW = max(1, deckWidth - 1)
        let leftW = usableW * 0.42
        let rightW = usableW - leftW
        let bannerH: CGFloat = (multiAccount.lastFeedback != nil ? 38 : 0) + (multiAccount.lastDriftWarning != nil ? 38 : 0)
        let usableH = max(320, height - bannerH)
        let isAPI = provider == .codex && (monitor.billing.route != nil || multiAccount.activeCodexAPI != nil)
        let accounts = isAPI ? [] : multiAccount.resolvedAccounts(for: provider, now: now)
        let others = accounts.filter { !$0.isActive }
        let recommendation = others.isEmpty ? nil : multiAccount.recommendation(for: provider, now: now)
        let focused = accounts.first { $0.id == selectedAccountID } ?? accounts.first(where: \.isActive) ?? accounts.first
        let focusedResetEntry: QuotaResetEntry? = {
            guard let focused else { return nil }
            let candidates: [(String, String, ResolvedAccountWindow?)] = {
                if provider == .antigravity && !focused.pools.isEmpty {
                    return focused.pools.flatMap { p in
                        [(p.title, "5h", p.fiveHour), (p.title, "7d", p.weekly)]
                    }
                }
                return [("Default", "5h", focused.fiveHour), ("Default", "7d", focused.weekly)]
            }()
            let best = candidates
                .filter { $0.2?.resetsAt != nil && ($0.2?.resetsAt ?? .distantPast) > now }
                .min { ($0.2?.remainingPercent ?? 999) < ($1.2?.remainingPercent ?? 999) }
            guard let best, let win = best.2 else { return nil }
            return QuotaResetEntry(
                id: "\(provider.rawValue):\(best.0):\(best.1)",
                agent: provider.displayName,
                pool: best.0,
                window: best.1,
                remainingPercent: win.remainingPercent,
                resetsAt: win.resetsAt,
                now: now
            )
        }()

        VStack(spacing: 0) {
            // ONE Unified Hairline-Split Account Board (Zero 3x Account/Quota Duplication!)
            HStack(alignment: .top, spacing: 0) {
                // Left 44%: Saved Accounts + Login/API Actions
                VStack(alignment: .leading, spacing: 14) {
                    HStack {
                        Text(verbatim: "\(provider.displayName) 账号")
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(BrandPalette.ink)
                        Spacer()
                        Text("\(accounts.count) 个已保存")
                            .font(.caption.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }

                    if accounts.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(isAPI ? "Codex 当前走 API 线路" : "尚未保存 \(provider.displayName) 账号")
                                .font(.callout.weight(.medium))
                                .foregroundStyle(BrandPalette.ink)
                            Text(isAPI ? "右侧可切换线路或切回 OpenAI 订阅。" : "登录后自动保存本机凭据与余量快照，方便随时切换接力。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(.vertical, 12)
                    } else {
                        VStack(alignment: .leading, spacing: 6) {
                            ForEach(accounts.prefix(5)) { account in
                                accountListRow(account: account, provider: provider, isSelected: account.id == focused?.id)
                                    .frame(height: 54)
                            }
                            let vaulted = accounts.filter { $0.profile.hasVaultSnapshot }.count
                            HStack(spacing: 6) {
                                Image(systemName: "lock.shield").font(.caption2).foregroundStyle(.tertiary)
                                Text(provider == .codex
                                     ? "本机保险箱已存快照 \(vaulted) / \(accounts.count)"
                                     : "切号后自动刷新新账号 5h / 7d 池余量")
                                    .font(.caption2)
                                    .foregroundStyle(.tertiary)
                                    .lineLimit(1)
                            }
                            .padding(.top, 2)
                        }
                    }

                    Spacer(minLength: 8)
                    Rectangle().fill(BrandPalette.hairline()).frame(height: 1)

                    if provider == .codex {
                        CodexAPIRoutesView(prominentLogin: accounts.isEmpty && !isAPI, mode: .actionsOnly)
                    } else {
                        AccountLoginButton(provider: .antigravity, prominent: accounts.isEmpty)
                    }
                }
                .padding(FillDesignTokens.space5)
                .frame(width: leftW, height: usableH, alignment: .topLeading)

                Rectangle()
                    .fill(BrandPalette.hairline())
                    .frame(width: 1, height: usableH)

                // Right 58%: Single Authoritative Selected Account Detail + Window Timeline + Handoff
                VStack(alignment: .leading, spacing: 14) {
                    if let focused {
                        focusedAccountHeader(focused, now: now, recommendation: recommendation)
                        Rectangle().fill(BrandPalette.hairline()).frame(height: 1)
                    }

                    HStack(spacing: 6) {
                        Text("窗口时间轴")
                            .font(.callout.weight(.semibold))
                            .foregroundStyle(BrandPalette.ink)
                        Spacer(minLength: 4)
                        if let entry = focusedResetEntry {
                            Button(resetFeedback ?? "加入 Things 3") {
                                if QuotaResetAgentBridge.openInThings3(entry) {
                                    resetFeedback = "已发至 Things 3"
                                    Task { @MainActor in
                                        try? await Task.sleep(for: .seconds(2))
                                        resetFeedback = nil
                                    }
                                }
                            }
                            .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                        }
                    }

                    windowTimelineBody(provider: provider, focused: focused, now: now)

                    Spacer(minLength: 8)
                    Rectangle().fill(BrandPalette.hairline()).frame(height: 1)

                    handoffAndHelperInset(provider: provider, recommendation: recommendation, now: now)

                    if provider == .codex {
                        Rectangle().fill(BrandPalette.hairline()).frame(height: 1)
                        CodexAPIRoutesView(prominentLogin: false, mode: .panelOnly)
                    }
                }
                .padding(FillDesignTokens.space5)
                .frame(width: rightW, height: usableH, alignment: .topLeading)
            }
            .frame(width: deckWidth, height: usableH, alignment: .topLeading)
            .background { ReadingSurface(radius: InstrumentMetrics.stageRadius, emphasized: true) }
        }
        .frame(width: width, height: usableH, alignment: .top)
    }

    private func focusedAccountHeader(
        _ account: ResolvedManagedAccount,
        now: Date,
        recommendation: AccountSwitchRecommendation?
    ) -> some View {
        let main = account.isActive
        let ready = account.provider == .codex
            ? multiAccount.preferences.allowCodexQuickSwitch && account.profile.hasVaultSnapshot
            : multiAccount.preferences.allowAntigravityGuidedSwitch
        return HStack(alignment: .center, spacing: 12) {
            ToolMark(id: account.provider == .codex ? "codex" : "antigravity", size: 32)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(verbatim: multiAccount.displayName(account.profile))
                        .font(.callout.weight(.semibold))
                        .foregroundStyle(BrandPalette.ink)
                        .lineLimit(1)
                        .privacySensitive()
                    if main {
                        Text("使用中")
                            .font(.caption2.weight(.medium))
                            .foregroundStyle(BrandPalette.signal)
                    }
                }
                Text(verbatim: "\(multiAccount.displayPlan(account.profile)) · \(AppLocalization.localize(syncFooterText(for: account, now: now)))")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            if main && account.provider == .codex && !account.profile.hasVaultSnapshot {
                Button("保存此账号") { multiAccount.captureCurrentCodexAccount() }
                    .buttonStyle(ContinuumGlassButtonStyle(size: .small))
            } else if !main {
                Button("切换") { multiAccount.requestSwitch(provider: account.provider, to: account.id) }
                    .buttonStyle(ContinuumGlassButtonStyle(prominent: recommendation?.targetAccountID == account.id, size: .small))
                    .disabled(!ready || multiAccount.isSwitching || multiAccount.isAddingAccount || multiAccount.apiAction != nil)
                    .accessibilityIdentifier("multi-account.card.switch.\(account.id)")
            }
            Menu {
                if multiAccount.preferences.strategy == .primaryFirst {
                    Button(account.profile.isPrimary ? "取消优先" : "优先使用") {
                        multiAccount.updateAccount(id: account.id, isPrimary: !account.profile.isPrimary)
                    }
                }
                Toggle("也在其他设备使用", isOn: Binding(
                    get: { account.profile.usedElsewhere },
                    set: { multiAccount.updateAccount(id: account.id, usedElsewhere: $0) }
                ))
                if !main {
                    Divider()
                    Button("从本机移除…", role: .destructive) { removing = account.profile }
                }
            } label: { Image(systemName: "ellipsis.circle").font(.body) }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityLabel("账号选项")
                .accessibilityIdentifier("multi-account.card.menu.\(account.id)")
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("multi-account.card.\(account.id)")
    }

    @ViewBuilder
    private func windowTimelineBody(provider: ManagedAccountProvider, focused: ResolvedManagedAccount?, now: Date) -> some View {
        if let focused {
            if provider == .antigravity && !focused.pools.isEmpty {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(focused.pools.prefix(3)) { pool in
                        let snapPool = focused.profile.pools.first { $0.id == pool.id }
                        windowTimelineRow(
                            title: "\(pool.title) · 5 小时",
                            window: pool.fiveHour,
                            snapshotReset: snapPool?.fiveHour?.resetsAt,
                            durationSeconds: 5 * 3600,
                            now: now
                        )
                    }
                }
            } else {
                let snapPool = focused.profile.pools.first
                VStack(alignment: .leading, spacing: 12) {
                    windowTimelineRow(
                        title: "5 小时窗口",
                        window: focused.fiveHour,
                        snapshotReset: snapPool?.fiveHour?.resetsAt,
                        durationSeconds: 5 * 3600,
                        now: now
                    )
                    windowTimelineRow(
                        title: "7 天窗口",
                        window: focused.weekly,
                        snapshotReset: snapPool?.weekly?.resetsAt,
                        durationSeconds: 7 * 86400,
                        now: now
                    )
                }
            }
        } else {
            Text("登录账号后，这里会按窗口起点与重置时间展示消耗进度。")
                .font(.caption).foregroundStyle(.secondary)
                .padding(.vertical, 6)
        }
    }

    private func handoffAndHelperInset(provider: ManagedAccountProvider, recommendation: AccountSwitchRecommendation?, now: Date) -> some View {
        let helperReady = multiAccount.isHelperConnected
        let quickSwitchOn = provider == .codex
            ? multiAccount.preferences.allowCodexQuickSwitch
            : multiAccount.preferences.allowAntigravityGuidedSwitch
        let earliestReset = resetDates.filter { $0 > now }.min()
        let adviceText: String = {
            if let recommendation, let text = advice(recommendation, ready: quickSwitchOn, now: now) {
                return text
            }
            if let earliestReset {
                return "最近重置 · \(accountTime(earliestReset, now: now))"
            }
            return "本机安全保存凭据，不上传云端"
        }()

        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text("接力与助手")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(BrandPalette.ink)
                Spacer(minLength: 4)
                if !helperReady {
                    Button(multiAccount.isStartingHelper ? "连接中…" : "连接") {
                        if multiAccount.preferences.helperEnabled {
                            multiAccount.ensureHelperReadyOnDemand()
                        } else {
                            multiAccount.setHelperEnabled(true)
                        }
                    }
                    .buttonStyle(ContinuumGlassButtonStyle(prominent: true, size: .small))
                    .disabled(multiAccount.isStartingHelper)
                } else {
                    HStack(spacing: 5) {
                        Circle().fill(BrandPalette.ink).frame(width: 5.5, height: 5.5)
                        Text("已连接").font(.caption2.weight(.medium)).foregroundStyle(.secondary)
                    }
                }
            }

            HStack {
                Text("切换策略").font(.caption2).foregroundStyle(.secondary)
                Spacer()
                Text(multiAccount.preferences.strategy.title)
                    .font(.caption2.weight(.semibold)).foregroundStyle(BrandPalette.ink)
            }
            HStack {
                Text(provider == .codex ? "一键切换" : "引导切换").font(.caption2).foregroundStyle(.secondary)
                Spacer()
                Text(quickSwitchOn ? "已允许" : "未开启")
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(quickSwitchOn ? BrandPalette.ink : .secondary)
            }
            Text(verbatim: AppLocalization.localize(adviceText))
                .font(.caption2.monospacedDigit())
                .foregroundStyle(.tertiary)
                .lineLimit(1)
        }
    }

    private func accountListRow(account: ResolvedManagedAccount, provider: ManagedAccountProvider, isSelected: Bool) -> some View {
        let fiveRem = account.fiveHour?.remainingPercent
        let weekRem = account.weekly?.remainingPercent
        return Button {
            selectedAccountID = account.id
        } label: {
            HStack(spacing: 9) {
                ToolMark(id: provider == .codex ? "codex" : "antigravity", size: 20)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: multiAccount.displayName(account.profile))
                        .font(.caption.weight(isSelected ? .semibold : .medium))
                        .foregroundStyle(BrandPalette.ink)
                        .lineLimit(1)
                    Text(verbatim: account.isActive ? "正在使用" : multiAccount.displayPlan(account.profile))
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 6)
                VStack(alignment: .trailing, spacing: 3) {
                    HStack(spacing: 4) {
                        Text("5h").font(.caption2).foregroundStyle(.tertiary)
                        CapsuleQuotaMeter(remaining: fiveRem, height: 3.5).frame(width: 44)
                        Text(verbatim: fiveRem.map { "\(Int($0.rounded()))%" } ?? "—")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(BrandPalette.quotaColor(for: fiveRem))
                            .frame(width: 30, alignment: .trailing)
                    }
                    HStack(spacing: 4) {
                        Text("7d").font(.caption2).foregroundStyle(.tertiary)
                        CapsuleQuotaMeter(remaining: weekRem, height: 3.5).frame(width: 44)
                        Text(verbatim: weekRem.map { "\(Int($0.rounded()))%" } ?? "—")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(BrandPalette.quotaColor(for: weekRem))
                            .frame(width: 30, alignment: .trailing)
                    }
                }
            }
            .padding(.horizontal, 10)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isSelected ? Color.primary.opacity(0.08) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func windowTimelineCard(provider: ManagedAccountProvider, focused: ResolvedManagedAccount?, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("窗口时间轴")
                    .font(.callout.weight(.semibold))
                    .foregroundStyle(BrandPalette.ink)
                Spacer()
                Text("已过时间 / 剩余额度")
                    .font(.caption2)
                    .foregroundStyle(.tertiary)
            }

            if let focused {
                if provider == .antigravity && !focused.pools.isEmpty {
                    FlexRowsLayout(minRow: 42, maxRow: 66, spacing: 8) {
                        ForEach(focused.pools.prefix(3)) { pool in
                            let snapPool = focused.profile.pools.first { $0.id == pool.id }
                            windowTimelineRow(
                                title: "\(pool.title) · 5 小时",
                                window: pool.fiveHour,
                                snapshotReset: snapPool?.fiveHour?.resetsAt,
                                durationSeconds: 5 * 3600,
                                now: now
                            )
                        }
                    }
                    .frame(maxHeight: .infinity, alignment: .center)
                } else {
                    let snapPool = focused.profile.pools.first
                    FlexRowsLayout(minRow: 46, maxRow: 74, spacing: 10) {
                        windowTimelineRow(
                            title: "5 小时窗口",
                            window: focused.fiveHour,
                            snapshotReset: snapPool?.fiveHour?.resetsAt,
                            durationSeconds: 5 * 3600,
                            now: now
                        )
                        windowTimelineRow(
                            title: "7 天窗口",
                            window: focused.weekly,
                            snapshotReset: snapPool?.weekly?.resetsAt,
                            durationSeconds: 7 * 86400,
                            now: now
                        )
                    }
                    .frame(maxHeight: .infinity, alignment: .center)
                }
            } else {
                Text("登录账号后，这里会按窗口起点与重置时间展示消耗进度。")
                    .font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
            }
        }
    }

    private func windowTimelineRow(title: String, window: ResolvedAccountWindow?, snapshotReset: Date?, durationSeconds: TimeInterval, now: Date) -> some View {
        let resetAt = window?.resetsAt ?? snapshotReset
        let resetDue = resetAt.map { $0 <= now } == true
        let remaining = (resetDue || window?.source == .inferred) ? nil : window?.remainingPercent
        let elapsedFraction: Double = {
            guard let resetAt, !resetDue else { return resetDue ? 1.0 : 0.0 }
            let start = resetAt.addingTimeInterval(-durationSeconds)
            return min(1, max(0, now.timeIntervalSince(start) / max(1, durationSeconds)))
        }()
        let startLabel: String = {
            guard let resetAt else { return "窗口起点" }
            return accountTime(resetAt.addingTimeInterval(-durationSeconds), now: now)
        }()
        let endLabel: String = {
            if resetDue { return "已过期 · 下次对话刷新" }
            guard let resetAt else { return "重置待定" }
            return "\(accountTime(resetAt, now: now)) 重置"
        }()
        let tone = BrandPalette.quotaColor(for: remaining)

        return VStack(alignment: .leading, spacing: 5) {
            HStack(spacing: 6) {
                Text(verbatim: AppLocalization.localize(title))
                    .font(.caption.weight(.medium))
                    .foregroundStyle(BrandPalette.ink)
                Spacer(minLength: 4)
                Text(verbatim: remaining.map { "余 \(Int($0.rounded()))%" } ?? (resetDue ? "待更新" : "—"))
                    .font(.caption.weight(.semibold).monospacedDigit())
                    .foregroundStyle(remaining.map { $0 < 40 ? tone : BrandPalette.ink } ?? .secondary)
            }
            GeometryReader { proxy in
                let w = max(1, proxy.size.width)
                let markerX = min(w - 4, max(4, w * CGFloat(elapsedFraction)))
                ZStack(alignment: .leading) {
                    if resetDue {
                        Capsule()
                            .strokeBorder(Color.secondary.opacity(0.32), style: StrokeStyle(lineWidth: 1, dash: [3, 3]))
                            .frame(height: 5)
                    } else {
                        Capsule().fill(Color.primary.opacity(0.08)).frame(height: 5)
                    }
                    if let remaining {
                        Capsule().fill(tone.opacity(0.78))
                            .frame(width: max(4, w * CGFloat(min(100, max(0, remaining)) / 100.0)), height: 5)
                    }
                    Circle()
                        .fill(resetDue ? Color.secondary : BrandPalette.ink)
                        .frame(width: 8, height: 8)
                        .overlay(Circle().strokeBorder(BrandPalette.paper, lineWidth: 1.5))
                        .offset(x: markerX - 4)
                }
            }
            .frame(height: 10)
            HStack {
                Text(verbatim: startLabel)
                Spacer()
                Text(verbatim: AppLocalization.localize(endLabel))
            }
            .font(.caption2.monospacedDigit())
            .foregroundStyle(.tertiary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
    }

    private func accountRow(_ account: ResolvedManagedAccount, width: CGFloat, now: Date,
                            recommendation: AccountSwitchRecommendation? = nil) -> some View {
        let main = account.isActive
        let ready = account.provider == .codex
            ? multiAccount.preferences.allowCodexQuickSwitch && account.profile.hasVaultSnapshot
            : multiAccount.preferences.allowAntigravityGuidedSwitch
        let layout = width >= 490
            ? AnyLayout(HStackLayout(alignment: .center, spacing: 18))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 14))
        return VStack(alignment: .leading, spacing: main ? 14 : 10) {
            layout {
                HStack(spacing: main ? 14 : 11) {
                    ToolMark(id: account.provider == .codex ? "codex" : "antigravity", size: main ? 38 : 28)
                    VStack(alignment: .leading, spacing: 4) {
                        if main {
                            Label("正在使用", systemImage: "checkmark.circle.fill")
                                .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                        }
                        Text(verbatim: multiAccount.displayName(account.profile))
                            .font(main ? .headline.weight(.semibold) : .body.weight(.semibold))
                            .lineLimit(2).truncationMode(.middle)
                            .fixedSize(horizontal: false, vertical: true)
                            .help(Text(verbatim: multiAccount.displayName(account.profile)))
                            .privacySensitive()
                        HStack(spacing: 6) {
                            Text(verbatim: multiAccount.displayPlan(account.profile))
                                .lineLimit(1).minimumScaleFactor(0.87)
                            if account.profile.isPrimary && multiAccount.preferences.strategy == .primaryFirst {
                                Image(systemName: "star.fill").help("优先使用")
                            }
                            if account.profile.usedElsewhere {
                                Image(systemName: "laptopcomputer.and.iphone").help("也在其他设备使用")
                            }
                        }.font(.caption).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: width >= 490 ? max(160, width * 0.38) : .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 10) {
                    if account.provider == .antigravity && !account.pools.isEmpty {
                        ForEach(account.pools) { pool in
                            VStack(alignment: .leading, spacing: 4) {
                                Text(verbatim: pool.title).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                                levels(pool.fiveHour, pool.weekly, snapshot: account.profile.pools.first { $0.id == pool.id },
                                       prominent: false, now: now)
                            }
                        }
                    } else {
                        levels(account.fiveHour, account.weekly, snapshot: account.profile.pools.first,
                               prominent: main, now: now)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            HStack(spacing: 12) {
                Text(verbatim: AppLocalization.localize(syncFooterText(for: account, now: now)))
                    .font(.caption).foregroundStyle(.secondary).lineLimit(2)
                Spacer(minLength: 6)
                if main && account.provider == .codex && !account.profile.hasVaultSnapshot {
                    Button("保存此账号") { multiAccount.captureCurrentCodexAccount() }.workspaceAction()
                } else if !main {
                    if let recommendation, recommendation.targetAccountID == account.id,
                       let advice = advice(recommendation, ready: ready, now: now) {
                        Text(verbatim: advice)
                            .font(.callout.weight(.medium)).multilineTextAlignment(.trailing)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    Button("切换") { multiAccount.requestSwitch(provider: account.provider, to: account.id) }
                        .buttonStyle(ContinuumGlassButtonStyle(size: .regular))
                        .disabled(!ready || multiAccount.isSwitching || multiAccount.isAddingAccount || multiAccount.apiAction != nil)
                        .help(ready ? "切换至此登录" : "请先登录并在切换设置中允许操作")
                        .accessibilityIdentifier("multi-account.card.switch.\(account.id)")
                }
                Menu {
                    if multiAccount.preferences.strategy == .primaryFirst {
                        Button(account.profile.isPrimary ? "取消优先" : "优先使用") {
                            multiAccount.updateAccount(id: account.id, isPrimary: !account.profile.isPrimary)
                        }
                    }
                    Toggle("也在其他设备使用", isOn: Binding(
                        get: { account.profile.usedElsewhere },
                        set: { multiAccount.updateAccount(id: account.id, usedElsewhere: $0) }
                    ))
                    if !main {
                        Divider()
                        Button("从本机移除…", role: .destructive) { removing = account.profile }
                    }
                } label: { Image(systemName: "ellipsis.circle").font(.body) }
                    .menuStyle(.borderlessButton)
                    .menuIndicator(.hidden)
                    .fixedSize()
                    .accessibilityLabel("账号选项")
                    .accessibilityIdentifier("multi-account.card.menu.\(account.id)")
            }
            .controlSize(.small)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("multi-account.card.\(account.id)")
    }

    private func levels(_ five: ResolvedAccountWindow?, _ week: ResolvedAccountWindow?,
                        snapshot: AccountQuotaPoolSnapshot?, prominent: Bool, now: Date) -> some View {
        HStack(spacing: 16) {
            quotaMetricBlock(label: "5 小时剩余", window: five, reset: snapshot?.fiveHour?.resetsAt, prominent: prominent, now: now)
            quotaMetricBlock(label: "7 天剩余", window: week, reset: snapshot?.weekly?.resetsAt, prominent: prominent, now: now)
        }
    }

    private func quotaMetricBlock(
        label: String,
        window: ResolvedAccountWindow?,
        reset: Date?,
        prominent: Bool,
        now: Date
    ) -> some View {
        let resetDue = reset.map { $0 <= now } == true
        let pending = resetDue || window?.source == .inferred
        let remaining = pending ? nil : window?.remainingPercent
        let estimate = window?.lowConfidence == true
        let valueText = remaining.map { (estimate ? "≈ " : "") + WorkspaceUsageLabel.percent($0) }
            ?? (pending ? AppLocalization.localize("待更新") : "—")
        let detailText: String = {
            if resetDue { return "已过期 · 下次刷新" }
            guard let window else { return "等待同步" }
            if let reset = window.resetsAt {
                if AppLocalization.isEnglish() { return "Resets " + accountTime(reset, now: now) }
                return "\(MultiAccountAdvisorEngine.shortClock(reset, now: now)) 重置"
            }
            if let fresh = window.freshnessLabel { return fresh }
            return "重置时间待定"
        }()

        let tone: Color = {
            if pending { return .secondary }
            if let remaining, remaining < 40 { return BrandPalette.quotaColor(for: remaining) }
            return BrandPalette.ink
        }()

        return HStack(spacing: 10) {
            FillMark(remaining: estimate ? nil : remaining)
                .frame(width: prominent ? 43 : 27, height: prominent ? 43 : 27)
                .foregroundStyle(pending ? Color.secondary.opacity(0.6) : tone)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: AppLocalization.localize(label)).font(.callout).foregroundStyle(BrandPalette.readingLabel)
                    .lineLimit(1).minimumScaleFactor(0.85)
                Text(verbatim: valueText)
                    .font(.system(pending ? .headline : (prominent ? .title : .title3), design: .rounded, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(tone)
                    .lineLimit(1).minimumScaleFactor(0.70)
                    .modifier(NativeNumericFeedback())
                Text(verbatim: AppLocalization.localize(detailText))
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(BrandPalette.readingLabel)
                    .lineLimit(1).minimumScaleFactor(0.82).help(detailText)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func advice(_ rec: AccountSwitchRecommendation, ready: Bool, now: Date) -> String? {
        let english = AppLocalization.isEnglish()
        let time = rec.recommendedAt.map { accountTime($0, now: now) }
        if rec.kind == .waitForRecovery, let time {
            return english ? "Expected back at \(time)" : "预计 \(time) 恢复"
        }
        guard ready else { return nil }
        switch rec.kind {
        case .preventWaste:
            return english ? "Use this weekly allowance first" : "周额度快重置了，可优先使用"
        case .preventExhaustion:
            return english ? "Current account running low" : "当前账号余量不足，建议切换"
        case .returnToPrimary:
            return english ? "Preferred account available" : "优先账号已可用"
        case .stayCurrent:
            return time.map { english ? "Suggested switch at \($0)" : "建议 \($0) 切换" }
        case .waitForRecovery, .passiveReference:
            return nil
        }
    }

    private func feedbackStrip(_ feedback: MultiAccountStore.FeedbackBanner) -> some View {
        let tone = feedback.isError ? BrandPalette.warning : BrandPalette.signal
        return HStack(spacing: 8) {
            Image(systemName: feedback.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                .foregroundStyle(tone)
            Text(feedback.message)
                .font(.caption)
                .foregroundStyle(.primary)
            Spacer()
            Button {
                multiAccount.clearFeedback()
            } label: {
                Image(systemName: "xmark")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(tone.opacity(0.09), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func warningStrip(_ text: String) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "exclamationmark.shield.fill")
                .foregroundStyle(BrandPalette.warning)
            Text(text)
                .font(.caption)
                .foregroundStyle(BrandPalette.warning)
            Spacer()
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(BrandPalette.warning.opacity(0.09), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func accountTime(_ date: Date, now: Date) -> String {
        if Calendar.current.isDate(date, inSameDayAs: now) { return date.formatted(.dateTime.hour().minute()) }
        return date.formatted(.dateTime.month(.abbreviated).day().hour().minute())
    }

    private func syncFooterText(for account: ResolvedManagedAccount, now: Date) -> String {
        if let synced = account.profile.lastSyncedAt {
            if now.timeIntervalSince(synced) < 90 { return "刚刚更新" }
            if AppLocalization.isEnglish() { return "Updated " + accountTime(synced, now: now) }
            let clock = MultiAccountAdvisorEngine.shortClock(synced, now: now)
            if account.provider == .antigravity && !account.isActive {
                return "上次记录 \(clock) · 切过去自动刷新"
            }
            return "更新于 \(clock)"
        }
        return account.isActive ? "等待首次同步" : "暂未读取到额度"
    }

}

struct AccountLoginButton: View {
    @Environment(MultiAccountStore.self) private var accounts
    let provider: ManagedAccountProvider
    let prominent: Bool

    var body: some View {
        Button { accounts.loginAndAddAccount(provider: provider) } label: {
            Label(accounts.isAddingAccount ? "等待浏览器登录…" :
                  (provider == .codex ? "登录 OpenAI" : "登录 Google"), systemImage: "person.badge.plus")
        }
        .buttonStyle(ContinuumGlassButtonStyle(prominent: prominent, size: .regular))
        .disabled(accounts.isAddingAccount || accounts.isSwitching || accounts.apiAction != nil)
        .accessibilityIdentifier("multi-account.login-add.\(provider.rawValue)")
    }
}

// MARK: - Dedicated Preferences Sheet (Opened from Multi-Account Top-Right Button)

struct MultiAccountPreferencesSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(MultiAccountStore.self) private var multiAccount

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Label("多账号切换设置", systemImage: "slider.horizontal.3")
                    .font(.headline)
                Spacer()
                Button("完成") { dismiss() }
                    .buttonStyle(ContinuumGlassButtonStyle(prominent: true))
                    .controlSize(.small)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    // 1. Strategy
                    VStack(alignment: .leading, spacing: 6) {
                        Text("什么时候提醒我切换")
                            .font(.subheadline.weight(.semibold))
                        CohesiveSegmentedBar(
                            items: AccountSwitchStrategy.allCases.map { .init($0, title: $0.title) },
                            selection: Binding(
                                get: { multiAccount.preferences.strategy },
                                set: { multiAccount.setStrategy($0) }
                            ),
                            expandsHorizontally: true
                        )
                        Text(multiAccount.preferences.strategy.subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Divider()

                    // 2. Codex interrupt handling
                    VStack(alignment: .leading, spacing: 6) {
                        Text("切换 Codex 时如果正在干活")
                            .font(.subheadline.weight(.semibold))
                        CohesiveSegmentedBar(
                            items: CodexSwitchInterruptPolicy.allCases.map { .init($0, title: $0.title) },
                            selection: Binding(
                                get: { multiAccount.preferences.codexInterruptPolicy },
                                set: { multiAccount.setCodexInterruptPolicy($0) }
                            ),
                            expandsHorizontally: true
                        )
                        Text(multiAccount.preferences.codexInterruptPolicy.subtitle)
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Divider()

                    // 3. Per-software switches
                    VStack(spacing: 12) {
                        preferenceToggle(
                            title: "开启后台自动同步与一键切换",
                            subtitle: multiAccount.isHelperConnected
                                ? "后台服务已就绪，所有登录信息仅保存在本机，不会上传云端。"
                                : "打开后自动在后台启动，无需终端命令。",
                            isOn: Binding(
                                get: { multiAccount.preferences.helperEnabled },
                                set: { multiAccount.setHelperEnabled($0) }
                            )
                        )
                        preferenceToggle(
                            title: "允许一键切换 Codex 并自动重启",
                            subtitle: "点「立即切换」后自动换号并重开 Codex 窗口。",
                            isOn: Binding(
                                get: { multiAccount.preferences.allowCodexQuickSwitch },
                                set: { multiAccount.setAllowCodexQuickSwitch($0) }
                            )
                        )
                        preferenceToggle(
                            title: "允许一键切换 Antigravity",
                            subtitle: "点「立即切换」后打开浏览器选择 Google 账号并重开 Antigravity。",
                            isOn: Binding(
                                get: { multiAccount.preferences.allowAntigravityGuidedSwitch },
                                set: { multiAccount.setAllowAntigravityGuidedSwitch($0) }
                            )
                        )
                    }
                }
                .padding(20)
            }
        }
        .frame(width: 500, height: 470)
    }

    private func preferenceToggle(title: String, subtitle: String, isOn: Binding<Bool>) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title).font(.subheadline.weight(.medium))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
        }
    }
}
#endif
