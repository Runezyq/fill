#if os(macOS)
import AppKit
import SwiftUI

/// Fill 派工桌面工作区。
/// 数据和窗口行为由 `DispatchStore`（DispatchData.swift）提供；本文件只负责布局与交互。
struct DispatchDashboardView: View {
    let store: DispatchStore

    @State private var query = ""
    @State private var agentFilter = ""
    @State private var statusFilter: DispatchStatusFilter = .all
    @State private var showingTask = false
    @State private var showingInbox = false
    @State private var showingModels = false
    @State private var showConfirmation = false
    @FocusState private var searchFocused: Bool

    init(store: DispatchStore) {
        self.store = store
    }

    var body: some View {
        GeometryReader { proxy in
            let compact = proxy.size.height < 600 || proxy.size.width < 900
            VStack(spacing: 0) {
                DispatchHeader(store: store, compact: compact, newTask: { showingTask = true }, inbox: { showingInbox = true })
                if let snapshot = store.snapshot {
                    if let issue = store.issue {
                        DispatchIssueBanner(text: "本次刷新失败，保留上次读取的状态。", detail: issue)
                    }
                    workspace(snapshot, size: proxy.size, compact: compact)
                } else if let issue = store.issue {
                    ContentUnavailableView {
                        Label("读不到任务状态", systemImage: "exclamationmark.triangle")
                    } description: {
                        Text(issue)
                    } actions: {
                        Button("重新读取") { store.refresh() }
                            .keyboardShortcut(.defaultAction)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    VStack(spacing: 10) {
                        ProgressView().controlSize(.regular)
                        Text("正在读取本机任务…").foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .accessibilityElement(children: .combine)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .localizedNavigationTitle("Agent 派工")
        .background(Color(nsColor: .windowBackgroundColor))
        .tint(DispatchPalette.indigo)
        .background { keyboardShortcuts }
        .sheet(isPresented: $showingTask) { DispatchTaskEditor(store: store) }
        .sheet(isPresented: $showingInbox) { DispatchInbox(store: store) }
        .onChange(of: store.confirmation) { _, message in if message != nil { showConfirmation = true } }
        .alert(store.confirmation ?? "操作已提交", isPresented: $showConfirmation) {
            Button("知道了") { store.clearConfirmation() }
        }
        .task {
            while !Task.isCancelled {
                store.refresh()
                do { try await Task.sleep(for: .seconds(15)) }
                catch { return }
            }
        }
    }

    private func workspace(_ snapshot: DispatchSnapshot, size: CGSize, compact: Bool) -> some View {
        let listWidth = min(380, max(220, size.width * 0.40))
        return VStack(spacing: compact ? 10 : 14) {
            if let policy = snapshot.policy { DispatchLimitsStrip(policy: policy, wide: size.width >= 390) }
            DisclosureGroup("模型状态", isExpanded: $showingModels) {
                DispatchRunnerStrip(snapshot: snapshot, compact: compact)
                    .padding(.top, 6)
            }
            .controlSize(.small)
            .frame(maxWidth: .infinity, alignment: .leading)
            HStack(spacing: 0) {
                DispatchRunList(snapshot: snapshot, store: store, query: $query, agentFilter: $agentFilter,
                    statusFilter: $statusFilter, searchFocused: $searchFocused, compact: compact)
                    .frame(width: listWidth)
                Divider()
                DispatchRunDetail(snapshot: snapshot, store: store, compact: compact)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Color(nsColor: .controlBackgroundColor))
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .strokeBorder(DispatchPalette.outline, lineWidth: 1)
            }
        }
        .padding(.horizontal, compact ? 12 : 18)
        .padding(.bottom, compact ? 12 : 18)
        .padding(.top, compact ? 8 : 12)
    }

    /// 不可见按钮承载 ⌘F（聚焦搜索）；⌘R 挂在刷新按钮上，⎋ 在搜索框内清空。
    private var keyboardShortcuts: some View {
        ZStack {
            Button("搜索任务") { searchFocused = true }
                .keyboardShortcut("f", modifiers: .command)
        }
        .frame(width: 0, height: 0)
        .opacity(0)
        .accessibilityHidden(true)
    }
}

private struct DispatchLimitsStrip: View {
    let policy: DispatchPolicy
    let wide: Bool

    var body: some View {
        let now = Date()
        let summary = policy.sharedSummary
        let paused = policy.codex.active && !policy.codex.allowed
        NativeCard {
            AdaptiveColumns(wide: wide) {
                VStack(alignment: .leading, spacing: 6) {
                    WorkspaceBudgetReadout(gateway: summary.gateway, now: now)
                    if let wallet = policy.wallet {
                        Text("DeepSeek ¥\(WorkspaceUsageLabel.money(wallet.deepseek)) · Claude ¥\(WorkspaceUsageLabel.money(wallet.claude))")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
            } trailing: {
                VStack(alignment: .leading, spacing: 6) {
                    WorkspaceQuotaReadout(title: "Codex 5 小时剩余", reading: summary.codex, now: now)
                    if paused {
                        Label("自动派工暂缓", systemImage: "pause.circle")
                            .font(.caption).foregroundStyle(.orange)
                    }
                }
                .help("工作日 15:00–22:30，5 小时额度低于 50% 时暂缓 Codex 自动派工。")
            }
        }
    }
}

// MARK: - 筛选

private enum DispatchStatusFilter: String, CaseIterable, Identifiable {
    case all, claimed, queued, retrying, deferred, problem, done
    var id: String { rawValue }

    var title: String {
        switch self {
        case .all: "全部状态"
        case .claimed: "执行中"
        case .queued: "排队中"
        case .retrying: "等待重试"
        case .deferred: "额度暂缓"
        case .problem: "有报错"
        case .done: "已完成"
        }
    }

    func matches(_ run: DispatchRun) -> Bool {
        switch self {
        case .all: true
        case .problem: !run.error.isEmpty
        case .claimed: run.state == "claimed" || run.state == "running"
        default: run.state == rawValue
        }
    }
}

private enum DispatchSearch {
    /// 编号优先：「11」「#11」「第11轮」都精确匹配轮次；同时在规则、执行者、回执、报错和触发事件中查找。
    static func matches(_ run: DispatchRun, term raw: String, agentName: String) -> Bool {
        let term = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !term.isEmpty else { return true }
        let digits = term.trimmingCharacters(in: CharacterSet(charactersIn: "#＃第轮 "))
        if let number = Int(digits), !digits.isEmpty {
            if run.id == number { return true }
            if term.hasPrefix("#") || term.hasPrefix("＃") || term.hasPrefix("第") { return false }
        }
        // 纯数字不再做编号的子串匹配，免得「11」把第 110、211 轮也带出来。
        let fields = [run.rule, run.summary, run.error, agentName] + run.events.map(\.summary)
        return fields.contains { $0.lowercased().contains(term) }
    }
}

// MARK: - 状态外观

private enum DispatchPalette {
    /// Apple HIG 静谧蓝（浅 / 深 / 浅高对比 / 深高对比），与 macOS 27 液态玻璃图标保持一致。
    static let indigo = adaptive("TokenfieldDispatchCalmBlue",
        light: (0.141, 0.408, 0.729), dark: (0.357, 0.608, 0.941),
        lightHigh: (0.094, 0.310, 0.588), darkHigh: (0.490, 0.706, 1.000))
    /// 文字用静谧蓝：深色下保证高可读对比度。
    static let indigoText = adaptive("TokenfieldDispatchCalmBlueText",
        light: (0.141, 0.408, 0.729), dark: (0.420, 0.659, 0.961),
        lightHigh: (0.094, 0.310, 0.588), darkHigh: (0.549, 0.753, 1.000))
    static let outline = Color.primary.opacity(0.1)

    private typealias RGB = (CGFloat, CGFloat, CGFloat)
    private static func adaptive(_ name: String, light: RGB, dark: RGB, lightHigh: RGB, darkHigh: RGB) -> Color {
        Color(nsColor: NSColor(name: NSColor.Name(name)) { appearance in
            let match = appearance.bestMatch(from: [.aqua, .darkAqua,
                .accessibilityHighContrastAqua, .accessibilityHighContrastDarkAqua])
            let rgb: RGB
            if match == NSAppearance.Name.darkAqua {
                rgb = dark
            } else if match == NSAppearance.Name.accessibilityHighContrastAqua {
                rgb = lightHigh
            } else if match == NSAppearance.Name.accessibilityHighContrastDarkAqua {
                rgb = darkHigh
            } else {
                rgb = light
            }
            return NSColor(srgbRed: rgb.0, green: rgb.1, blue: rgb.2, alpha: 1)
        })
    }
}

private enum DispatchTone {
    case good, active, warn, bad, neutral

    var color: Color {
        switch self {
        case .good: .green
        case .active: DispatchPalette.indigoText
        case .warn: .orange
        case .bad: .red
        case .neutral: .secondary
        }
    }

    static func of(_ run: DispatchRun) -> DispatchTone {
        if !run.error.isEmpty, ["cancelled", "failed", "error"].contains(run.state) { return .bad }
        switch run.state {
        case "done": return .good
        case "claimed", "running": return .active
        case "queued", "retrying", "deferred", "unknown", "stopping", "cancelled": return .warn
        default: return .neutral
        }
    }

    static func symbol(_ run: DispatchRun) -> String {
        if of(run) == .bad { return "xmark.octagon.fill" }
        switch run.state {
        case "done": return "checkmark.circle.fill"
        case "claimed", "running": return "play.circle.fill"
        case "queued": return "clock"
        case "retrying": return "arrow.clockwise.circle"
        case "deferred": return "hourglass.circle"
        case "unknown": return "questionmark.circle"
        case "stopping", "cancelled": return "stop.circle"
        case "nothing": return "minus.circle"
        default: return "circle.dashed"
        }
    }
}

/// 颜色之外总带文字，状态不只靠颜色区分。
private struct DispatchBadge: View {
    let title: String
    let symbol: String
    let tone: DispatchTone
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        Label(title, systemImage: symbol)
            .labelStyle(.titleAndIcon)
            .font(.caption.weight(.medium))
            .foregroundStyle(tone.color)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(tone.color.opacity(contrast == .increased ? 0.2 : 0.12), in: Capsule())
            .overlay { if contrast == .increased { Capsule().strokeBorder(tone.color, lineWidth: 1) } }
    }

    static func run(_ run: DispatchRun) -> DispatchBadge {
        DispatchBadge(title: run.statusLabel, symbol: DispatchTone.symbol(run), tone: DispatchTone.of(run))
    }
}

private func shortRuleName(_ rule: String) -> String {
    rule.hasPrefix("Tokenfield ") ? String(rule.dropFirst("Tokenfield ".count)) : rule
}

// MARK: - 顶栏

private struct DispatchHeader: View {
    let store: DispatchStore
    let compact: Bool
    let newTask: () -> Void
    let inbox: () -> Void

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Fill 派工").font(compact ? Font.headline : Font.title3.weight(.semibold))
                if let snapshot = store.snapshot {
                    Text("更新 \(dispatchTime(snapshot.updatedAt))（台北时间）")
                        .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                }
            }
            Spacer(minLength: 8)
            if let totals = store.snapshot?.totals, !compact {
                HStack(spacing: 10) {
                    total("执行", totals["running"] ?? 0, tone: .active)
                    total("排队", totals["queued"] ?? 0, tone: .warn)
                    total("重试", totals["retrying"] ?? 0, tone: .warn)
                    if !compact { total("完成", totals["done"] ?? 0, tone: .good) }
                }
                .accessibilityElement(children: .combine)
            }
            Button(action: inbox) {
                let count = store.snapshot?.cards?.count ?? 0
                if compact { Image(systemName: "tray").accessibilityLabel("待我处理，\(count) 项") }
                else { Label(count == 0 ? "待我处理" : "待我处理 · \(count)", systemImage: "tray") }
            }
            .help("待我处理")
            .accessibilityIdentifier("dispatch.inbox")
            Button(action: newTask) { Label("新建任务", systemImage: "plus") }
                .buttonStyle(.borderedProminent).help("新建任务")
                .accessibilityIdentifier("dispatch.new-task")
            Button {
                store.refresh()
            } label: {
                if store.isRefreshing {
                    ProgressView().controlSize(.small).frame(width: 16, height: 16)
                } else {
                    Label("刷新", systemImage: "arrow.clockwise")
                }
            }
            .keyboardShortcut("r", modifiers: .command)
            .disabled(store.isRefreshing)
            .help("立即刷新（⌘R）")
            .accessibilityLabel(store.isRefreshing ? "正在刷新" : "刷新")
        }
        .padding(.horizontal, compact ? 12 : 18)
        .padding(.top, compact ? 10 : 14)
    }

    private func total(_ title: String, _ value: Int, tone: DispatchTone) -> some View {
        HStack(spacing: 4) {
            Circle().fill(tone.color).frame(width: 6, height: 6).accessibilityHidden(true)
            Text("\(value) \(title)").font(.callout).monospacedDigit()
        }
        .foregroundStyle(value > 0 ? Color.primary : Color.secondary)
    }
}

private struct DispatchIssueBanner: View {
    let text: String
    let detail: String

    var body: some View {
        Label {
            Text(text) + Text("  \(detail)").foregroundStyle(.secondary)
        } icon: {
            Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(.orange)
        }
        .font(.callout)
        .lineLimit(2)
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 12)
        .padding(.vertical, 7)
        .background(Color.orange.opacity(0.12), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
        .padding(.horizontal, 18)
        .padding(.top, 8)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - 模型三卡

private struct DispatchRunnerStrip: View {
    let snapshot: DispatchSnapshot
    let compact: Bool

    var body: some View {
        HStack(spacing: compact ? 8 : 12) {
            ForEach(snapshot.runners) { runner in
                DispatchRunnerCard(runner: runner, compact: compact)
            }
        }
        .accessibilityElement(children: .contain)
        .accessibilityLabel("模型状态")
    }
}

private struct DispatchRunnerCard: View {
    let runner: DispatchRunner
    let compact: Bool
    @Environment(\.colorSchemeContrast) private var contrast

    private var paused: Bool { !runner.rules.isEmpty && runner.rules.allSatisfy(\.paused) }
    private func sum(_ key: KeyPath<DispatchRule, Int>) -> Int { runner.rules.reduce(0) { $0 + $1[keyPath: key] } }
    private var next: Date? { runner.rules.filter { !$0.paused }.compactMap(\.next).min() }

    private var badge: DispatchBadge {
        if paused { return DispatchBadge(title: "派工暂停", symbol: "pause.circle", tone: .warn) }
        switch runner.online {
        case .some(true): return DispatchBadge(title: "在线", symbol: "circle.fill", tone: .good)
        case .some(false): return DispatchBadge(title: "离线", symbol: "circle.slash", tone: .bad)
        case .none: return DispatchBadge(title: "未登记", symbol: "circle.dashed", tone: .neutral)
        }
    }

    var body: some View {
        VStack(alignment: .leading, spacing: compact ? 4 : 6) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(runner.name).font(.subheadline.weight(.semibold)).lineLimit(1).truncationMode(.middle)
                Spacer(minLength: 4)
                badge
            }
            if !compact {
                Text(runner.role).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            HStack(spacing: 0) {
                Text("\(sum(\.running)) 执行 · \(sum(\.queued)) 排队 · \(sum(\.retrying)) 重试")
                    .monospacedDigit().lineLimit(1).layoutPriority(1)
                Spacer(minLength: 6)
                if let next {
                    Text("下次 \(dispatchTime(next))").monospacedDigit().lineLimit(1)
                }
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, compact ? 8 : 11)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color(nsColor: .controlBackgroundColor), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
        .overlay {
            RoundedRectangle(cornerRadius: 10, style: .continuous)
                .strokeBorder(contrast == .increased ? Color.primary.opacity(0.35) : DispatchPalette.outline, lineWidth: 1)
        }
        .help(runner.role)
        .accessibilityElement(children: .combine)
    }
}

// MARK: - 任务列表

private struct DispatchRunList: View {
    let snapshot: DispatchSnapshot
    let store: DispatchStore
    @Binding var query: String
    @Binding var agentFilter: String
    @Binding var statusFilter: DispatchStatusFilter
    var searchFocused: FocusState<Bool>.Binding
    let compact: Bool

    private var filteredRuns: [DispatchRun] {
        snapshot.orderedRuns.filter { run in
            (agentFilter.isEmpty || run.agent == agentFilter) && statusFilter.matches(run)
                && DispatchSearch.matches(run, term: query, agentName: snapshot.agentName(run.agent))
        }
    }

    private var filtering: Bool {
        !query.trimmingCharacters(in: .whitespaces).isEmpty || !agentFilter.isEmpty || statusFilter != .all
    }

    private var selection: Binding<Int?> {
        Binding(get: { store.selectedID }, set: { id in
            if id != store.selectedID { store.select(id) }
        })
    }

    var body: some View {
        let rows = filteredRuns
        VStack(spacing: 0) {
            VStack(spacing: 8) {
                HStack(spacing: 6) {
                    Image(systemName: "magnifyingglass").foregroundStyle(.secondary).accessibilityHidden(true)
                    TextField("编号、规则、回执或报错", text: $query)
                        .textFieldStyle(.plain)
                        .focused(searchFocused)
                        .onSubmit { if let first = rows.first { selection.wrappedValue = first.id } }
                        .onExitCommand { query = "" }
                        .accessibilityLabel("搜索任务")
                        .accessibilityHint("输入轮次编号或关键词，回车选中第一条")
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill") }
                            .buttonStyle(.plain).foregroundStyle(.secondary)
                            .accessibilityLabel("清除搜索")
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(Color(nsColor: .textBackgroundColor), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
                .overlay {
                    RoundedRectangle(cornerRadius: 7, style: .continuous)
                        .strokeBorder(searchFocused.wrappedValue ? DispatchPalette.indigo : DispatchPalette.outline,
                            lineWidth: searchFocused.wrappedValue ? 2 : 1)
                }
                .help("搜索任务（⌘F）")

                HStack(spacing: 6) {
                    Picker("执行者", selection: $agentFilter) {
                        Text("全部执行者").tag("")
                        ForEach(snapshot.runners) { runner in
                            Text(runner.name).tag(runner.id)
                        }
                    }
                    .labelsHidden()
                    .accessibilityLabel("按执行者筛选")
                    Picker("状态", selection: $statusFilter) {
                        ForEach(DispatchStatusFilter.allCases) { filter in
                            Text(filter.title).tag(filter)
                        }
                    }
                    .labelsHidden()
                    .accessibilityLabel("按状态筛选")
                }
                .pickerStyle(.menu)
                .controlSize(.small)

                HStack {
                    Text(filtering ? "显示 \(rows.count) 条任务" : "\(rows.count) 条任务 · 待处理优先").monospacedDigit()
                    Spacer()
                    if filtering {
                        Button("清除筛选") {
                            query = ""
                            agentFilter = ""
                            statusFilter = .all
                        }
                        .buttonStyle(.link)
                    }
                }
                .font(.caption)
                .foregroundStyle(.secondary)
            }
            .padding(10)

            Divider()

            if rows.isEmpty {
                ContentUnavailableView {
                    Label(filtering ? "没有符合筛选条件的任务" : "还没有任务记录",
                        systemImage: filtering ? "line.3.horizontal.decrease.circle" : "tray")
                } description: {
                    Text(filtering ? "换个编号或放宽筛选。" : "Autoloop 派出 Fill 任务后会出现在这里。")
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            } else {
                List(selection: selection) {
                    ForEach(rows) { run in
                        DispatchRunRow(run: run, agentName: snapshot.agentName(run.agent), compact: compact)
                            .tag(run.id)
                    }
                }
                .listStyle(.inset)
                .scrollContentBackground(.hidden)
                .accessibilityLabel("任务列表")
            }
        }
    }
}

private struct DispatchRunRow: View {
    let run: DispatchRun
    let agentName: String
    let compact: Bool

    var body: some View {
        let context = "\(agentName) · \(dispatchTime(run.finishedAt ?? run.claimedAt ?? run.createdAt))"
        let line = run.error.isEmpty ? run.summary : run.error
        let detail = line.isEmpty || (compact && run.error.isEmpty)
            ? context : context + "\n" + String(line.prefix(compact ? 64 : 140))
        DispatchChecklistRow(id: run.id, title: "#\(run.id)  \(shortRuleName(run.rule))",
            state: run.state == "done" && run.error.isEmpty ? "已执行 · 待验收" : run.statusLabel,
            stateSymbol: run.error.isEmpty ? "circle" : "exclamationmark.circle",
            stateColor: run.error.isEmpty ? .secondary : .red,
            detail: run.verifiedAt.map { "已验收 · \(dispatchTime($0))" } ?? detail,
            isVerified: run.verifiedAt != nil) {}
    }
}

// MARK: - 任务详情

private struct DispatchRunDetail: View {
    let snapshot: DispatchSnapshot
    let store: DispatchStore
    let compact: Bool
    @State private var stopTarget: Int?
    @State private var confirmStop = false
    @State private var stopping = false
    @State private var stopIssue: String?

    var body: some View {
        Group { if let id = store.selectedID {
            if let run = snapshot.runs.first(where: { $0.id == id }) {
                ScrollView {
                    content(run).padding(compact ? 14 : 20)
                }
                .id(run.id)
            } else {
                ContentUnavailableView("第 \(id) 轮不在最近记录中", systemImage: "clock.arrow.circlepath",
                    description: Text("刷新后它已移出最近任务列表。"))
            }
        } else {
            ContentUnavailableView("选择一轮任务", systemImage: "list.bullet.rectangle",
                description: Text("用 ↑ ↓ 在列表中切换，⌘F 按编号查找。"))
        } }
        .confirmationDialog("停止这轮任务？", isPresented: $confirmStop, titleVisibility: .visible) {
            Button("停止任务", role: .destructive) { if let stopTarget { stop(stopTarget) } }
            Button("取消", role: .cancel) { stopTarget = nil }
        } message: { Text("已完成的文件修改会保留。") }
        .alert("暂时无法停止", isPresented: Binding(get: { stopIssue != nil }, set: { if !$0 { stopIssue = nil } })) {
            Button("知道了", role: .cancel) { stopIssue = nil }
        } message: { Text(stopIssue ?? "") }
    }

    private func stop(_ id: Int) {
        stopping = true
        Task {
            defer { stopping = false; stopTarget = nil }
            do { try await store.stop(id) }
            catch { stopIssue = (error as? LocalizedError)?.errorDescription ?? "请刷新后再试。" }
        }
    }

    @ViewBuilder private func content(_ run: DispatchRun) -> some View {
        let agentName = snapshot.agentName(run.agent)
        VStack(alignment: .leading, spacing: compact ? 12 : 16) {
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text("第 \(run.id) 轮").font(.callout.weight(.semibold)).monospacedDigit()
                        .foregroundStyle(DispatchPalette.indigoText)
                    DispatchBadge.run(run)
                    Spacer(minLength: 0)
                    if run.canStop {
                        Button("停止…") { stopTarget = run.id; confirmStop = true }
                            .disabled(stopping).accessibilityIdentifier("dispatch.stop")
                    }
                }
                Text(shortRuleName(run.rule))
                    .font(.title3.weight(.semibold))
                    .textSelection(.enabled)
                    .accessibilityAddTraits(.isHeader)
                Text(agentName).font(.callout).foregroundStyle(.secondary)
            }

            DispatchTimes(run: run)

            if !run.error.isEmpty {
                DispatchSection(title: "报错", symbol: "exclamationmark.triangle.fill", tone: .bad) {
                    Text(run.error).foregroundStyle(.red).textSelection(.enabled)
                }
            }
            if run.retryAt != nil || run.attempts > 0 {
                DispatchSection(title: "重试", symbol: "arrow.clockwise", tone: .warn) {
                    VStack(alignment: .leading, spacing: 2) {
                        if let retryAt = run.retryAt {
                            Text("预计 \(dispatchTime(retryAt)) 重试").monospacedDigit()
                        }
                        Text("已失败 \(run.attempts) 次").foregroundStyle(.secondary).monospacedDigit()
                    }
                }
            }
            DispatchSection(title: "回执", symbol: "text.bubble", tone: .neutral) {
                if run.summary.isEmpty {
                    Text("还没有回执。").foregroundStyle(.secondary)
                } else {
                    Text(run.summary).textSelection(.enabled)
                }
            }
            if !run.events.isEmpty {
                DispatchSection(title: "触发事件", symbol: "bolt", tone: .neutral) {
                    VStack(alignment: .leading, spacing: 4) {
                        ForEach(Array(run.events.enumerated()), id: \.offset) { _, event in
                            HStack(alignment: .firstTextBaseline, spacing: 6) {
                                if !event.type.isEmpty {
                                    Text(event.type).font(.caption.monospaced()).foregroundStyle(.secondary)
                                }
                                Text(event.summary).textSelection(.enabled)
                            }
                        }
                    }
                }
            }
            if let usage = run.usage {
                DispatchSection(title: "Token 用量", symbol: "gauge.with.dots.needle.33percent", tone: .neutral) {
                    DispatchUsageRow(usage: usage)
                }
            }
            DispatchSection(title: "时间线", symbol: "list.bullet.indent", tone: .neutral) {
                DispatchTimeline(store: store)
            }
        }
        .frame(maxWidth: 720, alignment: .leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

private struct DispatchTimes: View {
    let run: DispatchRun

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 18) { cells }
            VStack(alignment: .leading, spacing: 4) { cells }
        }
        .font(.caption)
    }

    @ViewBuilder private var cells: some View {
        cell("排队", run.createdAt)
        cell("领取", run.claimedAt)
        cell("结束", run.finishedAt)
    }

    private func cell(_ title: String, _ date: Date?) -> some View {
        HStack(spacing: 4) {
            Text(title).foregroundStyle(.secondary)
            Text(date == nil ? "—" : dispatchTime(date)).monospacedDigit()
        }
        .fixedSize()
        .accessibilityElement(children: .combine)
    }
}

private struct DispatchSection<Content: View>: View {
    let title: String
    let symbol: String
    let tone: DispatchTone
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Label(title, systemImage: symbol)
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(tone == .neutral ? Color.primary : tone.color)
                .accessibilityAddTraits(.isHeader)
            content
                .font(.callout)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12)
        .background(tone == .neutral ? Color.primary.opacity(0.035) : tone.color.opacity(0.08),
            in: RoundedRectangle(cornerRadius: 9, style: .continuous))
    }
}

private struct DispatchUsageRow: View {
    let usage: DispatchUsage

    var body: some View {
        HStack(spacing: 0) {
            cell("输入", usage.input)
            Divider().frame(height: 26)
            cell("输出", usage.output)
            Divider().frame(height: 26)
            cell("缓存读取", usage.cached)
        }
    }

    private func cell(_ title: String, _ value: Int) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(title).font(.caption).foregroundStyle(.secondary)
            Text(value.formatted()).font(.body.weight(.medium)).monospacedDigit()
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.leading, title == "输入" ? 0 : 10)
        .accessibilityElement(children: .combine)
    }
}

private struct DispatchTimeline: View {
    let store: DispatchStore

