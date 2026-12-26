#if os(macOS)
import SwiftUI

struct SettingsLinkRow: View {
    let title: String
    let subtitle: String
    let symbol: String
    var badge: String? = nil

    var body: some View {
        HStack(spacing: 11) {
            Image(systemName: symbol)
                .font(.subheadline.weight(.medium))
                .foregroundStyle(.primary)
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
    }
}

struct CodexApprovalReminderSettings: View {
    @Environment(CodexApprovalReminderStore.self) private var reminders

    var body: some View {
        DetailPageScaffold(title: "Codex 审批提醒", subtitle: "需要人工批准时发出 Mac 通知") {
            DetailSectionCard(title: "当前状态", footer: "亮屏时由 盏 · Fill 发出 Mac 通知，点按回 Codex 处理。审批观察只读取 Codex 显示的待批准状态。") {
                statusRow("Codex", reminders.statusText)
                    .accessibilityIdentifier("codex-approval.status")
                if let destination = reminders.destinationText {
                    Divider()
                    statusRow("本次提醒", destination)
                }
                if reminders.reading?.source == .permissionRequired {
                    Divider()
                    Button("授权读取 Codex 审批") { reminders.requestObservationAccess() }
                        .buttonStyle(ContinuumGlassButtonStyle(prominent: true, size: .small))
                        .accessibilityIdentifier("codex-approval.authorize")
                }
                Divider()
                Button {
                    Task { await reminders.sendTest() }
                } label: {
                    Label(reminders.testing ? "正在发送…" : "发送 Mac 测试提醒", systemImage: "bell.badge")
                }
                .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                .disabled(reminders.testing)
                .accessibilityIdentifier("codex-approval.test")
                if let issue = reminders.deliveryIssue {
                    Text(issue).font(.caption).foregroundStyle(.orange)
                }
                if let result = reminders.testResult {
                    Text(result).font(.caption).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func statusRow(_ title: String, _ value: String) -> some View {
        HStack(spacing: 12) {
            Text(LocalizedStringKey(title)).font(.callout).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(LocalizedStringKey(value)).font(.callout.weight(.medium)).foregroundStyle(BrandPalette.ink)
                .multilineTextAlignment(.trailing)
        }
    }
}
#endif
