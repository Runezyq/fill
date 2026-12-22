#if os(macOS)
import SwiftUI
import FillCore

/// Short-lived authorization. A regular reset reminder and a transfer to a
/// different subscription are separate choices.
struct PersistentHandoffControls: View {
    @Environment(MultiAccountStore.self) private var accounts
    @Environment(CodexMonitorStore.self) private var monitor
    @Environment(QuotaAutoResumeStore.self) private var resume
    @State private var selected = ""
    @State private var allowed = [String]()
    @State private var expanded = false
    @State private var confirming = false

    private var sessions: [CodexSessionSnapshot] {
        let now = Date()
        return (monitor.snapshot?.sessions ?? []).filter {
            CodexHandoffPlan.eligible($0, at: now) && accounts.pinnedSnapshot?($0.id) != nil
        }.sorted { ($0.lastActivityAt ?? .distantPast) > ($1.lastActivityAt ?? .distantPast) }
    }

    private var issue: String? {
        if monitor.billing.route != nil || accounts.activeCodexAPI != nil {
            return "API 入口按实际花费提醒。切换到本人授权的 OpenAI 订阅后，才能使用账号接力。"
        }
        if !accounts.handoffReady { return "请先启用 Codex 一键切换，确认账号助手已连接并识别当前订阅。" }
        if !resume.supportsHandoff { return "请先启动与当前版本配套的本机续跑助手。" }
        if !resume.canQueueHandoff { return "请确认本机 Codex 监控已连接，并等待现有续跑任务结束。" }
        if accounts.handoffBackups.isEmpty { return "请再登录一个可切换的个人订阅。在多处使用的账号不参与自动接力。" }
        if sessions.isEmpty { return "等待本机 Codex 开始任务。运行后可在这里指定会话。" }
        return nil
    }

    private var status: String {
        if accounts.handoff == nil, let execution = resume.handoffExecution {
            switch execution {
            case .running: return "原会话已交给 Codex CLI"
            case .queued: return "等待续跑助手确认"
            case .succeeded: return "本次续跑已结束"
            case .cancelled: return "账号状态有变化，已取消续跑"
            default: return "本次接力未完成，请查看原会话"
            }
        }
        return accounts.handoffStatus ?? "指定会话与备用订阅"
    }

    var body: some View {
        DisclosureGroup(isExpanded: $expanded) {
            VStack(alignment: .leading, spacing: 12) {
                if let plan = accounts.handoff {
                    Text("已指定会话 · \(String(plan.sessionID.prefix(8)))").monospacedDigit()
                    Button("取消本次接力") { accounts.stopHandoff() }
                        .buttonStyle(ContinuumGlassButtonStyle())
                } else if let issue {
                    Text(issue).foregroundStyle(.secondary)
                } else {
                    Picker("接力会话", selection: $selected) {
                        Text("请选择正在运行的任务").tag("")
                        ForEach(sessions) { session in
                            Text(verbatim: "\(String(session.title.prefix(28))) · \(String(session.id.prefix(8)))")
                                .tag(session.id)
                        }
                    }.pickerStyle(.menu)
                    Text("按选中顺序尝试切换").font(.callout).foregroundStyle(.secondary)
                    ForEach(accounts.handoffBackups) { account in
                        Toggle(isOn: Binding(get: { allowed.contains(account.id) }, set: { value in
                            allowed.removeAll { $0 == account.id }
                            if value { allowed.append(account.id) }
                        })) {
                            HStack {
                                Text(verbatim: accounts.accountCaption(account))
                                Spacer()
                                if let index = allowed.firstIndex(of: account.id) {
                                    Text("顺序 \(index + 1)").foregroundStyle(.secondary).monospacedDigit()
                                }
                            }
                        }.toggleStyle(.checkbox)
                    }
                    Button("为这条会话开启一次接力") { confirming = true }
                        .buttonStyle(ContinuumGlassButtonStyle(prominent: true))
                        .disabled(!sessions.contains { $0.id == selected } || allowed.isEmpty)
                        .accessibilityIdentifier("accounts.handoff.arm")
                }
                Text("仅在额度中断后，用 Codex CLI 继续同一会话一次。保留桌面窗口，桌面端的 Persistent 开关由 Codex 管理。重启 Fill 或 24 小时后授权失效。")
                    .font(.callout).foregroundStyle(.secondary)
            }
            .fixedSize(horizontal: false, vertical: true)
            .padding(.vertical, 8)
        } label: {
            HStack {
                Label("Codex 持续任务接力", systemImage: "arrow.triangle.2.circlepath")
                    .font(.body.weight(.medium))
                Spacer()
                Text(status).font(.callout).foregroundStyle(.secondary).lineLimit(1)
            }.contentShape(Rectangle())
        }
        .alert("允许切换账号并续跑原会话？", isPresented: $confirming) {
            Button("开启本次接力") { accounts.armHandoff(sessionID: selected, backups: allowed) }
            Button("取消", role: .cancel) {}
        } message: {
            Text("只选择你有权使用并可共享这条会话内容的订阅。切换会更改本机 Codex CLI 的默认账号，并消耗该订阅的额度。任务忙碌时会等待，无法确认时会停止。")
        }
    }
}
/// The CLI requires a Google sign-in. Show the option only when a particular
/// interrupted conversation and an exhausted model pool are both identifiable.
struct GuidedAntigravityTransfer: View {
    @Environment(AntigravityMonitorStore.self) private var monitor
    @Environment(MultiAccountStore.self) private var accounts
    @Environment(QuotaAutoResumeStore.self) private var resume
    @State private var choice: Choice?

