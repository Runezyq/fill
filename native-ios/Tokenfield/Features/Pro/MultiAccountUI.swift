#if os(macOS)
import SwiftUI
import TokenfieldCore

extension AccountAccentTone {
    var swiftUIColor: Color {
        switch self {
        case .blue: return BrandPalette.accent
        case .teal: return BrandPalette.signal
        case .amber: return Color.orange
        case .purple: return Color.purple
        case .coral: return Color.pink
        case .slate: return Color.secondary
        }
    }
}

// MARK: - Overview Compact Multi-Account Section (Zero Sidebar Bloat)

struct OverviewMultiAccountSection: View {
    let provider: ManagedAccountProvider
    let accounts: [ResolvedManagedAccount]
    let recommendation: AccountSwitchRecommendation?
    let canQuickSwitch: Bool
    let isSwitching: Bool
    let now: Date
    let onSwitchTo: (String) -> Void
    let onMarkActive: (String) -> Void
    let onTogglePrimary: (String) -> Void
    let onManageAccounts: () -> Void

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Divider().opacity(0.6)

            HStack(spacing: 6) {
                Text("多个账号（\(accounts.count)）")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Spacer(minLength: 4)
                Button("管理") { onManageAccounts() }
                    .buttonStyle(WorkspacePressStyle())
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(BrandPalette.accent)
            }

            VStack(spacing: 6) {
                ForEach(accounts) { account in
                    accountRow(account)
                }
            }

            if let recommendation {
                recommendationStrip(recommendation)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("overview.multi-account.\(provider.rawValue)")
    }

    private func accountRow(_ account: ResolvedManagedAccount) -> some View {
        let toneColor = account.tone.swiftUIColor
        let fiveText = account.fiveHour.map { "\(Int($0.remainingPercent.rounded()))%" } ?? "—"
        let weekText = account.weekly.map { "\(Int($0.remainingPercent.rounded()))%" } ?? "—"
        let resetText: String = {
            if let r = account.nextResetAt {
                return "\(MultiAccountAdvisorEngine.shortClock(r, now: now)) 重置"
            }
            if let note = account.statusNote { return note }
            return "等待更新"
        }()

        return HStack(spacing: 8) {
            Circle()
                .fill(toneColor)
                .frame(width: 7, height: 7)

            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 5) {
                    Text(account.alias)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                    if account.isActive {
                        Text("当前")
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(toneColor)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1)
                            .background(toneColor.opacity(0.13), in: Capsule())
                    }
                    if account.profile.isPrimary {
                        Image(systemName: "star.fill")
                            .font(.system(size: 8.5))
                            .foregroundStyle(.secondary)
                            .help("主力号")
                    }
                    if account.profile.usedElsewhere {
                        Image(systemName: "laptopcomputer.and.iphone")
                            .font(.system(size: 9))
                            .foregroundStyle(.secondary)
                            .help("这个号也在手机或网页上用，剩余额度仅供参考")
                    }
                }

