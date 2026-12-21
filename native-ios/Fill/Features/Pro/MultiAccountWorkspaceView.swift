#if os(macOS)
import SwiftUI
import FillCore

/// Dedicated sidebar workspace for managing multiple Codex & Antigravity accounts:
/// - In-app browser login to add new accounts (isolated for Codex so active session is never disturbed)
/// - Side-by-side live remaining quota & reset time cards for every account
/// - One-click "立即切换" that swaps credentials and automatically restarts the app
/// - All switching policies tucked cleanly into the top-right "切换设置" sheet
struct MultiAccountWorkspaceView: View {
    @Environment(MultiAccountStore.self) private var multiAccount
    @Environment(CodexMonitorStore.self) private var monitor

    @AppStorage(CodexLogo.appKey) private var codexLogo = CodexLogo.classic
    @State private var provider: ManagedAccountProvider = .codex
    @State private var showingPreferences = false
    @State private var editingProfile: ManagedAccountProfile?
    @State private var draftAlias = ""
    @State private var draftTone: AccountAccentTone = .blue
    @State private var draftPrimary = false
    @State private var draftUsedElsewhere = false

    var body: some View {
        WorkspacePane(maxWidth: 1180) {
            HStack(spacing: 10) {
                AgentSegments(
                    items: [.init(value: ManagedAccountProvider.codex, label: "Codex", image: NSImage(named: codexLogo.asset)),
                            .init(value: .antigravity, label: "Antigravity", image: NSImage(named: AgentIdentity.antigravity.asset))],
                    selection: $provider)
                    .accessibilityLabel("账号类型")
                    .frame(maxWidth: 292)
                    .accessibilityIdentifier("accounts.provider")
                Spacer(minLength: 0)
                Button {
                    multiAccount.refreshAllAccountQuotas()
                } label: {
                    Image(systemName: "arrow.clockwise")
                        .frame(width: 16)
                        .symbolEffect(.pulse, isActive: multiAccount.isRefreshingQuotas)
                }
                .buttonStyle(ContinuumGlassButtonStyle(prominent: false))
                .disabled(multiAccount.isRefreshingQuotas || multiAccount.isSwitching)
                .accessibilityLabel("刷新全部额度").help("刷新全部额度")
                .accessibilityIdentifier("multi-account.refresh-all")

                Button {
                    showingPreferences = true
                } label: {
                    Label("切换设置", systemImage: "slider.horizontal.3")
                }
                .buttonStyle(ContinuumGlassButtonStyle(prominent: false))
                .accessibilityIdentifier("multi-account.open-preferences")
            }
        } content: { width in
            PageTimeline(interval: 30) { now in
                VStack(alignment: .leading, spacing: 20) {
                    if let feedback = multiAccount.lastFeedback {
                        feedbackStrip(feedback)
                    }

                    if let drift = multiAccount.lastDriftWarning {
                        warningStrip(drift)
                    }

                    SharedUsageNotices()
                    WorkspaceDestination(provider) { active in
                        providerSection(active, width: width, now: now)
                    }
                }
            }
        }
        .onPageActivity(initial: true) { active in
            if active {
                multiAccount.ensureHelperReadyOnDemand()
                multiAccount.requestProbe()
            }
        }
        .workspaceSheet(isPresented: $showingPreferences) {
            MultiAccountPreferencesSheet()
        }
        .workspaceSheet(item: $editingProfile) { profile in
            editAccountSheet(profile)
        }
    }

    // MARK: - Provider Section (Codex / Antigravity)

