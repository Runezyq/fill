#if os(macOS)
import SwiftUI
import FillCore

enum UnifiedTaskItem: Identifiable, Equatable {
    case antigravity(AntigravitySessionSnapshot)
    case codex(CodexSessionSnapshot)
    case claudeCode(ClaudeCodeSessionSnapshot)
    case external(ExternalAgentSessionSnapshot)

    var id: String {
        switch self {
        case .antigravity(let s): return "agy-\(s.id)"
        case .codex(let s): return "codex-\(s.id)"
        case .claudeCode(let s): return "claude-\(s.id)"
        case .external(let s): return s.scopedID
        }
    }

    var rawID: String {
        switch self {
        case .antigravity(let s): return s.id
        case .codex(let s): return s.id
        case .claudeCode(let s): return s.id
        case .external(let s): return s.id
        }
    }

    var source: DevTaskSource {
        switch self {
        case .antigravity: return .antigravity
        case .codex: return .codex
        case .claudeCode: return .claudeCode
        case .external(let s): return s.source
        }
    }

    var title: String {
        switch self {
        case .antigravity(let s): return s.title
        case .codex(let s): return s.title
        case .claudeCode(let s): return s.title
        case .external(let s): return s.title
        }
    }

    var lastActivityAt: Date? {
        switch self {
        case .antigravity(let s): return s.lastActivityAt
        case .codex(let s): return s.lastActivityAt
        case .claudeCode(let s): return s.lastActivityAt
        case .external(let s): return s.lastActivityAt
        }
    }

    var recordedEvents: [CodexActivity] {
        switch self {
        case .antigravity(let s): return s.activities
        case .codex(let s): return s.activities
        case .claudeCode(let s): return s.activities
        case .external(let s): return s.activities
        }
    }

    var activitiesCount: Int { recordedEvents.count }

    var startedAt: Date? {
        switch self {
        case .antigravity(let s): return s.startedAt
        case .codex(let s): return s.startedAt
        case .claudeCode(let s): return s.startedAt
        case .external(let s): return s.startedAt
        }
    }

    var workspaceName: String? {
        let raw: String?
        switch self {
        case .antigravity(let s): raw = s.workspaceName
        case .codex(let s): raw = s.project
        case .claudeCode(let s): raw = s.workspaceName
        case .external(let s): raw = s.workspaceName
        }
        return Self.cleanDisplayName(raw)
    }

    static func cleanDisplayName(_ raw: String?) -> String? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines), !trimmed.isEmpty else {
            return nil
        }
        if trimmed.hasPrefix("/") || trimmed.hasPrefix("~/") {
            let base = URL(fileURLWithPath: trimmed).lastPathComponent
            return base.isEmpty ? nil : base
        }
        return trimmed
    }

    func phase(at now: Date) -> CodexTaskPhase {
        switch self {
        case .antigravity(let s): return s.phase(at: now)
        case .codex(let s): return s.phase(at: now)
        case .claudeCode(let s): return s.phase(at: now)
        case .external(let s): return s.phase(at: now)
        }
    }

    func isLiveOrRecent(at now: Date) -> Bool {
        let p = phase(at: now)
        if p == .running || p == .waitingForApproval || p == .waitingForInput {
            return true
        }
        if let lastActivityAt, now.timeIntervalSince(lastActivityAt) <= 15 * 60 {
            return true
        }
        return false
    }
}

enum DashboardTaskLabels {
    static func phase(_ phase: CodexTaskPhase, source: DevTaskSource? = nil) -> String {
        switch phase {
        case .running: return "正在活动"
        case .waitingForApproval: return "等待审批"
        case .waitingForInput: return "等待回复"
        case .completed: return "本轮已完成"
        case .stopped: return "本轮已停止"
        case .quiet: return "暂无新活动"
        case .unknown: return source?.isThirdParty == true ? "本机活动记录" : "等待状态上报"
        }
    }

