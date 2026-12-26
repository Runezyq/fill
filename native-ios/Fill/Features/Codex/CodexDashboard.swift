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
    @State private var progressCopied = false

    var body: some View {
        let phase = telemetryHub.progress.activeTaskState?.phase
        let needsAttention = phase == .waitingForApproval || phase == .waitingForInput
        ScrollViewReader { proxy in
            FixedWorkspacePane(headerHeight: 34) {
                WorkspaceActionStrip {
                    HStack(spacing: 8) {
                        ContinuumPulseDot(
                            color: needsAttention ? BrandPalette.quotaCritical : (telemetryHub.progress.isActive ? BrandPalette.signal : Color.secondary.opacity(0.45)),
                            active: telemetryHub.progress.isActive,
                            dotSize: 7
                        )
                        if selectedPane == "trends" {
                            Text("额度趋势 · 按周期回看余量与消耗")
                                .font(.callout.weight(.medium))
                                .foregroundStyle(BrandPalette.ink)
                                .lineLimit(1)
                        } else if telemetryHub.progress.isActive {
                            Text(verbatim: "\(telemetryHub.progress.sourceHeadline) · \(telemetryHub.progress.activityStepLabel)")
                                .font(.callout.weight(.medium))
                                .foregroundStyle(needsAttention ? BrandPalette.quotaCritical : BrandPalette.ink)
                                .lineLimit(1)
                        } else {
                            Text("当前待命 · 监听本机编码会话")
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                    }
                } trailing: {
                    Button {
                        selectedPane = selectedPane == "realtime" ? "trends" : "realtime"
                    } label: {
                        Text(selectedPane == "realtime" ? "额度趋势" : "返回任务")
                    }.buttonStyle(ContinuumGlassButtonStyle(size: .small)).accessibilityIdentifier("codex.pane")
                    headerActions
                }
            } content: { width, height in
                ZStack(alignment: .topLeading) {
                    if selectedPane == "trends" {
                        CodexQuotaTrendsView(width: width, height: height)
                            .frame(width: width, height: height, alignment: .topLeading)
                            .id("pane.trends")
                            .transition(FillMotion.paneTransition(forward: true, reduceMotion: reduceMotion))
                    } else {
                        PageSnapshot(refreshID: sourceFilter, read: activitySnapshot) { snapshot in
                            PageTimeline(interval: ActivityTrace.slotDuration, until: snapshot.expires) { tick in
                                realtimeContent(width: width, height: height, readout: snapshot.project(at: max(snapshot.observed, tick)))
                            }
                        }
                        .id("pane.realtime")
                        .transition(FillMotion.paneTransition(forward: false, reduceMotion: reduceMotion))
                    }
                }
                .frame(width: width, height: height, alignment: .topLeading)
                .animation(FillMotion.page(reduceMotion: reduceMotion), value: selectedPane)
            }
            .onChange(of: notifications.codexNavigation.presentationRevision) { _, _ in presentRequestedDestination(proxy) }
            .onPageActivity(initial: true) { active in
                if active { presentRequestedDestination(proxy) }
                else { showingQuotaAlerts = false }
            }
            #if DEBUG
            .onAppear {
                if Bundle.main.bundleIdentifier == "app.fill.quota.localrun" {
                    selectedPane = ProcessInfo.processInfo.environment["FILL_PREVIEW_SUBTAB"] == "trends" ? "trends" : "realtime"
                }
            }
            #endif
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

    private func realtimeContent(width: CGFloat, height: CGFloat, readout: RealtimeReadout) -> some View {
        let now = readout.now
        let deckWidth = width
        let usableW = max(1, deckWidth - 1)
        let leftW = usableW * 0.40
        let rightW = usableW - leftW
        let liveItems = readout.liveItems
        let allItems = Array((liveItems + readout.historyItems).prefix(16))
        let activeCount = liveItems.filter { [.running, .waitingForApproval, .waitingForInput].contains($0.phase(at: now)) }.count
        let connectedSources = [
            antigravity.hasHealthyLog,
            monitor.hasHealthyLog,
            claudeCode.hasHealthyLog,
            geminiCLI.hasHealthyLog,
            cursorMonitor.hasHealthyLog
        ].filter { $0 }.count + telemetryHub.thirdPartyReports.count
        let since30m = now.addingTimeInterval(-ActivityTrace.period)
        let sourceCounts30m: [(String, Int)] = {
            var dict: [String: Int] = [:]
            for item in allItems {
                let c = item.recordedEvents.filter { $0.timestamp > since30m && $0.timestamp <= now }.count
                if c > 0 { dict[item.source.displayName, default: 0] += c }
            }
            return dict.sorted { $0.value > $1.value }
        }()
        let selectedItem = resolvedSelection(in: allItems)
        let issueText: String? = {
            if agentVisibility.isEnabled(.codex), let issue = monitor.issue { return "Codex：\(issue)" }
            if agentVisibility.isEnabled(.claudeCode), let issue = claudeCode.issue { return "Claude Code：\(issue)" }
            return nil
        }()
        let stageH = max(320, height - (issueText == nil ? 0 : 40))

        return VStack(spacing: 0) {
            VStack(alignment: .leading, spacing: FillDesignTokens.space4) {
                if let issueText {
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.circle.fill").font(.caption).foregroundStyle(BrandPalette.quotaTight)
                        Text(verbatim: issueText).font(.caption).foregroundStyle(BrandPalette.quotaTight).lineLimit(1)
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 12)
                    .frame(height: 28)
                    .background(BrandPalette.quotaTight.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                }

                // ONE Unified Hairline-Split Master-Detail Surface (Zero 3x Session Duplication!)
                HStack(alignment: .top, spacing: 0) {
                    // Left 42%: Session List
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(spacing: 6) {
                            Text("会话")
                                .font(.callout.weight(.semibold))
                                .foregroundStyle(BrandPalette.ink)
                            Text(verbatim: activeCount > 0 ? "\(activeCount) 进行 · 共 \(allItems.count)" : "\(allItems.count) 条")
                                .font(.caption.monospacedDigit())
                                .foregroundStyle(.secondary)
                            Spacer(minLength: 0)
                        }

                        if visibleFilterItems.count > 2 || sourceFilter != .all {
                            CohesiveSegmentedBar(items: visibleFilterItems, selection: $sourceFilter, expandsHorizontally: true, compact: true)
                        }

                        Rectangle().fill(BrandPalette.hairline()).frame(height: 1)

                        if allItems.isEmpty {
                            VStack(alignment: .leading, spacing: 4) {
                                Text("暂无进行中或近期记录")
                                    .font(.callout.weight(.medium)).foregroundStyle(BrandPalette.ink)
                                Text("启动本机 Agent 后，这里会自动显示实时会话。")
                                    .font(.caption).foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                        } else {
                            AdaptiveListBox(minRow: 44, maxRow: 56, spacing: 4) {
                                ForEach(allItems) { item in
                                    unifiedSessionListRow(item: item, selected: selectedItem?.id == item.id, now: now)
                                }
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        }
                    }
                    .padding(FillDesignTokens.space5)
                    .frame(width: leftW, height: stageH, alignment: .topLeading)

                    Rectangle()
                        .fill(BrandPalette.hairline())
                        .frame(width: 1, height: stageH)

                    // Right 58%: Single Authoritative Session Detail + Compact 30m Rhythm Strip
                    VStack(alignment: .leading, spacing: 12) {
                        if let selectedItem {
                            ScrollView(.vertical, showsIndicators: false) {
                                CodexSessionDetailCard(item: selectedItem, now: now, reduceMotion: reduceMotion, embedded: true)
                                    .id(selectedItem.id)
                                    .frame(maxWidth: .infinity, alignment: .topLeading)
                            }
                            .scrollBounceBehavior(.basedOnSize)
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        } else {
                            VStack(alignment: .leading, spacing: 6) {
                                Text("选择一条会话")
                                    .font(.callout.weight(.medium))
                                    .foregroundStyle(BrandPalette.ink)
                                Text("右侧会展示当前执行阶段、工作区与最近动作。")
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .center)
                        }

                        Rectangle().fill(BrandPalette.hairline()).frame(height: 1)

                        VStack(alignment: .leading, spacing: 8) {
                            ActivityMatrix(trace: readout.trace, now: readout.now)
                                .frame(height: 70)
                                .clipped()
                            HStack(spacing: 8) {
                                if sourceCounts30m.isEmpty {
                                    Text("近 30 分钟静默 · \(connectedSources) 个来源已连")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.tertiary)
                                } else {
                                    ForEach(sourceCounts30m.prefix(4), id: \.0) { pair in
                                        Text(verbatim: "\(pair.0) \(pair.1)")
                                            .font(.caption2.weight(.medium).monospacedDigit())
                                            .foregroundStyle(.secondary)
                                    }
                                    Text("· \(connectedSources) 来源")
                                        .font(.caption2.monospacedDigit())
                                        .foregroundStyle(.tertiary)
                                }
                                Spacer(minLength: 0)
                                Button(progressCopied ? "已复制进度" : "发给 Bot") {
                                    if QuotaResetAgentBridge.copyLiveProgressForPersonalAgent() {
                                        progressCopied = true
                                        Task { @MainActor in
                                            try? await Task.sleep(for: .seconds(2))
                                            progressCopied = false
                                        }
                                    }
                                }
                                .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                            }
                        }
                    }
                    .padding(FillDesignTokens.space5)
                    .frame(width: rightW, height: stageH, alignment: .topLeading)
                }
                .frame(width: deckWidth, height: stageH, alignment: .topLeading)
                .background { ReadingSurface(radius: InstrumentMetrics.stageRadius, emphasized: true) }
                .accessibilityIdentifier("codex.quota")
            }
            .frame(width: deckWidth, alignment: .topLeading)

            Spacer(minLength: 0)
        }
        .frame(width: width, height: height, alignment: .top)
    }

    private func activityHeroBand(
        readout: RealtimeReadout,
        activeCount: Int,
        totalSessions: Int,
        connectedSources: Int
    ) -> some View {
        let active = readout.liveItems.filter { [.running, .waitingForApproval, .waitingForInput].contains($0.phase(at: readout.now)) }
        let attention = active.first { $0.phase(at: readout.now) != .running }
        let item = attention ?? active.first
        let phase = item?.phase(at: readout.now)
        let lastEvent = item?.recordedEvents.last
        let stage = lastEvent?.kind.capsuleLabel
        let label = phase == .running ? (stage ?? "运行中") : DashboardTaskLabels.phase(phase ?? .quiet)
        let isAttention = attention != nil
        let stageValue: LiveExecutionStageStrip.Stage = {
            if isAttention { return .review }
            switch lastEvent?.kind {
            case .fileChange: return .edit
            case .command, .tool: return .execute
            case .message, .completed: return .review
            default: return .analyze
            }
        }()
        let issueText: String? = {
            if agentVisibility.isEnabled(.codex), let issue = monitor.issue { return "Codex：\(issue)" }
            if agentVisibility.isEnabled(.claudeCode), let issue = claudeCode.issue { return "Claude Code：\(issue)" }
            return nil
        }()

        return VStack(alignment: .leading, spacing: 10) {
            if let issueText {
                HStack(spacing: 6) {
                    Image(systemName: "exclamationmark.circle.fill").font(.caption).foregroundStyle(BrandPalette.quotaTight)
                    Text(verbatim: issueText).font(.caption).foregroundStyle(BrandPalette.quotaTight).lineLimit(1)
                    Spacer(minLength: 0)
                }
                .padding(.horizontal, 10)
                .frame(height: 26)
                .background(BrandPalette.quotaTight.opacity(0.10), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            HStack(spacing: 8) {
                if let item {
                    ToolMark(id: item.source.rawValue, size: 20)
                    Text(verbatim: item.source.displayName).font(.callout.weight(.semibold)).foregroundStyle(BrandPalette.ink)
                    if active.count > 1 {
                        Text("· \(active.count) 项进行中").font(.caption).foregroundStyle(.secondary)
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
                } else {
                    ContinuumPulseDot(color: Color.secondary.opacity(0.45), active: false, dotSize: 6)
                    Text("实时工作台").font(.callout.weight(.medium)).foregroundStyle(.secondary)
                    Spacer(minLength: 6)
                    if let latest = readout.latest, let date = latest.lastActivityAt {
                        Text("最近 · \(latest.source.displayName) \(date.formatted(.relative(presentation: .numeric)))")
                            .font(.caption.monospacedDigit()).foregroundStyle(.tertiary).lineLimit(1)
                    }
                }
            }

            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(verbatim: AppLocalization.localize(item == nil ? "当前空闲" : label))
                    .font(.system(size: 26, weight: .semibold, design: .default))
                    .foregroundStyle(isAttention ? BrandPalette.quotaCritical : BrandPalette.ink)
                    .lineLimit(1)
                if let item {
                    Text(verbatim: item.title == "Codex 会话" ? AppLocalization.localize(item.title) : item.title)
                        .font(.callout).foregroundStyle(.secondary).lineLimit(1)
                }
            }

            LiveExecutionStageStrip(
                currentStage: stageValue,
                needsAttention: isAttention,
                stepCount: item?.recordedEvents.count ?? 0,
                startedAt: item?.startedAt,
                compact: false
            )

            CraftMetricStrip(items: [
                .init("运行态", value: activeCount > 0 ? "\(activeCount) 项进行" : PorcelainCopy.activityStandby(active: false, english: AppLocalization.isEnglish()),
                      tone: activeCount > 0 ? BrandPalette.ink : .secondary),
                .init("近 30 分钟", value: "\(readout.trace.total) 次", tone: BrandPalette.ink),
                .init("近期会话", value: "\(totalSessions) 条", tone: BrandPalette.ink),
                .init("已连来源", value: "\(connectedSources) 个", tone: BrandPalette.ink)
            ])
        }
        .accessibilityIdentifier("codex.quota")
    }

    private func unifiedSessionListRow(item: UnifiedTaskItem, selected: Bool, now: Date) -> some View {
        let phase = item.phase(at: now)
        let isLive = [.running, .waitingForApproval, .waitingForInput].contains(phase)
        let needsAttention = phase == .waitingForApproval || phase == .waitingForInput
        return Button {
            withAnimation(FillMotion.selection(reduceMotion: reduceMotion)) {
                selectedID = item.id
            }
        } label: {
            HStack(spacing: 8) {
                ToolMark(id: item.source.rawValue, size: 18)
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: item.title == "Codex 会话" ? AppLocalization.localize(item.title) : item.title)
                        .font(.caption.weight(selected ? .semibold : .medium))
                        .foregroundStyle(BrandPalette.ink)
                        .lineLimit(1)
                    HStack(spacing: 5) {
                        Circle()
                            .fill(needsAttention ? BrandPalette.quotaCritical : (isLive ? BrandPalette.ink : Color.secondary.opacity(0.35)))
                            .frame(width: 5, height: 5)
                        Text(LocalizedStringKey(DashboardTaskLabels.phase(phase, source: item.source)))
                            .font(.caption2)
                            .foregroundStyle(needsAttention ? BrandPalette.quotaCritical : .secondary)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if let date = item.lastActivityAt {
                    Text(date, style: .relative)
                        .font(.caption2.monospacedDigit())
                        .foregroundStyle(.tertiary)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 8)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .background(
                RoundedRectangle(cornerRadius: 9, style: .continuous)
                    .fill(selected ? Color.primary.opacity(0.08) : Color.clear)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private struct SourceRowEntry: Identifiable {
        let id: String
        let toolID: String
        let name: String
        let connected: Bool
        let activeCount: Int
        let trailing: String
        let action: (() -> Void)?
    }

    private func sourceConnectionsRows(_ progress: DevLiveProgressSnapshot, now: Date) -> some View {
        var rows: [SourceRowEntry] = []
        if agentVisibility.isEnabled(.antigravity) {
            rows.append(.init(
                id: "antigravity", toolID: "antigravity", name: "Antigravity",
                connected: antigravity.hasHealthyLog, activeCount: progress.antigravityActiveCount,
                trailing: antigravity.snapshot.map { WorkspaceUsageLabel.time($0.scannedAt, now: now) } ?? "未连接"
            ) {
                if antigravity.directory == nil { Task { await antigravity.connectAutomatically() } }
                else { antigravity.chooseDirectory() }
            })
        }
        if agentVisibility.isEnabled(.codex) {
            rows.append(.init(
                id: "codex", toolID: "codex", name: "Codex",
                connected: monitor.hasHealthyLog, activeCount: progress.codexActiveCount,
                trailing: monitor.snapshot.map { WorkspaceUsageLabel.time($0.scannedAt, now: now) } ?? "未连接"
            ) {
                if monitor.directory == nil { Task { await monitor.connectAutomatically() } }
                else { monitor.chooseDirectory() }
            })
        }
        if agentVisibility.isEnabled(.claudeCode) {
            rows.append(.init(
                id: "claudeCode", toolID: "claudeCode", name: "Claude Code",
                connected: claudeCode.hasHealthyLog, activeCount: progress.claudeCodeActiveCount,
                trailing: claudeCode.snapshot.map { WorkspaceUsageLabel.time($0.scannedAt, now: now) } ?? "未连接"
            ) {
                if claudeCode.directory == nil { Task { await claudeCode.connectAutomatically() } }
                else { claudeCode.chooseDirectory() }
            })
        }
        if agentVisibility.isEnabled(.geminiCLI) {
            rows.append(.init(
                id: "geminiCLI", toolID: "geminiCLI", name: "Gemini CLI",
                connected: geminiCLI.hasHealthyLog, activeCount: progress.geminiCLIActiveCount,
                trailing: geminiCLI.snapshot.map { WorkspaceUsageLabel.time($0.lastUpdatedAt, now: now) } ?? "未连接"
            ) {
                if geminiCLI.directory == nil { Task { await geminiCLI.connectAutomatically() } }
                else { geminiCLI.chooseDirectory() }
            })
        }
        if agentVisibility.isEnabled(.cursor) {
            rows.append(.init(
                id: "cursor", toolID: "cursor", name: "Cursor",
                connected: cursorMonitor.hasHealthyLog, activeCount: progress.cursorActiveCount,
                trailing: cursorMonitor.snapshot.map { WorkspaceUsageLabel.time($0.lastUpdatedAt, now: now) } ?? "未连接"
            ) {
                if cursorMonitor.directory == nil { Task { await cursorMonitor.connectAutomatically() } }
                else { cursorMonitor.chooseDirectory() }
            })
        }
        for report in telemetryHub.thirdPartyReports {
            let todayText: String = {
                if let today = report.usage(for: now) {
                    return AgentBridgeUsageLabels.compactTokensAndRequests(today)
                }
                return "本机未提供额度"
            }()
            rows.append(.init(
                id: "bridge-\(report.id)", toolID: report.source.rawValue, name: report.displayName,
                connected: true, activeCount: report.activeSessions(at: now).count,
                trailing: todayText, action: nil
            ))
        }

        return FlexRowsLayout(minRow: 34, maxRow: 56, spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.element.id) { idx, entry in
                VStack(spacing: 0) {
                    if idx > 0 {
                        Rectangle().fill(BrandPalette.hairline()).frame(height: 1)
                    }
                    Button {
                        entry.action?()
                    } label: {
                        HStack(spacing: 8) {
                            ToolMark(id: entry.toolID, size: 18)
                            Text(verbatim: entry.name)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(BrandPalette.ink)
                                .lineLimit(1)
                            Circle()
                                .fill(entry.connected ? BrandPalette.ink : Color.secondary.opacity(0.32))
                                .frame(width: 5.5, height: 5.5)
                            if entry.activeCount > 0 {
                                Text("\(entry.activeCount)")
                                    .font(.caption2.weight(.bold).monospacedDigit())
                                    .foregroundStyle(BrandPalette.pillActiveInk)
                                    .padding(.horizontal, 5)
                                    .padding(.vertical, 1)
                                    .background(BrandPalette.pillActiveFill, in: Capsule())
                            }
                            Spacer(minLength: 4)
                            Text(verbatim: AppLocalization.localize(entry.trailing))
                                .font(.caption2.monospacedDigit())
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    .disabled(entry.action == nil)
                }
            }
        }
    }

    private func activityMetricTile(title: String, value: String, accent: Color) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(LocalizedStringKey(title))
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Text(verbatim: value)
                .font(.headline.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(accent)
                .lineLimit(1)
                .minimumScaleFactor(0.82)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .background { ReadingSurface(radius: 14) }
    }

    private func sourceConnectionsFlat(_ progress: DevLiveProgressSnapshot) -> some View {
        SourceFlow(spacing: 7) {
            if agentVisibility.isEnabled(.antigravity) {
                heroSourceChip(name: "Antigravity", connected: antigravity.hasHealthyLog, count: progress.antigravityActiveCount) {
                    if antigravity.directory == nil { Task { await antigravity.connectAutomatically() } }
                    else { antigravity.chooseDirectory() }
                }
            }
            if agentVisibility.isEnabled(.codex) {
                heroSourceChip(name: "Codex", connected: monitor.hasHealthyLog, count: progress.codexActiveCount) {
                    if monitor.directory == nil { Task { await monitor.connectAutomatically() } }
                    else { monitor.chooseDirectory() }
                }
            }
            if agentVisibility.isEnabled(.claudeCode) {
                heroSourceChip(name: "Claude Code", connected: claudeCode.hasHealthyLog, count: progress.claudeCodeActiveCount) {
                    if claudeCode.directory == nil { Task { await claudeCode.connectAutomatically() } }
                    else { claudeCode.chooseDirectory() }
                }
            }
            if agentVisibility.isEnabled(.geminiCLI) {
                heroSourceChip(name: "Gemini CLI", connected: geminiCLI.hasHealthyLog, count: progress.geminiCLIActiveCount) {
                    if geminiCLI.directory == nil { Task { await geminiCLI.connectAutomatically() } }
                    else { geminiCLI.chooseDirectory() }
                }
            }
            if agentVisibility.isEnabled(.cursor) {
                heroSourceChip(name: "Cursor", connected: cursorMonitor.hasHealthyLog, count: progress.cursorActiveCount) {
                    if cursorMonitor.directory == nil { Task { await cursorMonitor.connectAutomatically() } }
                    else { cursorMonitor.chooseDirectory() }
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
            items.append(.init(.antigravity, title: "AGY"))
        }
        if agentVisibility.isEnabled(.codex) {
            items.append(.init(.codex, title: "Codex"))
        }
        if agentVisibility.isEnabled(.claudeCode) {
            items.append(.init(.claudeCode, title: "Claude"))
        }
        if agentVisibility.isEnabled(.geminiCLI) {
            items.append(.init(.geminiCLI, title: "Gemini"))
        }
        if agentVisibility.isEnabled(.cursor) {
            items.append(.init(.cursor, title: "Cursor"))
        }
        if !telemetryHub.thirdPartyReports.isEmpty || sourceFilter == .thirdParty {
            items.append(.init(.thirdParty, title: "第三方"))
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
            .frame(minHeight: 54, maxHeight: .infinity)
            HStack {
                Text(now.addingTimeInterval(-ActivityTrace.period), style: .time)
                Spacer()
                Text("现在")
            }.font(.caption2.monospacedDigit()).foregroundStyle(.secondary)
        }
        .help("最近会话中已记录的活动。每格 30 秒，悬停可查看该时段的记录数。")
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("最近 30 分钟有 \(trace.total) 条活动记录")
    }
}
#endif
