#if os(macOS)
import AppKit
import Foundation
import Observation
import FillCore

enum GitHubCardPublishError: LocalizedError, Equatable {
    case localReview
    case profileUnavailable
    case profileInvalid
    case behindRemote(branch: String)
    case remoteChanged
    case receiptMismatch
    case unsupportedOrigin
    case editedCards
    case unsafePaths
    case identityMissing
    case commandTimeout
    case invalidRepository
    case missingLocalDirectory
    case staleBookmark
    case notAGitRepository
    case originRemoteMissing
    case repositoryMismatch(expected: String, actual: String)
    case detachedHead
    case branchMismatch(current: String, expected: String)
    case defaultBranchUnavailable(String)
    case dirtyWorkingTree(paths: [String])
    case aheadOfRemote(branch: String, aheadCount: Int)
    case fileWriteFailed(String)
    case reviewRequired
    case publicationCommitMismatch
    case historicalLedgerUnreadable
    case networkFailure(String)
    case authOrPermissionFailure(String)
    case gitConflict(String)
    case gitCommandFailed(step: String, detail: String)

    var errorDescription: String? {
        switch self {
        case .profileUnavailable:
            return "无法识别 GitHub 登录。请检查网络和 GitHub CLI 登录，或打开本机的主页仓库。"
        case .profileInvalid:
            return "没有找到可写的公开同名仓库。请在 GitHub 核对个人主页仓库和权限。"
        case .localReview:
            return "本次仅供本地预览。正常启动后可确认发布。"
        case .behindRemote(let branch):
            return "本地分支「\(branch)」落后于远端。请先同步仓库，再重新预览。"
        case .remoteChanged:
            return "远端分支已变动。请先核对本地与远端的提交，再重新预览。"
        case .receiptMismatch:
            return "无法确认远端已收到卡片。请先检查 GitHub 上的分支和提交记录。"
        case .unsupportedOrigin:
            return "仓库不匹配。请为 origin 只保留一个 GitHub 读取地址和一个对应的推送地址，使用 HTTPS 或 SSH。"
        case .editedCards:
            return "目标卡片有本地改动。请先检查并保存这些文件，再重新发布。"
        case .unsafePaths:
            return "卡片目录或文件被忽略、链接或受特殊规则控制。请检查 fill/ 路径和 Git 配置。"
        case .identityMissing:
            return "此仓库缺少 Git 提交身份。请先设置 user.name 和 user.email。"
        case .commandTimeout:
            return "Git 操作超时。请核对仓库和网络状态后重试。"
        case .invalidRepository:
            return "目标仓库格式无效，请输入 owner/repo（例如 octocat/octocat）。"
        case .missingLocalDirectory:
            return "请先选择一个已克隆到本地的 GitHub 仓库文件夹。"
        case .staleBookmark:
            return "本地仓库目录授权已失效，请重新点击「选择本地仓库…」完成授权。"
        case .notAGitRepository:
            return "所选目录不是 Git 仓库（缺少 .git），请先克隆目标仓库到本地。"
        case .originRemoteMissing:
            return "仓库不匹配。所选仓库没有 origin，请选择主页仓库的本地副本。"
        case .repositoryMismatch(let expected, let actual):
            return "仓库不匹配。origin 指向 \(actual)，请改选 \(expected) 的本地副本，或核对目标仓库。"
        case .detachedHead:
            return "分支不对。当前处于游离状态（detached HEAD），请切回默认分支。"
        case .branchMismatch(let current, let expected):
            return "分支不对。当前是「\(current)」，请切换到「\(expected)」后重试。"
        case .defaultBranchUnavailable:
            return "无法确认远端默认分支。请在 GitHub 检查默认分支，并确认它已有提交。"
        case .dirtyWorkingTree(let paths):
            let preview = paths.prefix(3).map { String($0.prefix(68)) }.joined(separator: "、")
            let suffix = paths.count > 3 ? " 等 \(paths.count) 项" : ""
            return "工作区有无关改动（\(preview)\(suffix)）。请先处理这些文件，或改用干净的仓库。"
        case .aheadOfRemote(let branch, let aheadCount):
            return "有待推送提交。「\(branch)」比远端多 \(aheadCount) 个提交，请先核对并手动同步。"
        case .fileWriteFailed(let detail):
            return "写入卡片或账本文件失败：\(detail)"
        case .reviewRequired:
            return "仓库、分支或公开范围已变化。请重新预览并确认。"
        case .publicationCommitMismatch:
            return "提交与已确认的发布内容不一致，已停止发布。请检查本地仓库。"
        case .historicalLedgerUnreadable:
            return "无法完整读取仓库旧账本。原文件与本机历史已保留，发布已暂停。"
        case .networkFailure(let detail):
            return "网络连接失败，无法连接 GitHub，请检查网络或代理后重试。\(detail.isEmpty ? "" : "\n详情：\(detail)")"
        case .authOrPermissionFailure(let detail):
            return "Git 认证或仓库权限失败，请确认本机 SSH Key 或 Git 凭据助手已授权该仓库。\(detail.isEmpty ? "" : "\n详情：\(detail)")"
        case .gitConflict(let detail):
            return "Git 同步出现冲突或存在未完成的合并/变基操作（不会强制推送），请先在该仓库手动处理后再发布。\(detail.isEmpty ? "" : "\n详情：\(detail)")"
        case .gitCommandFailed(let step, let detail):
            return "执行 \(step) 失败：\(detail.isEmpty ? "未知错误" : detail)"
        }
    }
}

enum GitHubCardPublishResult: Equatable, Sendable {
    case published(summary: GitHubCardSummary, commitCreated: Bool)
    case upToDate(summary: GitHubCardSummary)
}

