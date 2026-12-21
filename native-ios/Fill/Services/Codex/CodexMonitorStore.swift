#if os(macOS)
import AppKit
import Darwin
import Foundation
import Observation
import FillCore

@MainActor @Observable
final class CodexMonitorStore {
    let billing: UsageBudgetStore
    private var rawSnapshot: CodexMonitorSnapshot? {
        didSet {
            // Transient directory failures must not revive subscription polls on a proxy.
            if rawSnapshot != nil || reader == nil { billing.ingest(rawSnapshot) }
            reconcileBilling()
        }
    }
    var snapshot: CodexMonitorSnapshot? {
        billing.route == nil ? rawSnapshot : rawSnapshot?.withoutQuota()
    }
    private var wasUsingAPI = false

    private func reconcileBilling() {
        let usesAPI = billing.route != nil
        if usesAPI != wasUsingAPI {
            wasUsingAPI = usesAPI
            if usesAPI { stopAccountPolling() }
            else if !isConnecting { startAccountPolling() }
        }
        publishQuotaContext()
    }
    private(set) var directory: URL? { didSet { publishQuotaContext() } }
    private(set) var accountUsage = SharedUsageSummary() { didSet { onStatusChange?() } }

    func workspaceQuota(syncedUsage: SharedUsageSummary, now: Date) -> CodexWorkspaceQuota {
        guard billing.route == nil else { return CodexWorkspaceQuota(report: nil, accountUsage: .init(), now: now) }
        return CodexWorkspaceQuota(report: snapshot?.quota, accountUsage: accountUsage, syncedUsage: syncedUsage, now: now)
    }
    private static let missingFolderNotice = "未找到本机任务日志。已有日志时可点「选择目录」。"
    var defaultFolderMissing: Bool { connectionIssue == Self.missingFolderNotice && directory == nil }
    var issue: String? { connectionIssue ?? refreshIssue }
    var isExplicitlyDisconnected: Bool { defaults.bool(forKey: automaticDisabledKey) }
    var hasHealthyLog: Bool { directory != nil && issue == nil && !isConnecting }
    private var connectionIssue: String? { didSet { publishQuotaContext() } }
    private var refreshIssue: String? { didSet { publishQuotaContext() } }
    private(set) var isRefreshing = false
    private(set) var isConnecting = false { didSet { publishQuotaContext() } }
    private(set) var automaticallyConnected = false
    private(set) var speeds = [String: CodexSpeed]()
    @ObservationIgnored private var speedMonitor: CodexSpeedMonitor?
    @ObservationIgnored private var reader: CodexLogReader?

    func speed(for session: CodexSessionSnapshot, at now: Date) -> CodexSpeed? {
        guard let reading = speeds[session.id] else { return nil }
        if reading.origin == .preference,
           ![.running, .waitingForInput, .waitingForApproval].contains(session.phase(at: now)) { return nil }
        return reading
    }

    @ObservationIgnored private var scopedURL: URL?
    @ObservationIgnored private var ownsScope = false
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var watcher: FileSystemChangeWatcher?
    @ObservationIgnored private var pendingEventRefresh = false
    @ObservationIgnored private var accountPollTask: Task<Void, Never>?
    @ObservationIgnored private var accountFetchTask: Task<Void, Never>?
    @ObservationIgnored private var lastAccountAttempt: Date?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var restored = false
    @ObservationIgnored private var foreground = true
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let resolveBookmark: @Sendable (Data) async throws -> URL
    @ObservationIgnored private let discoverDirectory: @Sendable () async throws -> URL?
    @ObservationIgnored private let createBookmark: @Sendable (URL) throws -> Data
    @ObservationIgnored private let readAccountUsage: (@Sendable () async throws -> SharedUsageSummary)?
    private let bookmarkKey = "codex.monitor.readonly-folder.v1"
    private let automaticDisabledKey = "codex.monitor.automatic-disabled.v1"
    private enum ConnectionOrigin { case automatic, restored, selected }
    @ObservationIgnored var onQuotaContextChange: ((CodexQuotaSnapshot?, URL?, Bool) -> Void)?
    @ObservationIgnored var onStatusChange: (() -> Void)?