    static func activity(_ kind: CodexActivity.Kind) -> String {
        switch kind {
        case .started: return "任务开始"
        case .command: return "执行命令"
        case .fileChange: return "修改文件"
        case .tool: return "调用工具"
        case .message: return "生成回复"
        case .thinking: return "生成中"
        case .compaction: return "整理上下文"
        case .completed: return "本轮完成"
        case .stopped: return "任务已停止"
        default: return kind.capsuleLabel ?? "执行中"
        }
    }
}

struct CodexSessionListView: View {
    let items: [UnifiedTaskItem]
    let now: Date
    @Binding var selectedID: String?
    let namespace: Namespace.ID
    let reduceMotion: Bool

    var body: some View {
        let selectedItem = items.first(where: { $0.id == selectedID }) ?? items.first
        ContinuumCard(padding: 16, cornerRadius: 20) {
            VStack(spacing: 6) {
                ForEach(items) { item in
                    let isSelected = selectedItem?.id == item.id
                    let phase = item.phase(at: now)
                    let isRunning = phase == .running
                    let isWaiting = phase == .waitingForApproval || phase == .waitingForInput
                    Button {
                        withAnimation(FillMotion.interactive(reduceMotion: reduceMotion)) {
                            selectedID = item.id
                        }
                    } label: {
                        HStack(spacing: 10) {
                            ZStack {
                                if isSelected {
                                    Capsule(style: .continuous)
                                        .fill(isWaiting ? BrandPalette.warning : BrandPalette.ink)
                                        .frame(width: 2.5, height: 28)
                                        .matchedGeometryEffect(id: "session-active-spine", in: namespace)
                                } else {
                                    Color.clear.frame(width: 2.5, height: 28)
                                }
                            }
                            VStack(alignment: .leading, spacing: 4) {
                                HStack(spacing: 6) {
                                    ToolMark(id: item.source.rawValue, size: 17)
                                    Text(verbatim: item.source.displayName)
                                        .font(.caption.weight(.medium))
                                        .foregroundStyle(.secondary)
                                    Spacer(minLength: 4)
                                    if let date = item.lastActivityAt {
                                        Text(date, style: .relative)
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.tertiary)
                                    }
                                }
                                Text(item.title)
                                    .font(.subheadline.weight(.semibold))
                                    .foregroundStyle(BrandPalette.ink)
                                    .lineLimit(1)
                                HStack(spacing: 6) {
                                    ContinuumPulseDot(
                                        color: isWaiting ? BrandPalette.warning : (isRunning ? BrandPalette.ink : .secondary.opacity(0.45)),
                                        active: isRunning,
                                        dotSize: 5.5
                                    )
                                    Text(LocalizedStringKey(DashboardTaskLabels.phase(phase, source: item.source)))
                                        .font(.caption)
                                        .foregroundStyle(isWaiting ? BrandPalette.warning : (isRunning ? BrandPalette.ink : Color.secondary))
                                }
                            }
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10)
                        .padding(.vertical, 9)
                        .background {
                            if isSelected {
                                RoundedRectangle(cornerRadius: 11, style: .continuous)
                                    .fill(Color.primary.opacity(0.065))
                                    .matchedGeometryEffect(id: "selected-session-bg", in: namespace)
                            }
                        }
                        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .cohesiveInteractive(cornerRadius: 12)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                    .accessibilityIdentifier("codex.session.\(item.rawID)")
                }
            }
        }
    }
}

struct CodexSessionDetailCard: View {
    @Environment(CodexMonitorStore.self) private var monitor
    let item: UnifiedTaskItem
    let now: Date
    let reduceMotion: Bool
    var embedded: Bool = false

    @ViewBuilder
    private func cardContainer<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        if embedded {
            VStack(alignment: .leading, spacing: 10) {
                content()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
            .padding(.horizontal, 4)
            .padding(.vertical, 2)
        } else {
            ContinuumCard(padding: 18, cornerRadius: 20) {
                content()
            }
        }
    }

