#if os(macOS)
import SwiftUI
import FillCore

struct MultiAccountWorkspaceView: View {
    @Environment(MultiAccountStore.self) private var multiAccount
    @Environment(CodexMonitorStore.self) private var monitor

    @AppStorage(CodexLogo.appKey) private var codexLogo = CodexLogo.classic
    @State private var showingPreferences = false
    @State private var removing: ManagedAccountProfile?

    private var resetDates: [Date] {
        multiAccount.profiles.filter { $0.provider == multiAccount.selectedProvider }
            .flatMap { $0.pools }
            .flatMap { [$0.fiveHour?.resetsAt, $0.weekly?.resetsAt].compactMap { $0 } }
    }

    var body: some View {
        @Bindable var store = multiAccount
        WorkspacePane {
            WorkspacePageMasthead(
                page: 11,
                title: "多账号",
                subtitle: "查看各账号余量与切换接力"
            ) {
                AgentSegments(
                    items: [.init(value: ManagedAccountProvider.codex, label: "Codex", image: NSImage(named: codexLogo.asset)),
                            .init(value: .antigravity, label: "Antigravity", image: NSImage(named: AgentIdentity.antigravity.asset))],
                    selection: $store.selectedProvider)
                    .accessibilityLabel("账号类型")
                    .frame(width: 224)
                    .accessibilityIdentifier("accounts.provider")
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
        } content: { width in
            PageTimeline(interval: 30, boundaries: resetDates) { tick in
                let now = max(tick, Date())
                VStack(alignment: .leading, spacing: 20) {
                    if !multiAccount.preferences.helperEnabled {
                        HStack {
                            Label("连接本机账号助手后可读取邮箱、套餐和余量。", systemImage: "person.crop.circle")
                                .font(.callout).foregroundStyle(.secondary)
                            Spacer()
                            Button("连接") { multiAccount.setHelperEnabled(true) }
                                .buttonStyle(ContinuumGlassButtonStyle())
                        }
                    }
                    if let feedback = multiAccount.lastFeedback {
                        feedbackStrip(feedback)
                    }

                    if let drift = multiAccount.lastDriftWarning {
                        warningStrip(drift)
                    }

                    WorkspaceDestination(multiAccount.selectedProvider) { active in
                        providerSection(active, width: width, now: now)
                    }
                }
            }
        }
        .onPageActivity(initial: true) { active in
            multiAccount.setAccountPageVisible(active)
        }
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
    private func providerSection(_ provider: ManagedAccountProvider, width: CGFloat, now: Date) -> some View {
        let isAPI = provider == .codex && (monitor.billing.route != nil || multiAccount.activeCodexAPI != nil)
        let accounts = isAPI ? [] : multiAccount.resolvedAccounts(for: provider, now: now)
        let others = accounts.filter { !$0.isActive }
        let recommendation = others.isEmpty ? nil : multiAccount.recommendation(for: provider, now: now)
        VStack(alignment: .leading, spacing: 18) {
            if let current = accounts.first(where: \.isActive) {
                accountRow(current, width: width, now: now)
                    .padding(WorkspaceMetrics.inset)
                    .background { ReadingSurface(radius: WorkspaceMetrics.radius, emphasized: true) }
            } else if !isAPI {
                ContinuumCard(padding: 22, cornerRadius: 20) {
                    HStack(spacing: 18) {
                        WorkspaceVesselEmblem(page: 11, size: 36)
                        VStack(alignment: .leading, spacing: 5) {
                            Text(accounts.isEmpty ? "连接 \(provider.displayName)" : "当前登录尚未确认")
                                .font(.title3.weight(.semibold))
                            Text("登录后查看邮箱、套餐与两段额度。").font(.callout).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 0)
                        ToolMark(id: provider == .codex ? "codex" : "antigravity", size: 36)
                    }
                }
            }

            if !others.isEmpty {
                HStack {
                    Text("其他登录").font(.headline)
                    Text(verbatim: String(others.count)).foregroundStyle(.secondary).monospacedDigit()
                    Spacer()
                }.padding(.top, 2)
                VStack(spacing: 0) {
                    ForEach(others) { account in
                        Divider()
                        accountRow(account, width: width, now: now, recommendation: recommendation)
                            .padding(.vertical, 17)
                            .padding(.horizontal, 4)
                    }
                    Divider()
                }
            }
            if provider == .codex {
                CodexAPIRoutesView(prominentLogin: accounts.isEmpty && !isAPI)
                if multiAccount.handoff != nil {
                    HStack {
                        Label(multiAccount.handoffStatus ?? "正在等待接力", systemImage: "arrow.triangle.2.circlepath")
                        Spacer()
                        Button("取消接力") { multiAccount.stopHandoff() }
                            .buttonStyle(ContinuumGlassButtonStyle())
                    }
                }
            } else {
                AccountLoginButton(provider: .antigravity, prominent: accounts.isEmpty)
                GuidedAntigravityTransfer()
            }
        }
    }

    private func accountRow(_ account: ResolvedManagedAccount, width: CGFloat, now: Date,
                            recommendation: AccountSwitchRecommendation? = nil) -> some View {
        let main = account.isActive
        let ready = account.provider == .codex
            ? multiAccount.preferences.allowCodexQuickSwitch && account.profile.hasVaultSnapshot
            : multiAccount.preferences.allowAntigravityGuidedSwitch
        let layout = width >= 724
            ? AnyLayout(HStackLayout(alignment: .center, spacing: 20))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 17))
        return VStack(alignment: .leading, spacing: main ? 18 : 11) {
            layout {
                HStack(spacing: main ? 16 : 11) {
                    ToolMark(id: account.provider == .codex ? "codex" : "antigravity", size: main ? 44 : 29)
                    VStack(alignment: .leading, spacing: 5) {
                        if main {
                            Label("正在使用", systemImage: "checkmark.circle.fill")
                                .font(.caption.weight(.medium)).foregroundStyle(.secondary)
                        }
                        Text(verbatim: multiAccount.displayName(account.profile))
                            .font(main ? .title2.weight(.semibold) : .body.weight(.semibold))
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
                        }.font(.callout).foregroundStyle(.secondary)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                VStack(alignment: .leading, spacing: 12) {
                    if account.provider == .antigravity && !account.pools.isEmpty {
                        ForEach(account.pools) { pool in
                            VStack(alignment: .leading, spacing: 6) {
                                Text(verbatim: pool.title).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                                levels(pool.fiveHour, pool.weekly, snapshot: account.profile.pools.first { $0.id == pool.id },
                                       prominent: main, now: now)
                            }
                        }
                    } else {
                        levels(account.fiveHour, account.weekly, snapshot: account.profile.pools.first,
                               prominent: main, now: now)
                    }
                }
                .frame(width: width >= 724 ? min(width * 0.48, 398) : nil, alignment: .leading)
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
            if resetDue { return "已到重置时间" }
            guard let window else { return "等待同步" }
            if let reset = window.resetsAt {
                if AppLocalization.isEnglish() { return "Resets " + accountTime(reset, now: now) }
                return "\(MultiAccountAdvisorEngine.shortClock(reset, now: now)) 重置"
            }
            if let fresh = window.freshnessLabel { return fresh }
            return "重置时间待定"
        }()

        return HStack(spacing: 10) {
            FillMark(remaining: estimate ? nil : remaining)
                .frame(width: prominent ? 43 : 27, height: prominent ? 43 : 27)
                .foregroundStyle(.primary)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: AppLocalization.localize(label)).font(.callout).foregroundStyle(BrandPalette.readingLabel)
                    .lineLimit(1).minimumScaleFactor(0.85)
                Text(verbatim: valueText)
                    .font(.system(pending ? .headline : (prominent ? .title : .title3), design: .rounded, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(BrandPalette.ink)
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

                    if ModuleLibrary.shared.activity {
                        PersistentHandoffControls()
                    } else {
                        Text("开启「实时活动」后，可设置 Codex 持续任务接力。").font(.callout).foregroundStyle(.secondary)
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
