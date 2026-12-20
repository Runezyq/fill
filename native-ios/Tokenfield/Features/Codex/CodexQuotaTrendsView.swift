#if os(macOS)
import SwiftUI
import TokenfieldCore

struct CodexQuotaTrendsView: View {
    @Environment(CodexQuotaHistoryStore.self) private var history
    @Environment(CodexQuotaAlertStore.self) private var alerts
    @Environment(CodexQuotaResetReminderStore.self) private var resets
    @Environment(\.openURL) private var openURL
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var selectedScopeID: String?
    @State private var kind = CodexQuotaWindowKind.primary
    @State private var range = CodexQuotaTrendRange.today
    @State private var confirmingEnable = false
    @State private var confirmingSource = false
    @State private var confirmingClear = false

    private struct ChartSelection: Hashable {
        let scope: String
        let kind: CodexQuotaWindowKind
        let range: CodexQuotaTrendRange
    }

    private var scopeID: String {
        if let selectedScopeID, history.scopes.contains(where: { $0.id == selectedScopeID }) { return selectedScopeID }
        return history.currentScope?.id ?? ""
    }
    var body: some View {
        PageTimeline(interval: 60) { now in
            VStack(alignment: .leading, spacing: 22) {
                recordingCard(now: now)
                if !scopeID.isEmpty {
                    NativeCard {
                        VStack(alignment: .leading, spacing: 18) {
                            SectionHeading(title: "额度周期", subtitle: "查看每段的首末额度，点开可看详细走势。")
                            if history.scopes.count > 1 { scopePicker }
                            ViewThatFits(in: .horizontal) {
                                HStack(spacing: 18) { windowPicker; Spacer(minLength: 0); rangePicker }
                                VStack(alignment: .leading, spacing: 14) { windowPicker; rangePicker }
                            }
                            ZStack(alignment: .topLeading) {
                                CodexQuotaTrendChart(observations: history.observations, revision: history.historyRevision,
                                                    scopeID: scopeID, kind: kind, range: range, now: now)
                                    .id(ChartSelection(scope: scopeID, kind: kind, range: range))
                                    .transition(TokenfieldMotion.contentSwap(reduceMotion: reduceMotion))
                            }
                            .animation(TokenfieldMotion.page(reduceMotion: reduceMotion),
                                       value: ChartSelection(scope: scopeID, kind: kind, range: range))
                        }
                    }
                }
                if history.isRecording { recoveryCard }
                if let issue = history.lastIssue {
                    NativeCard {
                        Label(issue, systemImage: "exclamationmark.circle").font(.subheadline)
                            .accessibilityIdentifier("codex.trends.error")
                        if !history.hasUnreadableHistory {
                            Button("重试") { Task { await history.retryIssue() } }
                                .modifier(SecondaryActionStyle()).disabled(history.isSaving)
                        }
                    }
                }
                if let notice = history.interruptionNotice {
                    Text(notice).font(.subheadline).foregroundStyle(.secondary)
                        .accessibilityIdentifier("codex.trends.interrupted")
                }
                Text("仅在本机保留额度比例与时间，最多 30 天；记录密集时优先保留较近观测。暂停会保留历史，清空只影响趋势。这里的记录不进入账本备份或 iCloud。")
                    .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            }
        }
        .pageTask { await history.refresh() }
        .onChange(of: history.currentScope?.id) { _, _ in selectedScopeID = nil }
        .confirmationDialog(history.hasUnreadableHistory ? "重新建立本机趋势？" : "在这台 Mac 记录额度变化？", isPresented: $confirmingEnable, titleVisibility: .visible) {
            Button(history.hasUnreadableHistory ? "备份原文件并重新开启" : "确认来源并开始记录") { Task { await enableRecording() } }
            Button("取消", role: .cancel) { }
        } message: {
            Text(history.hasUnreadableHistory ? "会先保留异常原文件的备份，再建立新趋势。账本不受影响。" : "只保存额度比例、窗口与时间，最多 30 天，不保存聊天或任务内容。请确认当前 Codex 来源；继续记录会建立新范围并等待新上报。开启记录不会申请通知许可。")
        }
        .confirmationDialog("重新确认当前 Codex 来源？", isPresented: $confirmingSource, titleVisibility: .visible) {
            Button("建立新范围并等待新上报") { Task { await reconfirmSource() } }
            Button("取消", role: .cancel) { }
        } message: {
            Text("旧的恢复等待会取消，之后等待新的额度上报。原趋势仍可从“记录范围”查看。日志来源不是账号身份，切换账号后请使用这个入口。")
        }
        .confirmationDialog("清空这台 Mac 的全部额度趋势？", isPresented: $confirmingClear, titleVisibility: .visible) {
            Button("清空额度趋势", role: .destructive) { Task { await history.clearHistory() } }
            Button("取消", role: .cancel) { }
        } message: { Text("所有记录范围和恢复等待都会移除，账本与原有低位提醒不受影响。如果仍开启记录，会从清空后的新上报开始。") }
    }

