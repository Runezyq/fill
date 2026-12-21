import Foundation
import Observation
import FillCore

struct BackupRestorePreview: Identifiable, Equatable, Sendable {
    let id: UUID
    let candidate: BackupRestoreCandidate
    let sourceName: String
    let baselineRevision: Int
    let baselineReadable: Bool
    let currentCounts: BackupCounts?
    let difference: BackupDifference?
    let review: LedgerRestoreReview
}

enum BackupRestoreIssue: Error, LocalizedError {
    case dataChanged, previewChanged, unreadable, wrongStore
    var errorDescription: String? {
        switch self {
        case .dataChanged: return "当前数据已更新，请刷新预览后再恢复；刚完成的保护备份仍会保留。"
        case .previewChanged: return "预览已改变，请先关闭当前预览，再重新选择要恢复的备份。"
        case .unreadable: return "当前数据无法读取，不能生成有效备份。你仍可导入已有备份来恢复。"
        case .wrongStore: return "备份来源已改变，请重新打开备份中心。"
        }
    }
}

/// Owns automatic capture and explicit restore intent across all app windows.
/// Storage/parsing are asynchronous; the existing ledger's final commit is not.
@MainActor @Observable
final class BackupCenterStore {
    private(set) var entries: [BackupArchiveEntry] = []
    private(set) var protectedOriginals: [BackupProtectedOriginal] = []
    private(set) var unreadableCount = 0
    private(set) var isLoaded = false
    private(set) var isLoading = false
    private(set) var automaticEnabled: Bool
    private(set) var statusText = "正在检查本机备份…"
    private(set) var lastIssue: String?
    private(set) var restorePreview: BackupRestorePreview?
    private(set) var lastRestoreRevision: Int?
    private var pendingUserOperations = 0
    var isBusy: Bool { pendingUserOperations > 0 }
    var latestAutomatic: BackupArchiveEntry? { entries.first { $0.reason == .automatic } }
    @ObservationIgnored private let repository: any BackupArchiving
    @ObservationIgnored private let preferences: UserDefaults
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private weak var owner: AppStore?
    @ObservationIgnored private var started = false
    @ObservationIgnored private var work: Task<Bool, Never>?
    private let automaticKey = "backup-center.automatic.v1"

    init(repository: any BackupArchiving, preferences: UserDefaults = .standard, now: @escaping () -> Date = { Date() }) {
        self.repository = repository; self.preferences = preferences; self.now = now
        automaticEnabled = preferences.object(forKey: automaticKey) as? Bool ?? true
    }

    func start(store: AppStore) async {
        guard attach(store), !started else { return }
        started = true
        _ = await enqueue { center in
            await center.loadListing()
            if center.lastIssue == nil { center.statusText = "本机备份已就绪" }
            return await center.captureAutomatic(store: store)
        }
    }
    func observe(store: AppStore) async {
        guard attach(store) else { return }
        if !started { await start(store: store); return }
        _ = await enqueue { await $0.captureAutomatic(store: store) }
    }
    func refresh() async {
        _ = await enqueue { center in
            await center.loadListing()
            if let store = center.owner { return await center.captureAutomatic(store: store) }
            return true
        }
    }
    func setAutomaticEnabled(_ enabled: Bool, store: AppStore) async {
        guard attach(store) else { return }
        _ = await enqueue(user: true) { center in
            center.preferences.set(enabled, forKey: center.automaticKey)
            center.automaticEnabled = enabled
            center.lastIssue = nil
            center.statusText = enabled ? "已开启自动本机备份" : "自动备份已关闭，仍可手动备份"
            return enabled ? await center.captureAutomatic(store: store) : true
        }
    }
    @discardableResult func createManual(store: AppStore) async -> Bool {
        guard attach(store) else { return false }
        return await enqueue(user: true) { center in
            center.lastIssue = nil
            do {
                guard store.canSynchronize else { throw BackupRestoreIssue.unreadable }
                let result = try await center.repository.create(backup: center.capture(store.backup), reason: .manual)
                center.statusText = result.created ? "已创建本机备份" : "内容未变化，已保留最近一份"
                await center.loadListing()
                return true
            } catch { center.lastIssue = "备份未完成：\(error.localizedDescription)"; return false }
        }
    }

