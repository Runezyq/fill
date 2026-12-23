#if os(macOS)
import SwiftUI
import FillCore

private enum LiveSourceFilter: String, CaseIterable {
    case all = "all"
    case antigravity = "antigravity"
    case codex = "codex"
    case claudeCode = "claudeCode"
    case geminiCLI = "geminiCLI"
    case cursor = "cursor"
    case thirdParty
}

struct CodexDashboard: View {
    @Environment(CodexMonitorStore.self) private var monitor
    @Environment(AntigravityMonitorStore.self) private var antigravity
    @Environment(ClaudeCodeMonitorStore.self) private var claudeCode
    @Environment(GeminiCLIMonitorStore.self) private var geminiCLI
    @Environment(CursorMonitorStore.self) private var cursorMonitor
    @Environment(AgentBridgeMonitorStore.self) private var agentBridge
    @Environment(CustomAgentPluginStore.self) private var customPlugins
    @Environment(TelemetryHub.self) private var telemetryHub
    @Environment(AgentVisibilityPreferences.self) private var agentVisibility
    @Environment(NotificationService.self) private var notifications
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @PageIsActive private var isPageActive: Bool
    @State private var selectedID: String?
    @State private var showingQuotaAlerts = false
    @State private var sourceFilter: LiveSourceFilter = .all
    @State private var historyExpanded = false
    @AppStorage("codex.dashboard.pane.v1") private var selectedPane = "realtime"
    @Namespace private var sessionHighlight

    @State private var showsConnections = false
    @State private var showOtherUsage = false
    @AppStorage("features.pro-workspace.enabled.v1") private var calendarEnabled = true
    @Environment(\.fillJumpToTab) private var jumpToTab

    var body: some View {
        let phase = telemetryHub.progress.activeTaskState?.phase
        let needsAttention = phase == .waitingForApproval || phase == .waitingForInput
        ScrollViewReader { proxy in
            WorkspacePane {
                WorkspacePageMasthead(
                    page: 4,
                    title: selectedPane == "trends" ? "额度趋势" : "实时活动",
                    subtitle: selectedPane == "trends"
                        ? "按周期回看各窗口剩余额度与消耗节律"
                        : (telemetryHub.progress.isActive ? telemetryHub.progress.sourceHeadline + " · " + telemetryHub.progress.activityStepLabel : "正在执行的任务与审批提醒"),
                    active: telemetryHub.progress.isActive,
                    attention: needsAttention
                ) {
                    Button {
                        selectedPane = selectedPane == "realtime" ? "trends" : "realtime"
                    } label: {
                        Text(selectedPane == "realtime" ? "额度趋势" : "返回任务")
                    }.buttonStyle(ContinuumGlassButtonStyle(size: .small)).accessibilityIdentifier("codex.pane")
                    if calendarEnabled {
                        Button { jumpToTab?(5) } label: { Label("算力日历", systemImage: "calendar") }
                            .buttonStyle(ContinuumGlassButtonStyle(size: .small)).accessibilityIdentifier("sidebar.availability-calendar")
                    }
                    headerActions
                }
            } content: { width in
                VStack(alignment: .leading, spacing: 20) {
                    Color.clear.frame(height: 0).id("codex.top").padding(.bottom, -20)
                    ZStack(alignment: .topLeading) {
                        if selectedPane == "trends" {
                            CodexQuotaTrendsView()
                                .id("pane.trends")
                                .transition(FillMotion.paneTransition(forward: true, reduceMotion: reduceMotion))
                        } else {
                            PageSnapshot(refreshID: sourceFilter, read: activitySnapshot) { snapshot in
                                PageTimeline(interval: ActivityTrace.slotDuration, until: snapshot.expires) { tick in
                                    realtimeContent(width: width, readout: snapshot.project(at: max(snapshot.observed, tick)))
                                }
                            }
                            .id("pane.realtime")
                            .transition(FillMotion.paneTransition(forward: false, reduceMotion: reduceMotion))
                        }
                    }
                    .animation(FillMotion.page(reduceMotion: reduceMotion), value: selectedPane)
                }
            }
            .onChange(of: notifications.codexNavigation.presentationRevision) { _, _ in presentRequestedDestination(proxy) }
            .onPageActivity(initial: true) { active in
                if active { presentRequestedDestination(proxy) }
                else { showingQuotaAlerts = false }
            }
        }
        .accessibilityIdentifier("codex.dashboard")
        .workspaceSheet(isPresented: $showingQuotaAlerts) { CodexQuotaAlertSettingsView() }
        .onChange(of: showingQuotaAlerts) { _, visible in notifications.codexNavigation.alertsSheetVisible = visible }
        .onDisappear { notifications.codexNavigation.alertsSheetVisible = false }
    }

