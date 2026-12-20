#if os(macOS) && TOKENFIELD_MAC_LIVE_ACTIVITY
import ActivityKit
import AppKit
import OSLog
import TokenfieldCore

@available(macOS 27.3, *)
@MainActor
final class CodexLiveActivityController {
    typealias State = CodexActivityAttributes.ContentState
    private typealias Handle = Activity<CodexActivityAttributes>

    private let publishActive: (Bool) -> Void
    private let publishStatus: (Bool, Bool, String) -> Void
    private let authorization = ActivityAuthorizationInfo()
    private let logger = Logger(subsystem: Bundle.main.bundleIdentifier ?? "Tokenfield", category: "CodexLiveActivity")

    private var mode: DynamicIslandPreferences.Mode = .menuBarCapsule
    private var latestProgress: DevLiveProgressSnapshot?
    private var connectedSourcesLabel = "Antigravity · Codex"
    private var desired: State?
    private var batch = 0
    private var blockedBatch: Int?
    private var attempted = false
    private var stopping = false
    private var dirty = false
    private var wasTaskActive = false
    private var inCompletionFlash = false
    private var isPreviewing = false
    private var sweptOrphans = false

    private var current: (handle: Handle, batch: Int)?
    private var lastSent: (state: State, time: ContinuousClock.Instant)?
    private var worker: Task<Void, Never>?
    private var statusUpdates: Task<Void, Never>?
    private var authorizationUpdates: Task<Void, Never>?
    private var flashTask: Task<Void, Never>?
    private var previewTask: Task<Void, Never>?

    init(
        publishActive: @escaping (Bool) -> Void,
        publishStatus: @escaping (Bool, Bool, String) -> Void = { _, _, _ in }
    ) {
        self.publishActive = publishActive
        self.publishStatus = publishStatus
        authorizationUpdates = Task { [weak self, authorization] in
            for await _ in authorization.activityEnablementUpdates {
                guard let self, !Task.isCancelled else { return }
                self.attempted = false
                self.emitStatus()
                if !authorization.areActivitiesEnabled { self.publishActive(false) }
                self.schedule()
            }
        }
        emitStatus()
        schedule()
    }

    func setMode(_ nextMode: DynamicIslandPreferences.Mode) {
        guard mode != nextMode else { return }
        mode = nextMode
        blockedBatch = nil
        attempted = false
        recomputeDesired()
        schedule()
    }

    func update(progress: DevLiveProgressSnapshot, connectedSources: String) {
        guard !stopping else { return }
        let nowActive = progress.isActive
        let previousSource = latestProgress?.sourceHeadline ?? connectedSources
        let hadBuiltInActivity = latestProgress?.activeSources.contains { !$0.isThirdParty } ?? false
        latestProgress = progress
        connectedSourcesLabel = connectedSources

        if !wasTaskActive && nowActive {
            batch += 1
            blockedBatch = nil
            attempted = false
            inCompletionFlash = false
            flashTask?.cancel()
        } else if wasTaskActive && !nowActive {
            batch += 1
            attempted = false
            if mode == .systemLiveActivity, current != nil, !isPreviewing, hadBuiltInActivity {
                startCompletionFlash(sourceLabel: previousSource)
            }
        }
        wasTaskActive = nowActive

        if !isPreviewing && !inCompletionFlash {
            recomputeDesired()
            schedule()
        }
    }