    var body: some View {
        switch item {
        case .antigravity(let session):
            let phase = session.phase(at: now)
            cardContainer {
                headerRow(source: .antigravity, phase: phase, startedAt: session.startedAt, model: nil)
                Text(session.title).font(.callout.weight(.semibold)).lineLimit(2)
                statusRow(phase: phase, trailing: session.workspaceName)
                if !session.activities.isEmpty {
                    Divider()
                    adaptiveActivityTimeline(session.activities)
                }
            }
        case .codex(let session):
            let phase = session.phase(at: now)
            cardContainer {
                headerRow(source: .codex, phase: phase, startedAt: session.startedAt, model: nil)
                if let model = session.model {
                    let speed = monitor.speed(for: session, at: now)
                    HStack(spacing: 10) {
                        Text(verbatim: model).font(.caption.monospaced()).lineLimit(1).truncationMode(.middle)
                        Label(speed?.label ?? "倍速未上报", systemImage: "gauge.with.dots.needle.67percent")
                            .font(.caption).foregroundStyle(.secondary).fixedSize()
                    }
                    .help(speed?.detail ?? "日志未提供本轮速度。不会用订阅套餐或计费倍率推断。")
                }
                Text(session.title).font(.callout.weight(.semibold)).lineLimit(2)
                statusRow(phase: phase, trailing: UnifiedTaskItem.cleanDisplayName(session.project))
                if !session.activities.isEmpty {
                    Divider()
                    adaptiveActivityTimeline(session.activities)
                }
                if !embedded, session.tokens != nil {
                    Divider()
                    Text("会话 Token 分布").font(.caption.weight(.semibold))
                    tokenBreakdown(session.tokens)
                        .accessibilityIdentifier("codex.tokens")
                }
            }
        case .claudeCode(let session):
            let phase = session.phase(at: now)
            cardContainer {
                headerRow(source: .claudeCode, phase: phase, startedAt: session.startedAt, model: session.model)
                Text(session.title).font(.callout.weight(.semibold)).lineLimit(2)
                statusRow(phase: phase, trailing: session.workspaceName)
                if !session.activities.isEmpty {
                    Divider()
                    adaptiveActivityTimeline(session.activities)
                }
            }
        case .external(let session):
            let phase = session.phase(at: now)
            cardContainer {
                headerRow(source: session.source, phase: phase, startedAt: session.startedAt, model: nil)
                Text(session.title).font(.callout.weight(.semibold)).lineLimit(2)
                statusRow(phase: phase, trailing: session.workspaceName)
                if !session.activities.isEmpty {
                    Divider()
                    adaptiveActivityTimeline(session.activities)
                }
            }
        }
    }