    @ViewBuilder
    private var headerActions: some View {
        Button {
            Task {
                async let codexLogs: Void = monitor.refresh()
                async let agyLogs: Void = antigravity.refresh()
                async let claudeLogs: Void = claudeCode.refresh()
                async let geminiLogs: Void = geminiCLI.refresh()
                async let cursorLogs: Void = cursorMonitor.refresh()
                async let bridgeLogs: Void = agentBridge.refresh()
                await monitor.refreshAccountQuota(force: true)
                _ = await (codexLogs, agyLogs, claudeLogs, geminiLogs, cursorLogs, bridgeLogs)
            }
        } label: { Image(systemName: "arrow.clockwise").help("刷新").accessibilityLabel("刷新") }
            .buttonStyle(ContinuumGlassButtonStyle(size: .small))
            .disabled(monitor.isRefreshing && antigravity.isRefreshing && claudeCode.isRefreshing)
            .accessibilityIdentifier("codex.refresh")

        if monitor.directory == nil && antigravity.directory == nil && claudeCode.directory == nil {
            Button {
                Task {
                    async let a: Void = antigravity.connectAutomatically()
                    async let c: Void = monitor.connectAutomatically()
                    async let cl: Void = claudeCode.connectAutomatically()
                    async let g: Void = geminiCLI.connectAutomatically()
                    async let cu: Void = cursorMonitor.connectAutomatically()
                    _ = await (a, c, cl, g, cu)
                }
            } label: { Label("自动连接", systemImage: "bolt.horizontal") }
                .buttonStyle(ContinuumGlassButtonStyle(prominent: true, size: .small))
                .disabled(monitor.isConnecting && antigravity.isConnecting && claudeCode.isConnecting)
                .accessibilityIdentifier("codex.autoconnect")
        }
    }

    private struct RealtimeReadout {
        let now: Date
        let progress: DevLiveProgressSnapshot
        let trace: ActivityTrace
        let latest: UnifiedTaskItem?
        let liveItems: [UnifiedTaskItem]
        let historyItems: [UnifiedTaskItem]
    }

    /// Advance the chart from a retained snapshot. No file reads or monitor
    /// refreshes while the clock ticks. Stop once the last event ages out.
    private struct ActivitySnapshot {
        let observed: Date
        let progress: DevLiveProgressSnapshot
        let items: [UnifiedTaskItem]
        let events: [Date]
        let expires: Date

        func project(at now: Date) -> RealtimeReadout {
            RealtimeReadout(
                now: now, progress: progress,
                trace: ActivityTrace(timestamps: events, now: now),
                latest: items.first,
                liveItems: items.filter { $0.isLiveOrRecent(at: now) },
                historyItems: Array(items.lazy.filter { !$0.isLiveOrRecent(at: now) }.prefix(8))
            )
        }
    }

