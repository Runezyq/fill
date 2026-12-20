#if os(macOS)
import AppKit
import Foundation
import Observation
import TokenfieldCore

/// Shared event-driven directory monitor engine introduced in 2.0 Beta.
/// Consolidates security-scoped bookmark resolution, automatic discovery, kqueue file watching,
/// coalesced re-entrant refresh, and low-frequency fallback heartbeats for all local agent adapters.
@MainActor @Observable
final class LocalDirectoryMonitorEngine<Snapshot: Sendable, Reader: AnyObject & Sendable> {
    struct Configuration {
        let bookmarkKey: String
        let automaticDisabledKey: String
        let panelTitle: String
        let panelMessage: String
        let defaultRelativePath: String
        let staleBookmarkMessage: String
        let automaticFailureMessage: String?
        let manualFailurePrefix: String
        let replacementFailurePrefix: String
        let refreshIssuePrefix: String
        let idleHeartbeatSeconds: Double
        let makeReader: @Sendable (URL) -> Reader
        let refreshReader: @Sendable (Reader) async throws -> Snapshot
        let watchTargets: @Sendable (Reader) async -> [URL]
        let hasActiveSession: (Snapshot, Date) -> Bool
    }

    private(set) var snapshot: Snapshot? { didSet { onStatusChange?() } }
    private(set) var directory: URL? { didSet { onStatusChange?() } }
    private var connectionIssue: String? { didSet { onStatusChange?() } }
    private var refreshIssue: String? { didSet { onStatusChange?() } }
    var issue: String? { connectionIssue ?? refreshIssue }
    var isExplicitlyDisconnected: Bool { defaults.bool(forKey: config.automaticDisabledKey) }
    var hasHealthyLog: Bool { directory != nil && issue == nil && !isConnecting }
    private(set) var isRefreshing = false
    private(set) var isConnecting = false { didSet { onStatusChange?() } }
    private(set) var automaticallyConnected = false

    @ObservationIgnored private var reader: Reader?
    @ObservationIgnored private var scopedURL: URL?
    @ObservationIgnored private var ownsScope = false
    @ObservationIgnored private var pollTask: Task<Void, Never>?
    @ObservationIgnored private var watcher: FileSystemChangeWatcher?
    @ObservationIgnored private var pendingEventRefresh = false
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var restored = false
    @ObservationIgnored private var foreground = true
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let config: Configuration
    @ObservationIgnored private let discoverDirectory: @Sendable () async throws -> URL?
    @ObservationIgnored private let resolveBookmark: @Sendable (Data) async throws -> URL
    @ObservationIgnored private let createBookmark: @Sendable (URL) throws -> Data
    private enum ConnectionOrigin { case automatic, restored, selected }

    @ObservationIgnored var onStatusChange: (() -> Void)?

    init(
        config: Configuration,
        defaults: UserDefaults = .standard,
        resolver: (@Sendable (Data) async throws -> URL)? = nil,
        discovery: @escaping @Sendable () async throws -> URL?,
        bookmarkCreator: (@Sendable (URL) throws -> Data)? = nil
    ) {
        self.config = config
        self.defaults = defaults
        self.discoverDirectory = discovery
        self.createBookmark = bookmarkCreator ?? { url in
            try url.bookmarkData(
                options: [.withSecurityScope, .securityScopeAllowOnlyReadAccess],
                includingResourceValuesForKeys: nil,
                relativeTo: nil
            )
        }
        self.resolveBookmark = resolver ?? { data in
            try await Task.detached(priority: .utility) {
                var stale = false
                return try URL(resolvingBookmarkData: data, options: [.withSecurityScope, .withoutUI], bookmarkDataIsStale: &stale)
            }.value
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
        }
    }

    func connectAutomatically() async {
        guard moduleActive else { return }
        restored = true
        defaults.set(false, forKey: config.automaticDisabledKey)
        clearConnection(removeBookmark: true)
        await discoverAndConnect(ticket: generation)
    }

    func restore() async {
        guard moduleActive else { return }
        guard !restored else { return }
        restored = true
        guard !defaults.bool(forKey: config.automaticDisabledKey) else { return }
        let ticket = generation
        guard let data = defaults.data(forKey: config.bookmarkKey) else {
            await discoverAndConnect(ticket: ticket)
            return
        }
        isConnecting = true
        do {
            let url = try await resolveBookmark(data)
            guard acceptsResult(ticket: ticket) else { return }
            await connect(to: url, origin: .restored)
            guard !Task.isCancelled else { return }
            if directory == nil {
                let savedIssue = connectionIssue
                await discoverAndConnect(ticket: generation)
                guard !Task.isCancelled else { return }
                if directory == nil {
                    isConnecting = false
                    connectionIssue = savedIssue ?? config.staleBookmarkMessage
                }
            }
        } catch {
            guard acceptsResult(ticket: ticket) else { return }
            await discoverAndConnect(ticket: generation)
            guard !Task.isCancelled else { return }
            if directory == nil {
                isConnecting = false
                connectionIssue = config.staleBookmarkMessage
            }
        }
    }