                Text(resetText)
                    .font(.caption2)
                    .monospacedDigit()
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
            }

            Spacer(minLength: 4)

            HStack(spacing: 6) {
                miniMeter(label: "5h", valueText: fiveText, percent: account.fiveHour?.remainingPercent, tone: toneColor)
                miniMeter(label: "7d", valueText: weekText, percent: account.weekly?.remainingPercent, tone: toneColor.opacity(0.75))
            }

            Menu {
                if !account.isActive {
                    if canQuickSwitch {
                        Button(provider == .codex ? "一键切换到这个账号" : "打开浏览器切换账号") {
                            onSwitchTo(account.id)
                        }
                        .disabled(isSwitching)
                    }
                    Button("标记为当前正在用的号") {
                        onMarkActive(account.id)
                    }
                }
                Button(account.profile.isPrimary ? "取消主力号" : "设为主力号") {
                    onTogglePrimary(account.id)
                }
                Divider()
                Button("管理全部账号…") {
                    onManageAccounts()
                }
            } label: {
                Image(systemName: "ellipsis.circle")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            .menuStyle(.borderlessButton)
            .menuIndicator(.hidden)
            .fixedSize()
            .accessibilityIdentifier("overview.multi-account.menu.\(account.id)")
        }
        .padding(.horizontal, 9)
        .padding(.vertical, 6)
        .background(
            account.isActive ? toneColor.opacity(0.065) : Color.primary.opacity(0.03),
            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
        )
    }

    private func miniMeter(label: String, valueText: String, percent: Double?, tone: Color) -> some View {
        let low = (percent ?? 100) <= 15
        return VStack(alignment: .trailing, spacing: 2) {
            HStack(spacing: 3) {
                Text(label)
                    .font(.system(size: 9.5, weight: .medium))
                    .foregroundStyle(.tertiary)
                Text(valueText)
                    .font(.caption2.weight(.semibold))
                    .monospacedDigit()
                    .foregroundStyle(low ? BrandPalette.warning : .primary)
            }
            ZStack(alignment: .leading) {
                Capsule().fill(Color.primary.opacity(0.08))
                if let percent {
                    Capsule()
                        .fill(low ? BrandPalette.warning : tone)
                        .frame(width: max(2, 34 * CGFloat(min(max(percent, 0), 100) / 100)))
                }
            }
            .frame(width: 34, height: 3)
        }
    }

    private func recommendationStrip(_ rec: AccountSwitchRecommendation) -> some View {
        let isActionable = rec.kind == .preventExhaustion || rec.kind == .preventWaste || rec.kind == .returnToPrimary
        let tint: Color = (rec.kind == .preventExhaustion || rec.kind == .preventWaste) ? BrandPalette.warning : BrandPalette.accent

        return HStack(alignment: .center, spacing: 8) {
            Image(systemName: isActionable ? "arrow.left.arrow.right.circle.fill" : "clock.arrow.2.circlepath")
                .font(.caption.weight(.semibold))
                .foregroundStyle(tint)

            VStack(alignment: .leading, spacing: 1.5) {
                Text(rec.headline)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.primary)
                    .lineLimit(1)
                Text(rec.reason)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: 4)

            if isActionable, let targetID = rec.targetAccountID, canQuickSwitch {
                Button(isSwitching ? "切换中…" : "一键切换") {
                    onSwitchTo(targetID)
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.mini)
                .tint(tint)
                .disabled(isSwitching)
                .accessibilityIdentifier("overview.multi-account.switch.\(provider.rawValue)")
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 7)
        .background(tint.opacity(0.08), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }
}

// MARK: - Settings Card (Plain Chinese, Zero Terminal, Full User Choices, Aligned Switches)

struct MultiAccountSettingsCard: View {
    @Environment(MultiAccountStore.self) private var multiAccount
    @State private var showingManagerSheet = false

    private var totalAccounts: Int {
        multiAccount.profiles(for: .codex).count + multiAccount.profiles(for: .antigravity).count
    }

    private var needsOnboardingGuide: Bool {
        multiAccount.profiles(for: .codex).count < 2 && multiAccount.profiles(for: .antigravity).count < 2
    }

