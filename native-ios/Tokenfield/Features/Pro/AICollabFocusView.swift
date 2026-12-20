#if os(macOS)
import AppKit
import Combine
import SwiftUI
import TokenfieldCore
import UniformTypeIdentifiers

/// Mode 6 (2.9): AI Collaboration Focus Companion.
/// Combines a deep-work Pomodoro timer, overdue approval gentle alert, daily human-AI parallel efficiency card, and PNG export.
struct AICollabFocusView: View {
    @Environment(CodexMonitorStore.self) private var codexMonitor
    @Environment(AntigravityMonitorStore.self) private var antigravityMonitor
    @Environment(ClaudeCodeMonitorStore.self) private var claudeCodeMonitor
    @Environment(GeminiCLIMonitorStore.self) private var geminiCLIMonitor
    @Environment(CursorMonitorStore.self) private var cursorMonitor
    @Environment(TelemetryHub.self) private var telemetryHub
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @PageIsActive private var isPageActive: Bool

    @AppStorage("focus.timer-minutes.v1") private var presetMinutes: Int = 25
    @AppStorage("focus.approval-alert-minutes.v1") private var approvalThresholdMinutes: Int = 3
    @AppStorage("focus.sound-enabled.v1") private var soundEnabled: Bool = true
    @AppStorage("focus.completed-sessions-today.v1") private var completedFocusCount: Int = 0

    @State private var remainingSeconds: Int = 25 * 60
    @State private var isRunning = false
    @State private var lastChimeAt: Date?
    @State private var exportFeedback: String?

    private let ticker = Timer.publish(every: 1, on: .main, in: .common).autoconnect()

    private var timerProgress: Double {
        let total = max(Double(presetMinutes * 60), 1)
        return min(max(1.0 - Double(remainingSeconds) / total, 0), 1)
    }

    private var formattedCountdown: String {
        let m = remainingSeconds / 60
        let s = remainingSeconds % 60
        return String(format: "%02d:%02d", m, s)
    }