    func preview(data: Data, store: AppStore, sourceName: String = "导入的备份") async {
        guard attach(store) else { return }
        _ = await enqueue(user: true) { center in
            guard center.restorePreview == nil else { center.lastIssue = BackupRestoreIssue.previewChanged.localizedDescription; return false }
            center.lastIssue = nil
            do {
                let candidate = try await Task.detached(priority: .utility) { try BackupRestoreCandidate.decode(data) }.value
                center.restorePreview = await center.session(candidate: candidate, name: sourceName, store: store)
                return true
            } catch { center.lastIssue = "无法预览这个备份，当前数据已保留。\n\(error.localizedDescription)"; return false }
        }
    }
    func preview(fileURL: URL, store: AppStore) async {
        guard attach(store) else { return }
        let scoped = fileURL.startAccessingSecurityScopedResource()
        defer { if scoped { fileURL.stopAccessingSecurityScopedResource() } }
        _ = await enqueue(user: true) { center in
            guard center.restorePreview == nil else { center.lastIssue = BackupRestoreIssue.previewChanged.localizedDescription; return false }
            center.lastIssue = nil
            do {
                let candidate = try await Task.detached(priority: .utility) { try BackupRestoreCandidate.read(fileURL: fileURL) }.value
                center.restorePreview = await center.session(candidate: candidate, name: fileURL.lastPathComponent, store: store)
                return true
            } catch { center.lastIssue = "无法预览这个备份，当前数据已保留。\n\(error.localizedDescription)"; return false }
        }
    }
    func preview(entryID: String, store: AppStore) async {
        guard attach(store) else { return }
        _ = await enqueue(user: true) { center in
            guard center.restorePreview == nil else { center.lastIssue = BackupRestoreIssue.previewChanged.localizedDescription; return false }
            center.lastIssue = nil
            do {
                let backup = try await center.repository.read(id: entryID)
                let candidate = try await Task.detached(priority: .utility) { try BackupRestoreCandidate.verified(backup) }.value
                center.restorePreview = await center.session(candidate: candidate, name: "本机历史备份", store: store)
                return true
            } catch { center.lastIssue = "无法读取这份备份，当前数据已保留。\n\(error.localizedDescription)"; return false }
        }
    }
    func refreshPreview(store: AppStore, previewID: UUID? = nil) async {
        guard attach(store) else { return }
        let expectedID = previewID ?? restorePreview?.id
        _ = await enqueue(user: true) { center in
            guard let preview = center.restorePreview, preview.id == expectedID else { return false }
            let refreshed = await center.session(candidate: preview.candidate, name: preview.sourceName, store: store, id: preview.id)
            guard center.restorePreview?.id == expectedID else { return false }
            center.restorePreview = refreshed
            center.lastIssue = nil
            return true
        }
    }
    func cancelPreview(previewID: UUID? = nil) {
        guard !isBusy, previewID == nil || restorePreview?.id == previewID else { return }
        restorePreview = nil; lastIssue = nil
    }

    @discardableResult func restore(store: AppStore, previewID: UUID? = nil) async -> Bool {
        guard attach(store) else { return false }
        let expectedID = previewID ?? restorePreview?.id
        return await enqueue(user: true) { center in
            center.lastIssue = nil
            guard let preview = center.restorePreview, preview.id == expectedID else {
                center.lastIssue = BackupRestoreIssue.previewChanged.localizedDescription; return false
            }
            if preview.difference?.hasChanges == false {
                center.statusText = "内容一致，无需恢复"
                return false
            }
            do {
                try center.check(preview, store: store)
                if store.canSynchronize {
                    let protection = try await center.repository.create(backup: center.capture(store.backup), reason: .beforeRestore)
                    _ = try await center.repository.read(id: protection.entry.id)
                } else {
                    _ = try await center.repository.protectOriginal(file: store.dataFileURL)
                }
                try center.check(preview, store: store)
                let prepared = try await store.prepareRestore(preview.candidate.backup, expectedRevision: preview.baselineRevision)
                try center.check(preview, store: store)
                // Preparation is off-main; this final check and rename have no await.
                try store.commitPreparedRestore(prepared)
                center.lastRestoreRevision = store.revision
                center.restorePreview = nil
                center.statusText = "已恢复，替换前的数据已在本机保留"
                // A list failure after the ledger commit is not a failed restore.
                await center.loadListing()
                return true
            } catch {
                center.lastIssue = "恢复未完成，当前数据已保留。\n\(error.localizedDescription)"
                await center.loadListing()
                return false
            }
        }
    }
    func export(entryID: String) async throws -> Data {
        let backup = try await repository.read(id: entryID)
        return try await Task.detached(priority: .utility) { try backup.portableEncoded() }.value
    }
    func exportProtectedOriginal(id: String) async throws -> Data { try await repository.readProtectedOriginal(id: id) }
    @discardableResult func removeProtectedOriginal(id: String) async -> Bool {
        await enqueue(user: true) { center in
            center.lastIssue = nil
            do {
                try await center.repository.removeProtectedOriginal(id: id)
                center.statusText = "已移除这份原始文件副本"
                await center.loadListing(); return true
            } catch { center.lastIssue = "原始副本未能移除：\(error.localizedDescription)"; return false }
        }
    }
    func dismissIssue() { lastIssue = nil }