    private func providerSection(_ provider: ManagedAccountProvider, width: CGFloat, now: Date) -> some View {
        let isAPI = provider == .codex && monitor.billing.route != nil
        let accounts = isAPI ? [] : multiAccount.resolvedAccounts(for: provider, now: now)
        let rec = multiAccount.recommendation(for: provider, now: now)
        let columns = width < 720
            ? [GridItem(.flexible(), spacing: 14, alignment: .top)]
            : [GridItem(.flexible(), spacing: 14, alignment: .top), GridItem(.flexible(), spacing: 14, alignment: .top)]

        return VStack(alignment: .leading, spacing: 12) {
            // Keep API setup and sign-in together, above the account list.
            HStack(alignment: .center, spacing: 10) {
                Text(isAPI ? "当前 API" : (accounts.isEmpty ? "尚未登录" : "已保存 \(accounts.count) 个账号"))
                    .font(.title2.weight(.semibold)).foregroundStyle(BrandPalette.ink)
                Spacer(minLength: 8)

                Button {
                    multiAccount.loginAndAddAccount(provider: provider)
                } label: {
                    Label(
                        multiAccount.isAddingAccount
                            ? "等待浏览器登录…"
                            : (provider == .codex ? "登录 OpenAI" : "登录 Google"),
                        systemImage: "person.badge.plus"
                    )
                }
                .buttonStyle(ContinuumGlassButtonStyle(prominent: true))
                .controlSize(.small)
                .disabled(multiAccount.isAddingAccount || multiAccount.isSwitching || multiAccount.apiAction != nil)
                .accessibilityIdentifier("multi-account.login-add.\(provider.rawValue)")
            }

            if provider == .codex {
                CodexAPIRoutesView()
                if multiAccount.handoff != nil {
                    HStack {
                        Label(multiAccount.handoffStatus ?? "正在等待接力", systemImage: "arrow.triangle.2.circlepath")
                        Spacer()
                        Button("取消接力") { multiAccount.stopHandoff() }
                            .buttonStyle(ContinuumGlassButtonStyle())
                    }
                }
            } else {
                GuidedAntigravityTransfer()
            }
            if !isAPI {
                if let rec { recommendationBanner(rec, provider: provider) }
                LazyVGrid(columns: columns, alignment: .leading, spacing: 14) {
                    ForEach(accounts) { account in
                        accountCard(account, now: now)
                    }
                    if accounts.isEmpty { addSecondAccountCard(for: provider, existingCount: 0) }
                }
            }
        }
    }

    // MARK: - Account Card (Identical Visual Style for Codex & Antigravity)