    private struct Choice: Identifiable {
        var id: String { target.id }
        let target: ManagedAccountProfile
        let session: AntigravitySessionSnapshot
        let pool: String
    }

    private var options: [Choice] {
        let now = Date()
        guard monitor.hasHealthyLog, let snapshot = monitor.snapshot, let bridge = snapshot.quotaBridge,
              let bridgeDate = bridge.updatedAt, (0...600).contains(now.timeIntervalSince(bridgeDate)),
              let id = bridge.currentSession?.conversationId, UUID(uuidString: id) != nil,
              let session = snapshot.sessions.first(where: { $0.id == id }),
              [.stopped, .quiet].contains(session.phase(at: now)),
              let active = accounts.activeAccount(for: .antigravity), !active.isManualSlot,
              accounts.isHelperConnected, accounts.preferences.allowAntigravityGuidedSwitch,
              accounts.antigravityBusyCount == 0, resume.canQueue(.antigravity) else { return [] }
        let quota = AntigravityLiveQuota(report: monitor.report(at: now), now: now,
                                         observedSince: accounts.latestSwitch(.antigravity))
        guard let pool = quota.pools.first(where: { $0.id == quota.activePoolID }),
              QuotaUsabilityResolver.resolve(pool.readings.fresh(at: now), at: now).isBlocked else { return [] }
        return accounts.profiles(for: .antigravity)
            .filter { $0.id != active.id && !$0.isManualSlot }
            .map { Choice(target: $0, session: session, pool: pool.id) }
    }

    var body: some View {
        let choices = options
        if !choices.isEmpty {
            HStack {
                Text("当前模型池额度已用尽").foregroundStyle(.secondary)
                Spacer()
                Menu("切换并继续会话…") {
                    ForEach(choices) { entry in
                        Button { choice = entry } label: { Text(verbatim: accounts.accountCaption(entry.target)) }
                    }
                }
                .fixedSize()
                .disabled(accounts.isSwitching || accounts.isAddingAccount)
            }
            .alert("切换 Google 登录并续跑？", isPresented: Binding(
                get: { choice != nil }, set: { if !$0 { choice = nil } }
            ), presenting: choice) { entry in
                Button("继续登录") { begin(entry) }
                Button("取消", role: .cancel) {}
            } message: { entry in
                Text("将退出当前 Antigravity 登录并重新打开应用。请在浏览器中选择「\(accounts.accountCaption(entry.target))」。仅当你有权使用该订阅和会话时继续。确认额度后会通过 CLI 续跑「\(entry.session.title)」一次。")
            }
        } else if let execution = resume.guidedExecution {
            switch execution {
            case .running, .queued: Text("正在接力原 Antigravity 会话").foregroundStyle(.secondary)
            case .succeeded: Text("本次 Antigravity 续跑已完成").foregroundStyle(.secondary)
            default: Text("未能续跑，请在 Antigravity 中查看原会话和额度。").foregroundStyle(.secondary)
            }
        }
    }

    private func begin(_ entry: Choice) {
        guard options.contains(where: { $0.id == entry.id && $0.session.id == entry.session.id && $0.pool == entry.pool }) else { return }
        let session = entry.session
        let directory = session.workspaceName.flatMap { $0.hasPrefix("/") ? $0 : nil }
        resume.holdGuidedResume(true)
        accounts.startGuidedTransfer(to: entry.id) { [weak monitor, weak resume] receipt, target in
            defer { resume?.holdGuidedResume(false) }
            guard let receipt, let target, target == entry.id, let monitor, monitor.hasHealthyLog,
                  let latest = monitor.snapshot?.sessions.first(where: { $0.id == session.id }),
                  latest.lastActivityAt == session.lastActivityAt, latest.workspaceName == session.workspaceName,
                  [.stopped, .quiet].contains(latest.phase(at: Date())) else { return false }
            return resume?.enqueueGuided(session: session.id, directory: directory, pool: entry.pool,
                                         receipt: receipt, account: target) == true
        }
    }
}
#endif