    private func activitySnapshot() -> ActivitySnapshot {
        let now = Date()
        let items = unifiedSessions()
        let since = now.addingTimeInterval(-ActivityTrace.period)
        let events = items.flatMap { $0.recordedEvents.map(\.timestamp) }.filter { $0 > since && $0 <= now }
        let last = max(events.max() ?? since, items.compactMap(\.lastActivityAt).filter { $0 <= now }.max() ?? since)
        return ActivitySnapshot(observed: now, progress: telemetryHub.progress, items: items,
                                events: events, expires: last.addingTimeInterval(ActivityTrace.period))
    }

    private func realtimeContent(width: CGFloat, readout: RealtimeReadout) -> some View {
        let now = readout.now
        let liveItems = readout.liveItems

        return VStack(alignment: .leading, spacing: 18) {
            activityHeader(readout, width: width)

            if agentVisibility.isEnabled(.codex), let issue = monitor.issue { issueBanner("Codex：\(issue)") }
            if agentVisibility.isEnabled(.claudeCode), let claudeIssue = claudeCode.issue { issueBanner("Claude Code：\(claudeIssue)") }

            if !liveItems.isEmpty || sourceFilter != .all {
                liveSection(items: liveItems, now: now, width: width)
            } else if monitor.isConnecting || antigravity.isConnecting || claudeCode.isConnecting {
                ContinuumCard {
                    ProgressView("正在读取实时状态…")
                        .frame(maxWidth: .infinity)
                        .padding(24)
                }
            } else if monitor.directory == nil && antigravity.directory == nil && claudeCode.directory == nil &&
                        geminiCLI.directory == nil && cursorMonitor.directory == nil && telemetryHub.thirdPartyReports.isEmpty {
                connectionHint
            }

            ContinuumCard(padding: 16, cornerRadius: 18) {
                VStack(spacing: 0) {
                    if !readout.historyItems.isEmpty {
                        collapsedHistorySection(readout.historyItems, now: now)
                        Divider().padding(.vertical, 10)
                    }
                    sourceConnections(readout.progress)
                }
            }
            if !telemetryHub.thirdPartyReports.isEmpty {
                DisclosureGroup("更多 Agent 用量", isExpanded: $showOtherUsage) {
                PageTimeline(interval: 20) { date in
                    VStack(spacing: 12) {
                        ForEach(telemetryHub.thirdPartyReports) { report in
                            AgentBridgeUsageView(report: report, now: date)
                        }
                    }
                }
                }
            }
        }
    }

    // MARK: - Current activity