    private func accountCard(_ account: ResolvedManagedAccount, now: Date) -> some View {
        let tone = account.tone.swiftUIColor
        let canSwitch: Bool = {
            if account.provider == .codex {
                return multiAccount.preferences.allowCodexQuickSwitch && account.profile.hasVaultSnapshot
            }
            return multiAccount.preferences.allowAntigravityGuidedSwitch
        }()

        return ContinuumCard(padding: 20, cornerRadius: 19, emphasized: account.isActive) {
            // Card top row
            HStack(alignment: .center, spacing: 8) {
                ToolMark(id: account.provider == .codex ? "codex" : "antigravity", size: 27)

                Text(account.alias)
                    .font(.headline)
                    .foregroundStyle(BrandPalette.ink)
                    .lineLimit(1).truncationMode(.middle)
                    .help(Text(verbatim: account.alias))

                if account.isActive {
                    Text("当前使用")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(BrandPalette.ink)
                        .padding(.horizontal, 7)
                        .padding(.vertical, 2)
                        .background(tone.opacity(0.14), in: Capsule())
                }

                if account.profile.isPrimary {
                    Image(systemName: "star.fill")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .help("主力号")
                }

                if account.profile.usedElsewhere {
                    Image(systemName: "laptopcomputer.and.iphone")
                        .font(.caption2)
                        .foregroundStyle(.secondary)
                        .help("这个号也在手机或网页上用")
                }

                Spacer(minLength: 4)

                Menu {
                    Button("改名与颜色…") {
                        beginEditing(account.profile)
                    }
                    Button(account.profile.isPrimary ? "取消主力号" : "设为主力号") {
                        multiAccount.updateAccount(id: account.id, isPrimary: !account.profile.isPrimary)
                    }
                    Toggle("这个号也在手机或网页上用", isOn: Binding(
                        get: { account.profile.usedElsewhere },
                        set: { multiAccount.updateAccount(id: account.id, usedElsewhere: $0) }
                    ))
                    if !account.isActive {
                        Button("仅标记为当前正在用") {
                            multiAccount.markActiveManually(provider: account.provider, accountID: account.id)
                        }
                    }
                    Divider()
                    Button("移除此账号", role: .destructive) {
                        multiAccount.removeAccount(id: account.id)
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                        .font(.subheadline)
                        .foregroundStyle(.secondary)
                }
                .menuStyle(.borderlessButton)
                .menuIndicator(.hidden)
                .fixedSize()
                .accessibilityIdentifier("multi-account.card.menu.\(account.id)")
            }

            // Live quota readout area (identical visual hierarchy for Codex & Antigravity)
            if account.provider == .antigravity && account.pools.count > 1 {
                VStack(alignment: .leading, spacing: 10) {
                    ForEach(account.pools) { pool in
                        VStack(alignment: .leading, spacing: 5) {
                            Text(pool.title)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            HStack(spacing: 14) {
                                quotaMetricBlock(label: "5 小时剩余", window: pool.fiveHour, tone: tone, now: now)
                                quotaMetricBlock(label: "7 天剩余", window: pool.weekly, tone: tone.opacity(0.8), now: now)
                            }
                        }
                    }
                }
            } else {
                HStack(spacing: 16) {
                    quotaMetricBlock(label: "5 小时剩余", window: account.fiveHour, tone: tone, now: now)
                    quotaMetricBlock(label: "7 天剩余", window: account.weekly, tone: tone.opacity(0.8), now: now)
                }
                .padding(.vertical, 2)
            }

            Divider().opacity(0.6)

            // Reserve the same height for the active status and the switch action.
            HStack(alignment: .center, spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(syncFooterText(for: account, now: now))
                        .font(.callout)
                        .monospacedDigit()
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }

                Spacer(minLength: 6)

                if account.isActive {
                    if account.provider == .codex && !account.profile.hasVaultSnapshot {
                        Button("保存此账号") {
                            multiAccount.captureCurrentCodexAccount()
                        }
                        .workspaceAction()
                        .controlSize(.small)
                    } else {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(tone)
                            .accessibilityLabel("当前账号")
                    }
                } else if canSwitch {
                    Button {
                        multiAccount.requestSwitch(provider: account.provider, to: account.id)
                    } label: {
                        Label(
                            multiAccount.isSwitching ? "切换重启中…" : "立即切换",
                            systemImage: "arrow.left.arrow.right"
                        )
                    }
                    .buttonStyle(ContinuumGlassButtonStyle(prominent: true))
                    .controlSize(.small)
                    .tint(tone)
                    .disabled(multiAccount.isSwitching || multiAccount.isAddingAccount)
                    .accessibilityIdentifier("multi-account.card.switch.\(account.id)")
                } else {
                    Button("登录以启用切换") {
                        multiAccount.loginAndAddAccount(provider: account.provider)
                    }
                    .workspaceAction()
                    .controlSize(.small)
                    .disabled(multiAccount.isAddingAccount)
                }
            }
            .frame(minHeight: 34)
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("multi-account.card.\(account.id)")
    }

    private func quotaMetricBlock(
        label: String,
        window: ResolvedAccountWindow?,
        tone: Color,
        now: Date
    ) -> some View {
        let inferred = window?.source == .inferred
        let remaining = (window?.remainingPercent).flatMap { $0.isFinite && (0...100).contains($0) ? $0 : nil }
        let low = (remaining ?? 100) <= 15
        let accent = low ? BrandPalette.warning : tone
        let estimate = inferred || window?.lowConfidence == true
        let valueText = remaining.map { (estimate ? "≈ " : "") + WorkspaceUsageLabel.percent($0) } ?? "—"
        let detailText: String = {
            guard let window else { return "等待同步" }
            if let reset = window.resetsAt {
                return "\(MultiAccountAdvisorEngine.shortClock(reset, now: now)) 重置"
            }
            if let fresh = window.freshnessLabel { return fresh }
            return window.source == .inferred ? "预计已重置" : "重置时间待定"
        }()

        return HStack(spacing: 10) {
            QuotaVessel(fraction: inferred ? nil : remaining.map { $0 / 100 }, tint: accent)
                .frame(width: 32, height: 60)
            VStack(alignment: .leading, spacing: 3) {
                Text(label).font(.callout).foregroundStyle(BrandPalette.readingLabel)
                    .lineLimit(1).minimumScaleFactor(0.85)
                Text(valueText)
                    .font(.system(.title, design: .rounded, weight: .semibold)).monospacedDigit()
                    .foregroundStyle(low ? BrandPalette.warning : BrandPalette.ink)
                    .lineLimit(1).minimumScaleFactor(0.70)
                    .modifier(NativeNumericFeedback())
                Text(detailText)
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(BrandPalette.readingLabel)
                    .lineLimit(1).minimumScaleFactor(0.82).help(detailText)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .accessibilityElement(children: .combine)
    }

    private func addSecondAccountCard(for provider: ManagedAccountProvider, existingCount: Int) -> some View {
        let title = existingCount == 0
            ? "添加第 1 个 \(provider.displayName) 账号"
            : "添加第 2 个 \(provider.displayName) 账号"
        let subtitle = provider == .codex
            ? "点击直接打开 OpenAI 官方登录页，登录信息自动保存在本软件中，不会打断当前正在用的账号。"
            : "点击打开 Google 账号选择页登录，自动记住该账号并同步实时剩余额度。"

        return Button {
            multiAccount.loginAndAddAccount(provider: provider)
        } label: {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "plus.circle.fill")
                        .font(.title3)
                        .foregroundStyle(BrandPalette.accent)
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(.primary)
                }

                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)

                Spacer(minLength: 4)

                HStack {
                    Text(provider == .codex ? "跳转 OpenAI 登录 →" : "跳转 Google 登录 →")
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BrandPalette.accent)
                    Spacer()
                }
            }
            .padding(18)
            .frame(maxWidth: .infinity, minHeight: 164, alignment: .topLeading)
            .background(Color.primary.opacity(0.025), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(BrandPalette.accent.opacity(0.32), style: StrokeStyle(lineWidth: 1.2, dash: [6, 4]))
            )
        }
        .buttonStyle(.plain)
        .disabled(multiAccount.isAddingAccount || multiAccount.isSwitching || multiAccount.apiAction != nil)
        .accessibilityIdentifier("multi-account.add-placeholder.\(provider.rawValue)")
    }

    private func recommendationBanner(_ rec: AccountSwitchRecommendation, provider: ManagedAccountProvider) -> some View {
        let actionable = rec.kind == .preventExhaustion || rec.kind == .preventWaste || rec.kind == .returnToPrimary
        let tint: Color = (rec.kind == .preventExhaustion || rec.kind == .preventWaste) ? BrandPalette.warning : BrandPalette.accent

        return HStack(spacing: 10) {
            Image(systemName: actionable ? "arrow.left.arrow.right.circle.fill" : "clock.arrow.2.circlepath")
                .font(.body.weight(.semibold))
                .foregroundStyle(tint)

            VStack(alignment: .leading, spacing: 2) {
                Text(rec.headline)
                    .font(.subheadline.weight(.semibold))
                Text(rec.reason)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }

            Spacer(minLength: 8)

            if actionable, let targetID = rec.targetAccountID {
                Button(multiAccount.isSwitching ? "切换中…" : "立即切换") {
                    multiAccount.requestSwitch(provider: provider, to: targetID)
                }
                .workspaceAction(prominent: true)
                .controlSize(.small)
                .tint(tint)
                .disabled(multiAccount.isSwitching || multiAccount.isAddingAccount)
            }
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .background(tint.opacity(0.085), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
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

    private func syncFooterText(for account: ResolvedManagedAccount, now: Date) -> String {
        if let synced = account.profile.lastSyncedAt {
            let age = now.timeIntervalSince(synced)
            if age < 90 {
                return account.provider == .codex ? "刚刚实时更新" : (account.isActive ? "刚刚实时更新" : "刚刚更新")
            }
            let clock = MultiAccountAdvisorEngine.shortClock(synced, now: now)
            if account.provider == .antigravity && !account.isActive {
                return "上次记录 \(clock) · 切过去自动刷新"
            }
            return "更新于 \(clock)"
        }
        return account.isActive ? "等待首次同步" : "暂未读取到额度"
    }

    private func beginEditing(_ profile: ManagedAccountProfile) {
        draftAlias = profile.alias
        draftTone = profile.tone
        draftPrimary = profile.isPrimary
        draftUsedElsewhere = profile.usedElsewhere
        editingProfile = profile
    }

    private func editAccountSheet(_ profile: ManagedAccountProfile) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("编辑「\(profile.alias)」")
                .font(.headline)

            VStack(alignment: .leading, spacing: 6) {
                Text("账号名称（仅自己看，比如：主力号 / 备用号）")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                TextField("主力号", text: $draftAlias)
                    .textFieldStyle(.roundedBorder)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("颜色标记")
                    .font(.caption)
                    .foregroundStyle(.secondary)
                HStack(spacing: 10) {
                    ForEach(AccountAccentTone.allCases) { tone in
                        Button {
                            draftTone = tone
                        } label: {
                            ZStack {
                                Circle()
                                    .fill(tone.swiftUIColor)
                                    .frame(width: 22, height: 22)
                                if draftTone == tone {
                                    Circle()
                                        .strokeBorder(Color.primary, lineWidth: 2)
                                        .frame(width: 28, height: 28)
                                }
                            }
                        }
                        .buttonStyle(.plain)
                        .help(tone.label)
                    }
                }
            }

            Toggle("设为主力号（「主力号优先」策略会优先用这个号）", isOn: $draftPrimary)
                .font(.subheadline)

            Toggle("这个号也在手机或网页上使用（剩余额度仅供参考）", isOn: $draftUsedElsewhere)
                .font(.subheadline)

            Divider()

            HStack {
                Spacer()
                Button("取消") { editingProfile = nil }
                    .keyboardShortcut(.cancelAction)
                Button("保存") {
                    multiAccount.updateAccount(
                        id: profile.id,
                        alias: draftAlias,
                        tone: draftTone,
                        isPrimary: draftPrimary,
                        usedElsewhere: draftUsedElsewhere
                    )
                    editingProfile = nil
                }
                .workspaceAction(prominent: true)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 380)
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