    func chooseDirectory() {
        guard moduleActive else { return }
        let panel = NSOpenPanel()
        panel.title = config.panelTitle
        panel.message = config.panelMessage
        panel.prompt = AppLocalization.tr("连接此目录")
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.showsHiddenFiles = true
        if let home = CodexMonitorStore.userHomeDirectory() {
            panel.directoryURL = home.appendingPathComponent(config.defaultRelativePath, isDirectory: true)
        }
        panel.begin { [weak self] result in
            guard result == .OK, let url = panel.url else { return }
            Task { @MainActor in await self?.connectSelectedDirectory(url) }
        }
    }

    func connectSelectedDirectory(_ url: URL) async {
        await connect(to: url, origin: .selected)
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
            let next = try await config.refreshReader(reader)
            guard ticket == generation else { return }
            snapshot = next
            if refreshIssue != nil { refreshIssue = nil }
            isRefreshing = false
            await updateWatchTargets()
        } catch {
            guard ticket == generation else { return }
            if snapshot != nil { snapshot = nil }
            isRefreshing = false
            if !(error is CancellationError) {
                let issue = "\(config.refreshIssuePrefix)\n\(error.localizedDescription)"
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

    func disconnect() {
        defaults.set(true, forKey: config.automaticDisabledKey)
        clearConnection(removeBookmark: true)
    }

    private func discoverAndConnect(ticket: Int) async {
        guard moduleActive else { return }
        isConnecting = true
        do {
            let url = try await discoverDirectory()
            guard acceptsResult(ticket: ticket) else { return }
            guard let url else {
                isConnecting = false
                connectionIssue = nil
                return
            }
            await connect(to: url, origin: .automatic)
        } catch {
            guard acceptsResult(ticket: ticket) else { return }
            isConnecting = false
            connectionIssue = config.automaticFailureMessage.map { "\($0)\n\(error.localizedDescription)" }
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

    private func connect(to url: URL, origin: ConnectionOrigin) async {
        guard moduleActive else { return }
        generation += 1
        let ticket = generation
        stopMonitoring()
        isRefreshing = false
        isConnecting = true
        connectionIssue = nil

        let scoped = origin != .automatic && url.startAccessingSecurityScopedResource()
        let candidate = config.makeReader(url)
        do {
            let next = try await config.refreshReader(candidate)
            guard acceptsResult(ticket: ticket) else {
                if scoped { url.stopAccessingSecurityScopedResource() }
                if ticket == generation { startMonitoring() }
                return
            }
            let bookmark = origin == .selected ? try createBookmark(url) : nil
            guard acceptsResult(ticket: ticket) else {
                if scoped { url.stopAccessingSecurityScopedResource() }
                if ticket == generation { startMonitoring() }
                return
            }
            if ownsScope { scopedURL?.stopAccessingSecurityScopedResource() }
            if let bookmark {
                defaults.set(bookmark, forKey: config.bookmarkKey)
            } else if origin == .automatic {
                defaults.removeObject(forKey: config.bookmarkKey)
            }
            defaults.set(false, forKey: config.automaticDisabledKey)
            reader = candidate
            directory = url
            scopedURL = scoped ? url : nil
            ownsScope = scoped
            automaticallyConnected = origin != .selected
            snapshot = next
            connectionIssue = nil
            refreshIssue = nil
            isConnecting = false
            startMonitoring()
        } catch {
            if scoped { url.stopAccessingSecurityScopedResource() }
            guard acceptsResult(ticket: ticket) else {
                if ticket == generation { startMonitoring() }
                return
            }
            isConnecting = false
            connectionIssue = directory != nil
                ? "\(config.replacementFailurePrefix)\n\(error.localizedDescription)"
                : origin == .automatic
                ? config.automaticFailureMessage
                : "\(config.manualFailurePrefix)\(error.localizedDescription)"
            startMonitoring()
        }
    }

    private func startMonitoring() {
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
        let idleDelay = config.idleHeartbeatSeconds
        pollTask = Task { [weak self] in
            while !Task.isCancelled {
                guard let self else { return }
                let hasActive = self.snapshot.map { self.config.hasActiveSession($0, Date()) } == true
                let delay: Double = hasActive ? 8.0 : idleDelay
                do { try await Task.sleep(for: .seconds(delay)) }
                catch { return }
                await self.refresh()
            }
        }
    }

    private func stopMonitoring() {
        pollTask?.cancel()
        pollTask = nil
        watcher?.stop()
        watcher = nil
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
        let targets = await config.watchTargets(reader)
        watcher.updatePaths(targets)
    }

    private func clearConnection(removeBookmark: Bool) {
        generation += 1
        stopMonitoring()
        reader = nil
        snapshot = nil
        directory = nil
        connectionIssue = nil
        refreshIssue = nil
        isRefreshing = false
        isConnecting = false
        automaticallyConnected = false
        if ownsScope { scopedURL?.stopAccessingSecurityScopedResource() }
        scopedURL = nil
        ownsScope = false
        if removeBookmark { defaults.removeObject(forKey: config.bookmarkKey) }
    }

    deinit {
        pollTask?.cancel()
        watcher?.stop()
        if ownsScope { scopedURL?.stopAccessingSecurityScopedResource() }
    }
}
#endif