    var body: some View {
        if store.isLoadingTimeline && store.timeline.isEmpty {
            HStack(spacing: 6) {
                ProgressView().controlSize(.small)
                Text("正在读取…").foregroundStyle(.secondary)
            }
            .accessibilityElement(children: .combine)
        } else if let issue = store.timelineIssue {
            VStack(alignment: .leading, spacing: 4) {
                Text("暂时读不到时间线。").foregroundStyle(.secondary)
                Text(issue).font(.caption).foregroundStyle(.secondary)
                Button("重新读取") { store.select(store.selectedID) }
                    .controlSize(.small)
            }
        } else if store.timeline.isEmpty {
            Text("暂无流程记录。").foregroundStyle(.secondary)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                ForEach(Array(store.timeline.enumerated()), id: \.element.id) { index, moment in
                    HStack(alignment: .top, spacing: 10) {
                        VStack(spacing: 0) {
                            Circle()
                                .fill(index == store.timeline.count - 1 ? DispatchPalette.indigo : Color.secondary.opacity(0.5))
                                .frame(width: 7, height: 7)
                                .padding(.top, 5)
                            if index < store.timeline.count - 1 {
                                Rectangle().fill(Color.secondary.opacity(0.25)).frame(width: 1)
                            }
                        }
                        .frame(width: 7)
                        .accessibilityHidden(true)
                        Text(dispatchTime(moment.at))
                            .font(.caption).foregroundStyle(.secondary).monospacedDigit()
                            .frame(minWidth: 92, alignment: .leading)
                            .padding(.top, 1)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(moment.title)
                            if !moment.detail.isEmpty {
                                Text(moment.detail).font(.caption).foregroundStyle(.secondary).textSelection(.enabled)
                            }
                        }
                        .padding(.bottom, 8)
                    }
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityElement(children: .combine)
                }
            }
        }
    }
}

#endif
