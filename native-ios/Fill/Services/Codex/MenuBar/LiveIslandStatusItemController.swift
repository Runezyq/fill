#if os(macOS)
import AppKit
import Observation
import OSLog
import SwiftUI
import FillCore

/// Native macOS Menu Bar capsule (`NSStatusItem`) styled like a Dynamic Island pill.
/// Because it is a real `NSStatusItem`, menu bar managers like Bartender 7 automatically place it in
/// the user's "New items go here" visible slot (to the right of Bartender's `>` chevron), and clicking
/// it opens an attached expanded popover without ever expanding Bartender's hidden items.
@MainActor
final class LiveIslandStatusItemController: NSObject, NSPopoverDelegate {
    enum Phase: Equatable {
        case standby
        case running
        case waitingForApproval
        case waitingForInput
        case completed
    }

    struct SessionItem: Identifiable, Equatable {
        let id: String
        let source: DevTaskSource
        let title: String
        let meta: String
        let module: String
        let detail: String
        let phase: CodexTaskPhase
        let startedAt: Date?
        let updatedAt: Date?
        let recentSteps: [StepItem]
        let needsApprovalOrElevation: Bool
        let isPrivilegeElevation: Bool
        let permissionSummary: String?
    }

    struct StepItem: Identifiable, Equatable {
        let id: String
        let module: String
        let detail: String
        let timestamp: Date
    }

    struct MultiAccountGroup: Identifiable, Equatable {
        let provider: ManagedAccountProvider
        let accounts: [ResolvedManagedAccount]
        let recommendation: AccountSwitchRecommendation?
        let canQuickSwitch: Bool
        let isSwitching: Bool

        var id: String { provider.rawValue }
    }

    struct PillSegment: Equatable {
        let symbolName: String
        let label: String
        var brand: AgentIdentity? = nil
        var showsVessel = false
        var remaining: Double?
    }

    struct PillVisualKey: Equatable {
        let phase: Phase
        let segments: [PillSegment]
        let highlighted: Bool
        var codexLogo: CodexLogo = .classic
    }

    @MainActor @Observable
    final class PopoverModel {
        var phase: Phase = .standby
        var sourceLabel = "Antigravity · Codex"
        var stepLabel = "待命"
        var headline = "实时监测待命中"
        var subtitle = "在 Antigravity 或 Codex 开始任务后自动刷新"
        var activeModule: String?
        var activeDetail: String?
        var activeSessionTitle: String?
        var activeSessionMeta: String?
        var activeSessionStartedAt: Date?
        var activeSessionLastActivityAt: Date?
        var activeSource: DevTaskSource?
        var activePillSegments: [PillSegment] = []
        var recentSteps: [StepItem] = []
        var taskCount = 0
        var sessions: [SessionItem] = []
        var selectedSessionID: String?
        var fiveHourRemaining: Double?
        var fiveHourResetsAt: Date?
        var weeklyRemaining: Double?
        var weeklyResetsAt: Date?
        var antigravityReport: AntigravityQuotaReport?
        var thirdPartyReports: [AgentBridgeReport] = []
        var thirdPartyTodaySpendLabels: [String: String] = [:]
        var apiSpend: CodexAPISpend?
        var notices: [SharedUsageNotice] = []
        var apiBudgetSummary: SharedUsageSummary.BudgetSummary?
        var multiAccountGroups: [MultiAccountGroup] = []
        var urgentSwitchHint: String?
        var connectedSources = "Antigravity · Codex"
        var enabledSources: [DevTaskSource] = DevTaskSource.allCases

        var displayedSession: SessionItem? {
            if let selectedSessionID, let match = sessions.first(where: { $0.id == selectedSessionID }) {
                return match
            }
            return sessions.first
        }
    }

    private let onOpenDashboard: () -> Void
    private let onOpenSettings: () -> Void
    private let onRequestRefresh: () -> Void
    private let onQuitApp: @MainActor () -> Void
    private let onSwitchAccount: (ManagedAccountProvider, String?) -> Void
    private let publishStatus: (Bool, String) -> Void

    private var mode: DynamicIslandPreferences.Mode = .menuBarCapsule
    private var autoHideWhenIdle = true
    private var statusItem: NSStatusItem?
    private var popover: NSPopover?
    private let model = PopoverModel()

    private var latestProgress: DevLiveProgressSnapshot?
    var codexSpeed: ((CodexSessionSnapshot, Date) -> String?)?
    private var latestCodex: CodexMonitorSnapshot?
    private var latestCodexConnected = false
    private var lastTooltipQuota: AntigravityQuotaReport?
    private var latestAntigravity: AntigravityMonitorSnapshot?
    private var latestAntigravityConnected = false
    private var latestClaudeCode: ClaudeCodeMonitorSnapshot?
    private var latestClaudeCodeConnected = false
    private var latestGeminiCLI: ExternalAgentMonitorSnapshot?
    private var latestGeminiCLIConnected = false
    private var latestCursor: ExternalAgentMonitorSnapshot?
    private var latestCursorConnected = false
    private var latestThirdPartyReports: [AgentBridgeReport] = []
    private var latestAPIBudget: SharedUsageSummary.BudgetSummary?
    private var connectedSourcesLabel = "Antigravity · Codex"
    private var shortTagResolver: (DevTaskSource) -> String = { AgentVisibilityPreferences.defaultShortTag(for: $0) }

    private var wasTaskActive = false
    private var inCompletionFlash = false
    private var isPreviewing = false
    private var idleHideTask: Task<Void, Never>?
    private var idleHideDelayElapsed = false
    private var lastPopoverClosedAt: Date?
    private var flashTask: Task<Void, Never>?
    private var previewTask: Task<Void, Never>?
    private var bootHealTask: Task<Void, Never>?
    private var level: QuotaLevel?
    private var expires: Timer?
    private var lastVisualKey: PillVisualKey?
    private var appearanceObserver: NSObjectProtocol?
    private var languageObserver: NSObjectProtocol?
    private var screenObserver: NSObjectProtocol?
    private var wakeObserver: NSObjectProtocol?
    private var spaceObserver: NSObjectProtocol?
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Fill", category: "LiveCapsule")