    var body: some View {
        ContinuumCard(padding: 18, cornerRadius: 18) {
            HStack(alignment: .center) {
                SettingsCardHeader(title: "多账号与一键切换", symbol: "person.2")
                Spacer()
                Button("添加与管理账号") { showingManagerSheet = true }
                    .buttonStyle(ContinuumGlassButtonStyle(prominent: needsOnboardingGuide))
                    .controlSize(.small)
                    .accessibilityIdentifier("settings.multi-account.manage")
            }

            Text("同时查看 Codex 和 Antigravity 的多个账号剩余额度与重置时间，不用开终端，在应用内点一下就能换号。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            // 3-step plain-language onboarding card (auto-collapses once >=2 accounts are added)
            if needsOnboardingGuide {
                onboardingGuideBox
            }

            Divider()

            // Master switch (auto-launches in-app helper, zero terminal)
            settingsToggleRow(
                title: "开启多账号自动识别与一键切换",
                subtitle: "打开后自动在后台就绪，不用去终端敲任何命令；所有登录信息都只留在你这台 Mac 本地。",
                badgeText: helperStatusBadgeText,
                badgeColor: multiAccount.isHelperConnected ? BrandPalette.signal : .secondary,
                isOn: Binding(
                    get: { multiAccount.preferences.helperEnabled },
                    set: { multiAccount.setHelperEnabled($0) }
                ),
                accessibilityID: "settings.multi-account.helper-enabled"
            )

            if multiAccount.preferences.helperEnabled {
                VStack(spacing: 10) {
                    settingsToggleRow(
                        title: "允许一键切换 Codex",
                        subtitle: "点切换后自动切到另一个已记住的 Codex 账号，不用重复输密码。",
                        isOn: Binding(
                            get: { multiAccount.preferences.allowCodexQuickSwitch },
                            set: { multiAccount.setAllowCodexQuickSwitch($0) }
                        ),
                        accessibilityID: "settings.multi-account.allow-codex"
                    )

                    settingsToggleRow(
                        title: "允许一键切换 Antigravity",
                        subtitle: "点切换后会自动打开浏览器，点一下你想用的 Google 账号即可换好。",
                        isOn: Binding(
                            get: { multiAccount.preferences.allowAntigravityGuidedSwitch },
                            set: { multiAccount.setAllowAntigravityGuidedSwitch($0) }
                        ),
                        accessibilityID: "settings.multi-account.allow-antigravity"
                    )

                    if !multiAccount.isHelperConnected && !multiAccount.isStartingHelper {
                        HStack(spacing: 8) {
                            Text("后台切号服务未就绪")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                            Spacer()
                            Button("立即重试启动") {
                                multiAccount.launchEmbeddedHelperIfNeeded()
                            }
                            .buttonStyle(.bordered)
                            .controlSize(.small)
                        }
                    }
                }
                .padding(.top, 2)
            }

            Divider()

            // Strategy selector (user-selectable)
            VStack(alignment: .leading, spacing: 6) {
                Text("什么时候提醒我切换")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                CohesiveSegmentedBar(
                    items: AccountSwitchStrategy.allCases.map { .init($0, title: $0.title) },
                    selection: Binding(
                        get: { multiAccount.preferences.strategy },
                        set: { multiAccount.setStrategy($0) }
                    ),
                    expandsHorizontally: true
                )
                .accessibilityIdentifier("settings.multi-account.strategy")
                Text(multiAccount.preferences.strategy.subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            // Codex busy handling selector (user-selectable)
            VStack(alignment: .leading, spacing: 6) {
                Text("切换 Codex 时如果正在干活")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                CohesiveSegmentedBar(
                    items: CodexSwitchInterruptPolicy.allCases.map { .init($0, title: $0.title) },
                    selection: Binding(
                        get: { multiAccount.preferences.codexInterruptPolicy },
                        set: { multiAccount.setCodexInterruptPolicy($0) }
                    ),
                    expandsHorizontally: true
                )
                .accessibilityIdentifier("settings.multi-account.codex-policy")
                Text(multiAccount.preferences.codexInterruptPolicy.subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            if let feedback = multiAccount.lastFeedback {
                HStack(spacing: 6) {
                    Image(systemName: feedback.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                        .font(.caption)
                        .foregroundStyle(feedback.isError ? BrandPalette.warning : BrandPalette.signal)
                    Text(feedback.message)
                        .font(.caption2)
                        .foregroundStyle(feedback.isError ? BrandPalette.warning : .secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 6)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(
                    (feedback.isError ? BrandPalette.warning : BrandPalette.signal).opacity(0.08),
                    in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                )
            }

            HStack {
                let codexCount = multiAccount.profiles(for: .codex).count
                let agyCount = multiAccount.profiles(for: .antigravity).count
                Text("已记住：Codex \(codexCount) 个 · Antigravity \(agyCount) 个")
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                Spacer()
                if totalAccounts > 0 {
                    Button("记住当前 Codex 号") {
                        multiAccount.captureCurrentCodexAccount()
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.mini)
                }
            }
        }
        .sheet(isPresented: $showingManagerSheet) {
            MultiAccountManagementSheet()
        }
    }

    private var helperStatusBadgeText: String {
        if !multiAccount.preferences.helperEnabled { return "未开启" }
        if multiAccount.isHelperConnected { return "已就绪" }
        if multiAccount.isStartingHelper { return "启动中…" }
        return "待启动"
    }

    private var onboardingGuideBox: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text("3 步配好双账号（全程在应用内完成）")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.primary)

            guideStepRow(number: "1", text: "打开下方开关，系统会自动在后台准备好切换功能。")
            guideStepRow(number: "2", text: "点右上角「添加与管理账号」→ 点「记住当前账号」，保存你现在登的第 1 个号（如主力号）。")
            guideStepRow(number: "3", text: "在软件里切到第 2 个号后，回来再点一次「记住当前账号」（如备用号），以后就能一键切换。")
        }
        .padding(11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BrandPalette.accent.opacity(0.06), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
    }

    private func guideStepRow(number: String, text: String) -> some View {
        HStack(alignment: .top, spacing: 7) {
            Text(number)
                .font(.caption2.weight(.bold).monospacedDigit())
                .foregroundStyle(BrandPalette.accent)
                .frame(width: 16, height: 16)
                .background(BrandPalette.accent.opacity(0.14), in: Circle())
            Text(text)
                .font(.caption2)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func settingsToggleRow(
        title: String,
        subtitle: String,
        badgeText: String? = nil,
        badgeColor: Color = .secondary,
        isOn: Binding<Bool>,
        accessibilityID: String
    ) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(title)
                        .font(.subheadline.weight(.medium))
                    if let badgeText {
                        Text(badgeText)
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(badgeColor)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1)
                            .background(badgeColor.opacity(0.12), in: Capsule())
                    }
                }
                Text(subtitle)
                    .font(.caption2)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 8)
            Toggle("", isOn: isOn)
                .labelsHidden()
                .toggleStyle(.switch)
                .accessibilityIdentifier(accessibilityID)
        }
    }
}

// MARK: - Full Multi-Account Management Sheet (Guided, Plain Chinese, Zero Terminal)

struct MultiAccountManagementSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(MultiAccountStore.self) private var multiAccount
    @State private var selectedProvider: ManagedAccountProvider = .codex
    @State private var editingProfile: ManagedAccountProfile?
    @State private var draftAlias = ""
    @State private var draftTone: AccountAccentTone = .blue
    @State private var draftPrimary = false
    @State private var draftUsedElsewhere = false

    var body: some View {
        let now = Date()
        let accounts = multiAccount.resolvedAccounts(for: selectedProvider, now: now)
        let rec = multiAccount.recommendation(for: selectedProvider, now: now)

        VStack(spacing: 0) {
            // Header
            HStack(spacing: 12) {
                Image(systemName: "person.2.circle.fill")
                    .font(.title3)
                    .foregroundStyle(BrandPalette.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("管理多个账号")
                        .font(.headline)
                    Text("给每个账号起个好记的名字和颜色，系统会自动追踪各自几点重置并提示切换时间")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Button("完成") { dismiss() }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.small)
            }
            .padding(.horizontal, 20)
            .padding(.vertical, 14)

            Divider()

            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // Provider switcher + primary actions
                    HStack(spacing: 8) {
                        CohesiveSegmentedBar(items: ManagedAccountProvider.allCases.map {
                            .init($0, $0.displayName, agent: $0.rawValue)
                        }, selection: $selectedProvider, expandsHorizontally: true, label: "账号类型")
                        .frame(width: 262)
                        Spacer()
                        Button {
                            multiAccount.captureCurrentAccount(for: selectedProvider)
                        } label: {
                            Label("记住当前登录账号", systemImage: "person.badge.plus")
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)

                        Button {
                            _ = multiAccount.addManualAccount(provider: selectedProvider)
                        } label: {
                            Label("手动加一个", systemImage: "plus")
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }

                    // Contextual step-by-step guide tailored to Codex vs Antigravity
                    providerHowToCard(for: selectedProvider, existingCount: accounts.count)

                    if let rec {
                        HStack(spacing: 10) {
                            Image(systemName: "arrow.left.arrow.right.circle.fill")
                                .font(.body)
                                .foregroundStyle(BrandPalette.accent)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(rec.headline)
                                    .font(.subheadline.weight(.semibold))
                                Text(rec.reason)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .padding(12)
                        .background(BrandPalette.accent.opacity(0.08), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }

                    if accounts.isEmpty {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("还没有记住任何 \(selectedProvider.displayName) 账号")
                                .font(.subheadline.weight(.semibold))
                            Text("先点右上角「记住当前登录账号」把你现在正在用的第 1 个号加进来吧。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        .padding(16)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    } else {
                        VStack(spacing: 10) {
                            ForEach(accounts) { account in
                                detailAccountRow(account, now: now)
                            }
                        }
                    }

                    if let feedback = multiAccount.lastFeedback {
                        HStack(spacing: 8) {
                            Image(systemName: feedback.isError ? "exclamationmark.triangle.fill" : "checkmark.circle.fill")
                                .foregroundStyle(feedback.isError ? BrandPalette.warning : BrandPalette.signal)
                            Text(feedback.message)
                                .font(.caption)
                                .foregroundStyle(feedback.isError ? BrandPalette.warning : .primary)
                            Spacer()
                        }
                        .padding(10)
                        .background(
                            (feedback.isError ? BrandPalette.warning : BrandPalette.signal).opacity(0.08),
                            in: RoundedRectangle(cornerRadius: 10, style: .continuous)
                        )
                    }

                    if let drift = multiAccount.lastDriftWarning {
                        HStack(spacing: 8) {
                            Image(systemName: "exclamationmark.shield.fill")
                                .foregroundStyle(BrandPalette.warning)
                            Text(drift)
                                .font(.caption)
                                .foregroundStyle(BrandPalette.warning)
                        }
                        .padding(10)
                        .background(BrandPalette.warning.opacity(0.09), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                    }
                }
                .padding(20)
            }
        }
        .frame(minWidth: 660, minHeight: 520)
        .sheet(item: $editingProfile) { profile in
            editAccountSheet(profile)
        }
        .multiAccountSwitchAlert(store: multiAccount)
    }

    private func providerHowToCard(for provider: ManagedAccountProvider, existingCount: Int) -> some View {
        let title = provider == .codex
            ? "如何添加并一键切换 2 个 Codex 账号？"
            : "如何添加并一键切换 2 个 Antigravity 账号？"
        let steps: [String] = provider == .codex
            ? [
                "先在 Codex 里保持第 1 个号登录，点上方「记住当前登录账号」，改个名字（如「主力号」）。",
                "去 Codex 里换登你的第 2 个号，回来再点一次「记住当前登录账号」（如「备用号」）。",
                "两个号都记住后，以后随时点「一键切换」，不用再退出重输密码。"
            ]
            : [
                "先在 Antigravity 保持第 1 个号登录，点上方「记住当前登录账号」（如「主力号」）。",
                "切到你的第 2 个 Google 账号登录后，回来再点一次「记住当前登录账号」（如「备用号」）。",
                "以后点「一键切换」，会自动打开浏览器，点一下要换的 Google 账号即可完成切换。"
            ]

        return VStack(alignment: .leading, spacing: 6) {
            HStack(spacing: 6) {
                Image(systemName: existingCount >= 2 ? "checkmark.circle.fill" : "lightbulb.fill")
                    .font(.caption)
                    .foregroundStyle(existingCount >= 2 ? BrandPalette.signal : BrandPalette.accent)
                Text(existingCount >= 2 ? "已配好 \(existingCount) 个 \(provider.displayName) 账号，随时可一键切换" : title)
                    .font(.caption.weight(.semibold))
                Spacer()
                Text(multiAccount.isHelperConnected ? "切号服务已就绪" : (multiAccount.isStartingHelper ? "正在启动…" : "点记住账号时自动启动"))
                    .font(.caption2)
                    .foregroundStyle(multiAccount.isHelperConnected ? BrandPalette.signal : .secondary)
            }
            if existingCount < 2 {
                ForEach(Array(steps.enumerated()), id: \.offset) { idx, line in
                    HStack(alignment: .top, spacing: 6) {
                        Text("\(idx + 1).")
                            .font(.caption2.weight(.semibold).monospacedDigit())
                            .foregroundStyle(BrandPalette.accent)
                        Text(line)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                            .fixedSize(horizontal: false, vertical: true)
                    }
                }
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func detailAccountRow(_ account: ResolvedManagedAccount, now: Date) -> some View {
        let canSwitch: Bool = {
            guard multiAccount.preferences.helperEnabled else { return false }
            return account.provider == .codex
                ? (multiAccount.preferences.allowCodexQuickSwitch && account.profile.hasVaultSnapshot)
                : multiAccount.preferences.allowAntigravityGuidedSwitch
        }()

        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 10) {
                Circle()
                    .fill(account.tone.swiftUIColor)
                    .frame(width: 10, height: 10)

                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(account.alias)
                            .font(.subheadline.weight(.semibold))
                        if account.isActive {
                            Text("正在使用")
                                .font(.caption2.weight(.semibold))
                                .foregroundStyle(account.tone.swiftUIColor)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(account.tone.swiftUIColor.opacity(0.13), in: Capsule())
                        }
                        if account.profile.isPrimary {
                            Text("主力号")
                                .font(.caption2.weight(.medium))
                                .foregroundStyle(.secondary)
                                .padding(.horizontal, 6)
                                .padding(.vertical, 1.5)
                                .background(Color.primary.opacity(0.06), in: Capsule())
                        }
                        if account.provider == .codex {
                            Text(account.profile.hasVaultSnapshot ? "可一键切换" : "仅查看记录")
                                .font(.caption2)
                                .foregroundStyle(account.profile.hasVaultSnapshot ? BrandPalette.signal : .secondary)
                        }
                    }

                    HStack(spacing: 12) {
                        Text("5小时剩余：\(account.fiveHour.map { "\(Int($0.remainingPercent.rounded()))%" } ?? "—")")
                            .font(.caption.monospacedDigit())
                        Text("7天剩余：\(account.weekly.map { "\(Int($0.remainingPercent.rounded()))%" } ?? "—")")
                            .font(.caption.monospacedDigit())
                        if let reset = account.nextResetAt {
                            Text("下次重置：\(MultiAccountAdvisorEngine.shortClock(reset, now: now))")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                        } else if let note = account.statusNote {
                            Text(note)
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }

                Spacer()

                if !account.isActive {
                    if canSwitch {
                        Button(account.provider == .codex ? "一键切换" : "去浏览器切换") {
                            multiAccount.requestSwitch(provider: account.provider, to: account.id)
                        }
                        .buttonStyle(.borderedProminent)
                        .controlSize(.small)
                        .disabled(multiAccount.isSwitching)
                    } else {
                        Button("标为正在用") {
                            multiAccount.markActiveManually(provider: account.provider, accountID: account.id)
                        }
                        .buttonStyle(.bordered)
                        .controlSize(.small)
                    }
                }

                Button("改名") {
                    draftAlias = account.alias
                    draftTone = account.tone
                    draftPrimary = account.profile.isPrimary
                    draftUsedElsewhere = account.profile.usedElsewhere
                    editingProfile = account.profile
                }
                .buttonStyle(.bordered)
                .controlSize(.small)

                Button(role: .destructive) {
                    multiAccount.removeAccount(id: account.id)
                } label: {
                    Image(systemName: "trash")
                }
                .buttonStyle(WorkspacePressStyle())
                .foregroundStyle(.secondary)
                .help("删除这个账号记录")
            }

            Toggle("这个账号也会在手机、网页或其他电脑上使用（剩余额度仅供参考）", isOn: Binding(
                get: { account.profile.usedElsewhere },
                set: { multiAccount.updateAccount(id: account.id, usedElsewhere: $0) }
            ))
            .toggleStyle(.checkbox)
            .font(.caption2)
            .foregroundStyle(.secondary)
        }
        .padding(12)
        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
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
                        .buttonStyle(WorkspacePressStyle())
                        .help(tone.label)
                    }
                }
            }

            Toggle("设为主力号（「主力号优先」策略会优先用这个号）", isOn: $draftPrimary)
                .font(.subheadline)

            Toggle("这个号也在手机或网页上使用", isOn: $draftUsedElsewhere)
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
                .buttonStyle(.borderedProminent)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 380)
    }
}

// MARK: - Confirmation Alert Modifier

struct MultiAccountSwitchAlertModifier: ViewModifier {
    @Bindable var store: MultiAccountStore

    func body(content: Content) -> some View {
        content.alert(
            "确认切换账号？",
            isPresented: Binding(
                get: { store.pendingConfirmation != nil },
                // SwiftUI may dismiss the alert before invoking the selected action.
                set: { presented in
                    guard !presented, let id = store.pendingConfirmation?.id else { return }
                    DispatchQueue.main.async {
                        if store.pendingConfirmation?.id == id { store.cancelPendingSwitch() }
                    }
                }
            ),
            presenting: store.pendingConfirmation
        ) { _ in
            Button("确认并切换", role: .destructive) {
                store.confirmPendingSwitch()
            }
            Button("取消", role: .cancel) {
                store.cancelPendingSwitch()
            }
        } message: { pending in
            Text(pending.message)
        }
    }
}

extension View {
    func multiAccountSwitchAlert(store: MultiAccountStore) -> some View {
        modifier(MultiAccountSwitchAlertModifier(store: store))
    }
}
#endif