    private func recordingCard(now: Date) -> some View {
        NativeCard {
            HStack(alignment: .top, spacing: 14) {
                VStack(alignment: .leading, spacing: 8) {
                    Label(history.status(at: now), systemImage: history.isRecording ? "chart.xyaxis.line" : "pause.circle")
                        .font(.headline).accessibilityIdentifier("codex.trends.status")
                    Text(history.isRecording ? "关闭窗口后可继续观察；退出应用或电脑休眠时会留下空缺。" : "开启后从最近有效上报开始积累，在这里看清额度变化和重置。")
                        .font(.subheadline).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if history.isLoaded && (history.isRecording || history.currentScope != nil) {
                    Menu {
                        if history.isRecording {
                            Button("暂停记录") { Task { await history.stopRecording() } }
                        }
                        if history.currentScope != nil {
                            Button("切换账号后重新确认…") { confirmingSource = true }
                                .disabled(!history.isConnected || alerts.isRequestingPermission)
                        }
                        if history.currentScope != nil { Button("清空所有趋势…", role: .destructive) { confirmingClear = true } }
                    } label: { Image(systemName: "ellipsis").frame(minWidth: 28, minHeight: 28) }
                    .modifier(SecondaryActionStyle()).disabled(history.isSaving)
                    .accessibilityLabel("趋势记录选项").accessibilityIdentifier("codex.trends.options")
                }
            }
            if !history.isLoaded {
                ProgressView("正在读取本机记录…")
            } else if !history.isRecording || history.hasUnreadableHistory {
                Button(history.hasUnreadableHistory ? "重新建立记录…" : history.currentScope == nil ? "开启额度趋势…" : "继续记录…") { confirmingEnable = true }
                    .modifier(PrimaryActionStyle()).disabled(!history.isConnected || history.isSaving || alerts.isRequestingPermission)
                    .accessibilityIdentifier("codex.trends.enable")
            } else if history.needsSourceConfirmation && history.isConnected {
                Button("确认当前来源…") { confirmingSource = true }
                    .modifier(PrimaryActionStyle()).disabled(history.isSaving || alerts.isRequestingPermission)
                    .accessibilityIdentifier("codex.trends.reconfirm")
            }
            if history.isRequestingPermission { ProgressView("等待系统通知许可…").controlSize(.small) }
            else if history.isSaving { ProgressView("正在保存…").controlSize(.small) }
        }
    }
    private var scopePicker: some View {
        Picker("记录范围", selection: Binding(get: { scopeID }, set: { selectedScopeID = $0 })) {
            ForEach(history.scopes.reversed()) { scope in
                Text("\(scope.id == history.currentScope?.id ? "当前范围" : "历史范围") · \(scope.createdAt.formatted(date: .abbreviated, time: .standard))").tag(scope.id)
            }
        }.pickerStyle(.menu).accessibilityIdentifier("codex.trends.scope")
    }
    private var windowPicker: some View {
        CohesiveSegmentedBar(
            items: CodexQuotaWindowKind.allCases.map { .init($0, title: windowTitle($0)) },
            selection: $kind
        )
        .accessibilityIdentifier("codex.trends.window")
    }
    private var rangePicker: some View {
        CohesiveSegmentedBar(
            items: CodexQuotaTrendRange.allCases.map { .init($0, title: $0.rawValue) },
            selection: $range
        )
        .accessibilityIdentifier("codex.trends.range")
    }
    private func windowTitle(_ kind: CodexQuotaWindowKind) -> String {
        if let point = history.observations.last(where: { $0.scopeID == scopeID && $0.kind == kind }) {
            return CodexQuotaHistoryStore.duration(point.durationMinutes) + "窗口"
        }
        return kind == .primary ? "主要窗口" : "第二窗口"
    }
    private var recoveryCard: some View {
        NativeCard {
            SectionHeading(title: "额度回升时，提醒我", subtitle: "只跟随当前记录范围，等待新的有效上报")
            if let watch = history.recoveryWatch {
                Label("等待 \(CodexQuotaHistoryStore.duration(watch.durationMinutes))窗口回升至 30%", systemImage: "bell")
                    .font(.subheadline).accessibilityIdentifier("codex.trends.recovery-waiting")
                Button("取消本次等待") { Task { await history.cancelRecovery() } }
                    .modifier(SecondaryActionStyle()).disabled(history.isSaving)
                    .accessibilityIdentifier("codex.trends.cancel-recovery")
            } else {
                ForEach(CodexQuotaWindowKind.allCases, id: \.self) { value in recoveryRow(value) }
                if let date = history.lastQueuedAt {
                    Text("最近恢复请求已排队 · \(date.formatted(date: .abbreviated, time: .shortened))")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            if history.permission == .denied || history.permission == .unavailable {
                Button("打开系统通知设置") { PlatformSettings.openNotifications(using: openURL) }
                    .modifier(SecondaryActionStyle()).accessibilityIdentifier("codex.trends.notification-settings")
            }
            Text("剩余不高于 20% 时可选择一次等待，回升至 30% 后提醒一次。重置时间到了仍要等新上报；通知展示受系统设置影响。")
                .font(.caption).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
        }
    }
    private func recoveryRow(_ kind: CodexQuotaWindowKind) -> some View {
        let point = history.currentScope.flatMap { scope in
            CodexQuotaHistoryPolicy.observations(quota: history.currentQuota, scopeID: scope.id, reportAfter: scope.reportAfter, now: Date()).first { $0.kind == kind }
        }
        return ViewThatFits(in: .horizontal) {
            HStack(spacing: 16) { recoveryValue(kind, point: point); Spacer(minLength: 8); recoveryButton(kind, point: point) }
            VStack(alignment: .leading, spacing: 12) { recoveryValue(kind, point: point); recoveryButton(kind, point: point) }
        }
    }
    private func recoveryValue(_ kind: CodexQuotaWindowKind, point: CodexQuotaObservation?) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(point.map { CodexQuotaHistoryStore.duration($0.durationMinutes) + "窗口" } ?? (kind == .primary ? "主要窗口" : "第二窗口"))
                .font(.subheadline.weight(.medium))
            Text(point.map { "最近上报剩余 \($0.remainingPercent.formatted(.number.precision(.fractionLength(0...1))))%" } ?? "等待当前来源的新上报")
                .font(.caption).foregroundStyle(.secondary)
        }
    }
    private func recoveryButton(_ kind: CodexQuotaWindowKind, point: CodexQuotaObservation?) -> some View {
        Button("回升至 30% 时提醒我") { Task { await history.armRecovery(kind: kind) } }
            .modifier(SecondaryActionStyle()).disabled(history.isSaving || point == nil || (point?.remainingPercent ?? 100) > 20)
            .accessibilityIdentifier("codex.trends.recover.\(kind.rawValue)")
    }
    private func enableRecording() async {
        if alerts.isEnabled && alerts.needsSourceConfirmation { await alerts.reconfirmSource() }
        _ = await history.startRecording()
    }
    private func reconfirmSource() async {
        if alerts.isEnabled { await alerts.reconfirmSource() }
        else {
            await resets.reconfirmSource()
            _ = await history.reconfirmSource()
        }
    }
}
#endif