struct GitHubCardPublicationPreview: Identifiable, Sendable {
    let id = UUID()
    let config: GitHubCardConfig
    let options: GitHubCardRenderOptions
    let repositoryPath: String
    let branch: String
    let sourceCommit: String
    let bundle: GitHubCardRenderBundle
    let containsExistingDetails: Bool

    static let targetPaths = ["fill/stats.svg", "fill/stats-dark.svg", "fill/daily.svg",
                              "fill/daily-dark.svg", "fill/usage.jsonl"]

    var files: [(path: String, contents: String)] { bundle.profileFiles }
}

extension GitHubCardRenderBundle {
    var profileFiles: [(path: String, contents: String)] {
        let values = [statsLightSVG, statsDarkSVG, dailyLightSVG, dailyDarkSVG] + [publicJSONL].compactMap { $0 }
        return zip(GitHubCardPublicationPreview.targetPaths, values).map { (path: $0.0, contents: $0.1) }
    }
}

private struct GitHubCardScheduleApproval: Codable, Equatable {
    let repository: String
    let repositoryPath: String
    let branch: String
    let sources: Set<GitHubCardSource>
    let bridgeIDs: Set<String>
    let allHistory: Bool
    let windowDays: Int
    let includesAmounts: Bool
    let includesJSONL: Bool
    let targetPaths: [String]

    init(_ preview: GitHubCardPublicationPreview) {
        repository = preview.config.sanitizedRepository?.lowercased() ?? ""
        repositoryPath = preview.repositoryPath
        branch = preview.branch
        sources = Set(preview.options.effectiveVisibleSources)
        bridgeIDs = Set(preview.bundle.summary.selectedThirdPartyIDs)
        allHistory = preview.options.includesAllHistory
        windowDays = preview.options.clampedWindowDays
        includesAmounts = preview.options.showAPIValue
        includesJSONL = preview.config.publishScope.includesJSONL
        targetPaths = preview.files.map(\.path)
    }

    func permits(_ candidate: Self) -> Bool {
        repository == candidate.repository
            && repositoryPath == candidate.repositoryPath
            && candidate.branch == branch
            && candidate.sources.isSubset(of: sources)
            && candidate.bridgeIDs.isSubset(of: bridgeIDs)
            && (!candidate.allHistory || allHistory)
            && candidate.windowDays <= windowDays
            && (!candidate.includesAmounts || includesAmounts)
            && (!candidate.includesJSONL || includesJSONL)
            && Set(candidate.targetPaths).isSubset(of: Set(targetPaths))
    }
}

@MainActor
@Observable
final class GitHubCardPublisherStore {
    private static let configKey = "github-card.config.v1"
    private static let disconnectKey = "github-card.disconnected.v1"
    private static let bookmarkKey = "github-card.repo-bookmark.v1"
    private static let pathKey = "github-card.repo-path.v1"
    private static let lastAutoCurrencyKey = "github-card.last-auto-currency-code.v1"
    // v2 did not bind to a branch. Never migrate that consent silently.
    private static let scheduleApprovalKey = "github-card.schedule-approval.v3"
    private static let receiptKey = "github-card.publication-receipt.v1"

    private struct Receipt: Codable {
        let repository: String
        let path: String
        let checkedAt: Date?
        let message: String
        let isError: Bool
    }

    let localOnly: Bool
    private(set) var lastCheckedAt: Date?
    private(set) var isPreparing = false
    private(set) var isSelectingFolder = false
    private(set) var progress: String?
    var isBusy: Bool { isPreparing || isPublishing || isTestingConnection || isSelectingFolder }
    var isAutomatic: Bool { config.enabled && config.autoPublishDaily && scheduleApproval != nil }
    var scheduledBranch: String? { scheduleApproval?.branch }
    var nextCheckAt: Date? {
        guard isAutomatic, let checked = lastCheckedAt ?? config.lastPublishedAt else { return nil }
        let due = checked.addingTimeInterval(config.autoPublishIntervalSeconds)
        guard let attempt = lastAutoAttemptAt else { return due }
        return max(due, attempt.addingTimeInterval(min(config.autoPublishIntervalSeconds, 600)))
    }

    var config: GitHubCardConfig {
        didSet {
            if oldValue.sanitizedRepository != config.sanitizedRepository {
                config.lastPublishedDay = nil
                config.lastPublishedAt = nil
                clearReceipt()
            }
            if !config.enabled || !config.autoPublishDaily || oldValue.sanitizedRepository != config.sanitizedRepository
                || oldValue.sanitizedDeviceFilename != config.sanitizedDeviceFilename
                || !Set(config.visibleSources).isSubset(of: Set(oldValue.visibleSources))
                || !Set(oldValue.hiddenThirdPartySourceIDs).isSubset(of: Set(config.hiddenThirdPartySourceIDs))
                || (config.allHistory && !oldValue.allHistory)
                || config.windowDays > oldValue.windowDays
                || (config.showAPIValue && !oldValue.showAPIValue)
                || (config.publishScope.includesJSONL && !oldValue.publishScope.includesJSONL) {
                if scheduleApproval != nil { clearScheduleApproval() }
            }
            persistConfig()
            if oldValue.sanitizedRepository != config.sanitizedRepository || oldValue.sanitizedDeviceFilename != config.sanitizedDeviceFilename {
                restoreSavedHistory()
                containsExistingDetails = false
                historyImportFailed = false
            }
        }
    }

