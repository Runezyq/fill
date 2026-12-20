#if os(macOS)
import SwiftUI
import TokenfieldCore

struct CodexQuotaAlertSettingsView: View {
    @Environment(CodexQuotaAlertStore.self) private var alerts
    @Environment(CodexQuotaResetReminderStore.self) private var resets
    @Environment(CodexQuotaWasteGuardStore.self) private var wasteGuard
    @Environment(CodexQuotaHistoryStore.self) private var history
    @Environment(QuotaAutoResumeStore.self) private var autoResume
    @Environment(NotificationService.self) private var notificationService
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @State private var confirmation: Confirmation?
    @State private var latestResetDelivery: Date?

    private enum Confirmation {
        case enableLow, enableReset, reconfirmSource

        var title: String {
            switch self {
            case .enableLow: "确认额度提醒来源"
            case .enableReset: "确认重置提醒来源"
            case .reconfirmSource: "重新确认日志来源？"
            }
        }

        var message: String {
            switch self {
            case .enableLow:
                "提醒跟随当前连接的本机日志，不区分账号。首次开启会检查最近有效上报；切换账号后请重新确认来源。"
            case .enableReset:
                "使用当前连接的本机日志安排提醒。切换账号后请重新确认来源。"
            case .reconfirmSource:
                "将停止旧范围的待发提醒，并等待 Codex 新的额度上报。如果已开启趋势，也会建立新记录范围，原历史仍可查看。"
            }
        }
    }

