import Foundation
import Observation
import TokenfieldCore

@MainActor @Observable
final class FolderSyncService {
    private struct Connection: Codable {
        let bookmark: Data
        let name: String
    }

    private static let preference = "tokenfield-folder-sync-v1"
    private let defaults: UserDefaults
    private var connection: Connection?
    private(set) var detail = "在两台设备上选择 iCloud Drive 中同一个私有文件夹。"
    private(set) var lastSynced: Date?
    private(set) var peerCount: Int?
    private(set) var isSyncing = false
    private(set) var sharedUsage = SharedUsageSummary()
    private var localUsage = SharedUsageSummary()
    private var remoteUsage = SharedUsageSummary()
    private var usingCodexAPI = false

    func setUsingCodexAPI(_ active: Bool) {
        guard usingCodexAPI != active else { return }
        usingCodexAPI = active
        lastUsageCheck = nil
        if active {
            localUsage = localUsage.withoutCodexQuota
            sharedUsage = localUsage.merging(remoteUsage)
        }
        if isSyncing { requested = true }
    }
    @ObservationIgnored private var lastUsageCheck: Date?
    @ObservationIgnored private weak var store: AppStore?
    @ObservationIgnored private var poll: Task<Void, Never>?
    @ObservationIgnored private var requested = false
    @ObservationIgnored private var generation = 0

    var folderName: String? { connection?.name }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let saved = defaults.data(forKey: Self.preference) {
            connection = try? JSONDecoder().decode(Connection.self, from: saved)
            if connection != nil { detail = "等待检查同步文件夹。" }
        }
    }

    func start(store: AppStore) async {
        self.store = store
        if poll == nil {
            poll = Task { [weak self] in
                while !Task.isCancelled {
                    do { try await Task.sleep(for: .seconds(30)) } catch { return }
                    guard let self, let store = self.store else { return }
                    if self.connection != nil { await self.sync(store: store) }
                }
            }
        }
        await sync(store: store)
    }

    func connect(_ url: URL, store: AppStore) async {
        guard !isSyncing else { return }
        guard store.canSynchronize, store.cloudAccountID == nil else {
            detail = "本机账本暂不能连接文件夹。请先检查账本或保留原 CloudKit 账号的备份。"
            return
        }
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        do {
            guard try url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory == true else { throw FolderSyncIssue.inaccessible }
            let scoped = try url.bookmarkData(options: Self.bookmarkOptions)
            guard let writer = UUID(uuidString: store.syncDeviceID) else { throw FolderSyncIssue.inaccessible }
            // Check the new location before discarding any existing connection.
            isSyncing = true
            defer { isSyncing = false }
            _ = try await Task.detached(priority: .utility) {
                try Self.access(scoped) { try FolderSyncExchange(folder: $0, writer: writer).read() }
            }.value
            let next = Connection(bookmark: scoped, name: url.lastPathComponent)
            defaults.set(try JSONEncoder().encode(next), forKey: Self.preference)
            connection = next
            generation += 1
            lastSynced = nil
            peerCount = nil
            remoteUsage = SharedUsageSummary()
            sharedUsage = localUsage
        } catch {
            detail = (error as? FolderSyncIssue)?.errorDescription ?? "无法连接同步文件夹。请重新选择。"
            return
        }
        await sync(store: store)
    }

    func disconnect() {
        generation += 1
        connection = nil
        defaults.removeObject(forKey: Self.preference)
        lastSynced = nil
        peerCount = nil
        remoteUsage = SharedUsageSummary()
        sharedUsage = localUsage
        detail = "已断开文件夹同步。两端的本机账本和文件夹中的同步文件均已保留。"
    }

    func sync(store: AppStore) async {
        guard connection != nil, store.canSynchronize, store.cloudAccountID == nil else { return }
        guard !isSyncing else { requested = true; return }
        isSyncing = true
        defer { isSyncing = false }
        repeat {
            requested = false
            let epoch = generation
            guard let connection, let writer = UUID(uuidString: store.syncDeviceID) else { return }
            do {
                let bookmark = connection.bookmark
                let remote = try await Task.detached(priority: .utility) {
                    try Self.access(bookmark) { try FolderSyncExchange(folder: $0, writer: writer).read() }
                }.value
                guard generation == epoch, store.canSynchronize, store.cloudAccountID == nil else { return }
                guard try await store.mergeFolderOperations(remote.operations, isConnected: { generation == epoch }) else { return }
                remoteUsage = remote.usage
                let mergedUsage = localUsage.merging(remote.usage)
                if mergedUsage != sharedUsage { sharedUsage = mergedUsage }
                await refreshLocalUsage()
                guard generation == epoch, store.canSynchronize, store.cloudAccountID == nil else { return }
                let revision = store.revision
                let operations = store.syncOperations
                let usage = localUsage
                try await Task.detached(priority: .utility) {
                    try Self.access(bookmark) { try FolderSyncExchange(folder: $0, writer: writer).publish(operations, usage: usage) }
                }.value
                guard generation == epoch else { return }
                peerCount = remote.peerCount
                lastSynced = Date()
                detail = remote.peerCount == 0 ? "本机数据已写入所选文件夹，等待另一台设备连接。" : "已合并文件夹中可用的数据，并写入本机变更。"
                requested = requested || revision != store.revision
            } catch {
                guard generation == epoch else { return }
                detail = (error as? LocalizedError)?.errorDescription ?? "暂时无法同步。请检查文件夹和网络，本机数据已保留。"
                requested = false
            }
        } while requested && !Task.isCancelled
    }

    func refreshLocalUsage(force: Bool = false) async {
        #if os(macOS)
        guard force || lastUsageCheck.map({ Date().timeIntervalSince($0) >= 30 }) != false else { return }
        lastUsageCheck = Date()
        guard let policy = try? await DispatchReader().usage() else { return }
        let incoming = policy.sharedSummary
        localUsage = localUsage.merging(usingCodexAPI ? incoming.withoutCodexQuota : incoming)
        let mergedUsage = sharedUsage.merging(localUsage)
        if mergedUsage != sharedUsage { sharedUsage = mergedUsage }
        #endif
    }

    func publishInsights(
        budget: SharedUsageSummary.BudgetSummary?,
        heatmap: SharedUsageSummary.HeatmapSnapshot?,
        team: SharedUsageSummary.TeamSummary? = nil
    ) {
        let update = SharedUsageSummary(budget: budget, heatmap: heatmap, team: team)
        localUsage = localUsage.merging(update)
        sharedUsage = sharedUsage.merging(localUsage)
    }

    nonisolated private static var bookmarkOptions: URL.BookmarkCreationOptions {
        #if os(macOS)
        [.withSecurityScope]
        #else
        [.minimalBookmark]
        #endif
    }

    nonisolated private static func access<Value>(_ bookmark: Data, _ body: (URL) throws -> Value) throws -> Value {
        var stale = false
        #if os(macOS)
        let options: URL.BookmarkResolutionOptions = [.withSecurityScope, .withoutUI]
        #else
        let options: URL.BookmarkResolutionOptions = [.withoutUI]
        #endif
        let url = try URL(resolvingBookmarkData: bookmark, options: options, bookmarkDataIsStale: &stale)
        guard !stale else { throw FolderSyncIssue.inaccessible }
        let granted = url.startAccessingSecurityScopedResource()
        defer { if granted { url.stopAccessingSecurityScopedResource() } }
        return try body(url)
    }
}