    private(set) var localRepoDisplayPath: String?
    private(set) var isPublishing = false
    private(set) var isTestingConnection = false
    private(set) var lastStatusMessage: String?
    private(set) var lastStatusIsError = false
    private(set) var lastPublishedSummary: GitHubCardSummary?
    private(set) var cachedDeviceLedger: [GitHubCardDailyRecord] = []
    private(set) var cachedOtherLedgers: [[GitHubCardDailyRecord]] = []
    private(set) var ledgerRevision = 0
    private(set) var containsExistingDetails = false
    private(set) var historyImportFailed = false
    private var scheduleApproval: GitHubCardScheduleApproval?

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored let gitRunner: any GitCommandRunning
    private var lastAutoAttemptAt: Date?
    @ObservationIgnored private var lastHistoryCheckpoint: Date?

    init(
        defaults: UserDefaults = .standard,
        gitRunner: any GitCommandRunning = SystemGitCommandRunner(),
        localOnly: Bool = ProcessInfo.processInfo.arguments.contains("--local-review")
    ) {
        self.localOnly = localOnly
        self.defaults = defaults
        self.gitRunner = gitRunner
        if let data = defaults.data(forKey: Self.configKey),
           let decoded = try? JSONDecoder().decode(GitHubCardConfig.self, from: data) {
            self.config = decoded
        } else {
            self.config = GitHubCardConfig()
        }
        self.localRepoDisplayPath = defaults.string(forKey: Self.pathKey)
        if config.enabled, config.autoPublishDaily,
           let data = defaults.data(forKey: Self.scheduleApprovalKey),
           let approval = try? JSONDecoder().decode(GitHubCardScheduleApproval.self, from: data),
           approval.targetPaths == Array(GitHubCardPublicationPreview.targetPaths.prefix(approval.includesJSONL ? 5 : 4)),
           approval.repository == config.sanitizedRepository?.lowercased(), approval.repositoryPath == localRepoDisplayPath {
            self.scheduleApproval = approval
        }
        if let data = defaults.data(forKey: Self.receiptKey),
           let receipt = try? JSONDecoder().decode(Receipt.self, from: data),
           receipt.repository == config.sanitizedRepository, receipt.path == localRepoDisplayPath {
            lastCheckedAt = receipt.checkedAt
            lastStatusMessage = receipt.message
            lastStatusIsError = receipt.isError
        }
        restoreSavedHistory()
    }

    var hasLocalRepository: Bool {
        defaults.data(forKey: Self.bookmarkKey) != nil || (localRepoDisplayPath?.isEmpty == false)
    }

    var scheduleNeedsReview: Bool { config.autoPublishDaily && scheduleApproval == nil }

    /// Called only by the visible profile pane. Reopening a disconnected page
    /// must not silently rebind it or reactivate a publishing schedule.
    @discardableResult
    func findProfile(
        explicit: Bool = false,
        root: URL = FillStorage.current.directory.appendingPathComponent("ProfileCards", isDirectory: true),
        resolve: @Sendable () async throws -> GitHubProfile = { try await GitHubProfile.current() }
    ) async -> Bool {
        guard !localOnly, !isBusy, !Task.isCancelled else { return false }
        if hasLocalRepository { return true }
        guard explicit || !defaults.bool(forKey: Self.disconnectKey) else { return false }
        let original = config.repository
        isSelectingFolder = true
        progress = "正在识别 GitHub 主页"
        defer {
            isSelectingFolder = false
            progress = nil
        }
        do {
            let profile = try await resolve()
            try Task.checkCancellation()
            guard !hasLocalRepository, original == config.repository else { return false }
            if !original.isEmpty && config.sanitizedRepository?.lowercased() != profile.slug.lowercased() {
                throw GitHubCardPublishError.profileInvalid
            }
            let fm = FileManager.default
            let url = root.appendingPathComponent(profile.login.lowercased(), isDirectory: true)
            try fm.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
            guard try root.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink != true else {
                throw GitHubCardPublishError.unsafePaths
            }
            if !fm.fileExists(atPath: url.path) {
                // Never touch an editor's checkout, even if a partial clone fails.
                progress = "正在准备 \(profile.slug)"
                let temp = root.appendingPathComponent(UUID().uuidString, isDirectory: true)
                try fm.createDirectory(at: temp, withIntermediateDirectories: false, attributes: [.posixPermissions: 0o700])
                defer { try? fm.removeItem(at: temp) }
                _ = try await checkedGit(profile.cloneArguments, in: temp)
                try Task.checkCancellation()
                let copy = temp.appendingPathComponent("profile", isDirectory: true)
                try await validateProfile(copy, profile: profile)
                try Task.checkCancellation()
                try fm.moveItem(at: copy, to: url)
            } else {
                try await validateProfile(url, profile: profile)
            }
            guard !Task.isCancelled, !hasLocalRepository, original == config.repository else { return false }
            clearScheduleApproval()
            clearReceipt()
            defaults.removeObject(forKey: Self.disconnectKey)
            defaults.set(url.path, forKey: Self.pathKey)
            localRepoDisplayPath = url.path
            config.repository = profile.slug
            reportShareStatus("已识别 \(profile.slug) · \(profile.branch)。确认预览后才会发布。")
            return true
        } catch is CancellationError { return false }
        catch {
            guard !Task.isCancelled else { return false }
            reportSelectionError((error as? GitHubCardPublishError ?? .profileUnavailable).localizedDescription)
            return false
        }
    }

    private func validateProfile(_ url: URL, profile: GitHubProfile) async throws {
        try Self.checkRepositoryItem(url, expectedType: .typeDirectory)
        try Self.checkRepositoryItem(url.appendingPathComponent(".git"), expectedType: .typeDirectory)
        try await validateOriginRepository(expected: profile.slug, in: url)
        _ = try await validateCurrentBranch(configuredBranch: profile.branch, in: url)
        try await validateCleanWorkingTree(in: url)
        _ = try await resolveCommit("HEAD", in: url)
    }

