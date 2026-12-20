#if os(macOS)
import SwiftUI

/// Lazily instantiates the legacy Agent Dispatch store only when the user actually navigates into it,
/// keeping startup memory and background work at zero in normal operation (2.0 Beta).
struct LazyLegacyDispatchView: View {
    @State private var dispatchStore = DispatchStore(reader: DispatchReader())

    var body: some View {
        DispatchDashboardView(store: dispatchStore)
    }
}

struct SettingsCardHeader: View {
    let title: String
    let symbol: String
    var subtitle: String? = nil

    var body: some View {
        HStack(spacing: 9) {
            ZStack {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(BrandPalette.accent.opacity(0.12))
                    .frame(width: 28, height: 28)
                Image(systemName: symbol)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(BrandPalette.accent)
            }
            VStack(alignment: .leading, spacing: 1) {
                Text(LocalizedStringKey(title)).font(.subheadline.weight(.bold))
                if let subtitle {
                    Text(LocalizedStringKey(subtitle)).font(.caption).foregroundStyle(.secondary)
                }
            }
            Spacer()
        }
    }
}

struct SettingsLinkRow: View {
    let title: String
    let subtitle: String
    let symbol: String
    var badge: String? = nil

    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: symbol)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(BrandPalette.accent)
                .frame(width: 22)
            VStack(alignment: .leading, spacing: 1.5) {
                HStack(spacing: 6) {
                    Text(LocalizedStringKey(title)).font(.subheadline.weight(.medium)).foregroundStyle(.primary)
                    if let badge {
                        Text(LocalizedStringKey(badge))
                            .font(.caption2.weight(.semibold))
                            .foregroundStyle(.secondary)
                            .padding(.horizontal, 6)
                            .padding(.vertical, 1.5)
                            .background(Color.primary.opacity(0.07), in: Capsule())
                    }
                }
                Text(LocalizedStringKey(subtitle))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 6)
            Image(systemName: "chevron.right")
                .font(.caption.weight(.semibold))
                .foregroundStyle(.tertiary)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 7)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
        .cohesiveInteractive(cornerRadius: 10)
    }
}

struct CodexApprovalReminderSettings: View {
    @Environment(CodexApprovalReminderStore.self) private var reminders
    @Environment(\.openURL) private var openURL

    var body: some View {
        Form {
            Section {
                LabeledContent("Codex", value: reminders.statusText)
                    .accessibilityIdentifier("codex-approval.status")
                if let destination = reminders.destinationText {
                    LabeledContent("本次提醒", value: destination)
                }
                if reminders.reading?.source == .permissionRequired {
                    Button("授权读取 Codex 审批") { reminders.requestObservationAccess() }
                        .accessibilityIdentifier("codex-approval.authorize")
                }
                Button("发送 Mac 测试提醒") { Task { await reminders.sendTest() } }
                    .disabled(reminders.testing)
                    .accessibilityIdentifier("codex-approval.test")
                if let issue = reminders.deliveryIssue { Text(issue).foregroundStyle(.secondary) }
                if let result = reminders.testResult { Text(result).foregroundStyle(.secondary) }
            } header: {
                SettingsSectionHeader(title: "需人工批准时", symbol: "hand.raised")
            } footer: {
                Text("亮屏时由 盏 · Fill 发出 Mac 通知，点按回 Codex 处理。审批观察只读取 Codex 显示的待批准状态。")
            }
            Section {
                LabeledContent("iPhone 原生推送", value: "待接入 APNs")
            } footer: {
                Text("熄屏时检测到的请求会在接通 APNs 后通过 iPhone 版 盏 · Fill 提醒。")
            }
        }
        .nativeGroupedForm()
        .scrollContentBackground(.hidden)
        .background { AppBackdrop() }
        .localizedNavigationTitle("Codex 审批提醒")
    }
}
#endif