    init(
        onOpenDashboard: @escaping () -> Void,
        onOpenSettings: @escaping () -> Void,
        onRequestRefresh: @escaping () -> Void,
        onQuitApp: @escaping @MainActor () -> Void = { NSApp.terminate(nil) },
        onSwitchAccount: @escaping (ManagedAccountProvider, String?) -> Void = { _, _ in },
        publishStatus: @escaping (Bool, String) -> Void
    ) {
        self.onOpenDashboard = onOpenDashboard
        self.onOpenSettings = onOpenSettings
        self.onRequestRefresh = onRequestRefresh
        self.onQuitApp = onQuitApp
        self.onSwitchAccount = onSwitchAccount
        self.publishStatus = publishStatus
        super.init()
        appearanceObserver = DistributedNotificationCenter.default().addObserver(
            forName: Notification.Name("AppleInterfaceThemeChangedNotification"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.renderPill(force: true) }
        }
        languageObserver = NotificationCenter.default.addObserver(
            forName: UserDefaults.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.renderPill(force: false) }
        }
        // Self-heal menu bar capsule across external display hot-plug, wake from sleep, and fullscreen space switches.
        screenObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.didChangeScreenParametersNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.healAfterEnvironmentChange(refreshData: false) }
        }
        wakeObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.didWakeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.healAfterEnvironmentChange(refreshData: true) }
        }
        spaceObserver = NSWorkspace.shared.notificationCenter.addObserver(
            forName: NSWorkspace.activeSpaceDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor in self?.healAfterEnvironmentChange(refreshData: false) }
        }
        // After macOS login, menu bar managers (e.g. Bartender) may launch a few seconds later;
        // Reconcile the capsule after the menu bar manager has settled.
        bootHealTask = Task { @MainActor [weak self] in
            for delay in [3, 6] {
                do { try await Task.sleep(for: .seconds(delay)) } catch { return }
                guard let self, !Task.isCancelled else { return }
                self.healAfterEnvironmentChange(refreshData: false)
            }
        }
    }

    private func healAfterEnvironmentChange(refreshData: Bool) {
        if popover?.isShown == true {
            closePopover()
        }
        guard isEnabledMode else { return }
        reconcileVisibilityAndContent()
        renderPill(force: true)
        if refreshData {
            onRequestRefresh()
        }
    }

    func setMode(_ nextMode: DynamicIslandPreferences.Mode, autoHideWhenIdle: Bool) {
        guard mode != nextMode || self.autoHideWhenIdle != autoHideWhenIdle else { return }
        mode = nextMode
        self.autoHideWhenIdle = autoHideWhenIdle
        resetIdleHideTimer()
        reconcileVisibilityAndContent()
    }

    func update(
        level: QuotaLevel? = nil,
        progress: DevLiveProgressSnapshot,
        codexSnapshot: CodexMonitorSnapshot?,
        codexConnected: Bool,
        antigravitySnapshot: AntigravityMonitorSnapshot?,
        antigravityConnected: Bool,
        antigravityReport: AntigravityQuotaReport? = nil,
        claudeCodeSnapshot: ClaudeCodeMonitorSnapshot? = nil,
        claudeCodeConnected: Bool = false,
        geminiCLISnapshot: ExternalAgentMonitorSnapshot? = nil,
        geminiCLIConnected: Bool = false,
        cursorSnapshot: ExternalAgentMonitorSnapshot? = nil,
        cursorConnected: Bool = false,
        thirdPartyReports: [AgentBridgeReport] = [],
        thirdPartyTodaySpendLabels: [String: String] = [:],
        apiSpend: CodexAPISpend? = nil, notices: [SharedUsageNotice] = [],
        apiBudgetSummary: SharedUsageSummary.BudgetSummary? = nil,
        multiAccountGroups: [MultiAccountGroup] = [],
        urgentSwitchHint: String? = nil,
        connectedSources: String,
        enabledSources: [DevTaskSource] = DevTaskSource.allCases,
        shortTagResolver: ((DevTaskSource) -> String)? = nil
    ) {
        let nowActive = progress.isActive
        let previousSource = latestProgress?.sourceHeadline ?? connectedSources
        latestProgress = progress
        if self.level != level {
            self.level = level
            expires?.invalidate()
            expires = nil
            if let level, level.validUntil > Date(), isEnabledMode {
                let timer = Timer(fire: level.validUntil, interval: 0, repeats: false) { [weak self] _ in
                    Task { @MainActor in
                        self?.refreshSessionsAndQuota(now: Date())
                        self?.renderPill(force: true)
                    }
                }
                RunLoop.main.add(timer, forMode: .common)
                expires = timer
            }
        }
        if model.apiSpend != apiSpend { model.apiSpend = apiSpend }
        if model.notices != notices { model.notices = notices }
        latestCodex = codexSnapshot
        latestCodexConnected = codexConnected
        latestAntigravity = antigravitySnapshot
        latestAntigravityConnected = antigravityConnected
        model.antigravityReport = antigravityReport ?? antigravitySnapshot?.quotaReport
        latestClaudeCode = claudeCodeSnapshot
        latestClaudeCodeConnected = claudeCodeConnected
        latestGeminiCLI = geminiCLISnapshot
        latestGeminiCLIConnected = geminiCLIConnected
        latestCursor = cursorSnapshot
        latestCursorConnected = cursorConnected
        latestThirdPartyReports = thirdPartyReports
        if model.thirdPartyTodaySpendLabels != thirdPartyTodaySpendLabels {
            model.thirdPartyTodaySpendLabels = thirdPartyTodaySpendLabels
        }
        latestAPIBudget = apiBudgetSummary
        if model.multiAccountGroups != multiAccountGroups {
            model.multiAccountGroups = multiAccountGroups
        }
        if model.urgentSwitchHint != urgentSwitchHint {
            model.urgentSwitchHint = urgentSwitchHint
        }
        connectedSourcesLabel = connectedSources.isEmpty ? "盏 · Fill" : connectedSources
        if let shortTagResolver {
            self.shortTagResolver = shortTagResolver
        }
        if model.enabledSources != enabledSources {
            model.enabledSources = enabledSources
        }

        let wasActive = wasTaskActive
        wasTaskActive = nowActive
        if isEnabledMode { refreshSessionsAndQuota(now: Date()) }
        if !wasActive && nowActive {
            inCompletionFlash = false
            flashTask?.cancel()
        } else if wasActive && !nowActive, !isPreviewing, isEnabledMode {
            startCompletionFlash(sourceLabel: previousSource)
        }
        reconcileVisibilityAndContent()
    }

    func triggerPreview() {
        guard isEnabledMode else { return }
        previewTask?.cancel()
        flashTask?.cancel()
        inCompletionFlash = false
        isPreviewing = true

        model.phase = .running
        model.sourceLabel = "Antigravity · Codex"
        model.stepLabel = "修改文件"
        model.headline = "正在修改文件"
        model.subtitle = "Antigravity · Codex · 多任务预览演示中"
        model.activeModule = "MCP · agy-dart_fast"
        model.activeDetail = "正在修改 LiveIslandStatusItemController.swift"
        model.activeSessionTitle = "Fill 菜单栏详情演示"
        model.activeSessionMeta = "Antigravity · Fill"
        model.activeSessionStartedAt = Date().addingTimeInterval(-42)
        model.activeSessionLastActivityAt = Date()
        model.activePillSegments = [
            PillSegment(symbolName: "doc.text", label: "修改文件", brand: .antigravity),
            PillSegment(symbolName: "terminal", label: "执行命令", brand: .codex)
        ]
        model.taskCount = 2
        refreshSessionsAndQuota(now: Date())
        ensureStatusItemInstalled()
        renderPill(force: true)
        emitStatus()

        if popover?.isShown != true {
            showPopover()
        }

        previewTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(2.8)) } catch { return }
            guard let self, !Task.isCancelled else { return }
            self.model.phase = .completed
            self.model.sourceLabel = "Antigravity"
            self.model.stepLabel = "已完成"
            self.model.headline = "开发任务已完成"
            self.model.subtitle = "Antigravity · 本轮演示已完成"
            self.model.activePillSegments = []
            self.model.taskCount = 0
            self.renderPill(force: true)
            self.emitStatus()

            do { try await Task.sleep(for: .seconds(1.8)) } catch { return }
            guard !Task.isCancelled else { return }
            self.isPreviewing = false
            self.reconcileVisibilityAndContent()
        }
    }

    func finish() {
        expires?.invalidate()
        expires = nil
        level = nil
        mode = .disabled
        previewTask?.cancel()
        flashTask?.cancel()
        bootHealTask?.cancel()
        resetIdleHideTimer()
        closePopover()
        removeStatusItem()
        if let appearanceObserver {
            DistributedNotificationCenter.default().removeObserver(appearanceObserver)
            self.appearanceObserver = nil
        }
        if let languageObserver {
            NotificationCenter.default.removeObserver(languageObserver)
            self.languageObserver = nil
        }
        if let screenObserver {
            NotificationCenter.default.removeObserver(screenObserver)
            self.screenObserver = nil
        }
        if let wakeObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(wakeObserver)
            self.wakeObserver = nil
        }
        if let spaceObserver {
            NSWorkspace.shared.notificationCenter.removeObserver(spaceObserver)
            self.spaceObserver = nil
        }
    }

    // MARK: - Lifecycle & Visibility

    private var isEnabledMode: Bool {
        mode == .menuBarCapsule || mode == .menuBarOnTask
    }

    private func startCompletionFlash(sourceLabel: String) {
        flashTask?.cancel()
        inCompletionFlash = true
        model.phase = .completed
        model.sourceLabel = sourceLabel.isEmpty ? connectedSourcesLabel : sourceLabel
        model.stepLabel = "已完成"
        model.headline = "开发任务已完成"
        model.subtitle = "\(model.sourceLabel) · 本轮任务已结束"
        model.taskCount = 0
        ensureStatusItemInstalled()
        renderPill(force: true)
        emitStatus()

        flashTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(2.4)) } catch { return }
            guard let self, !Task.isCancelled else { return }
            self.inCompletionFlash = false
            self.reconcileVisibilityAndContent()
        }
    }

    private func reconcileVisibilityAndContent() {
        guard isEnabledMode else {
            previewTask?.cancel()
            flashTask?.cancel()
            isPreviewing = false
            inCompletionFlash = false
            resetIdleHideTimer()
            closePopover()
            removeStatusItem()
            return
        }

        let active = latestProgress?.activeTaskState
        if active != nil {
            resetIdleHideTimer()
        } else if autoHideWhenIdle && mode == .menuBarCapsule {
            startIdleHideTimerIfNeeded()
        }
        guard !isPreviewing && !inCompletionFlash else {
            ensureStatusItemInstalled()
            return
        }

        if let progress = latestProgress, let active {
            switch active.phase {
            case .running:
                model.phase = .running
                model.stepLabel = progress.latestActivityKind?.capsuleLabel ?? "执行中"
            case .waitingForApproval:
                model.phase = .waitingForApproval
                model.stepLabel = "待审批"
            case .waitingForInput:
                model.phase = .waitingForInput
                model.stepLabel = "待回复"
            }
            model.sourceLabel = progress.sourceHeadline
            model.headline = progress.latestActivityDetail ?? progress.activityStepLabel
            model.subtitle = "\(progress.sourceHeadline) · 实时追踪中"
            model.activeModule = progress.latestActivityModule
            model.activeDetail = progress.latestActivityDetail ?? progress.activityStepLabel
            model.taskCount = active.taskCount
            ensureStatusItemInstalled()
            renderPill()
            emitStatus()
            return
        }

        let shouldHide = model.notices.isEmpty && (mode == .menuBarOnTask || (autoHideWhenIdle && idleHideDelayElapsed))
        if shouldHide, popover?.isShown != true {
            if statusItem?.isVisible == true { statusItem?.isVisible = false }
            publishStatus(false, "菜单栏灵动胶囊已因空闲自动隐藏")
            return
        }

        model.phase = .standby
        model.sourceLabel = connectedSourcesLabel
        model.stepLabel = "待命"
        model.headline = "实时监测待命中"
        model.subtitle = "\(connectedSourcesLabel) · 开始任务后自动刷新"
        model.taskCount = 0
        ensureStatusItemInstalled()
        renderPill()
        emitStatus()
    }

    private func startIdleHideTimerIfNeeded() {
        guard idleHideTask == nil, !idleHideDelayElapsed else { return }
        idleHideTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(DynamicIslandPreferences.idleHideDelaySeconds)) }
            catch { return }
            guard let self, !Task.isCancelled else { return }
            self.idleHideTask = nil
            self.idleHideDelayElapsed = true
            self.reconcileVisibilityAndContent()
        }
    }

    private func resetIdleHideTimer() {
        idleHideTask?.cancel()
        idleHideTask = nil
        idleHideDelayElapsed = false
    }

    private func ensureStatusItemInstalled() {
        if let statusItem {
            if !statusItem.isVisible { statusItem.isVisible = true }
            return
        }
        let item = NSStatusBar.system.statusItem(withLength: NSStatusItem.variableLength)
        item.isVisible = true
        if let button = item.button {
            button.target = self
            button.action = #selector(togglePopover(_:))
            button.sendAction(on: [.leftMouseDown, .rightMouseDown])
            button.imagePosition = .imageOnly
            button.title = ""
            button.setAccessibilityIdentifier("fill.live-capsule")
        }
        statusItem = item
        lastVisualKey = nil
    }

    private func removeStatusItem() {
        guard let item = statusItem else { return }
        NSStatusBar.system.removeStatusItem(item)
        statusItem = nil
        lastVisualKey = nil
    }

    private func emitStatus() {
        guard isEnabledMode else { return }
        let active = statusItem?.isVisible == true
        if active {
            let suffix = model.taskCount > 0 ? "（\(model.taskCount) 个活动）" : ""
            publishStatus(true, "菜单栏灵动胶囊已显示 · \(model.sourceLabel) · \(model.stepLabel)\(suffix)")
        } else {
            publishStatus(false, "菜单栏灵动胶囊待命中")
        }
    }

    // MARK: - Popover

    @objc private func togglePopover(_ sender: Any?) {
        if popover?.isShown == true {
            closePopover()
            return
        }
        // Guard against AppKit closing a transient popover on mouseDown right before the action fires.
        if let closedAt = lastPopoverClosedAt, Date().timeIntervalSince(closedAt) < 0.18 {
            return
        }
        showPopover()
    }

    private func showPopover() {
        guard let button = statusItem?.button else { return }
        refreshSessionsAndQuota(now: Date())
        let pop = popover ?? makePopover()
        popover = pop
        renderPill(force: true)
        NSApp.activate(ignoringOtherApps: true)
        pop.show(relativeTo: button.bounds, of: button, preferredEdge: .minY)
        pop.contentViewController?.view.window?.makeKeyAndOrderFront(nil)
    }

    private func closePopover() {
        popover?.performClose(nil)
    }

    private func makePopover() -> NSPopover {
        let pop = NSPopover()
        pop.behavior = .transient
        pop.animates = true
        pop.delegate = self
        let content = LiveCapsulePopoverView(
            model: model,
            onFocusHost: { [weak self] source in
                self?.closePopover()
                HostAppActivator.activate(source: source)
            },
            onSendPrompt: { [weak self] target, prompt in
                let outcome = AgentQuickDispatch.send(prompt: prompt, to: target)
                if outcome?.activatedHost == true {
                    self?.closePopover()
                }
                return outcome
            },
            onOpenDashboard: { [weak self] in
                self?.closePopover()
                self?.onOpenDashboard()
            },
            onRefresh: { [weak self] in
                self?.onRequestRefresh()
            },
            onOpenSettings: { [weak self] in
                self?.closePopover()
                self?.onOpenSettings()
            },
            onSwitchAccount: { [weak self] provider, targetID in
                self?.closePopover()
                self?.onSwitchAccount(provider, targetID)
            },
            onQuitApp: { [weak self] in
                self?.closePopover()
                self?.onQuitApp()
            }
        )
        let host = NSHostingController(rootView: content)
        host.sizingOptions = .preferredContentSize
        pop.contentViewController = host
        return pop
    }

    func popoverDidClose(_ notification: Notification) {
        lastPopoverClosedAt = Date()
        // AppKit can call the delegate during an explicit hide. Reconcile after it has closed.
        Task { @MainActor [weak self] in
            self?.reconcileVisibilityAndContent()
            self?.renderPill(force: true)
        }
    }

    // MARK: - Data Projection

    private func refreshSessionsAndQuota(now: Date) {
        model.connectedSources = connectedSourcesLabel
        model.apiBudgetSummary = latestAPIBudget
        model.thirdPartyReports = latestThirdPartyReports
        func current(_ reading: CodexStatusSummary.QuotaReading?) -> SharedUsageSummary.Codex? {
            guard model.apiSpend == nil, let reading, reading.isCurrent, now < reading.validUntil else { return nil }
            return reading.observation
        }
        let five = current(latestProgress?.statusSummary.fiveHour)
        let week = current(latestProgress?.statusSummary.weekly)
        model.fiveHourRemaining = five?.remaining
        model.fiveHourResetsAt = five?.resetsAt
        model.weeklyRemaining = week?.remaining
        model.weeklyResetsAt = week?.resetsAt

        struct RankedSession {
            let priority: Int
            let rank: Int
            let date: Date
            let item: SessionItem
            let activities: [CodexActivity]
            let segment: PillSegment?
        }

        var collected: [RankedSession] = []
        var collectedIDs: Set<String> = []

        func makeSteps(_ activities: [CodexActivity]) -> [StepItem] {
            activities.suffix(6).reversed().map { act in
                StepItem(
                    id: act.id,
                    module: act.module ?? Self.activityKindLabel(act.kind, workspace: nil, fallback: "步骤"),
                    detail: act.detail ?? Self.activityKindLabel(act.kind, workspace: nil, fallback: "执行中"),
                    timestamp: act.timestamp
                )
            }
        }

        func appendCandidate(
            id: String,
            source: DevTaskSource,
            title: String,
            meta: String,
            phase: CodexTaskPhase,
            startedAt: Date?,
            lastActivityAt: Date?,
            activities: [CodexActivity]
        ) {
            guard collectedIDs.insert(id).inserted else { return }
            let isActive = [.running, .waitingForApproval, .waitingForInput].contains(phase)
            let prio = phase == .waitingForApproval ? 3 : (phase == .waitingForInput ? 2 : (phase == .running ? 1 : 0))
            let rank = isActive ? 2 : (!activities.isEmpty ? 1 : 0)
            let date = lastActivityAt ?? .distantPast
            let lastAct = activities.last
            let module = lastAct?.module ?? Self.activityKindLabel(lastAct?.kind, workspace: nil, fallback: source.displayName)
            let detail = lastAct?.detail ?? Self.activityKindLabel(lastAct?.kind, workspace: nil, fallback: DashboardTaskLabels.phase(phase))
            let elevationDetected = !source.isThirdParty && isActive && Self.detectPrivilegeElevation(module: module, detail: detail)
            let needsApproval = phase == .waitingForApproval || phase == .waitingForInput || elevationDetected
            let permissionSummary: String? = needsApproval
                ? Self.buildPermissionSummary(
                    phase: phase,
                    isElevation: elevationDetected,
                    module: module,
                    detail: detail
                )
                : nil

            let item = SessionItem(
                id: id,
                source: source,
                title: title,
                meta: meta,
                module: module,
                detail: detail,
                phase: phase,
                startedAt: startedAt,
                updatedAt: lastActivityAt,
                recentSteps: makeSteps(activities),
                needsApprovalOrElevation: needsApproval,
                isPrivilegeElevation: elevationDetected,
                permissionSummary: permissionSummary
            )
            let seg = isActive
                ? self.makeSegment(
                    source: source,
                    phase: phase,
                    latestKind: lastAct?.kind,
                    isElevation: elevationDetected
                )
                : nil
            let effectivePriority = elevationDetected ? 4 : prio
            collected.append(RankedSession(priority: effectivePriority, rank: rank, date: date, item: item, activities: activities, segment: seg))
        }

        if latestAntigravityConnected, let agy = latestAntigravity {
            for session in agy.sessions.prefix(8) {
                let title = session.title.trimmingCharacters(in: .whitespacesAndNewlines)
                let ws = session.workspaceName.map { " · \($0)" } ?? ""
                appendCandidate(
                    id: "agy-\(session.id)",
                    source: .antigravity,
                    title: title.isEmpty ? "Antigravity 任务" : title,
                    meta: "Antigravity\(ws)",
                    phase: session.phase(at: now),
                    startedAt: session.startedAt,
                    lastActivityAt: session.lastActivityAt,
                    activities: session.activities
                )
            }
        }
        if latestCodexConnected, let codex = latestCodex {
            for session in codex.sessions {
                let title = session.title.trimmingCharacters(in: .whitespacesAndNewlines)
                let proj = session.project.map { " · \(URL(fileURLWithPath: $0).lastPathComponent)" } ?? ""
                let modelName = session.model.map { " · \($0)" } ?? ""
                let speed = codexSpeed?(session, now).map { " · \($0)" } ?? ""
                appendCandidate(
                    id: "codex-\(session.id)",
                    source: .codex,
                    title: title.isEmpty ? "Codex 任务" : title,
                    meta: "Codex\(modelName)\(speed)\(proj)",
                    phase: session.phase(at: now),
                    startedAt: session.startedAt,
                    lastActivityAt: session.lastActivityAt,
                    activities: session.activities
                )
            }
        }
        if latestClaudeCodeConnected, let claude = latestClaudeCode {
            for session in claude.sessions.prefix(8) {
                let title = session.title.trimmingCharacters(in: .whitespacesAndNewlines)
                let ws = session.workspaceName.map { " · \($0)" } ?? ""
                let modelName = session.model.map { " · \($0)" } ?? ""
                appendCandidate(
                    id: "claude-\(session.id)",
                    source: .claudeCode,
                    title: title.isEmpty ? "Claude Code 任务" : title,
                    meta: "Claude Code\(ws)\(modelName)",
                    phase: session.phase(at: now),
                    startedAt: session.startedAt,
                    lastActivityAt: session.lastActivityAt,
                    activities: session.activities
                )
            }
        }
        if latestGeminiCLIConnected, let gemini = latestGeminiCLI {
            for session in gemini.sessions.prefix(6) {
                let title = session.title.trimmingCharacters(in: .whitespacesAndNewlines)
                let ws = session.workspaceName.map { " · \($0)" } ?? ""
                appendCandidate(
                    id: "gemini-\(session.id)",
                    source: .geminiCLI,
                    title: title.isEmpty ? "Gemini CLI 任务" : title,
                    meta: "Gemini CLI\(ws)",
                    phase: session.phase(at: now),
                    startedAt: session.startedAt,
                    lastActivityAt: session.lastActivityAt,
                    activities: session.activities
                )
            }
        }
        if latestCursorConnected, let cursor = latestCursor {
            for session in cursor.sessions.prefix(6) {
                let title = session.title.trimmingCharacters(in: .whitespacesAndNewlines)
                let ws = session.workspaceName.map { " · \($0)" } ?? ""
                appendCandidate(
                    id: "cursor-\(session.id)",
                    source: .cursor,
                    title: title.isEmpty ? "Cursor 任务" : title,
                    meta: "Cursor\(ws)",
                    phase: session.phase(at: now),
                    startedAt: session.startedAt,
                    lastActivityAt: session.lastActivityAt,
                    activities: session.activities
                )
            }
        }
        for report in latestThirdPartyReports {
            for session in report.activeSessions(at: now) {
                appendCandidate(
                    id: session.scopedID,
                    source: session.source,
                    title: session.title,
                    meta: report.displayName,
                    phase: session.phase(at: now),
                    startedAt: session.startedAt,
                    lastActivityAt: session.lastActivityAt,
                    activities: session.activities
                )
            }
        }

        collected.sort { lhs, rhs in
            if lhs.rank != rhs.rank { return lhs.rank > rhs.rank }
            if lhs.priority != rhs.priority { return lhs.priority > rhs.priority }
            return lhs.date > rhs.date
        }

        let topSessions = Array(collected.prefix(8).map(\.item))
        model.sessions = topSessions
        if let selected = model.selectedSessionID, !topSessions.contains(where: { $0.id == selected }) {
            model.selectedSessionID = topSessions.first?.id
        } else if model.selectedSessionID == nil {
            model.selectedSessionID = topSessions.first?.id
        }

        // Notify macOS immediately when any monitored agent requests approval, admin elevation, or confirmation
        // (display sleep safe, skipped when host app is already frontmost, clicking jumps straight to host app).
        if !isPreviewing {
            for candidate in topSessions where candidate.needsApprovalOrElevation && !candidate.source.isThirdParty {
                NotificationService.current?.notifyAgentAttentionIfNeeded(
                    source: candidate.source,
                    sessionID: candidate.id,
                    taskTitle: candidate.title,
                    permissionDetail: candidate.permissionSummary ?? candidate.detail,
                    isElevationOrApproval: candidate.phase == .waitingForApproval || candidate.isPrivilegeElevation
                )
            }
        }

        // Show every concurrent active task independently (up to 4 segments; +N overflow if >4).
        let allActiveSegments = collected.compactMap(\.segment)
        let displayedSegments: [PillSegment]
        if allActiveSegments.count <= 4 {
            displayedSegments = allActiveSegments
        } else {
            let overflow = allActiveSegments.count - 3
            displayedSegments = Array(allActiveSegments.prefix(3)) + [
                PillSegment(symbolName: "plus.circle.fill", label: "+\(overflow)")
            ]
        }

        if !isPreviewing {
            let primary = collected.first
            model.activeSessionTitle = primary?.item.title
            model.activeSessionMeta = primary?.item.meta
            model.activeSessionStartedAt = primary?.item.startedAt
            model.activeSessionLastActivityAt = primary?.item.updatedAt
            model.activeSource = primary?.item.source
            model.activePillSegments = displayedSegments
            if let primary {
                model.activeModule = primary.item.module
                model.activeDetail = primary.item.detail
                model.recentSteps = primary.item.recentSteps
            } else {
                model.recentSteps = []
            }
        } else {
            model.activeSource = .antigravity
        }
    }

    private static func detectPrivilegeElevation(module: String, detail: String) -> Bool {
        let combined = "\(module) \(detail)".lowercased()
        let keywords = [
            "sudo", "管理员", "提权", "密码", "touch id", "apple watch",
            "osascript", "administrator", "privilege", "escalat", "keychain",
            "请求权限", "申请权限", "需要授权", "需要解锁"
        ]
        return keywords.contains { combined.contains($0) }
    }

    private static func buildPermissionSummary(
        phase: CodexTaskPhase,
        isElevation: Bool,
        module: String,
        detail: String
    ) -> String {
        if isElevation {
            return "正在申请管理员权限 / 系统解锁：\(detail)"
        }
        if phase == .waitingForApproval {
            return "正在等待审批（\(module)）：\(detail)"
        }
        return "等待你确认或回复：\(detail)"
    }

    private func shortSourceTag(_ source: DevTaskSource) -> String {
        shortTagResolver(source)
    }

    private static func compactActionLabel(phase: CodexTaskPhase, latestKind: CodexActivity.Kind?, isElevation: Bool) -> String {
        if isElevation { return "提权" }
        switch phase {
        case .waitingForApproval: return "审批"
        case .waitingForInput: return "回复"
        default: break
        }
        switch latestKind {
        case .command: return "命令"
        case .fileChange: return "改码"
        case .tool: return "工具"
        case .thinking: return "思考"
        case .message: return "回复"
        case .compaction: return "整理"
        case .started: return "启动"
        default: return "运行"
        }
    }

    private static func activityKindLabel(_ kind: CodexActivity.Kind?, workspace: String?, fallback: String) -> String {
        let step: String
        switch kind {
        case .command: step = "执行命令"
        case .fileChange: step = "修改文件"
        case .tool: step = "调用工具"
        case .thinking: step = "推理中"
        case .message: step = "生成回复"
        case .compaction: step = "整理上下文"
        case .started: step = "任务已开始"
        case .completed: step = "已完成"
        case .stopped: step = "已停止"
        default: step = kind?.capsuleLabel ?? fallback
        }
        if let workspace, !workspace.isEmpty {
            return "\(workspace) · \(step)"
        }
        return step
    }

    private func makeSegment(
        source: DevTaskSource,
        phase: CodexTaskPhase,
        latestKind: CodexActivity.Kind?,
        isElevation: Bool = false
    ) -> PillSegment {
        let symbol: String
        if isElevation {
            symbol = "lock.shield.fill"
        } else {
            switch phase {
            case .waitingForApproval:
                symbol = "exclamationmark.circle.fill"
            case .waitingForInput:
                symbol = "bubble.left.fill"
            default:
                symbol = "waveform.path.ecg"
            }
        }
        let agent = shortSourceTag(source)
        let action = Self.compactActionLabel(phase: phase, latestKind: latestKind, isElevation: isElevation)
        let brand = isElevation || phase == .waitingForApproval || phase == .waitingForInput
            ? nil : AgentIdentity(source: source.rawValue)
        return PillSegment(symbolName: symbol, label: "\(agent)·\(action)", brand: brand)
    }

    // MARK: - Crisp Retina Capsule Rendering (Zero Layout Loop / ~0% CPU)

    private func renderPill(force: Bool = false) {
        guard let item = statusItem, item.isVisible, let button = item.button else { return }
        var rawSegments: [PillSegment]
        if (model.phase == .running || model.phase == .waitingForApproval || model.phase == .waitingForInput),
           !model.activePillSegments.isEmpty {
            // Show every concurrent active task independently (up to 4 segments with vertical dividers)
            var base = Array(model.activePillSegments.prefix(4))
            if let hint = model.urgentSwitchHint, !hint.isEmpty, base.count < 4 {
                base.append(PillSegment(symbolName: "arrow.left.arrow.right", label: hint))
            }
            rawSegments = base
        } else {
            let symbolName = pillSymbol(phase: model.phase)
            var base = [PillSegment(symbolName: symbolName, label: model.stepLabel,
                brand: model.phase == .running ? AgentIdentity(source: model.sourceLabel) : nil)]
            if let hint = model.urgentSwitchHint, !hint.isEmpty {
                base.append(PillSegment(symbolName: "arrow.left.arrow.right", label: hint))
            }
            rawSegments = base
        }
        if !model.notices.isEmpty && rawSegments.count < 4 {
            rawSegments.append(PillSegment(symbolName: "bell.badge.fill", label: "用量提醒"))
        }
        let visibleLevel = level?.current(at: Date())
        var segments = rawSegments.map { PillSegment(symbolName: $0.symbolName, label: AppLocalization.localize($0.label), brand: $0.brand) }
        if model.phase == .standby, !segments.isEmpty {
            let text = visibleLevel.map { Int($0.remaining.rounded()).description + "%" }
            segments[0] = PillSegment(symbolName: "drop", label: text ?? segments[0].label,
                                      showsVessel: true, remaining: visibleLevel?.remaining)
        }

        let key = PillVisualKey(
            phase: model.phase,
            segments: segments,
            highlighted: popover?.isShown == true,
            codexLogo: CodexLogo.menu()
        )
        let nextQuota = model.antigravityReport?.at(Date())
        guard force || key != lastVisualKey || nextQuota != lastTooltipQuota else { return }
        lastTooltipQuota = nextQuota
        lastVisualKey = key

        let image = Self.renderCapsuleImage(key: key)
        button.image = image
        button.imagePosition = .imageOnly
        button.title = ""
        item.length = NSStatusItem.variableLength
        let summaryLabel = segments.map(\.label).joined(separator: " | ")
        var tooltipParts = ["\(model.sourceLabel) · \(summaryLabel)"]
        if let visibleLevel { tooltipParts.insert(visibleLevel.fillLabel, at: 0) }
        if let spend = model.apiSpend {
            tooltipParts.append("Codex · \(spend.route.name) · \(spend.tokenLabel) Token · \(spend.amountLabel)")
        }
        if let quota = model.antigravityReport?.at(Date()) {
            for pool in quota.pools {
                func label(_ cell: AntigravityQuotaReport.Cell) -> String {
                    guard let sample = cell.sample else { return "未上报" }
                    return (cell.lastKnown ? "上次 " : "") + AntigravityQuotaReport.percent(sample.remaining)
                }
                tooltipParts.append("\(pool.title) · 5 小时剩余 \(label(pool.fiveHour)) · 7 天剩余 \(label(pool.weekly))")
            }
            tooltipParts += quota.problems.map(\.message)
        }
        let tooltip = AppLocalization.localize(tooltipParts.joined(separator: " · "))
        button.toolTip = tooltip
        button.setAccessibilityLabel(tooltip)
        let frameDesc = button.window.map { "\(Int($0.frame.minX)),\(Int($0.frame.minY)) \(Int($0.frame.width))x\(Int($0.frame.height))" } ?? "no-window"
        logger.notice("Rendered capsule label=\(summaryLabel, privacy: .public) size=\(Int(image.size.width))x\(Int(image.size.height)) visible=\(item.isVisible) frame=\(frameDesc, privacy: .public)")
    }

    private func pillSymbol(phase: Phase) -> String {
        switch phase {
        case .standby: return "circle.dotted"
        case .completed: return "checkmark.circle.fill"
        case .waitingForApproval: return "exclamationmark.circle.fill"
        case .waitingForInput: return "bubble.left.fill"
        case .running: return "waveform.path.ecg"
        }
    }

    // The menu bar uses only the mark's alpha. Never mark a full-colour
    // app tile as a template: its opaque backing would become a square.
    private static var templateMarks: [String: NSImage] = [:]

    static func menuBarMark(_ brand: AgentIdentity, logo: CodexLogo = .classic) -> NSImage? {
        let name = brand == .codex ? logo.menuAsset : brand.asset
        if let cached = templateMarks[name] { return cached }
        guard let source = NSImage(named: NSImage.Name(name)),
              let cg = source.cgImage(forProposedRect: nil, context: nil, hints: nil) else { return nil }
        let size = 128
        let stride = size * 4
        guard let canvas = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8, bytesPerRow: stride,
                                     space: CGColorSpaceCreateDeviceRGB(),
                                     bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue | CGBitmapInfo.byteOrder32Big.rawValue),
              let data = canvas.data?.assumingMemoryBound(to: UInt8.self) else { return nil }
        canvas.interpolationQuality = .high
        canvas.draw(cg, in: CGRect(x: 0, y: 0, width: size, height: size))
        var bounds = CGRect.null
        for y in 0..<size {
            for x in 0..<size {
                let i = y * stride + x * 4
                let alpha = Int(data[i + 3])
                let high = Int(max(data[i], data[i + 1], data[i + 2]))
                let low = Int(min(data[i], data[i + 1], data[i + 2]))
                let coverage: Int
                switch brand {
                case .codex:
                    // GPT ships as a transparent template. The classic icon
                    // has a coloured cloud with white terminal details knocked out.
                    coverage = logo == .gpt ? alpha : (high - low - 27) * 8
                case .antigravity:
                    coverage = min(alpha, (high - low) * 12 + (alpha - high - 12) * 8)
                case .deepSeekHarness, .cursor:
                    coverage = (alpha - high - 64) * 5
                case .opencode:
                    coverage = (low - 118) * 5
                case .claudeCode:
                    coverage = alpha
                default:
                    coverage = (alpha - low - 26) * 6
                }
                let a = UInt8(clamping: min(alpha, coverage))
                data[i] = 0
                data[i + 1] = 0
                data[i + 2] = 0
                data[i + 3] = a
                if a > 120 { bounds = bounds.union(CGRect(x: x, y: y, width: 1, height: 1)) }
            }
        }
        let crop = bounds.insetBy(dx: -1, dy: -1).intersection(CGRect(x: 0, y: 0, width: size, height: size))
        guard !bounds.isNull, crop.width > 4, crop.height > 4,
              let mark = canvas.makeImage()?.cropping(to: crop) else { return nil }
        let scale = 15 / max(crop.width, crop.height)
        let image = NSImage(cgImage: mark, size: NSSize(width: crop.width * scale, height: crop.height * scale))
        image.isTemplate = true
        templateMarks[name] = image
        return image
    }

    static func renderCapsuleImage(key: PillVisualKey) -> NSImage {
        let labelFont = NSFont.systemFont(ofSize: 11.5, weight: .semibold)
        let symbolConfig = NSImage.SymbolConfiguration(pointSize: 11.2, weight: .semibold)
        let inkSolid = NSColor.black

        struct MeasuredSegment {
            let symbol: NSImage?
            let symbolSize: NSSize
            let label: NSAttributedString
            let labelSize: NSSize
        }

        let measured: [MeasuredSegment] = key.segments.map { seg in
            let attr = NSAttributedString(string: seg.label, attributes: [
                .font: labelFont,
                .foregroundColor: inkSolid
            ])
            if seg.showsVessel {
                let image = FillDrawing.template(seg.remaining)
                return MeasuredSegment(symbol: image, symbolSize: image.size, label: attr, labelSize: attr.size())
            }
            if let brand = seg.brand, let mark = menuBarMark(brand, logo: key.codexLogo) {
                return MeasuredSegment(symbol: mark, symbolSize: mark.size, label: attr, labelSize: attr.size())
            }
            let sym = NSImage(systemSymbolName: seg.symbolName, accessibilityDescription: nil)?
                .withSymbolConfiguration(symbolConfig)
            sym?.isTemplate = true
            let symSize = sym?.size ?? NSSize(width: 12, height: 12)
            return MeasuredSegment(symbol: sym, symbolSize: symSize, label: attr, labelSize: attr.size())
        }

        let leftPad: CGFloat = 4.5
        let rightPad: CGFloat = 5.0
        let iconGap: CGFloat = 4.5
        let dividerPadding: CGFloat = 6.5
        let dividerWidth: CGFloat = 1.0

        var contentWidth = leftPad + rightPad
        for (idx, seg) in measured.enumerated() {
            if idx > 0 {
                contentWidth += dividerPadding + dividerWidth + dividerPadding
            }
            contentWidth += seg.symbolSize.width + iconGap + ceil(seg.labelSize.width)
        }
        let maxCapsuleWidth: CGFloat
        switch measured.count {
        case 0, 1: maxCapsuleWidth = 172
        case 2: maxCapsuleWidth = 270
        case 3: maxCapsuleWidth = 368
        default: maxCapsuleWidth = 440
        }
        let width = max(58, min(maxCapsuleWidth, ceil(contentWidth)))
        let height: CGFloat = 21

        let scale: CGFloat = 2.0
        let pixelWidth = Int(width * scale)
        let pixelHeight = Int(height * scale)
        guard let rep = NSBitmapImageRep(
            bitmapDataPlanes: nil,
            pixelsWide: pixelWidth,
            pixelsHigh: pixelHeight,
            bitsPerSample: 8,
            samplesPerPixel: 4,
            hasAlpha: true,
            isPlanar: false,
            colorSpaceName: .deviceRGB,
            bytesPerRow: 0,
            bitsPerPixel: 0
        ) else {
            let blank = NSImage(size: NSSize(width: width, height: height))
            blank.isTemplate = true
            return blank
        }
        rep.size = NSSize(width: width, height: height)

        NSGraphicsContext.saveGraphicsState()
        if let ctx = NSGraphicsContext(bitmapImageRep: rep) {
            NSGraphicsContext.current = ctx
            ctx.shouldAntialias = true
            ctx.imageInterpolation = .high

            let rect = NSRect(x: 0, y: 0, width: width, height: height)
            // Let macOS's native NSStatusBarButton render the menu bar capsule highlight
            // so we never stack a second inner border/pill ("double capsule") over the system chrome.

            var cursorX = leftPad
            for (idx, seg) in measured.enumerated() {
                if idx > 0 {
                    // Crisp vertical divider separating concurrent tasks
                    cursorX += dividerPadding
                    let lineX = floor(cursorX) + 0.5
                    let lineHeight: CGFloat = 11.5
                    let lineY = (rect.height - lineHeight) / 2
                    let dividerPath = NSBezierPath()
                    dividerPath.move(to: NSPoint(x: lineX, y: lineY))
                    dividerPath.line(to: NSPoint(x: lineX, y: lineY + lineHeight))
                    dividerPath.lineWidth = dividerWidth
                    dividerPath.lineCapStyle = .round
                    NSColor.black.withAlphaComponent(0.45).setStroke()
                    dividerPath.stroke()
                    cursorX += dividerWidth + dividerPadding
                }

                if let sym = seg.symbol {
                    let symY = (rect.height - seg.symbolSize.height) / 2
                    sym.draw(
                        in: NSRect(x: cursorX, y: symY, width: seg.symbolSize.width, height: seg.symbolSize.height),
                        from: .zero,
                        operation: .sourceOver,
                        fraction: 1.0
                    )
                }
                cursorX += seg.symbolSize.width + iconGap

                let labelY = (rect.height - seg.labelSize.height) / 2 + 0.5
                seg.label.draw(at: NSPoint(x: cursorX, y: labelY))
                cursorX += ceil(seg.labelSize.width)
            }
        }
        NSGraphicsContext.restoreGraphicsState()

        if let cgImage = rep.cgImage {
            let image = NSImage(cgImage: cgImage, size: NSSize(width: width, height: height))
            image.isTemplate = true
            return image
        }
        let fallback = NSImage(size: NSSize(width: width, height: height))
        fallback.addRepresentation(rep)
        fallback.isTemplate = true
        return fallback
    }
}
#endif