    private func captureAutomatic(store: AppStore) async -> Bool {
        guard automaticEnabled else { return true }
        guard store.canSynchronize else {
            statusText = "当前数据需要恢复，自动备份已暂停"
            return true
        }
        let current = now()
        let previous = entries.first { $0.reason == .automatic && $0.createdAt <= current }
        if let previous, current.timeIntervalSince(previous.createdAt) < 86400 { return true }
        let snapshot = capture(store.backup)
        do {
            let fingerprint = try await Task.detached(priority: .utility) { try BackupFingerprint.value(snapshot) }.value
            if previous?.fingerprint == fingerprint { return true }
            _ = try await repository.create(backup: snapshot, reason: .automatic)
            statusText = "已保存自动本机备份"
            await loadListing()
            return true
        } catch {
            if lastIssue == nil { lastIssue = "自动备份暂未完成，当前账本仍保存在本机。\n\(error.localizedDescription)" }
            return false
        }
    }
    private func capture(_ backup: Backup) -> Backup {
        var result = backup; result.exportedAt = DateCodec.iso(now()); return result
    }
    private func session(candidate: BackupRestoreCandidate, name: String, store: AppStore, id: UUID = UUID()) async -> BackupRestorePreview {
        let revision = store.revision, readable = store.canSynchronize, current = store.backup, receipt = store.restorationReceipt
        let (difference, review) = await Task.detached(priority: .utility) { () -> (BackupDifference?, LedgerRestoreReview) in
            let baseline = readable ? current : nil
            // A restored ledger may have new internal IDs. Keep both views of the
            // comparison on the same baseline when reopening that exact import.
            let target: Backup
            if readable, receipt?.candidateFingerprint == candidate.fingerprint,
               receipt?.materializedFingerprint == (try? BackupFingerprint.value(current)) {
                target = current
            } else {
                target = candidate.backup
            }
            return (baseline.map { BackupDifference(from: $0, to: target) },
                    LedgerRestoreReview(current: baseline, candidate: target))
        }.value
        return BackupRestorePreview(id: id, candidate: candidate, sourceName: String(name.prefix(120)), baselineRevision: revision,
                                    baselineReadable: readable, currentCounts: readable ? BackupCounts(current) : nil,
                                    difference: difference, review: review)
    }
    private func check(_ preview: BackupRestorePreview, store: AppStore) throws {
        guard restorePreview?.id == preview.id, store.revision == preview.baselineRevision,
              store.canSynchronize == preview.baselineReadable else { throw BackupRestoreIssue.dataChanged }
    }
    private func attach(_ store: AppStore) -> Bool {
        if let owner, owner !== store { lastIssue = BackupRestoreIssue.wrongStore.localizedDescription; return false }
        owner = store; return true
    }
    private func loadListing() async {
        isLoading = true
        defer { isLoading = false; isLoaded = true }
        do {
            let listing = try await repository.list()
            entries = listing.entries; unreadableCount = listing.unreadableCount; protectedOriginals = listing.protectedOriginals
        } catch {
            if lastIssue == nil { lastIssue = "本机备份列表暂时无法读取，原文件已保留。\n\(error.localizedDescription)" }
        }
    }
    @discardableResult private func enqueue(user: Bool = false, _ action: @escaping @MainActor (BackupCenterStore) async -> Bool) async -> Bool {
        let previous = work
        if user { pendingUserOperations += 1 }
        let next = Task { @MainActor [weak self] in
            _ = await previous?.value
            guard let self else { return false }
            defer { if user { self.pendingUserOperations -= 1 } }
            return await action(self)
        }
        work = next
        return await next.value
    }
}
