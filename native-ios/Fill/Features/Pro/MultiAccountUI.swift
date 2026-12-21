#if os(macOS)
import SwiftUI
import FillCore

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
                .workspaceAction(prominent: true)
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