    private var connectionHint: some View {
        let sources = DevTaskSource.allCases.filter { agentVisibility.isEnabled($0) }
        return ContinuumCard(padding: 22, cornerRadius: 20) {
            HStack(alignment: .center, spacing: 20) {
                WorkspaceVesselEmblem(page: 4, active: false, attention: false, size: 36)
                VStack(alignment: .leading, spacing: 6) {
                    Text("连接本机开发软件").font(.headline).foregroundStyle(BrandPalette.ink)
                    Text("点「自动连接」查找本机记录，也可以展开「Agent 连接」逐个接入。")
                        .font(.callout).foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer(minLength: 0)
                if !typeSize.isAccessibilitySize {
                    HStack(spacing: 8) {
                        ForEach(sources, id: \.rawValue) { source in
                            ToolMark(id: source.rawValue, size: 27)
                                .help(agentVisibility.displayName(for: source))
                        }
                    }
                    .accessibilityHidden(true)
                }
            }
        }
    }

    private func activityHeader(_ readout: RealtimeReadout, width: CGFloat) -> some View {
        let active = readout.liveItems.filter { [.running, .waitingForApproval, .waitingForInput].contains($0.phase(at: readout.now)) }
        let attention = active.first { $0.phase(at: readout.now) != .running }
        let item = attention ?? active.first
        let phase = item?.phase(at: readout.now)
        let stage = item?.recordedEvents.last?.kind.capsuleLabel
        let label = phase == .running ? (stage ?? "运行中") : DashboardTaskLabels.phase(phase ?? .quiet)
        let isAttention = attention != nil
        let layout = width >= 692 && !typeSize.isAccessibilitySize
            ? AnyLayout(HStackLayout(alignment: .center, spacing: 32))
            : AnyLayout(VStackLayout(alignment: .leading, spacing: 20))
        return layout {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 9) {
                    if let item {
                        ToolMark(id: item.source.rawValue, size: 22)
                        Text(verbatim: item.source.displayName).font(.headline)
                        if active.count > 1 {
                            Text("\(active.count) 项进行中").font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer(minLength: 6)
                        if !item.source.isThirdParty {
                            Button {
                                HostAppActivator.activate(source: item.source)
                            } label: {
                                Label(isAttention ? "立即处理" : "切到窗口", systemImage: "arrow.up.forward")
                            }
                            .buttonStyle(ContinuumGlassButtonStyle(prominent: isAttention, size: .small))
                        }
                    }
                }
                Text(verbatim: AppLocalization.localize(item == nil ? "当前空闲" : label))
                    .font(.system(size: 30, weight: .semibold, design: .default))
                    .foregroundStyle(isAttention ? BrandPalette.warning : .primary)
                    .contentTransition(.opacity)
                    .lineLimit(2)
                if let item {
                    Text(verbatim: item.title == "Codex 会话" ? AppLocalization.localize(item.title) : item.title).lineLimit(2)
                        .font(.body).foregroundStyle(.secondary)
                } else if let latest = readout.latest, let date = latest.lastActivityAt {
                    Text("最近活动 · \(latest.source.displayName) · \(date.formatted(.relative(presentation: .numeric)))")
                        .foregroundStyle(.secondary)
                } else {
                    Text("有新任务时，这里会显示当前步骤。")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if readout.trace.total > 0 {
                ActivityMatrix(trace: readout.trace, now: readout.now)
                    .frame(width: width >= 692 && !typeSize.isAccessibilitySize ? min(width * 0.42, 400) : nil)
            }
        }
        .padding(WorkspaceMetrics.inset)
        .background { ReadingSurface(radius: WorkspaceMetrics.radius, emphasized: true) }
        .overlay {
            if isAttention {
                RoundedRectangle(cornerRadius: WorkspaceMetrics.radius, style: .continuous)
                    .strokeBorder(BrandPalette.warning.opacity(0.36), lineWidth: 1)
                    .allowsHitTesting(false)
            }
        }
        .accessibilityIdentifier("codex.quota")
    }

    private func sourceConnections(_ progress: DevLiveProgressSnapshot) -> some View {
            DisclosureGroup(isExpanded: $showsConnections) {
                SourceFlow(spacing: 7) {
                if agentVisibility.isEnabled(.antigravity) {
                    heroSourceChip(name: "Antigravity", connected: antigravity.hasHealthyLog,
                                   count: progress.antigravityActiveCount) {
                        if antigravity.directory == nil { Task { await antigravity.connectAutomatically() } }
                        else { Task { await antigravity.refresh() } }
                    }
                }
                if agentVisibility.isEnabled(.codex) {
                    heroSourceChip(name: "Codex", connected: monitor.hasHealthyLog,
                                   count: progress.codexActiveCount) {
                        if monitor.directory == nil { Task { await monitor.connectAutomatically() } }
                        else { Task { await monitor.refresh() } }
                    }
                }
                if agentVisibility.isEnabled(.claudeCode) {
                    heroSourceChip(name: "Claude Code", connected: claudeCode.hasHealthyLog,
                                   count: progress.claudeCodeActiveCount) {
                        if claudeCode.directory == nil { Task { await claudeCode.connectAutomatically() } }
                        else { Task { await claudeCode.refresh() } }
                    }
                }
                if agentVisibility.isEnabled(.geminiCLI) {
                    heroSourceChip(name: "Gemini CLI", connected: geminiCLI.hasHealthyLog,
                                   count: progress.geminiCLIActiveCount) {
                        if geminiCLI.directory == nil { Task { await geminiCLI.connectAutomatically() } }
                        else { Task { await geminiCLI.refresh() } }
                    }
                }
                if agentVisibility.isEnabled(.cursor) {
                    heroSourceChip(name: "Cursor", connected: cursorMonitor.hasHealthyLog,
                                   count: progress.cursorActiveCount) {
                        if cursorMonitor.directory == nil { Task { await cursorMonitor.connectAutomatically() } }
                        else { Task { await cursorMonitor.refresh() } }
                    }
                }
                ForEach(customPlugins.plugins.filter(\.enabled)) { plugin in
                    let status = customPlugins.statuses[plugin.id]
                    heroSourceChip(
                        name: plugin.name,
                        symbol: plugin.symbol,
                        connected: status?.exists == true,
                        count: (status?.isLive == true) ? 1 : 0
                    ) {
                        Task { await customPlugins.refreshStatuses() }
                    }
                }
                }.padding(.top, 8)
            } label: {
                Text("Agent 连接").foregroundStyle(.primary).font(.callout.weight(.medium))
            }
    }

    private func heroSourceChip(name: String, symbol: String? = nil, connected: Bool, count: Int, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 6) {
                Circle()
                    .fill(connected ? BrandPalette.ink : Color.secondary.opacity(0.35))
                    .frame(width: 6, height: 6)
                if let symbol, AgentIdentity(source: name) == nil { Image(systemName: symbol) }
                else { ToolMark(id: name, size: 20) }
                Text(name)
                    .lineLimit(1)
                    .font(.caption.weight(.medium))
                if count > 0 {
                    Text("\(count)")
                        .font(.caption2.weight(.bold).monospacedDigit())
                        .foregroundStyle(BrandPalette.pillActiveInk)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(BrandPalette.pillActiveFill, in: Capsule())
                }
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(Color.primary.opacity(0.055), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder
    // Current and recently active sessions

    private func liveSection(items: [UnifiedTaskItem], now: Date, width: CGFloat) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("最近任务")
                    .font(.headline)
                Spacer()
                if visibleFilterItems.count > 2 || sourceFilter != .all {
                    CohesiveSegmentedBar(items: visibleFilterItems, selection: $sourceFilter)
                }
            }

            if items.isEmpty {
                Text("此来源暂无活跃任务")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            } else {
                liveTaskColumns(items: items, now: now, width: width)
            }
        }
    }

    @ViewBuilder private func liveTaskColumns(items: [UnifiedTaskItem], now: Date, width: CGFloat) -> some View {
        if items.count == 1, let item = items.first {
            CodexSessionDetailCard(item: item, now: now, reduceMotion: reduceMotion).id(item.id)
        } else {
            AdaptiveColumns(wide: width >= 740 && !typeSize.isAccessibilitySize, width: width) {
                CodexSessionListView(
                    items: items,
                    now: now,
                    selectedID: $selectedID,
                    namespace: sessionHighlight,
                    reduceMotion: reduceMotion
                )
            } trailing: {
                if let selected = resolvedSelection(in: items) {
                    CodexSessionDetailCard(item: selected, now: now, reduceMotion: reduceMotion)
                        .id(selected.id)
                        .transition(FillMotion.stageTransition(forward: true, reduceMotion: reduceMotion))
                }
            }
            .animation(FillMotion.interactive(reduceMotion: reduceMotion), value: selectedID)
            .animation(FillMotion.interactive(reduceMotion: reduceMotion), value: sourceFilter)
        }
    }

    private func collapsedHistorySection(_ items: [UnifiedTaskItem], now: Date) -> some View {
        DisclosureGroup(isExpanded: $historyExpanded) {
            VStack(spacing: 6) {
                ForEach(items) { item in
                    HStack(spacing: 10) {
                        ToolMark(id: item.source.rawValue, size: 17)
                        Text(verbatim: item.source.displayName)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(.secondary)
                            .fixedSize()
                        Text(item.title)
                            .font(.caption.weight(.medium))
                            .foregroundStyle(BrandPalette.ink)
                            .lineLimit(1)
                        Spacer(minLength: 8)
                        Text(LocalizedStringKey(DashboardTaskLabels.phase(item.phase(at: now), source: item.source)))
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        if let date = item.lastActivityAt {
                            Text(date, style: .relative)
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .padding(.horizontal, 8)
                    .padding(.vertical, 6)
                    .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }
            }
            .padding(.top, 8)
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "clock.arrow.circlepath")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text("最近已完成记录（\(items.count)）")
                    .font(.callout.weight(.medium))
                    .foregroundStyle(.primary)
            }
        }
    }

    private func issueBanner(_ text: String) -> some View {
        Label(text, systemImage: "exclamationmark.circle")
            .font(.subheadline)
            .textSelection(.enabled)
            .padding(14)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Color.orange.opacity(0.10), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Color.orange.opacity(0.25), lineWidth: 1))
    }

    private func presentRequestedDestination(_ proxy: ScrollViewProxy) {
        guard isPageActive else { return }
        guard let destination = notifications.codexNavigation.takePresentation() else { return }
        withAnimation(FillMotion.page(reduceMotion: reduceMotion)) {
            selectedPane = destination == .trends ? "trends" : "realtime"
        }
        showingQuotaAlerts = destination == .alerts
        proxy.scrollTo("codex.top", anchor: .top)
    }

    private func unifiedSessions() -> [UnifiedTaskItem] {
        var result: [UnifiedTaskItem] = []
        if agentVisibility.isEnabled(.antigravity), sourceFilter == .all || sourceFilter == .antigravity, let agy = antigravity.snapshot {
            result.append(contentsOf: agy.sessions.map { .antigravity($0) })
        }
        if agentVisibility.isEnabled(.codex), sourceFilter == .all || sourceFilter == .codex, let codex = monitor.snapshot {
            result.append(contentsOf: codex.sessions.map { .codex($0) })
        }
        if agentVisibility.isEnabled(.claudeCode), sourceFilter == .all || sourceFilter == .claudeCode, let claude = claudeCode.snapshot {
            result.append(contentsOf: claude.sessions.map { .claudeCode($0) })
        }
        if agentVisibility.isEnabled(.geminiCLI), sourceFilter == .all || sourceFilter == .geminiCLI, let gemini = geminiCLI.snapshot {
            result.append(contentsOf: gemini.sessions.map { .external($0) })
        }
        if agentVisibility.isEnabled(.cursor), sourceFilter == .all || sourceFilter == .cursor, let cursor = cursorMonitor.snapshot {
            result.append(contentsOf: cursor.sessions.map { .external($0) })
        }
        if sourceFilter == .all || sourceFilter == .thirdParty {
            result.append(contentsOf: telemetryHub.thirdPartyReports.flatMap(\.sessions).map(UnifiedTaskItem.external))
        }
        result.sort { ($0.lastActivityAt ?? .distantPast) > ($1.lastActivityAt ?? .distantPast) }
        return Array(result.prefix(16))
    }

    private var visibleFilterItems: [CohesiveSegmentedBar<LiveSourceFilter>.Item] {
        var items: [CohesiveSegmentedBar<LiveSourceFilter>.Item] = [.init(.all, title: "全部")]
        if agentVisibility.isEnabled(.antigravity) {
            items.append(.init(.antigravity, title: "Antigravity", symbol: "sparkles"))
        }
        if agentVisibility.isEnabled(.codex) {
            items.append(.init(.codex, title: "Codex", symbol: "terminal"))
        }
        if agentVisibility.isEnabled(.claudeCode) {
            items.append(.init(.claudeCode, title: "Claude", symbol: "chevron.left.forwardslash.chevron.right"))
        }
        if agentVisibility.isEnabled(.geminiCLI) {
            items.append(.init(.geminiCLI, title: "Gemini", symbol: "command"))
        }
        if agentVisibility.isEnabled(.cursor) {
            items.append(.init(.cursor, title: "Cursor", symbol: "cursorarrow.rays"))
        }
        if !telemetryHub.thirdPartyReports.isEmpty || sourceFilter == .thirdParty {
            items.append(.init(.thirdParty, title: "第三方", symbol: "puzzlepiece.extension"))
        }
        return items
    }

    private func resolvedSelection(in items: [UnifiedTaskItem]) -> UnifiedTaskItem? {
        items.first(where: { $0.id == selectedID }) ?? items.first
    }
}