    private func publishQuotaContext() {
        // A replacement assigns directory and snapshot separately. Never publish the old
        // snapshot under the new source while that transaction is still in progress.
        onQuotaContextChange?(isConnecting ? nil : snapshot?.quota, directory, hasHealthyLog)
        onStatusChange?()
    }

    init(defaults: UserDefaults = .standard, resolver: (@Sendable (Data) async throws -> URL)? = nil,
         discovery: (@Sendable () async throws -> URL?)? = nil,
         bookmarkCreator: (@Sendable (URL) throws -> Data)? = nil,
         accountUsageReader: (@Sendable () async throws -> SharedUsageSummary)? = nil) {
        self.defaults = defaults
        billing = UsageBudgetStore(defaults: defaults, agentRoot: Self.userHomeDirectory()?
            .appendingPathComponent(FillStorage.bridge + "/codex-spend", isDirectory: true))
        readAccountUsage = accountUsageReader
        createBookmark = bookmarkCreator ?? { url in
            try url.bookmarkData(options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess], includingResourceValuesForKeys: nil, relativeTo: nil)
        }
        discoverDirectory = discovery ?? {
            await Task.detached(priority: .utility) {
                if let custom = ProcessInfo.processInfo.environment["FILL_CODEX_DIR"], !custom.isEmpty {
                    let url = URL(fileURLWithPath: custom, isDirectory: true)
                    let sessions = url.lastPathComponent == "sessions" ? url : url.appendingPathComponent("sessions", isDirectory: true)
                    var dir: ObjCBool = false
                    if FileManager.default.fileExists(atPath: sessions.path, isDirectory: &dir), dir.boolValue {
                        return url
                    }
                    return nil
                }
                // Foundation also redirects a named current user's home into the sandbox container.
                guard let home = CodexMonitorStore.userHomeDirectory() else { return nil }
                let root = home.appendingPathComponent(".codex", isDirectory: true)
                let sessions = root.appendingPathComponent("sessions", isDirectory: true)
                for url in [root, sessions] {
                    if (try? url.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == true { return nil }
                }
                var directory: ObjCBool = false
                guard FileManager.default.fileExists(atPath: sessions.path, isDirectory: &directory), directory.boolValue else { return nil }
                return root
            }.value
        }
        resolveBookmark = resolver ?? { data in
            try await Task.detached(priority: .utility) {
                var stale = false
                return try URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI], bookmarkDataIsStale: &stale)
            }.value
        }
        billing.onChange = { [weak self] in self?.reconcileBilling() }
    }

    nonisolated static func userHomeDirectory() -> URL? {
        var entry = passwd()
        var result: UnsafeMutablePointer<passwd>?
        var buffer = [CChar](repeating: 0, count: 16_384)
        return buffer.withUnsafeMutableBufferPointer { bytes in
            guard getpwuid_r(getuid(), &entry, bytes.baseAddress, bytes.count, &result) == 0,
                  result != nil, let path = entry.pw_dir else { return nil }
            return URL(fileURLWithPath: String(cString: path), isDirectory: true)
        }
    }

    @ObservationIgnored private var moduleActive = true

    /// Pause without invalidating user grants or classifying a pause as
    /// a user disconnect. The generation check invalidates in-flight reads.
    func setModuleActive(_ enabled: Bool) {
        guard moduleActive != enabled else { return }
        moduleActive = enabled
        if !enabled {
            restored = false
            clearConnection(removeBookmark: false)
            accountUsage = .init()
        }
    }

    func connectAutomatically() async {
        guard moduleActive else { return }
        restored = true
        defaults.set(false, forKey: automaticDisabledKey)
        clearConnection(removeBookmark: true)
        await discoverAndConnect(ticket: generation)
        startAccountPolling()
    }

    func restore() async {
        guard moduleActive else { return }
        guard !restored else { return }
        restored = true
        guard !defaults.bool(forKey: automaticDisabledKey) else { return }
        defer { startAccountPolling() }
        let ticket = generation
        guard let data = defaults.data(forKey: bookmarkKey) else {
            await discoverAndConnect(ticket: ticket)
            return
        }
        isConnecting = true
        do {
            let url = try await resolveBookmark(data)
            guard acceptsResult(ticket: ticket) else { return }
            await connect(to: url, origin: .restored)
        } catch {
            guard acceptsResult(ticket: ticket) else { return }
            // After a local re-sign, a scoped bookmark can fail even though the app
            // already has read-only access to this exact sessions directory.
            // Compare metadata only. Never open the path supplied by a failed bookmark.
            if let path = NSURL.resourceValues(forKeys: [.pathKey], fromBookmarkData: data)?[.pathKey] as? String,
               let detected = try? await discoverDirectory() {
                guard acceptsResult(ticket: ticket) else { return }
                let sessions = detected.lastPathComponent == "sessions" ? detected
                    : detected.appendingPathComponent("sessions", isDirectory: true)
                // macOS may store /private/var for a URL reported as /var.
                let saved = URL(fileURLWithPath: path, isDirectory: true).standardizedFileURL.path
                let matchesRoot = saved == detected.standardizedFileURL.path
                if matchesRoot || saved == sessions.standardizedFileURL.path {
                    await connect(to: matchesRoot ? detected : sessions, origin: .automatic)
                    return
                }
            }
            guard acceptsResult(ticket: ticket) else { return }
            isConnecting = false
            connectionIssue = "日志目录授权已失效，请重新选择 Codex 数据目录。"
        }
    }

    private func discoverAndConnect(ticket: Int) async {
        guard moduleActive else { return }
        isConnecting = true
        do {
            let url = try await discoverDirectory()
            guard acceptsResult(ticket: ticket) else { return }
            guard let url else {
                isConnecting = false
                connectionIssue = Self.missingFolderNotice
                return
            }
            await connect(to: url, origin: .automatic)
        } catch {
            guard acceptsResult(ticket: ticket) else { return }
            isConnecting = false
            connectionIssue = "自动检测暂不可用，请点击「选择目录」完成一次授权。\n\(error.localizedDescription)"
        }
    }

    private func acceptsResult(ticket: Int) -> Bool {
        guard ticket == generation else { return false }
        guard !Task.isCancelled else {
            isConnecting = false
            restored = false
            return false
        }
        return true
    }

    func chooseDirectory() {
        guard moduleActive else { return }
        let panel = NSOpenPanel()
        panel.title = "连接本机 Codex"
        panel.message = "选择 Codex 数据目录（通常为 ~/.codex）或其中的 sessions 文件夹。仅提取任务状态与用量，不需要 API Key。可按 ⌘⇧G 输入路径。"
        panel.prompt = "连接此目录"
        panel.canChooseDirectories = true; panel.canChooseFiles = false
        panel.allowsMultipleSelection = false; panel.showsHiddenFiles = true
        if let home = Self.userHomeDirectory() {
            panel.directoryURL = home.appendingPathComponent(".codex", isDirectory: true)
        }
        panel.begin { [weak self] result in
            guard result == .OK, let url = panel.url else { return }
            Task { @MainActor in await self?.connectSelectedDirectory(url) }
        }
    }

    func connectSelectedDirectory(_ url: URL) async { await connect(to: url, origin: .selected) }

    private func connect(to url: URL, origin: ConnectionOrigin) async {
        guard moduleActive else { return }
        // Keep the current reader, scope and bookmark until the replacement is fully ready.
        generation += 1
        let ticket = generation
        stopLogMonitoring()
        isRefreshing = false
        isConnecting = true
        stopAccountPolling()
        defer { startAccountPolling() }
        connectionIssue = nil
        let scoped = origin != .automatic && url.startAccessingSecurityScopedResource()
        let candidate = CodexLogReader(rootURL: url)
        do {
            let next = try await candidate.refresh()
            guard acceptsResult(ticket: ticket) else {
                if scoped { url.stopAccessingSecurityScopedResource() }
                if ticket == generation { startPolling() }
                return
            }
            let bookmark = origin == .selected ? try createBookmark(url) : nil
            guard acceptsResult(ticket: ticket) else {
                if scoped { url.stopAccessingSecurityScopedResource() }
                if ticket == generation { startPolling() }
                return
            }
            if ownsScope { scopedURL?.stopAccessingSecurityScopedResource() }
            if let bookmark { defaults.set(bookmark, forKey: bookmarkKey) }
            defaults.set(false, forKey: automaticDisabledKey)
            speeds = [:]
            speedMonitor = CodexSpeedMonitor(root: url)
            reader = candidate; directory = url; scopedURL = scoped ? url : nil; ownsScope = scoped
            automaticallyConnected = origin != .selected
            rawSnapshot = next; connectionIssue = nil; refreshIssue = nil; isConnecting = false
            startPolling()
        } catch {
            if scoped { url.stopAccessingSecurityScopedResource() }
            guard acceptsResult(ticket: ticket) else {
                if ticket == generation { startPolling() }
                return
            }
            isConnecting = false
            connectionIssue = directory != nil
                ? "新目录连接失败，仍使用原来的日志目录。\n\(error.localizedDescription)"
                : origin == .automatic
                ? "暂时读不到本机任务日志，可点「选择目录」授权。\n\(error.localizedDescription)"
                : "无法连接日志目录：\(error.localizedDescription)"
            startPolling()
        }
    }

    private func startPolling() {
        guard moduleActive else { return }
        guard reader != nil else { return }
        if watcher == nil {
            watcher = FileSystemChangeWatcher(debounceInterval: 0.12) { [weak self] in
                Task { @MainActor [weak self] in
                    self?.handleFileSystemEvent()
                }
            }
        }
        Task { await updateWatchTargets() }
        guard pollTask == nil else { return }
        // Event-driven kqueue handles immediate (<200ms) refreshes; fallback heartbeat handles quiet timeout transitions.
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let hasActive = self.snapshot?.sessions.contains {
                    [.running, .waitingForApproval, .waitingForInput].contains($0.phase(at: Date()))
                } == true
                let interval: Double = hasActive ? 8.0 : 15.0
                do { try await Task.sleep(for: .seconds(interval)) }
                catch { return }
                await self.refresh()
            }
        }
    }

    private func stopLogMonitoring() {
        pollTask?.cancel(); pollTask = nil
        watcher?.stop(); watcher = nil
        pendingEventRefresh = false
    }

    private func handleFileSystemEvent() {
        if isRefreshing {
            pendingEventRefresh = true
            return
        }
        Task { await refresh() }
    }

    private func updateWatchTargets() async {
        guard let reader, let watcher else { return }
        let ticket = generation
        let targets = await reader.watchTargets()
        guard ticket == generation, reader === self.reader, watcher === self.watcher else { return }
        watcher.updatePaths(targets)
        guard let speedMonitor, let current = rawSnapshot else { return }
        let latest = await speedMonitor.readings(for: current, targets: targets)
        guard ticket == generation, reader === self.reader, watcher === self.watcher,
              current.scannedAt == rawSnapshot?.scannedAt else { return }
        if speeds != latest { speeds = latest; onStatusChange?() }
    }

    func refresh() async {
        guard moduleActive else { return }
        guard let reader else { return }
        if isRefreshing {
            pendingEventRefresh = true
            return
        }
        let ticket = generation
        isRefreshing = true
        pendingEventRefresh = false
        do {
            let next = try await reader.refresh()
            guard ticket == generation else { return }
            rawSnapshot = next
            if refreshIssue != nil { refreshIssue = nil }
            isRefreshing = false
            await updateWatchTargets()
        } catch {
            guard ticket == generation else { return }
            speeds = [:]
            if snapshot != nil { rawSnapshot = nil }
            isRefreshing = false
            if !(error is CancellationError) {
                let issue = "读取暂停，请检查目录授权或重新连接。\n\(error.localizedDescription)"
                if refreshIssue != issue { refreshIssue = issue }
            }
        }
        if pendingEventRefresh, ticket == generation {
            pendingEventRefresh = false
            await refresh()
        }
    }

    func setForeground(_ value: Bool) {
        guard moduleActive else { return }
        let wasBackground = !foreground
        foreground = value
        if wasBackground && value && reader != nil {
            Task { await refresh() }
        }
    }

    private var canReadAccountUsage: Bool {
        guard billing.route == nil, !isExplicitlyDisconnected, !isConnecting else { return false }
        guard let directory else { return defaults.data(forKey: bookmarkKey) == nil }
        guard let home = Self.userHomeDirectory() else { return false }
        let root = home.appendingPathComponent(".codex", isDirectory: true)
        let path = directory.standardizedFileURL.path
        return path == root.path || path == root.appendingPathComponent("sessions").path
    }

    private func startAccountPolling() {
        guard moduleActive else { return }
        guard readAccountUsage != nil, canReadAccountUsage, accountPollTask == nil else { return }
        accountPollTask = Task { [weak self] in
            while !Task.isCancelled {
                await self?.refreshAccountQuota()
                guard self != nil else { return }
                do { try await Task.sleep(for: .seconds(60)) }
                catch { return }
            }
        }
    }

    func refreshAccountQuota(force: Bool = false) async {
        guard moduleActive else { return }
        guard let readAccountUsage, canReadAccountUsage else { return }
        if let accountFetchTask {
            await accountFetchTask.value
            return
        }
        let now = Date()
        guard force || lastAccountAttempt.map({ abs(now.timeIntervalSince($0)) >= 60 }) != false else { return }
        lastAccountAttempt = now
        let ticket = generation
        let task = Task { [weak self] in
            let usage = try? await readAccountUsage()
            guard let self, self.generation == ticket, self.billing.route == nil, !Task.isCancelled else { return }
            self.accountFetchTask = nil
            guard let usage else { return }
            let receivedAt = Date()
            let codex = usage.codex.flatMap { $0.observedAt <= receivedAt ? $0 : nil }
            let weekly = usage.codexWeekly.flatMap { $0.observedAt <= receivedAt ? $0 : nil }
            let next = self.accountUsage.merging(.init(codex: codex, codexWeekly: weekly), now: receivedAt)
            if next != self.accountUsage { self.accountUsage = next }
        }
        accountFetchTask = task
        await task.value
    }

    private func stopAccountPolling() {
        accountPollTask?.cancel(); accountPollTask = nil
        accountFetchTask?.cancel(); accountFetchTask = nil
        lastAccountAttempt = nil
        accountUsage = .init()
    }

    func invalidateAccountUsage() {
        stopAccountPolling()
        startAccountPolling()
    }

    func disconnect() {
        defaults.set(true, forKey: automaticDisabledKey)
        clearConnection(removeBookmark: true)
    }

    private func clearConnection(removeBookmark: Bool) {
        generation += 1
        stopLogMonitoring()
        stopAccountPolling()
        speedMonitor = nil; speeds = [:]
        reader = nil; rawSnapshot = nil; directory = nil; connectionIssue = nil; refreshIssue = nil
        isRefreshing = false; isConnecting = false; automaticallyConnected = false
        if ownsScope { scopedURL?.stopAccessingSecurityScopedResource() }
        scopedURL = nil; ownsScope = false
        if removeBookmark { defaults.removeObject(forKey: bookmarkKey) }
    }

    deinit {
        pollTask?.cancel(); watcher?.stop(); accountPollTask?.cancel(); accountFetchTask?.cancel()
        if ownsScope { scopedURL?.stopAccessingSecurityScopedResource() }
    }
}
#endif