    /// Only bind a valid checkout. Never replace an existing selection on cancellation
    /// or on a scope/URL failure. The destination will also be shown in the review.
    @discardableResult
    func setRepositoryFolder(_ url: URL, requireProfile: Bool = false) async -> Bool {
        guard !isBusy else { return false }
        isSelectingFolder = true
        defer { isSelectingFolder = false }
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        do {
            let slug = try await discoverRepository(in: url)
            if requireProfile && !GitHubProfile.isPersonal(slug) { throw GitHubCardPublishError.profileInvalid }
            if !config.repository.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                guard let expected = config.sanitizedRepository else { throw GitHubCardPublishError.invalidRepository }
                guard expected.lowercased() == slug.lowercased() else {
                    throw GitHubCardPublishError.repositoryMismatch(expected: expected, actual: slug)
                }
            }
            let branch = try await validateCurrentBranch(configuredBranch: nil, in: url)
            let bookmark = try url.bookmarkData(
                options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil
            )
            guard !Task.isCancelled else { return false }
            if localRepoDisplayPath != url.path || config.sanitizedRepository?.lowercased() != slug.lowercased() {
                clearScheduleApproval()
                clearReceipt()
                config.lastPublishedDay = nil
                config.lastPublishedAt = nil
            }
            defaults.removeObject(forKey: Self.disconnectKey)
            defaults.set(bookmark, forKey: Self.bookmarkKey)
            defaults.set(url.path, forKey: Self.pathKey)
            localRepoDisplayPath = url.path
            config.repository = slug
            reportShareStatus("已选择 \(slug) · \(branch)")
            await refreshCachedLedgers()
            return !historyImportFailed
        } catch let error as GitHubCardPublishError {
            reportShareStatus(error.localizedDescription, isError: true)
        } catch {
            reportShareStatus("无法保存文件夹授权，请重新选择仓库根目录。", isError: true)
        }
        return false
    }

    func clearRepositoryFolder() {
        guard !isBusy else { return }
        clearReceipt()
        config.lastPublishedAt = nil
        config.lastPublishedDay = nil
        config.autoPublishDaily = false
        config.enabled = false
        config.repository = ""
        defaults.removeObject(forKey: Self.bookmarkKey)
        defaults.removeObject(forKey: Self.pathKey)
        defaults.set(true, forKey: Self.disconnectKey)
        localRepoDisplayPath = nil
        containsExistingDetails = false
        historyImportFailed = false
        clearScheduleApproval()
        lastStatusMessage = nil
        lastStatusIsError = false
    }

    func reportSelectionError(_ detail: String) {
        lastStatusIsError = true
        lastStatusMessage = "无法选择本地仓库文件夹：\(detail)"
    }

    func reportShareStatus(_ message: String, isError: Bool = false) {
        lastStatusIsError = isError
        lastStatusMessage = message
    }

    /// Read-only. A public repository being readable says nothing about push permission.
    func testGitConnection() async {
        guard !isBusy else { return }
        guard let slug = config.sanitizedRepository else { _ = fail(.invalidRepository); return }
        isTestingConnection = true
        defer { isTestingConnection = false }
        do {
            let repo = try resolveBookmarkedRepository()
            let scoped = repo.startAccessingSecurityScopedResource()
            defer { if scoped { repo.stopAccessingSecurityScopedResource() } }
            try await validateOriginRepository(expected: slug, in: repo)
            let branch = try await validateCurrentBranch(configuredBranch: nil, in: repo)
            try await validateCleanWorkingTree(in: repo)
            if localOnly {
                reportShareStatus("本地检查通过 · \(slug) · \(branch) · 未联网")
                return
            }
            let remote = try await remoteHead(branch: branch, in: repo)
            guard try await resolveCommit("HEAD", in: repo) == remote else {
                throw GitHubCardPublishError.remoteChanged
            }
            reportShareStatus("已核对 \(slug) · \(branch)。远端可读，推送权限将在发布时验证。")
        } catch let error as GitHubCardPublishError {
            _ = fail(error)
        } catch {
            _ = fail(.gitCommandFailed(step: "检查仓库", detail: "请检查文件夹授权和 Git 安装。"))
        }
    }

    private var historyKey: String {
        let repository = config.sanitizedRepository?.lowercased() ?? "local"
        return "github-card.history.v2.\(repository).\(config.sanitizedDeviceFilename)"
    }

    private var savedPeerLedgers: [String: String] {
        defaults.dictionary(forKey: historyKey + ".peers") as? [String: String] ?? [:]
    }

    private func restoreSavedHistory() {
        let local = defaults.string(forKey: historyKey) ?? ""
        cachedDeviceLedger = GitHubCardLedger.parseJSONL(local)
        let saved = savedPeerLedgers
        cachedOtherLedgers = saved.keys.sorted().compactMap { saved[$0].map(GitHubCardLedger.parseJSONL) }
        lastHistoryCheckpoint = nil
        ledgerRevision += 1
    }

    /// Precompute a monotonic update off the UI thread. No write is allowed if
    /// the user has changed repository/device or newer telemetry has arrived.
    struct LocalHistoryUpdate: Sendable {
        fileprivate let records: [GitHubCardDailyRecord]
        fileprivate let encoded: String
        fileprivate let revision: Int

        nonisolated init?(existing: [GitHubCardDailyRecord], fresh: [GitHubCardDailyRecord], revision: Int) {
            guard !fresh.isEmpty, existing != fresh else { return nil }
            let merged = GitHubCardLedger.upsert(existing: existing, updates: fresh)
            guard merged != existing else { return nil }
            records = merged
            encoded = GitHubCardLedger.encodeJSONL(merged)
            self.revision = revision
        }
    }

    func commitLocalHistory(_ update: LocalHistoryUpdate?) {
        guard let update, update.revision == ledgerRevision else { return }
        defaults.set(update.encoded, forKey: historyKey)
        cachedDeviceLedger = update.records
        ledgerRevision += 1
    }

    func preserveLocalHistory(_ fresh: [GitHubCardDailyRecord]) {
        commitLocalHistory(LocalHistoryUpdate(existing: cachedDeviceLedger, fresh: fresh, revision: ledgerRevision))
    }

    /// Imports historical device files into the local store. The filtered publication file is never re-imported.
    func refreshCachedLedgers() async {
        guard let repository = config.sanitizedRepository, let url = try? resolveBookmarkedRepository() else { return }
        let key = historyKey
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }

        do {
            try await validateOriginRepository(expected: repository, in: url)
        } catch {
            guard key == historyKey, url.path == localRepoDisplayPath else { return }
            containsExistingDetails = false
            return
        }

        do {
            let (files, existingDetails) = try await Task.detached(priority: .utility) {
                let files = try Self.loadExistingLedgers(in: url)
                return (files, !files.isEmpty || Self.publicDetailsExist(in: url))
            }.value
            guard key == historyKey, url.path == localRepoDisplayPath else { return }
            importLegacyLedgers(files)
            containsExistingDetails = existingDetails
            historyImportFailed = false
        } catch {
            guard key == historyKey, url.path == localRepoDisplayPath else { return }
            historyImportFailed = true
            reportShareStatus(GitHubCardPublishError.historicalLedgerUnreadable.localizedDescription, isError: true)
        }
    }

    private func importLegacyLedgers(_ files: [String: [GitHubCardDailyRecord]]) {
        let deviceFile = "\(config.sanitizedDeviceFilename).jsonl"
        var peerData = savedPeerLedgers
        if let local = files[deviceFile] {
            preserveLocalHistory(local)
        }
        for (name, records) in files where name != deviceFile {
            let existing = peerData[name].map(GitHubCardLedger.parseJSONL) ?? []
            peerData[name] = GitHubCardLedger.encodeJSONL(GitHubCardLedger.upsert(existing: existing, updates: records))
        }
        let peers = peerData.keys.sorted().compactMap { peerData[$0].map(GitHubCardLedger.parseJSONL) }
        if peers != cachedOtherLedgers {
            defaults.set(peerData, forKey: historyKey + ".peers")
            cachedOtherLedgers = peers
            ledgerRevision += 1
        }
    }

    /// Collects all known third-party agents from live/discovered adapters plus historical ledgers.
    func availableThirdPartyAgents(
        from reports: [AgentBridgeReport] = [],
        discovered: [DiscoveredThirdPartyAgent] = []
    ) -> [GitHubCardThirdPartyAgent] {
        var byID: [String: GitHubCardThirdPartyAgent] = [:]
        var orderedIDs: [String] = []
        func register(id: String, name: String?) {
            let trimmedID = id.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !trimmedID.isEmpty else { return }
            if name == nil, byID[trimmedID] != nil { return }
            let descriptor = GitHubCardThirdPartyAgent(id: trimmedID, displayName: name)
            if byID[trimmedID] == nil {
                orderedIDs.append(trimmedID)
                byID[trimmedID] = descriptor
            } else if let name, !name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                byID[trimmedID] = descriptor
            }
        }
        for agent in discovered {
            register(id: agent.id, name: agent.displayName)
        }
        for report in reports {
            register(id: report.id, name: report.displayName)
        }
        for record in cachedDeviceLedger {
            for id in record.thirdParty.keys.sorted() {
                register(id: id, name: nil)
            }
        }
        for ledger in cachedOtherLedgers {
            for record in ledger {
                for id in record.thirdParty.keys.sorted() {
                    register(id: id, name: nil)
                }
            }
        }
        return orderedIDs.compactMap { byID[$0] }
    }

    /// Creates an immutable, local-only review. Nothing here contacts a remote,
    /// stages files, enables a schedule, or changes the user's Git checkout.
    func preparePublication(
        input: GitHubCardAggregationInput,
        availableThirdPartyAgents: [GitHubCardThirdPartyAgent] = [],
        now: Date = Date(),
        calendar: Calendar = .current
    ) async -> GitHubCardPublicationPreview? {
        guard !isBusy else { return nil }
        isPreparing = true
        defer { isPreparing = false }
        do {
            return try await preparePlan(input: input, agents: availableThirdPartyAgents, now: now, calendar: calendar)
        } catch let error as GitHubCardPublishError {
            fail(error)
        } catch {
            fail(.gitCommandFailed(step: "生成预览", detail: "请重新选择本地 Git 仓库。"))
        }
        return nil
    }

    func preparePlan(
        input: GitHubCardAggregationInput, agents: [GitHubCardThirdPartyAgent], now: Date, calendar: Calendar
    ) async throws -> GitHubCardPublicationPreview {
        let configuration = config
        guard let slug = configuration.sanitizedRepository else { throw GitHubCardPublishError.invalidRepository }
        let url = try resolveBookmarkedRepository()
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        try await validateOriginRepository(expected: slug, in: url)
        let branch = try await validateCurrentBranch(configuredBranch: nil, in: url)
        try await validateCleanWorkingTree(in: url)
        let head = try await resolveCommit("HEAD", in: url)
        guard configuration == config, url.path == localRepoDisplayPath else { throw GitHubCardPublishError.reviewRequired }
        do {
            let files = try Self.loadExistingLedgers(in: url)
            importLegacyLedgers(files)
            containsExistingDetails = !files.isEmpty || Self.publicDetailsExist(in: url)
            historyImportFailed = false
        } catch {
            historyImportFailed = true
            throw GitHubCardPublishError.historicalLedgerUnreadable
        }
        let revision = ledgerRevision
        let options = configuration.renderOptions(availableThirdPartyAgents: agents, settings: input.settings)
        let device = cachedDeviceLedger
        let peers = cachedOtherLedgers
        let bundle = await Task.detached(priority: .utility) {
            GitHubCardAggregator.buildBundle(
                existingDeviceRecords: device,
                otherDeviceLedgers: peers,
                input: input,
                options: options,
                includePublicJSONL: configuration.publishScope.includesJSONL,
                now: now,
                calendar: calendar
            )
        }.value
        guard !Task.isCancelled, revision == ledgerRevision, configuration == config, url.path == localRepoDisplayPath else {
            throw GitHubCardPublishError.reviewRequired
        }
        preserveLocalHistory(GitHubCardLedger.parseJSONL(bundle.deviceJSONL))
        return GitHubCardPublicationPreview(
            config: configuration, options: options, repositoryPath: url.path, branch: branch, sourceCommit: head,
            bundle: bundle, containsExistingDetails: containsExistingDetails
        )
    }

    func pauseSchedule() {
        config.autoPublishDaily = false
        clearScheduleApproval()
        lastAutoAttemptAt = nil
        reportShareStatus("已暂停自动发布。已发布的文件会保留。")
    }

    private func saveSchedule(_ preview: GitHubCardPublicationPreview) throws {
        let approval = GitHubCardScheduleApproval(preview)
        let data = try JSONEncoder().encode(approval)
        config.enabled = true
        config.autoPublishDaily = true
        scheduleApproval = approval
        defaults.set(data, forKey: Self.scheduleApprovalKey)
    }

    private func clearScheduleApproval() {
        scheduleApproval = nil
        defaults.removeObject(forKey: Self.scheduleApprovalKey)
    }

    /// Invoked from the app-lifetime background maintenance coordinator; respects user-configured interval without creating launchd daemons.
    func evaluateDailyAutoPublishIfNeeded(
        availableThirdPartyAgents: [GitHubCardThirdPartyAgent] = [],
        inputProvider: () -> GitHubCardAggregationInput,
        now: Date = Date(),
        calendar: Calendar = .current
    ) async {
        guard config.enabled, !localOnly, !isBusy else { return }
        let input = inputProvider()
        if lastHistoryCheckpoint.map({ now.timeIntervalSince($0) >= 300 }) ?? true {
            let key = historyKey
            let fresh = await Task.detached(priority: .utility) {
                GitHubCardAggregator.aggregate(input: input, now: now, calendar: calendar)
            }.value
            if key == historyKey {
                preserveLocalHistory(fresh)
                lastHistoryCheckpoint = now
            }
        }
        guard config.autoPublishDaily, let approval = scheduleApproval,
              hasLocalRepository, config.sanitizedRepository != nil, !isBusy else { return }
        let currency = config.cardCurrencyChoice.resolved(for: input.settings)
        let lastCode = defaults.string(forKey: Self.lastAutoCurrencyKey)
        let currencyChanged = config.showAPIValue && lastCode != nil && lastCode != currency.code
        let interval = config.autoPublishIntervalSeconds
        if !currencyChanged, let checked = lastCheckedAt ?? config.lastPublishedAt,
           (0..<interval).contains(now.timeIntervalSince(checked)) { return }
        if let attempt = lastAutoAttemptAt, (0..<min(interval, 600)).contains(now.timeIntervalSince(attempt)) { return }

        lastAutoAttemptAt = now
        guard let preview = await preparePublication(
            input: input, availableThirdPartyAgents: availableThirdPartyAgents, now: now, calendar: calendar
        ), scheduleApproval == approval, config.autoPublishDaily else { return }
        guard approval.permits(GitHubCardScheduleApproval(preview)) else {
            clearScheduleApproval()
            saveReceipt("自动发布已暂停。分支或公开范围有变化，请重新确认。", error: true)
            return
        }
        await publishNow(input: input, approvedPreview: preview, now: now, calendar: calendar)
    }

    /// The production UI and the background coordinator both publish a frozen preview.
    /// Never merge, restore, stash or push any pre-existing local commit.
    @discardableResult
    func publishNow(
        input: GitHubCardAggregationInput,
        approvedPreview plan: GitHubCardPublicationPreview,
        targetBranch: String? = nil,
        enablesSchedule: Bool = false,
        now: Date = Date(),
        calendar: Calendar = .current
    ) async -> Result<GitHubCardPublishResult, GitHubCardPublishError> {
        guard !isBusy else { return .failure(.gitCommandFailed(step: "发布", detail: "已有操作正在进行。")) }
        guard !localOnly else { return fail(.localReview) }
        isPublishing = true
        progress = "检查仓库"
        defer { isPublishing = false; progress = nil }
        var wroteFiles = false
        var localCommit: String?
        do {
            guard let slug = plan.config.sanitizedRepository else { return fail(.invalidRepository) }
            let repo = try resolveBookmarkedRepository()
            let scoped = repo.startAccessingSecurityScopedResource()
            defer { if scoped { repo.stopAccessingSecurityScopedResource() } }
            let paths = plan.files.map(\.path)
            let expected = GitHubCardPublicationPreview.targetPaths.prefix(plan.config.publishScope.includesJSONL ? 5 : 4)
            guard paths.elementsEqual(expected), plan.repositoryPath == repo.path else { return fail(.reviewRequired) }
            try requireCurrent(plan)
            if let targetBranch, targetBranch != plan.branch {
                throw GitHubCardPublishError.branchMismatch(current: plan.branch, expected: targetBranch)
            }

            try await recheck(plan, head: plan.sourceCommit, in: repo)
            let base = try await synchronizeCheck(branch: plan.branch, in: repo)
            guard base == plan.sourceCommit else { throw GitHubCardPublishError.reviewRequired }
            try await validateWritableTargets(paths, in: repo)
            try await recheck(plan, head: base, in: repo)
            let currentDetails = try Self.readDisclosure(in: repo)
            guard plan.containsExistingDetails == currentDetails else { throw GitHubCardPublishError.reviewRequired }

            let message = "chore: update fill cards"
            let changed = try Self.changedFiles(plan, in: repo)
            if changed.isEmpty {
                guard try await verifyPublicationCommit(against: base, files: plan.files, message: message, in: repo) == nil else {
                    throw GitHubCardPublishError.publicationCommitMismatch
                }
                try await recheck(plan, head: base, in: repo)
                guard try await remoteHead(branch: plan.branch, in: repo) == base else {
                    throw GitHubCardPublishError.remoteChanged
                }
            } else {
                for key in ["GIT_AUTHOR_IDENT", "GIT_COMMITTER_IDENT"] {
                    let identity = try await gitRunner.run(arguments: ["var", key], in: repo)
                    guard identity.exitCode == 0 else { throw GitHubCardPublishError.identityMissing }
                }
                try await recheck(plan, head: base, in: repo)
                progress = "写入卡片"
                wroteFiles = true
                try Self.writeCards(changed, in: repo)
                progress = "核对暂存区"
                _ = try await checkedGit(["add", "--"] + paths, in: repo)
                let diff = try await gitRunner.run(arguments: ["diff", "--cached", "--quiet", "--"] + paths, in: repo)
                guard diff.exitCode == 1 else {
                    if diff.exitCode == 0 { throw GitHubCardPublishError.publicationCommitMismatch }
                    throw classifyGitError(step: "git diff", output: diff)
                }
                try await recheck(plan, head: base, allowing: Set(paths), in: repo)
                guard try Self.changedFiles(plan, in: repo).isEmpty else { throw GitHubCardPublishError.editedCards }
                progress = "创建提交"
                _ = try await checkedGit(["commit", "--only", "-m", message, "--"] + paths, in: repo)
                let created = try await resolveCommit("HEAD", in: repo)
                if created != base { localCommit = created }
                progress = "核对提交"
                guard let verified = try await verifyPublicationCommit(against: base, files: plan.files,
                                                                       message: message, in: repo),
                      verified == created else { throw GitHubCardPublishError.publicationCommitMismatch }

                try await validateOriginRepository(expected: slug, in: repo)
                guard try await remoteHead(branch: plan.branch, in: repo) == base else {
                    throw GitHubCardPublishError.remoteChanged
                }
                try await recheck(plan, head: verified, in: repo)
                progress = "推送卡片"
                _ = try await checkedGit([
                    "push", "--no-follow-tags", "--no-recurse-submodules", "origin",
                    "\(verified):refs/heads/\(plan.branch)"
                ], in: repo)

                progress = "核对远端"
                try await validateOriginRepository(expected: slug, in: repo)
                guard try await remoteHead(branch: plan.branch, in: repo) == verified else {
                    throw GitHubCardPublishError.receiptMismatch
                }
            }

            try requireCurrent(plan)
            config.enabled = true
            if enablesSchedule { try saveSchedule(plan) }
            lastCheckedAt = now
            lastPublishedSummary = plan.bundle.summary
            containsExistingDetails = currentDetails || plan.bundle.publicJSONL != nil
            defaults.set(plan.config.cardCurrencyChoice.resolved(for: input.settings).code, forKey: Self.lastAutoCurrencyKey)
            if let localCommit {
                config.lastPublishedDay = DateCodec.day(now, calendar: calendar)
                config.lastPublishedAt = now
                saveReceipt("已核对远端 · \(slug) · \(plan.branch) · \(localCommit.prefix(8))", error: false)
                return .success(.published(summary: plan.bundle.summary, commitCreated: true))
            }
            saveReceipt("远端卡片已是最新 · \(slug) · \(plan.branch) · 未创建新提交", error: false)
            return .success(.upToDate(summary: plan.bundle.summary))
        } catch let error as GitHubCardPublishError {
            return fail(error, commit: localCommit, wroteFiles: wroteFiles)
        } catch {
            return fail(.gitCommandFailed(step: "Git", detail: "请检查本地仓库授权和 Git 安装。"),
                        commit: localCommit, wroteFiles: wroteFiles)
        }
    }

    private func requireCurrent(_ plan: GitHubCardPublicationPreview) throws {
        guard !Task.isCancelled, !localOnly, plan.config == config, plan.repositoryPath == localRepoDisplayPath else {
            throw GitHubCardPublishError.reviewRequired
        }
    }

    private func recheck(_ plan: GitHubCardPublicationPreview, head: String,
                         allowing paths: Set<String> = [], in repo: URL) async throws {
        try requireCurrent(plan)
        try await validateOriginRepository(expected: plan.config.sanitizedRepository ?? "", in: repo)
        _ = try await validateCurrentBranch(configuredBranch: plan.branch, in: repo)
        guard try await resolveCommit("HEAD", in: repo) == head else {
            throw GitHubCardPublishError.publicationCommitMismatch
        }
        try await validateCleanWorkingTree(allowing: paths, in: repo)
        try requireCurrent(plan)
    }

    private static func readDisclosure(in repo: URL) throws -> Bool {
        do { return try !loadExistingLedgers(in: repo).isEmpty || publicDetailsExist(in: repo) }
        catch { throw GitHubCardPublishError.historicalLedgerUnreadable }
    }

    private static func changedFiles(_ plan: GitHubCardPublicationPreview, in repo: URL) throws
        -> [(path: String, contents: String)] {
        do {
            try checkRepositoryItem(repo.appendingPathComponent("fill"), expectedType: .typeDirectory)
            return try plan.files.filter { file in
                let url = repo.appendingPathComponent(file.path)
                try checkRepositoryItem(url, expectedType: .typeRegular)
                guard FileManager.default.fileExists(atPath: url.path) else { return true }
                return try !Data(contentsOf: url).elementsEqual(file.contents.utf8)
            }
        } catch { throw GitHubCardPublishError.unsafePaths }
    }

    private static func writeCards(_ files: [(path: String, contents: String)], in repo: URL) throws {
        let folder = repo.appendingPathComponent("fill", isDirectory: true)
        do {
            try checkRepositoryItem(folder, expectedType: .typeDirectory)
            try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
            for file in files {
                let url = repo.appendingPathComponent(file.path)
                try checkRepositoryItem(folder, expectedType: .typeDirectory)
                try checkRepositoryItem(url, expectedType: .typeRegular)
                try file.contents.write(to: url, atomically: true, encoding: .utf8)
            }
        } catch { throw GitHubCardPublishError.fileWriteFailed("请检查 fill/ 目录和写入权限。") }
    }

    // MARK: - Private Helpers

    private func persistConfig() {
        if let data = try? JSONEncoder().encode(config) {
            defaults.set(data, forKey: Self.configKey)
        }
    }

    private func clearReceipt() {
        lastCheckedAt = nil
        lastAutoAttemptAt = nil
        lastPublishedSummary = nil
        lastStatusMessage = nil
        lastStatusIsError = false
        defaults.removeObject(forKey: Self.receiptKey)
        defaults.removeObject(forKey: Self.lastAutoCurrencyKey)
    }

    private func saveReceipt(_ message: String, error: Bool) {
        reportShareStatus(message, isError: error)
        guard let repository = config.sanitizedRepository, let path = localRepoDisplayPath else { return }
        let receipt = Receipt(repository: repository, path: path, checkedAt: lastCheckedAt, message: message, isError: error)
        if let data = try? JSONEncoder().encode(receipt) { defaults.set(data, forKey: Self.receiptKey) }
    }

    @discardableResult
    private func fail(_ error: GitHubCardPublishError, commit: String? = nil,
                      wroteFiles: Bool = false) -> Result<GitHubCardPublishResult, GitHubCardPublishError> {
        let phase = progress.map { $0 + "未完成。" } ?? ""
        var message = phase + error.localizedDescription
        if let commit {
            message += " 本地提交 \(commit.prefix(10)) 的送达状态未确认。请核对远端后手动同步。"
        } else if wroteFiles {
            message += " 请检查本地 fill/ 下的改动。"
        }
        if isPublishing || isPreparing { saveReceipt(message, error: true) }
        else { reportShareStatus(message, isError: true) }
        return .failure(error)
    }

    private func resolveBookmarkedRepository() throws -> URL {
        guard let data = defaults.data(forKey: Self.bookmarkKey) else {
            if let fallback = localRepoDisplayPath, !fallback.isEmpty {
                return URL(fileURLWithPath: fallback, isDirectory: true)
            }
            throw GitHubCardPublishError.missingLocalDirectory
        }
        var stale = false
        guard let url = try? URL(
            resolvingBookmarkData: data,
            options: [.withSecurityScope, .withoutUI],
            relativeTo: nil,
            bookmarkDataIsStale: &stale
        ) else { throw GitHubCardPublishError.staleBookmark }
        if stale {
            if let refreshed = try? url.bookmarkData(options: [.withSecurityScope], includingResourceValuesForKeys: nil, relativeTo: nil) {
                defaults.set(refreshed, forKey: Self.bookmarkKey)
            } else { throw GitHubCardPublishError.staleBookmark }
        }
        if localRepoDisplayPath != url.path {
            clearScheduleApproval()
            clearReceipt()
            localRepoDisplayPath = url.path
        }
        return url
    }

    nonisolated private static func checkRepositoryItem(_ url: URL, expectedType: FileAttributeType) throws {
        do {
            let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
            guard attributes[.type] as? FileAttributeType == expectedType else {
                throw CocoaError(.fileReadUnsupportedScheme)
            }
        } catch let error as CocoaError where error.code == .fileNoSuchFile || error.code == .fileReadNoSuchFile {
            return
        }
    }

    nonisolated private static func publicDetailsExist(in repoURL: URL) -> Bool {
        FileManager.default.fileExists(atPath: repoURL.appendingPathComponent("fill/usage.jsonl").path)
    }

    nonisolated private static func loadExistingLedgers(in repoURL: URL) throws -> [String: [GitHubCardDailyRecord]] {
        let fm = FileManager.default
        let cardDir = repoURL.appendingPathComponent("fill", isDirectory: true)
        let dataDir = cardDir.appendingPathComponent("data", isDirectory: true)
        try checkRepositoryItem(cardDir, expectedType: .typeDirectory)
        try checkRepositoryItem(dataDir, expectedType: .typeDirectory)
        guard fm.fileExists(atPath: dataDir.path) else { return [:] }
        let children = try fm.contentsOfDirectory(at: dataDir, includingPropertiesForKeys: nil, options: [.skipsHiddenFiles])
        var ledgers: [String: [GitHubCardDailyRecord]] = [:]
        for file in children where file.pathExtension == "jsonl" {
            try checkRepositoryItem(file, expectedType: .typeRegular)
            let text = try String(contentsOf: file, encoding: .utf8)
            let parsed = GitHubCardLedger.parseJSONL(text)
            let rows = text.split(whereSeparator: \.isNewline).filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            guard parsed.count == rows.count else { throw GitHubCardPublishError.historicalLedgerUnreadable }
            ledgers[file.lastPathComponent] = parsed
        }
        return ledgers
    }


}
#endif
