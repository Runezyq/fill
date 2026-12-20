#if os(macOS)
import SwiftUI
import TokenfieldCore

/// Remote Phone/Team Push Sentinel Settings (Bark / Feishu / DingTalk / WeCom / JSON).
struct RemoteSentinelSettingsView: View {
    @Environment(RemoteSentinelStore.self) private var sentinel


    private let thresholds: [(String, TimeInterval)] = [
        ("30 秒", 30),
        ("45 秒（推荐）", 45),
        ("90 秒", 90),
        ("3 分钟", 180)
    ]

    var body: some View {
        @Bindable var sentinel = sentinel

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ContinuumCard(padding: 18, cornerRadius: 18) {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            HStack(spacing: 6) {
                                Text("手机推送哨兵")
                                    .font(.headline)
                            }
                            Text("离开电脑时，通过 Bark / 飞书 / 钉钉 / 企业微信接收脱敏提醒，绝不发送聊天正文或命令。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                        Spacer()
                        Toggle("启用推送哨兵", isOn: $sentinel.config.enabled)
                            .labelsHidden()
                            .toggleStyle(.switch)
                    }

                    Divider()

                    VStack(alignment: .leading, spacing: 12) {
                        Picker("推送渠道", selection: $sentinel.config.channelKind) {
                            ForEach(SentinelChannelKind.allCases) { kind in
                                Text(kind.displayName).tag(kind)
                            }
                        }

                        VStack(alignment: .leading, spacing: 6) {
                            Text("Webhook / Bark 推送地址")
                                .font(.caption.weight(.semibold))
                                .foregroundStyle(.secondary)
                            TextField(sentinel.config.channelKind.placeholderURL, text: $sentinel.config.webhookURL)
                                .textFieldStyle(.roundedBorder)
                                .font(.system(.caption, design: .monospaced))
                        }

                        HStack(spacing: 10) {
                            Button {
                                Task { await sentinel.sendTestPush() }
                            } label: {
                                if sentinel.isTesting {
                                    ProgressView().controlSize(.small)
                                } else {
                                    Label("发送测试推送", systemImage: "paperplane.fill")
                                }
                            }
                            .buttonStyle(ContinuumGlassButtonStyle(prominent: true))
                            .disabled(sentinel.isTesting || sentinel.config.sanitizedWebhookURL == nil)

                            if let status = sentinel.lastStatusMessage {
                                Text(status)
                                    .font(.caption)
                                    .foregroundStyle(sentinel.lastStatusIsError ? Color.orange : BrandPalette.accent)
                                    .lineLimit(2)
                            }
                        }
                    }
                }

                ContinuumCard(padding: 18, cornerRadius: 18) {
                    Text("触发条件")
                        .font(.headline)

                    Picker("审批/回复等待超时", selection: $sentinel.config.stuckApprovalSeconds) {
                        ForEach(thresholds, id: \.1) { label, sec in
                            Text(label).tag(sec)
                        }
                    }

                    Toggle("受限额度恢复可用时推手机（遵循 7d 用尽门控）", isOn: $sentinel.config.notifyQuotaRecovered)
                        .toggleStyle(.switch)

                    Toggle("长任务完成时推手机（耗时 ≥ 3 分钟）", isOn: $sentinel.config.notifyTaskCompleted)
                        .toggleStyle(.switch)
                }

                if !sentinel.recentDeliveries.isEmpty {
                    ContinuumCard(padding: 18, cornerRadius: 18) {
                        Text("最近推送记录")
                            .font(.headline)
                        VStack(spacing: 8) {
                            ForEach(sentinel.recentDeliveries) { item in
                                HStack(spacing: 10) {
                                    Image(systemName: item.succeeded ? "checkmark.circle.fill" : "exclamationmark.triangle.fill")
                                        .foregroundStyle(item.succeeded ? BrandPalette.accent : .orange)
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(item.title).font(.caption.weight(.semibold))
                                        Text(item.detail).font(.caption2).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Text(item.timestamp.formatted(date: .omitted, time: .shortened))
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.tertiary)
                                }
                                .padding(8)
                                .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            }
                        }
                    }
                }
            }
            .padding(24)
            .frame(maxWidth: 760, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background { AppBackdrop() }
        .localizedNavigationTitle("手机推送哨兵")
    }
}
#endif