    var body: some View {
        let now = Date()
        let snapshot = buildSnapshot(now: now)

        ContinuumPageShell(
            eyebrow: "FOCUS · HUMAN × AI",
            title: "AI 协同专注模式",
            subtitle: "专注番茄钟、审批超时轻提醒与今日人机并行效率复盘"
        ) {
            Button {
                exportFocusCardPNG(snapshot)
            } label: {
                Label("导出效率卡", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(ContinuumGlassButtonStyle())
        } content: { width in
            let wide = width >= 720
            VStack(alignment: .leading, spacing: 18) {
                if let exportFeedback {
                    Text(exportFeedback)
                        .font(.caption.weight(.medium))
                        .foregroundStyle(BrandPalette.accent)
                }

                if snapshot.approvalOverdue {
                    overdueApprovalBanner(snapshot)
                }

                AdaptiveColumns(wide: wide) {
                    pomodoroCard(snapshot)
                } trailing: {
                    efficiencyMetricsCard(snapshot)
                }

                agentContributionCard(snapshot)
            }
        }
        .onReceive(ticker) { now in
            guard isPageActive else { return }
            if isRunning {
                if remainingSeconds > 0 {
                    remainingSeconds -= 1
                } else {
                    isRunning = false
                    completedFocusCount += 1
                    if soundEnabled { NSSound(named: "Glass")?.play() }
                    remainingSeconds = presetMinutes * 60
                }
            }
            let live = buildSnapshot(now: now)
            if live.approvalOverdue, soundEnabled {
                if lastChimeAt == nil || now.timeIntervalSince(lastChimeAt!) >= 180 {
                    lastChimeAt = now
                    NSSound(named: "Ping")?.play()
                }
            }
        }
        .onAppear {
            if !isRunning {
                remainingSeconds = presetMinutes * 60
            }
        }
    }

    private func overdueApprovalBanner(_ s: AICollabFocusSnapshot) -> some View {
        ContinuumCard(padding: 16, cornerRadius: 16) {
            HStack(spacing: 12) {
                Image(systemName: "hand.raised.fill")
                    .font(.title3)
                    .foregroundStyle(BrandPalette.warning)
                VStack(alignment: .leading, spacing: 2) {
                    Text("有 \(s.waitingApprovalCount) 项 Agent 任务正在等待你批准（已等待 \(Int(s.longestApprovalWaitSeconds / 60)) 分）")
                        .font(.subheadline.weight(.semibold))
                    Text("及时审批可避免多 Agent 并行队列空转。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
            }
        }
    }

    private func pomodoroCard(_ s: AICollabFocusSnapshot) -> some View {
        ContinuumCard(padding: 20, cornerRadius: 20) {
            HStack {
                Text("深度专注计时器")
                    .font(.headline)
                Spacer()
                Text("今日已完成 \(completedFocusCount) 轮")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
            }

            CohesiveSegmentedBar(
                items: [
                    .init(25, title: "25 分钟"),
                    .init(45, title: "45 分钟"),
                    .init(60, title: "60 分钟")
                ],
                selection: Binding(
                    get: { presetMinutes },
                    set: { mins in
                        presetMinutes = mins
                        isRunning = false
                        remainingSeconds = mins * 60
                    }
                )
            )

            HStack(spacing: 22) {
                ZStack {
                    ContinuumRingGauge(
                        progress: timerProgress,
                        tint: isRunning ? BrandPalette.accent : Color.secondary.opacity(0.4),
                        size: 96,
                        lineWidth: 8
                    )
                    Text(formattedCountdown)
                        .font(.system(size: 22, weight: .bold, design: .default))
                        .monospacedDigit()
                        .contentTransition(.numericText(countsDown: true))
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text(AppLocalization.localize(isRunning ? "专注进行中 · 后台共有 \(s.activeParallelAgents) 个 Agent 并行运行" : "选定时长开始专注，AI 后台任务状态实时同步"))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)

                    HStack(spacing: 8) {
                        Button {
                            withAnimation(TokenfieldMotion.interactive(reduceMotion: reduceMotion)) {
                                isRunning.toggle()
                            }
                        } label: {
                            Label(isRunning ? "暂停" : "开始专注", systemImage: isRunning ? "pause.fill" : "play.fill")
                        }
                        .buttonStyle(ContinuumGlassButtonStyle(prominent: true))

                        Button("重置") {
                            isRunning = false
                            remainingSeconds = presetMinutes * 60
                        }
                        .buttonStyle(ContinuumGlassButtonStyle())
                    }
                }
            }
            .padding(.vertical, 4)

            Divider()

            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("审批超时轻提醒")
                        .font(.subheadline.weight(.medium))
                    Text("Agent 等待人工批准超过 \(approvalThresholdMinutes) 分钟时柔和提示")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
                Spacer()
                Stepper("\(approvalThresholdMinutes) 分", value: $approvalThresholdMinutes, in: 1...15)
                    .fixedSize()
                Toggle("", isOn: $soundEnabled)
                    .labelsHidden()
                    .toggleStyle(.switch)
            }
        }
    }

    private func efficiencyMetricsCard(_ s: AICollabFocusSnapshot) -> some View {
        let h = s.totalAIMinutesToday / 60
        let m = s.totalAIMinutesToday % 60
        let totalText = h > 0 ? "\(h)小时 \(m)分" : "\(m) 分钟"

        return ContinuumCard(padding: 20, cornerRadius: 20) {
            HStack {
                Text("今日人机并行效率")
                    .font(.headline)
                Spacer()
                CraftStatusDotLabel(
                    text: s.waitingApprovalCount > 0 ? "\(s.waitingApprovalCount) 项待审批" : "全部顺畅",
                    color: s.waitingApprovalCount > 0 ? BrandPalette.warning : BrandPalette.signal
                )
            }

            CraftMetricStrip(items: [
                CraftMetricItem("并行加速比", value: String(format: "%.2fx", s.efficiencyMultiplier), detail: "多 Agent 并行增益"),
                CraftMetricItem("AI 协同总时长", value: totalText, detail: "\(s.todaySessions) 个今日会话")
            ])

            Divider()

            CraftMetricStrip(items: [
                CraftMetricItem("估算并行省时", value: "\(s.parallelSavedMinutes) 分钟", detail: "相对单线程串行"),
                CraftMetricItem(
                    "当前活跃并行",
                    value: "\(s.activeParallelAgents) 路",
                    detail: s.waitingApprovalCount > 0 ? "\(s.waitingApprovalCount) 项等待批准" : "无阻塞队列",
                    tone: s.waitingApprovalCount > 0 ? BrandPalette.warning : .primary
                )
            ])
        }
    }

    private func agentContributionCard(_ s: AICollabFocusSnapshot) -> some View {
        ContinuumCard(padding: 18, cornerRadius: 18) {
            Text("今日各 Agent 协同贡献")
                .font(.headline)
            if s.agentMetrics.isEmpty {
                Text("今天尚未捕获到 Agent 会话。启动 Codex / Antigravity / Claude Code / Gemini CLI / Cursor 后会自动汇总。")
                    .font(.caption)
                    .foregroundStyle(.secondary)
            } else {
                let maxMins = max(s.agentMetrics.map(\.estimatedMinutes).max() ?? 1, 1)
                VStack(spacing: 10) {
                    ForEach(s.agentMetrics) { item in
                        HStack(spacing: 10) {
                            Label { Text(verbatim: item.source.displayName) } icon: { ToolMark(id: item.source.rawValue, size: 18) }
                                .font(.subheadline.weight(.medium))
                                .frame(width: 130, alignment: .leading)
                            GeometryReader { geo in
                                ZStack(alignment: .leading) {
                                    Capsule().fill(Color.primary.opacity(0.08))
                                    Capsule()
                                        .fill(BrandPalette.accent)
                                        .frame(width: max(10, geo.size.width * (Double(item.estimatedMinutes) / Double(maxMins))))
                                }
                            }
                            .frame(height: 7)
                            Text(AppLocalization.localize("\(item.activeSessions) 会话 · 约 \(item.estimatedMinutes) 分"))
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .frame(width: 130, alignment: .trailing)
                        }
                    }
                }
            }
        }
    }

    private func buildSnapshot(now: Date) -> AICollabFocusSnapshot {
        var sessions: [WorkDigestSessionInput] = []
        var waitingStarts: [Date] = []

        if let s = codexMonitor.snapshot?.sessions {
            for item in s {
                sessions.append(.init(source: .codex, title: item.title, startedAt: item.startedAt, lastActivityAt: item.lastActivityAt, modules: [], activityCount: item.activities.count))
                if item.phase(at: now) == .waitingForApproval {
                    waitingStarts.append(item.lastActivityAt ?? item.startedAt ?? now)
                }
            }
        }
        if let s = antigravityMonitor.snapshot?.sessions {
            for item in s {
                sessions.append(.init(source: .antigravity, title: item.title, startedAt: item.startedAt, lastActivityAt: item.lastActivityAt, modules: [], activityCount: item.activities.count))
                if item.phase(at: now) == .waitingForApproval {
                    waitingStarts.append(item.lastActivityAt ?? item.startedAt ?? now)
                }
            }
        }
        if let s = claudeCodeMonitor.snapshot?.sessions {
            for item in s {
                sessions.append(.init(source: .claudeCode, title: item.title, startedAt: item.startedAt, lastActivityAt: item.lastActivityAt, modules: [], activityCount: item.activities.count))
                if item.phase(at: now) == .waitingForApproval {
                    waitingStarts.append(item.lastActivityAt ?? item.startedAt ?? now)
                }
            }
        }
        if let s = geminiCLIMonitor.snapshot?.sessions {
            for item in s {
                sessions.append(.init(source: .geminiCLI, title: item.title, startedAt: item.startedAt, lastActivityAt: item.lastActivityAt, modules: [], activityCount: item.activities.count))
            }
        }
        if let s = cursorMonitor.snapshot?.sessions {
            for item in s {
                sessions.append(.init(source: .cursor, title: item.title, startedAt: item.startedAt, lastActivityAt: item.lastActivityAt, modules: [], activityCount: item.activities.count))
            }
        }

        return AICollabFocusEngine.analyze(
            sessions: sessions,
            activeRunningCount: telemetryHub.progress.totalActiveCount,
            waitingApprovalStartDates: waitingStarts,
            approvalOverdueThresholdSeconds: TimeInterval(approvalThresholdMinutes * 60),
            now: now
        )
    }

    @MainActor
    private func exportFocusCardPNG(_ s: AICollabFocusSnapshot) {
        let card = FocusShareCard(snapshot: s, completedFocusCount: completedFocusCount, accent: BrandPalette.accent)
        let renderer = ImageRenderer(content: card)
        renderer.scale = 2.0
        guard let cg = renderer.cgImage,
              let png = NSBitmapImageRep(cgImage: cg).representation(using: .png, properties: [:]) else {
            exportFeedback = "效率卡渲染失败，请重试。"
            return
        }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd"
        panel.nameFieldStringValue = "Fill-Focus-\(fmt.string(from: Date())).png"
        if panel.runModal() == .OK, let url = panel.url {
            do {
                try png.write(to: url, options: .atomic)
                exportFeedback = "已导出高清专注效率卡至 \(url.lastPathComponent)"
            } catch {
                exportFeedback = "导出失败：\(error.localizedDescription)"
            }
        }
    }
}

private struct FocusShareCard: View {
    let snapshot: AICollabFocusSnapshot
    let completedFocusCount: Int
    let accent: Color

    var body: some View {
        let h = snapshot.totalAIMinutesToday / 60
        let m = snapshot.totalAIMinutesToday % 60
        let dur = h > 0 ? "\(h)小时 \(m)分" : "\(m) 分钟"
        let fmt = DateFormatter()
        fmt.dateFormat = "yyyy-MM-dd"

        return VStack(alignment: .leading, spacing: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("Fill 人机协同效率卡")
                        .font(.system(size: 20, weight: .bold))
                        .foregroundStyle(Color(red: 0.10, green: 0.14, blue: 0.20))
                    Text("今日专注与多 Agent 并行汇总 · \(fmt.string(from: Date()))")
                        .font(.system(size: 12))
                        .foregroundStyle(Color(red: 0.38, green: 0.44, blue: 0.52))
                }
                Spacer()
                Text(String(format: "%.2fx 并行加速", snapshot.efficiencyMultiplier))
                    .font(.system(size: 13, weight: .bold))
                    .foregroundStyle(accent)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(accent.opacity(0.12), in: Capsule())
            }

            HStack(spacing: 12) {
                tile("AI 协同总时长", dur)
                tile("估算并行省时", "\(snapshot.parallelSavedMinutes) 分钟")
                tile("深度专注完成", "\(completedFocusCount) 轮")
            }

            HStack {
                Text("仅统计本机任务元数据与专注轮次 · 盏 · Fill")
                    .font(.system(size: 10.5))
                    .foregroundStyle(Color(red: 0.44, green: 0.50, blue: 0.58))
                Spacer()
                Text("Fill")
                    .font(.system(size: 10.5, weight: .semibold, design: .default))
                    .foregroundStyle(accent)
            }
        }
        .padding(24)
        .frame(width: 640, alignment: .leading)
        .background(
            LinearGradient(
                colors: [Color(red: 0.965, green: 0.975, blue: 0.992), Color(red: 0.925, green: 0.945, blue: 0.975)],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        )
    }

    private func tile(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(AppLocalization.localize(title)).font(.system(size: 11, weight: .semibold)).foregroundStyle(Color(red: 0.40, green: 0.46, blue: 0.54))
            Text(AppLocalization.localize(value)).font(.system(size: 18, weight: .bold, design: .default)).foregroundStyle(Color(red: 0.12, green: 0.16, blue: 0.24))
        }
        .padding(14)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.white.opacity(0.86), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
    }
}
#endif
