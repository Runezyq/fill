#if os(macOS)
import AppKit
import SwiftUI
import FillCore

extension Notification.Name {
    static let fillOpenAgentHub = Notification.Name("fill.openAgentBridgeHub")
}

/// Compact Personal Agent hub for Dots, Muse, Grok Bot, Things 3, Apple Reminders, and Shortcuts.
/// Fits cleanly inside the minimum 860x620 main window with internal scrolling and strict future-reset filtering.
struct AgentBridgeHubSheet: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @Environment(CodexMonitorStore.self) private var codexMonitor
    @Environment(AntigravityMonitorStore.self) private var antigravityMonitor
    @Environment(ClaudeCodeMonitorStore.self) private var claudeCodeMonitor
    @Environment(GeminiCLIMonitorStore.self) private var geminiCLIMonitor
    @Environment(CursorMonitorStore.self) private var cursorMonitor
    @Environment(AgentBridgeMonitorStore.self) private var agentBridge
    @Environment(FolderSyncService.self) private var sync

    @State private var feedback: String?
    @State private var autoSyncTarget: ResetAutoSyncTarget = QuotaResetAgentBridge.autoSyncTarget
    @State private var autoSyncScope: ResetAutoSyncScope = QuotaResetAgentBridge.autoSyncScope

    private var liveSnapshot: QuotaResetExportSnapshot {
        let now = Date()
        let codexQuota = codexMonitor.workspaceQuota(syncedUsage: sync.sharedUsage, now: now)
        let built = QuotaResetExportSnapshot.build(
            codexQuota: codexQuota,
            antigravityReport: antigravityMonitor.hasHealthyLog ? antigravityMonitor.report(at: now) : nil,
            codexSnapshot: codexMonitor.snapshot,
            codexConnected: codexMonitor.hasHealthyLog,
            antigravitySnapshot: antigravityMonitor.snapshot,
            antigravityConnected: antigravityMonitor.hasHealthyLog,
            claudeCodeSnapshot: claudeCodeMonitor.snapshot,
            claudeCodeConnected: claudeCodeMonitor.hasHealthyLog,
            geminiCLISnapshot: geminiCLIMonitor.snapshot,
            geminiCLIConnected: geminiCLIMonitor.hasHealthyLog,
            cursorSnapshot: cursorMonitor.snapshot,
            cursorConnected: cursorMonitor.hasHealthyLog,
            thirdPartyReports: agentBridge.reports,
            now: now
        )
        if !built.agents.isEmpty || !built.resets.isEmpty {
            return built
        }
        return QuotaResetAgentBridge.latestSnapshot() ?? built
    }

    var body: some View {
        let now = Date()
        let snap = liveSnapshot
        let futureResets = snap.resets.filter { ($0.resetsAt ?? .distantPast) > now }

        VStack(alignment: .leading, spacing: 0) {
            // Pinned Header
            HStack(spacing: 10) {
                ZStack {
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .fill(BrandPalette.brandTileFill)
                    Image(systemName: "sparkles.rectangle.stack")
                        .font(.system(size: 13.5, weight: .medium))
                        .foregroundStyle(BrandPalette.brandInk)
                }
                .frame(width: 28, height: 28)

                VStack(alignment: .leading, spacing: 1) {
                    Text("Agent 联动与提醒")
                        .font(.headline.weight(.semibold))
                        .foregroundStyle(BrandPalette.ink)
                    Text("同步实时进度与未来额度重置时间给 Bot、Things 3 或提醒事项")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 8)
                if let feedback {
                    Text(verbatim: feedback)
                        .font(.caption.weight(.semibold))
                        .foregroundStyle(BrandPalette.ink)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 3.5)
                        .background(Color.primary.opacity(0.07), in: Capsule())
                        .transition(.opacity)
                }
                Button("完成") { dismiss() }
                    .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                    .keyboardShortcut(.cancelAction)
            }
            .padding(.horizontal, FillDesignTokens.space5)
            .padding(.vertical, FillDesignTokens.space4)

            Rectangle().fill(BrandPalette.hairline()).frame(height: 1)

            // Bounded Scrollable Content
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    // Section 1: Live Multi-Agent Progress
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Text("当前 Agent 实时进度")
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(BrandPalette.ink)
                            Text(snap.activeCount > 0 ? "\(snap.activeCount) 项进行中" : "全部待命")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(snap.activeCount > 0 ? BrandPalette.ink : .secondary)
                            Spacer(minLength: 6)
                            Button {
                                if QuotaResetAgentBridge.copyLiveProgressForPersonalAgent(snap) {
                                    flash("已复制实时进度给 Bot")
                                }
                            } label: {
                                Label("复制实时进度", systemImage: "doc.on.doc")
                            }
                            .buttonStyle(ContinuumGlassButtonStyle(prominent: true, size: .small))
                        }

                        VStack(alignment: .leading, spacing: 5) {
                            if snap.agents.isEmpty {
                                Text("当前暂无已连接的编程 Agent 会话，启动 Codex / Antigravity / Claude Code 后将自动在此汇报进度。")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .padding(.vertical, 4)
                            } else {
                                ForEach(snap.agents.prefix(5)) { item in
                                    HStack(spacing: 8) {
                                        Circle()
                                            .fill(item.needsAttention ? BrandPalette.quotaCritical : (item.isActive ? BrandPalette.signal : Color.secondary.opacity(0.35)))
                                            .frame(width: 6.5, height: 6.5)
                                        Text(verbatim: item.agent)
                                            .font(.caption.weight(.semibold))
                                            .foregroundStyle(BrandPalette.ink)
                                            .frame(width: 96, alignment: .leading)
                                            .lineLimit(1)
                                        Text(verbatim: item.stage)
                                            .font(.caption.weight(.medium))
                                            .foregroundStyle(item.isActive ? BrandPalette.ink : .secondary)
                                            .lineLimit(1)
                                        if let ws = item.workspace {
                                            Text(verbatim: "[\(ws)]")
                                                .font(.caption2.monospaced())
                                                .foregroundStyle(.tertiary)
                                                .lineLimit(1)
                                        }
                                        Spacer(minLength: 6)
                                        if let title = item.taskTitle {
                                            Text(verbatim: title)
                                                .font(.caption)
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                                .truncationMode(.tail)
                                        }
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 5.5)
                                    .background(Color.primary.opacity(scheme == .dark ? 0.045 : 0.03), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                                }
                            }
                        }
                    }

                    Rectangle().fill(BrandPalette.hairline()).frame(height: 1)

                    // Section 2: Default Auto-Sync Target
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Text("默认自动同步重置时间")
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(BrandPalette.ink)
                            Spacer(minLength: 6)
                            if autoSyncTarget != .off {
                                Button("立即同步一次") {
                                    let count = QuotaResetAgentBridge.syncAllEligibleNow(
                                        futureResets,
                                        target: autoSyncTarget,
                                        scope: autoSyncScope
                                    )
                                    flash(count > 0 ? "已同步 \(count) 条至 \(autoSyncTarget.title)" : "暂无符合条件的未来重置节点")
                                }
                                .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                            }
                        }

                        HStack(spacing: 8) {
                            CohesiveSegmentedBar(
                                items: ResetAutoSyncTarget.allCases.map { .init($0, $0.title) },
                                selection: Binding(
                                    get: { autoSyncTarget },
                                    set: { next in
                                        autoSyncTarget = next
                                        QuotaResetAgentBridge.autoSyncTarget = next
                                        let refreshed = QuotaResetExportSnapshot(
                                            updatedAt: Date(),
                                            timezone: snap.timezone,
                                            autoSyncTarget: next,
                                            autoSyncScope: autoSyncScope,
                                            agents: snap.agents,
                                            resets: futureResets
                                        )
                                        QuotaResetAgentBridge.publish(refreshed)
                                        flash(next == .off ? "已切为手动同步" : "默认自动同步：\(next.title)")
                                    }
                                ),
                                expandsHorizontally: false,
                                label: "默认同步目标",
                                compact: true
                            )
                            .fixedSize(horizontal: true, vertical: false)

                            if autoSyncTarget != .off {
                                Spacer(minLength: 4)
                                CohesiveSegmentedBar(
                                    items: ResetAutoSyncScope.allCases.map { .init($0, $0.title) },
                                    selection: Binding(
                                        get: { autoSyncScope },
                                        set: { next in
                                            autoSyncScope = next
                                            QuotaResetAgentBridge.autoSyncScope = next
                                            let refreshed = QuotaResetExportSnapshot(
                                                updatedAt: Date(),
                                                timezone: snap.timezone,
                                                autoSyncTarget: autoSyncTarget,
                                                autoSyncScope: next,
                                                agents: snap.agents,
                                                resets: futureResets
                                            )
                                            QuotaResetAgentBridge.publish(refreshed)
                                            flash("触发范围：\(next.title)")
                                        }
                                    ),
                                    expandsHorizontally: false,
                                    label: "自动同步时机",
                                    compact: true
                                )
                                .fixedSize(horizontal: true, vertical: false)
                            }
                        }

                        Text(autoSyncTarget == .off
                             ? "开启后，发现新的未来重置时间时按周期去重写入 Things 3、Apple 提醒事项或系统日历。"
                             : "已开启自动同步（同一重置周期仅写入一次，绝不重复建单）。")
                            .font(.caption)
                            .foregroundStyle(.secondary)
                    }

                    Rectangle().fill(BrandPalette.hairline()).frame(height: 1)

                    // Section 3: Upcoming Quota Resets (Future Only)
                    VStack(alignment: .leading, spacing: 8) {
                        HStack(spacing: 8) {
                            Text("未来重置节点 · 一键加入提醒")
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(BrandPalette.ink)
                            Spacer(minLength: 6)
                            Button {
                                if QuotaResetAgentBridge.copyAllForPersonalAgent(futureResets) {
                                    flash("已复制全部重置时间")
                                }
                            } label: {
                                Label("复制全部", systemImage: "text.badge.plus")
                            }
                            .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                            .disabled(futureResets.isEmpty)
                        }

                        if futureResets.isEmpty {
                            Text("当前暂无未到期的重置时间，在概览点「刷新全部」后将自动列出每个未来窗口。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                                .padding(.vertical, 4)
                        } else {
                            VStack(spacing: 5) {
                                ForEach(futureResets.prefix(5)) { entry in
                                    HStack(spacing: 8) {
                                        VStack(alignment: .leading, spacing: 1.5) {
                                            Text(verbatim: entry.displayTitle.replacingOccurrences(of: " 额度重置", with: ""))
                                                .font(.caption.weight(.semibold))
                                                .foregroundStyle(BrandPalette.ink)
                                                .lineLimit(1)
                                            let pctStr = entry.remainingPercent.map { "余 \(Int($0.rounded()))%" } ?? "待更新"
                                            let resetStr = entry.resetsAt.map(formatResetDate) ?? "待上报"
                                            Text(verbatim: "\(resetStr) · \(pctStr)")
                                                .font(.caption2.monospacedDigit())
                                                .foregroundStyle(.secondary)
                                                .lineLimit(1)
                                        }
                                        Spacer(minLength: 6)
                                        Button("Things 3") {
                                            if QuotaResetAgentBridge.openInThings3(entry) {
                                                flash("已打开 Things 3")
                                            } else {
                                                flash("未检测到 Things 3")
                                            }
                                        }
                                        .buttonStyle(ContinuumGlassButtonStyle(prominent: autoSyncTarget == .things3 || autoSyncTarget == .off, size: .small))
                                        .fixedSize()

                                        Button("提醒事项") {
                                            if QuotaResetAgentBridge.queueReminderSync(entry) {
                                                flash("已发送至提醒事项")
                                            }
                                        }
                                        .buttonStyle(ContinuumGlassButtonStyle(prominent: autoSyncTarget == .reminders, size: .small))
                                        .fixedSize()

                                        Button("日历") {
                                            if QuotaResetAgentBridge.openCalendarReminder(entry) {
                                                flash("已生成日历提醒")
                                            }
                                        }
                                        .buttonStyle(ContinuumGlassButtonStyle(prominent: autoSyncTarget == .calendar, size: .small))
                                        .fixedSize()

                                        Button("Bot") {
                                            if QuotaResetAgentBridge.copyForPersonalAgent(entry) {
                                                flash("已复制给 Bot")
                                            }
                                        }
                                        .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                                        .fixedSize()
                                    }
                                    .padding(.horizontal, 10)
                                    .padding(.vertical, 6)
                                    .background(Color.primary.opacity(scheme == .dark ? 0.045 : 0.03), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                                }
                            }
                        }
                    }
                }
                .padding(FillDesignTokens.space5)
            }
            .scrollBounceBehavior(.basedOnSize)

            Rectangle().fill(BrandPalette.hairline()).frame(height: 1)

            // Pinned Compact Footer
            HStack(spacing: 10) {
                Text(verbatim: "~/.fill/status.json · ~/.fill/resets.md · 快捷指令「获取 AI 当前进度」")
                    .font(.system(size: 11, design: .monospaced))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.tail)
                Spacer(minLength: 8)
                Button("打开快捷指令") {
                    if let url = URL(string: "shortcuts://") {
                        NSWorkspace.shared.open(url)
                    }
                }
                .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                .fixedSize()
            }
            .padding(.horizontal, FillDesignTokens.space5)
            .padding(.vertical, FillDesignTokens.space4)
        }
        .frame(width: 560, height: 470)
        .background(BrandPalette.paper)
    }

    private func flash(_ text: String) {
        withAnimation(.easeOut(duration: 0.16)) {
            feedback = text
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2.2))
            if feedback == text {
                withAnimation(.easeOut(duration: 0.16)) {
                    feedback = nil
                }
            }
        }
    }

    private func formatResetDate(_ date: Date) -> String {
        let fmt = DateFormatter()
        fmt.locale = Locale(identifier: "zh_CN")
        fmt.dateFormat = "M月d日 HH:mm"
        return fmt.string(from: date)
    }
}
#endif