    var body: some View {
        NavigationStack {
            TimelineView(.periodic(from: .now, by: 30)) { context in
                Form {
                    Section { UsageBudgetButton() }
                    Section {
                        Toggle("启用低位提醒", isOn: Binding(get: { alerts.isEnabled }, set: { value in
                            if value { confirmation = .enableLow }
                            else { Task { await alerts.disable() } }
                        }))
                        .disabled((!alerts.isConnected && !alerts.isEnabled) || alerts.isRequestingPermission)
                        .accessibilityIdentifier("codex.alerts.enabled")
                        Label(alerts.status(at: context.date), systemImage: alerts.isEnabled ? "bell" : "bell.slash")
                            .font(.subheadline).foregroundStyle(.secondary)
                            .accessibilityIdentifier("codex.alerts.status")
                        if alerts.isRequestingPermission { ProgressView("正在确认通知权限…").controlSize(.small) }
                    } header: { Text("Codex 低位提醒") } footer: {
                        Text("只根据最近有效上报提醒，不用 token 数推算额度。请保持 盏 · Fill 运行；关闭窗口仍可检测，退出应用后停止检测。")
                    }
                    Section {
                        Toggle("剩余 20% 时预警", isOn: Binding(get: { alerts.includeEarlyWarning }, set: { value in
                            Task { await alerts.setEarlyWarning(value) }
                        })).disabled(!alerts.isEnabled || alerts.isRequestingPermission)
                            .accessibilityIdentifier("codex.alerts.early")
                        LabeledContent("紧急提醒", value: "剩余 10%")
                    } header: { Text("提醒时机") } footer: {
                        Text("每个额度窗口、每个周期最多提醒一次同等级。首次已低于 10% 时只提醒紧急等级；两个窗口同时低位会合并。")
                    }
                    resetReminders(at: context.date)
                    autoResumeSettings
                    Section {
                        Toggle("启用余量防浪费提醒", isOn: Binding(
                            get: { wasteGuard.isEnabled },
                            set: { wasteGuard.isEnabled = $0 }
                        ))
                        if let title = wasteGuard.lastTriggeredTitle, let date = wasteGuard.lastTriggeredAt {
                            LabeledContent("最近提醒", value: "\(title) · \(date.formatted(date: .omitted, time: .shortened))")
                        }
                    } header: { Text("防浪费余量提醒") } footer: {
                        Text("1）周额度与 5 小时额度都临近重置且有余量未用完时提醒一次；2）周额度剩余较多、需连续多轮 5 小时重置才能用完且周重置时间不多时提醒一次。每周期仅提醒一次。")
                    }
                    Section {
                        Text(alerts.isConnected ? (sourceNeedsConfirmation ? "当前日志来源需要重新确认。" : "使用当前连接的本机 Codex 日志。") : "请先在看板连接 Codex。")
                            .font(.subheadline).foregroundStyle(.secondary)
                        Button(sourceNeedsConfirmation ? "确认当前日志来源" : "切换账号后重新确认") {
                            confirmation = .reconfirmSource
                        }
                            .disabled((!alerts.isEnabled && !resets.isEnabled) || !alerts.isConnected ||
                                      alerts.isRequestingPermission || resets.isRequestingPermission)
                            .accessibilityIdentifier("codex.alerts.reconfirm")
                    } header: { Text("日志来源") } footer: {
                        Text("日志不提供可靠的账号标识。更换目录或切换 Codex 账号后，请重新确认；之后会等待新的额度上报，不沿用旧数据。不会读取登录凭据。")
                    }
                    if alerts.isEnabled {
                        Section("通知状态") {
                            if alerts.permission == .denied || alerts.permission == .unavailable {
                                Button("打开系统通知设置") { PlatformSettings.openNotifications(using: openURL) }
                                    .accessibilityIdentifier("codex.alerts.system-settings")
                            } else if alerts.permission == .notDetermined {
                                Button("允许系统通知") { Task { await alerts.enableConfirmedSource() } }
                                    .disabled(!alerts.isConnected || alerts.needsSourceConfirmation || alerts.isRequestingPermission)
                            }
                            if let date = alerts.lastQueuedAt {
                                LabeledContent("最近提醒请求", value: date.formatted(date: .abbreviated, time: .shortened))
                            } else { Text("暂无已确认的排队记录").foregroundStyle(.secondary) }
                            Text("通知交由系统显示，可能受专注模式和通知设置影响。")
                                .font(.caption).foregroundStyle(.secondary)
                        }
                    }
                    if let issue = alerts.lastIssue {
                        Section {
                            Label(issue, systemImage: "exclamationmark.circle").font(.subheadline)
                                .accessibilityIdentifier("codex.alerts.error")
                            Button("重试") { Task { await alerts.retry() } }
                                .accessibilityIdentifier("codex.alerts.retry")
                        }
                    }
                    if let notice = alerts.interruptionNotice {
                        Section {
                            Text(notice).font(.subheadline).foregroundStyle(.secondary)
                            Button("知道了") { alerts.dismissInterruptionNotice() }
                        }
                    }
                }.nativeGroupedForm()
            }
            .localizedNavigationTitle("额度低位与重置提醒")
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button("完成") { dismiss() }.tint(BrandPalette.control).accessibilityIdentifier("codex.alerts.done")
                }
            }
        }
        .nativeEditorSize(height: 680)
        .task {
            await alerts.refresh()
            await resets.refresh()
            latestResetDelivery = await notificationService.latestMacQuotaResetDelivery()
        }
        .confirmationDialog(confirmation?.title ?? "", isPresented: Binding(
            get: { confirmation != nil }, set: { if !$0 { confirmation = nil } }
        ), titleVisibility: .visible, presenting: confirmation) { action in
            Button(action == .reconfirmSource ? "确认并等待新上报" : "启用并确认通知权限") {
                Task { await confirm(action) }
            }
            Button("取消", role: .cancel) {}
        } message: { action in
            Text(action.message)
        }
    }

    private var sourceNeedsConfirmation: Bool { alerts.needsSourceConfirmation || resets.needsSourceConfirmation }

    private var autoResumeSettings: some View {
        Section {
            Toggle("额度恢复后自动发送继续提示词", isOn: Binding(get: { autoResume.isEnabled }, set: { autoResume.setEnabled($0) }))
                .accessibilityIdentifier("quota.auto-resume.enabled")
            HStack(spacing: 18) {
                ForEach(QuotaAutoResumeStore.Provider.allCases) { provider in
                    Toggle(provider.source.displayName, isOn: Binding(
                        get: { autoResume.isSelected(provider) }, set: { autoResume.setSelected($0, for: provider) }
                    ))
                    .toggleStyle(.checkbox)
                    .accessibilityIdentifier("quota.auto-resume." + provider.rawValue)
                }
            }
            VStack(alignment: .leading, spacing: 6) {
                Text("继续提示词").font(.subheadline)
                TextEditor(text: Binding(get: { autoResume.prompt }, set: { autoResume.prompt = $0 }))
                    .font(.body)
                    .frame(minHeight: 54, maxHeight: 80)
                    .accessibilityLabel("继续提示词")
                    .accessibilityIdentifier("quota.auto-resume.prompt")
            }
            LabeledContent("本机续跑助手") {
                Text(autoResume.isHelperRunning ? "运行中" : "未运行")
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("quota.auto-resume.helper")
            }
            ForEach(QuotaAutoResumeStore.Provider.allCases) { provider in
                LabeledContent(provider.source.displayName) {
                    VStack(alignment: .trailing, spacing: 3) {
                        Text(AppLocalization.localize(quotaStatus(provider)))
                        if let execution = autoResume.lastExecutions[provider] {
                            Text(executionStatus(execution)).font(.caption)
                        }
                    }
                    .foregroundStyle(.secondary)
                }
            }
            if autoResume.storageIssue {
                Label("暂时无法写入本机续跑队列", systemImage: "exclamationmark.circle")
                    .foregroundStyle(.orange)
            }
        } header: { Text("自动续跑") } footer: {
            Text("盏 · Fill 收到 5 小时和 7 天窗口的最新可用额度后，助手会继续上次会话。每周期最多发送一次。请保持 盏 · Fill 在后台运行。")
        }
    }

    private func quotaStatus(_ provider: QuotaAutoResumeStore.Provider) -> String {
        switch autoResume.quotaStates[provider] ?? .waitingForReport {
        case .waitingForReport: "等待双窗口实时额度"
        case .usable:
            if let recovered = autoResume.lastRecoveredAt[provider] {
                "已恢复 · \(recovered.formatted(date: .omitted, time: .shortened))"
            } else {
                "当前可用"
            }
        case .exhausted(let date):
            if let date {
                "额度已用尽 · 预计 \(date.formatted(date: .abbreviated, time: .shortened)) 恢复"
            } else {
                "额度已用尽 · 等待新上报"
            }
        }
    }

    private func executionStatus(_ state: QuotaAutoResumeStore.Execution) -> LocalizedStringKey {
        switch state {
        case .queued: "等待助手接收"
        case .running: "继续提示词已交给客户端"
        case .succeeded: "续跑完成"
        case .unavailable: "无法启动客户端，请手动续跑"
        case .failed, .interrupted: "续跑中断，请查看客户端"
        case .manual: "提示词已复制，可手动粘贴"
        case .expired: "续跑请求已过期"
        case .cancelled: "续跑请求已取消"
        }
    }

    private func confirm(_ action: Confirmation) async {
        switch action {
        case .enableLow: await alerts.enableConfirmedSource()
        case .enableReset: await resets.setEnabled(true)
        case .reconfirmSource:
            autoResume.setSource(nil, for: .codex)
            if alerts.isEnabled {
                await alerts.reconfirmSource()
            } else {
                await resets.reconfirmSource()
                if history.currentScope != nil { _ = await history.reconfirmSource() }
            }
        }
    }

    private func resetReminders(at date: Date) -> some View {
        Section {
            Toggle("启用重置提醒", isOn: Binding(get: { resets.isEnabled }, set: { enabled in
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
                } else if resets.permission == .notDetermined {
                    Button("允许系统通知") { Task { await resets.requestPermission() } }
                        .disabled(!resets.isConnected || resets.needsSourceConfirmation)
                } else {
                    let scheduled = resets.scheduledDates.filter { $0 > date }
                    if scheduled.isEmpty {
                        Text("当前无受限窗口，额度用尽后将自动排程恢复提醒").foregroundStyle(.secondary)
                    } else {
                        ForEach(scheduled, id: \.self) { date in
                            LabeledContent("预计完全恢复可用", value: date.formatted(date: .abbreviated, time: .shortened))
                        }
                    }
                    if let latestResetDelivery {
                        LabeledContent("通知中心最近一次重置提醒",
                                       value: latestResetDelivery.formatted(date: .abbreviated, time: .shortened))
                    }
                    Button("发送测试提醒") {
                        Task { await notificationService.sendMacQuotaResetTest() }
                    }
                    .disabled(notificationService.testing)
                    .accessibilityIdentifier("codex.reset-reminders.test")
                    if let status = notificationService.testStatus { Text(status).font(.footnote).foregroundStyle(.secondary) }
                }
                if let issue = resets.lastIssue {
                    Label(issue, systemImage: "exclamationmark.circle").font(.subheadline)
                    Button("重试") {
                        Task {
                            if resets.permission == .notDetermined { await resets.requestPermission() }
                            else { await resets.refresh() }
                        }
                    }
                }
            }
        } header: { Text("额度重置") } footer: {
            Text("仅在额度用尽受限时，按全部受限窗口完全恢复可用的时间（含 45 秒时钟缓冲）提醒一次；周限额用尽期间不会提前提醒 5 小时重置。退出应用后系统仍可送达。")
        }
    }
}
#endif
