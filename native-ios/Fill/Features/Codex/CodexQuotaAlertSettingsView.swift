#if os(macOS)
import SwiftUI
import FillCore

struct CodexQuotaAlertSettingsView: View {
    @Environment(CodexQuotaAlertStore.self) private var alerts
    @Environment(CodexQuotaResetReminderStore.self) private var resets
    @Environment(NotificationService.self) private var notificationService
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var confirmation: Confirmation?
    @State private var latestResetDelivery: Date?

    private enum Confirmation {
        case enableLow, enableReset

        var title: String {
            switch self {
            case .enableLow: "确认额度提醒来源"
            case .enableReset: "确认重置提醒来源"
            }
        }

        var message: String {
            switch self {
            case .enableLow:
                "提醒跟随当前连接的本机日志，不区分账号。首次开启会检查最近有效上报；切换账号后请重新确认来源。"
            case .enableReset:
                "使用当前连接的本机日志安排提醒。切换账号后请重新确认来源。"
            }
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("额度与重置提醒").font(.title3.weight(.semibold)).foregroundStyle(BrandPalette.ink)
                    Text("只在需要提醒时发送系统通知").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("完成") { dismiss() }
                    .buttonStyle(ContinuumGlassButtonStyle(prominent: true, size: .small))
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("codex.alerts.done")
            }
            .padding(.horizontal, 22)
            .padding(.vertical, 14)
            Divider()
            TimelineView(.periodic(from: .now, by: 30)) { context in
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        DetailSectionCard {
                            UsageBudgetButton()
                        }
                        lowQuotaSection(at: context.date)
                        timingSection
                        resetSection(at: context.date)
                        deliveryStatusSection
                    }
                    .padding(.horizontal, 22)
                    .padding(.vertical, 18)
                }
            }
        }
        .frame(width: 620, height: 660)
        .task {
            await alerts.refresh()
            await resets.refresh()
            latestResetDelivery = await notificationService.latestMacQuotaResetDelivery()
        }
        .confirmationDialog(confirmation?.title ?? "", isPresented: Binding(
            get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }
        ), titleVisibility: .visible, presenting: confirmation) { action in
            Button("启用并确认通知权限") {
                Task { await confirm(action) }
            }
            Button("取消", role: .cancel) {}
        } message: { action in
            Text(action.message)
        }
    }

    private func toggleRow(_ title: String, detail: String? = nil, isOn: Binding<Bool>) -> some View {
        HStack(alignment: .center, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text(LocalizedStringKey(title)).font(.callout.weight(.medium)).foregroundStyle(BrandPalette.ink)
                if let detail {
                    Text(LocalizedStringKey(detail)).font(.caption).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
            Spacer(minLength: 8)
            Toggle("", isOn: isOn).labelsHidden().toggleStyle(.switch)
        }
    }

    private func statRow(_ title: String, _ value: String) -> some View {
        HStack(spacing: 12) {
            Text(LocalizedStringKey(title)).font(.callout).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            Text(verbatim: value).font(.callout.weight(.medium)).monospacedDigit().foregroundStyle(BrandPalette.ink)
        }
    }

    private func lowQuotaSection(at date: Date) -> some View {
        DetailSectionCard(title: "Codex 低位提醒", footer: "只根据最近有效上报提醒，不用 token 数推算额度。请保持 盏 · Fill 运行；关闭窗口仍可检测，退出应用后停止检测。") {
            toggleRow("启用低位提醒", isOn: Binding(get: { alerts.isEnabled }, set: { value in
                if value { confirmation = .enableLow }
                else { Task { await alerts.disable() } }
            }))
            .disabled((!alerts.isConnected && !alerts.isEnabled) || alerts.isRequestingPermission)
            .accessibilityIdentifier("codex.alerts.enabled")
            Divider()
            HStack(spacing: 8) {
                Image(systemName: alerts.isEnabled ? "bell" : "bell.slash")
                    .font(.caption).foregroundStyle(.secondary)
                Text(LocalizedStringKey(alerts.status(at: date))).font(.caption).foregroundStyle(.secondary)
                Spacer()
            }
            .accessibilityIdentifier("codex.alerts.status")
            if alerts.isRequestingPermission {
                ProgressView("正在确认通知权限…").controlSize(.small)
            }
        }
    }

    private var timingSection: some View {
        DetailSectionCard(title: "提醒时机", footer: "每个额度窗口、每个周期最多提醒一次同等级。首次已低于 10% 时只提醒紧急等级；两个窗口同时低位会合并。") {
            toggleRow("剩余 20% 时预警", isOn: Binding(get: { alerts.includeEarlyWarning }, set: { value in
                Task { await alerts.setEarlyWarning(value) }
            }))
            .disabled(!alerts.isEnabled || alerts.isRequestingPermission)
            .accessibilityIdentifier("codex.alerts.early")
            Divider()
            statRow("紧急提醒", "剩余 10%")
        }
    }

    @ViewBuilder
    private func resetSection(at date: Date) -> some View {
        DetailSectionCard(title: "额度重置", footer: "仅在额度用尽受限时，按全部受限窗口完全恢复可用的时间（含 45 秒时钟缓冲）提醒一次；周限额用尽期间不会提前提醒 5 小时重置。退出应用后系统仍可送达。") {
            toggleRow("启用重置提醒", isOn: Binding(get: { resets.isEnabled }, set: { enabled in
                if enabled { confirmation = .enableReset }
                else { Task { await resets.setEnabled(false) } }
            }))
            .disabled(!resets.isConnected && !resets.isEnabled)
            .accessibilityIdentifier("codex.reset-reminders.enabled")
            if resets.isEnabled {
                if resets.isRequestingPermission {
                    ProgressView("正在确认通知权限…").controlSize(.small)
                } else if resets.permission == .denied || resets.permission == .unavailable {
                    Button("打开系统通知设置") { PlatformSettings.openNotifications(using: openURL) }
                        .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                } else if resets.permission == .notDetermined {
                    Button("允许系统通知") { Task { await resets.requestPermission() } }
                        .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                        .disabled(!resets.isConnected || resets.needsSourceConfirmation)
                } else {
                    let scheduled = resets.scheduledDates.filter { $0 > date }
                    if scheduled.isEmpty {
                        DetailBodyText("当前无受限窗口，额度用尽后将自动排程恢复提醒")
                    } else {
                        ForEach(scheduled, id: \.self) { date in
                            statRow("预计完全恢复可用", date.formatted(.dateTime.month().day().hour().minute()))
                        }
                    }
                    if let latestResetDelivery {
                        statRow("最近一次重置提醒", latestResetDelivery.formatted(.dateTime.month().day().hour().minute()))
                    }
                    HStack(spacing: 10) {
                        Button("发送测试提醒") {
                            Task { await notificationService.sendMacQuotaResetTest() }
                        }
                        .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                        .disabled(notificationService.testing)
                        .accessibilityIdentifier("codex.reset-reminders.test")
                        if let status = notificationService.testStatus {
                            Text(status).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                        }
                    }
                    if let issue = resets.lastIssue {
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: "exclamationmark.circle").foregroundStyle(.secondary)
                            Text(issue).font(.caption).foregroundStyle(.secondary)
                            Spacer(minLength: 6)
                            Button("重试") {
                                Task {
                                    if resets.permission == .notDetermined { await resets.requestPermission() }
                                    else { await resets.refresh() }
                                }
                            }
                            .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder
    private var deliveryStatusSection: some View {
        if alerts.permission == .denied || alerts.permission == .unavailable || alerts.lastIssue != nil || alerts.interruptionNotice != nil {
            DetailSectionCard(title: "通知状态") {
                if alerts.permission == .denied || alerts.permission == .unavailable {
                    Button("打开系统通知设置") { PlatformSettings.openNotifications(using: openURL) }
                        .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                        .accessibilityIdentifier("codex.alerts.system-settings")
                } else if alerts.permission == .notDetermined {
                    Button("允许系统通知") { Task { await alerts.enableConfirmedSource() } }
                        .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                        .disabled(!alerts.isConnected || alerts.needsSourceConfirmation || alerts.isRequestingPermission)
                }
                if let date = alerts.lastQueuedAt {
                    statRow("最近提醒请求", date.formatted(date: .abbreviated, time: .shortened))
                }
                if let issue = alerts.lastIssue {
                    HStack(alignment: .top, spacing: 8) {
                        Image(systemName: "exclamationmark.circle").foregroundStyle(.secondary)
                        Text(issue).font(.caption).foregroundStyle(.secondary)
                        Spacer(minLength: 6)
                        Button("重试") { Task { await alerts.retry() } }
                            .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                            .accessibilityIdentifier("codex.alerts.retry")
                    }
                    .accessibilityIdentifier("codex.alerts.error")
                }
                if let notice = alerts.interruptionNotice {
                    DetailBodyText(notice)
                    Button("知道了") { alerts.dismissInterruptionNotice() }
                        .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                }
            }
        }
    }

    private func confirm(_ action: Confirmation) async {
        switch action {
        case .enableLow: await alerts.enableConfirmedSource()
        case .enableReset: await resets.setEnabled(true)
        }
    }
}
#endif