    private func adaptiveActivityTimeline(_ allActivities: [CodexActivity]) -> some View {
        let recent = Array(allActivities.suffix(6).reversed())
        return ViewThatFits(in: .vertical) {
            activityTimeline(Array(recent.prefix(5)))
            activityTimeline(Array(recent.prefix(4)))
            activityTimeline(Array(recent.prefix(3)))
            activityTimeline(Array(recent.prefix(2)))
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
    }

    private func headerRow(source: DevTaskSource, phase: CodexTaskPhase, startedAt: Date?, model: String?) -> some View {
        let isLive = phase == .running || phase == .waitingForApproval || phase == .waitingForInput
        let isWaiting = phase == .waitingForApproval || phase == .waitingForInput
        return HStack(spacing: 6) {
            ToolMark(id: source.rawValue, size: 19)
            Text(verbatim: source.displayName)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(BrandPalette.ink)
                .lineLimit(1)
            Spacer(minLength: 4)
            if isLive, let startedAt {
                LiveElapsedBadge(startedAt: startedAt)
                    .fixedSize()
            }
            if let model {
                Text(model).font(.caption2.monospaced()).foregroundStyle(.secondary).lineLimit(1)
            }
            if !source.isThirdParty {
                Button {
                    HostAppActivator.activate(source: source)
                } label: {
                    Label(isWaiting ? "处理" : "切窗", systemImage: "arrow.up.forward")
                        .font(.caption.weight(.semibold))
                }
                .buttonStyle(ContinuumGlassButtonStyle(prominent: isWaiting, size: .small))
                .fixedSize()
                .help("切到 \(source.displayName) 窗口")
            }
        }
    }

    private func statusRow(phase: CodexTaskPhase, trailing: String?) -> some View {
        let isWaiting = phase == .waitingForApproval || phase == .waitingForInput
        return HStack(spacing: 8) {
            ContinuumPulseDot(
                color: isWaiting ? BrandPalette.warning : (phase == .running ? BrandPalette.ink : .secondary),
                active: phase == .running,
                dotSize: 6
            )
            Text(LocalizedStringKey(DashboardTaskLabels.phase(phase, source: item.source)))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(isWaiting ? BrandPalette.warning : BrandPalette.ink)
                .accessibilityIdentifier("codex.task-status")
            Spacer()
            if let trailing {
                Text(trailing).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
        }
    }

    private func activityTimeline(_ activities: [CodexActivity]) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            ForEach(Array(activities.enumerated()), id: \.element.id) { idx, activity in
                HStack(alignment: .top, spacing: 10) {
                    VStack(spacing: 0) {
                        Circle()
                            .fill(idx == 0 ? BrandPalette.ink : Color.primary.opacity(0.24))
                            .frame(width: 6, height: 6)
                            .padding(.top, 4)
                        if idx < activities.count - 1 {
                            Rectangle()
                                .fill(Color.primary.opacity(0.10))
                                .frame(width: 1.5, height: 18)
                        }
                    }
                    HStack(alignment: .firstTextBaseline, spacing: 8) {
                        VStack(alignment: .leading, spacing: 2) {
                            if let module = activity.module {
                                Text(AppLocalization.localize(module))
                                    .font(.caption2.weight(.semibold))
                                    .foregroundStyle(idx == 0 ? BrandPalette.ink : Color.secondary)
                            }
                            Text(AppLocalization.localize(activity.detail ?? DashboardTaskLabels.activity(activity.kind)))
                                .font(.caption.weight(idx == 0 ? .semibold : .regular))
                                .lineLimit(2)
                        }
                        Spacer()
                        Text(activity.timestamp.formatted(date: .omitted, time: .standard))
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                    .padding(.bottom, idx < activities.count - 1 ? 8 : 0)
                }
            }
        }
    }

    @ViewBuilder
    private func tokenBreakdown(_ tokens: CodexTokens?) -> some View {
        let total = Double(max(1, tokens?.total ?? ((tokens?.input ?? 0) + (tokens?.output ?? 0))))
        VStack(spacing: 8) {
            tokenRow(label: "累计总量", value: tokens?.total, ratio: nil, tint: BrandPalette.accent)
            tokenRow(label: "输入", value: tokens?.input, ratio: tokens?.input.map { Double($0) / total }, tint: BrandPalette.accent)
            tokenRow(label: "其中缓存命中", value: tokens?.cachedInput, ratio: tokens?.cachedInput.map { Double($0) / total }, tint: BrandPalette.accent.opacity(0.65))
            tokenRow(label: "输出", value: tokens?.output, ratio: tokens?.output.map { Double($0) / total }, tint: Color.orange)
        }
    }

    private func tokenRow(label: String, value: Int64?, ratio: Double?, tint: Color) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack {
                Text(LocalizedStringKey(label)).font(.caption).foregroundStyle(.secondary)
                Spacer()
                Text(value.map { $0.formatted() } ?? AppLocalization.tr("暂未上报")).font(.caption.weight(.semibold).monospacedDigit())
            }
            if let ratio, ratio.isFinite, value != nil {
                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color.primary.opacity(0.07))
                        Capsule()
                            .fill(tint.opacity(0.8))
                            .frame(width: max(4, geo.size.width * min(max(ratio, 0), 1)))
                            .animation(FillMotion.meter(reduceMotion: reduceMotion), value: ratio)
                    }
                }
                .frame(height: 3.5)
            }
        }
    }
}

struct LiveElapsedBadge: View {
    let startedAt: Date

    var body: some View {
        if let validStart = validLiveTimerStartDate(startedAt) {
            HStack(spacing: 4) {
                Text("已运行")
                Text(validStart, style: .timer)
            }
            .font(.caption.weight(.semibold).monospacedDigit())
            .foregroundStyle(.secondary)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Color.primary.opacity(0.06), in: Capsule())
        }
    }
}
#endif