    /// Triggered explicitly by the user while Fill is foreground (e.g. clicking "激活 / 预览原生灵动岛").
    func triggerPreview() {
        guard !stopping else { return }
        if mode != .systemLiveActivity {
            return
        }
        previewTask?.cancel()
        flashTask?.cancel()
        inCompletionFlash = false
        blockedBatch = nil
        attempted = false
        isPreviewing = true
        NSApp.activate(ignoringOtherApps: true)

        desired = State(
            phase: .running,
            taskCount: 1,
            sourceLabel: "Antigravity",
            stepLabel: "修改文件"
        )
        schedule()

        previewTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(3.0)) } catch { return }
            guard let self, !Task.isCancelled else { return }
            self.desired = State.completed(sourceLabel: "Antigravity")
            self.schedule()

            do { try await Task.sleep(for: .seconds(1.8)) } catch { return }
            guard !Task.isCancelled else { return }
            self.isPreviewing = false
            self.recomputeDesired()
            self.schedule()
        }
    }

    func didBecomeActive() {
        guard !stopping else { return }
        attempted = false
        recomputeDesired()
        schedule()
    }

    func finish() async {
        stopping = true
        previewTask?.cancel()
        flashTask?.cancel()
        desired = nil
        publishActive(false)
        authorizationUpdates?.cancel()
        schedule()
        await worker?.value
    }

    private func startCompletionFlash(sourceLabel: String) {
        flashTask?.cancel()
        inCompletionFlash = true
        desired = State.completed(sourceLabel: sourceLabel)
        schedule()
        flashTask = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(2.4)) } catch { return }
            guard let self, !Task.isCancelled else { return }
            self.inCompletionFlash = false
            self.recomputeDesired()
            self.schedule()
        }
    }

    private func recomputeDesired() {
        guard !stopping else { desired = nil; return }
        switch mode {
        case .systemLiveActivity:
            if let active = latestProgress.flatMap(State.active(from:)) {
                desired = active
            } else {
                desired = State.standby(connectedSources: connectedSourcesLabel)
            }
        case .menuBarCapsule, .menuBarOnTask, .disabled:
            desired = nil
        }
    }

    private func schedule() {
        dirty = true
        guard worker == nil else { return }
        worker = Task { [weak self] in
            await self?.reconcile()
        }
    }

    private func reconcile() async {
        if !sweptOrphans {
            sweptOrphans = true
            for orphan in Handle.activities where orphan.id != current?.handle.id {
                await orphan.end(nil, dismissalPolicy: .immediate)
            }
        }
        while dirty {
            dirty = false
            await reconcileOnce()
        }
        worker = nil
    }

    private func reconcileOnce() async {
        let enabled = authorization.areActivitiesEnabled
        if let current {
            let status = current.handle.activityState
            if [.ended, .dismissed].contains(status) {
                blockedBatch = current.batch
            }
            let shouldEnd = blockedBatch == current.batch
                || !enabled
                || desired == nil
                || stopping
            if shouldEnd {
                let ending = current.handle
                statusUpdates?.cancel()
                statusUpdates = nil
                self.current = nil
                lastSent = nil
                publishActive(false)
                emitStatus()
                await ending.end(nil, dismissalPolicy: .immediate)
            }
        }

        guard !stopping, let state = desired else {
            emitStatus()
            return
        }
        guard enabled else {
            emitStatus(note: "系统未允许实时活动，请在系统设置中开启")
            return
        }
        guard blockedBatch != batch else {
            emitStatus(note: "已手动关闭，点击按钮可重新激活")
            return
        }

        let now = ContinuousClock.now
        if let current {
            let activity = current.handle
            if lastSent?.state != state || lastSent.map({ $0.time.duration(to: now) >= .seconds(55) }) != false {
                lastSent = (state, now)
                await activity.update(content(for: state))
            }
            emitStatus()
        } else if NSApp.isActive, !attempted {
            attempted = true
            do {
                let activity = try Handle.request(
                    attributes: CodexActivityAttributes(),
                    content: content(for: state),
                    pushType: nil,
                    style: .standard
                )
                current = (activity, batch)
                lastSent = (state, now)
                let isActive = activity.activityState == .active
                logger.notice("Live Activity started id=\(activity.id, privacy: .public) state=\(String(describing: activity.activityState), privacy: .public)")
                publishActive(isActive)
                emitStatus()
                observe(activity, batch: batch)
            } catch {
                let nsError = error as NSError
                logger.notice("Live Activity request failed: domain=\(nsError.domain, privacy: .public) code=\(nsError.code, privacy: .public) desc=\(nsError.localizedDescription, privacy: .public)")
                emitStatus(note: "系统请求失败（\(nsError.code)：\(nsError.localizedDescription)）")
            }
        } else if !NSApp.isActive {
            emitStatus(note: "切回 盏 · Fill 前台一次即可激活原生灵动岛")
        }
    }

    private func observe(_ activity: Handle, batch: Int) {
        statusUpdates = Task { [weak self] in
            for await status in activity.activityStateUpdates {
                guard let self, !Task.isCancelled, self.current?.handle.id == activity.id else { return }
                if status == .ended || status == .dismissed {
                    self.blockedBatch = batch
                }
                let active = status == .active && self.desired != nil
                    && self.authorization.areActivitiesEnabled && !self.stopping
                self.publishActive(active)
                self.emitStatus()
                if status == .active || status == .stale { continue }
                self.schedule()
            }
        }
    }

    private func emitStatus(note: String? = nil) {
        guard mode == .systemLiveActivity else { return }
        let enabled = authorization.areActivitiesEnabled
        let active = current?.handle.activityState == .active && enabled && !stopping
        let message: String
        if let note {
            message = note
        } else if mode == .disabled {
            message = "已关闭系统原生灵动岛"
        } else if !enabled {
            message = "请在「系统设置」允许 盏 · Fill 使用实时活动"
        } else if active {
            if let state = desired {
                message = "原生灵动岛已激活（菜单栏系统区）· \(state.sourceLabel) · \(state.stepLabel)"
            } else {
                message = "原生灵动岛已激活（显示在菜单栏系统区）"
            }
        } else {
            message = "点击右侧按钮即可在菜单栏系统区激活原生灵动岛"
        }
        publishStatus(active, enabled, message)
    }

    private func content(for state: State) -> ActivityContent<State> {
        let stale: Date? = state.phase == .standby ? nil : Date().addingTimeInterval(240)
        return ActivityContent(state: state, staleDate: stale)
    }
}
#endif