/// One path per half-minute. Empty intervals have no ink above the baseline.
private struct ActivityDots: Shape {
    var level: CGFloat
    var animatableData: CGFloat {
        get { level }
        set { level = newValue }
    }

    func path(in rect: CGRect) -> Path {
        var path = Path()
        let step = rect.height / 10
        let diameter = min(step * 0.72, rect.width * 0.7, 4.5)
        for row in 0..<10 {
            let fraction = min(1, max(0, level - CGFloat(row)))
            if fraction == 0 { break }
            let radius = diameter * max(0.6, fraction) / 2
            let y = rect.maxY - (CGFloat(row) + 0.5) * step
            path.addEllipse(in: CGRect(x: rect.midX - radius, y: y - radius,
                                       width: 2 * radius, height: 2 * radius))
        }
        return path
    }
}

private struct ActivityMatrix: View {
    let trace: ActivityTrace
    let now: Date
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered: Int?

    var body: some View {
        let peak = max(10, trace.counts.max() ?? 0)
        let count = hovered.map { trace.counts[$0] } ?? trace.total
        VStack(spacing: 9) {
            HStack {
                Text(verbatim: hovered.map { index in
                    let start = now.addingTimeInterval(Double(index - ActivityTrace.slots) * ActivityTrace.slotDuration)
                    return start.formatted(.dateTime.hour().minute().second()) + AppLocalization.localize(" · 30 秒")
                } ?? AppLocalization.localize("最近 30 分钟"))
                Spacer()
                Text("\(count) 条记录").monospacedDigit()
            }.font(.caption.weight(.medium)).foregroundStyle(.secondary)
            GeometryReader { proxy in
                let step = proxy.size.width / CGFloat(ActivityTrace.slots)
                HStack(spacing: 0) {
                    ForEach(trace.counts.indices, id: \.self) { index in
                        let n = trace.counts[index]
                        let level = n == 0 ? CGFloat.zero : max(1, 10 * CGFloat(n) / CGFloat(peak))
                        ActivityDots(level: level)
                            .fill(Color.primary.opacity(hovered == nil || hovered == index ? 0.88 : 0.46))
                            .frame(width: step, height: proxy.size.height)
                            .animation(FillMotion.meter(reduceMotion: reduceMotion), value: level)
                            .background {
                                if hovered == index {
                                    Capsule().fill(.primary.opacity(0.105))
                                }
                            }
                    }
                }
                .overlay(alignment: .bottom) { Divider() }
                .contentShape(Rectangle())
                .onContinuousHover { phase in
                    if case .active(let point) = phase, step > 0 {
                        hovered = max(0, min(ActivityTrace.slots - 1, Int(point.x / step)))
                    } else { hovered = nil }
                }
            }
            .frame(height: 66)
            HStack {
                Text(now.addingTimeInterval(-ActivityTrace.period), style: .time)
                Spacer()
                Text("现在")
            }.font(.caption.monospacedDigit()).foregroundStyle(.secondary)
        }
        .help("最近会话中已记录的活动。每格 30 秒，悬停可查看该时段的记录数。")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("最近 30 分钟有 \(trace.total) 条活动记录")
    }
}
#endif
