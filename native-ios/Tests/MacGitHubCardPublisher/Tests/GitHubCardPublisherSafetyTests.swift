import Foundation
import XCTest
import FillCore
@testable import MacGitHubCardPublisherHarness

/// Runs real `SystemGitCommandRunner` against local temporary bare remotes by injecting
/// `-c url.<mirrorRoot>/.insteadOf=...` ONLY on network transfer subcommands (`ls-remote`,
/// `fetch`, `push`). `git remote get-url origin` remains completely untouched so
/// production URL validation is tested verbatim.
final class RecordingLocalMirrorGitRunner: GitCommandRunning, @unchecked Sendable {
    typealias CommandOverride = @MainActor @Sendable ([String], URL) throws -> GitCommandOutput?

    private let underlying = SystemGitCommandRunner()
    private let mirrorRoot: URL
    private let overrideCommand: CommandOverride?
    private let lock = NSLock()
    private var _recordedArguments: [[String]] = []

    init(mirrorRoot: URL, overrideCommand: CommandOverride? = nil) {
        self.mirrorRoot = mirrorRoot
        self.overrideCommand = overrideCommand
    }

    var recordedArguments: [[String]] {
        lock.lock()
        defer { lock.unlock() }
        return _recordedArguments
    }

    func resetRecordedArguments() {
        lock.lock()
        defer { lock.unlock() }
        _recordedArguments.removeAll()
    }

    private func appendRecorded(_ arguments: [String]) {
        lock.withLock {
            _recordedArguments.append(arguments)
        }
    }

    func run(arguments: [String], in directory: URL) async throws -> GitCommandOutput {
        appendRecorded(arguments)
        if let overridden = try await overrideCommand?(arguments, directory) {
            return overridden
        }

        let effectiveArgs: [String]
        if let first = arguments.first, ["ls-remote", "fetch", "push", "clone"].contains(first) {
            let prefix = mirrorRoot.path.hasSuffix("/") ? mirrorRoot.path : mirrorRoot.path + "/"
            effectiveArgs = [
                "-c", "protocol.allow=never",
                "-c", "protocol.file.allow=always",
                "-c", "url.\(prefix).insteadOf=https://github.com/",
                "-c", "url.\(prefix).insteadOf=git@github.com:",
                "-c", "url.\(prefix).insteadOf=ssh://git@github.com/"
            ] + arguments
        } else {
            effectiveArgs = arguments
        }

        return try await underlying.run(arguments: effectiveArgs, in: directory)
    }
}

// Existing low-level tests use this shorthand. All production calls require a
// frozen plan. Unapproved test setup can only opt in to the four public images.
private extension GitHubCardPublisherStore {
    func publishNow(input: GitHubCardAggregationInput, targetBranch: String? = nil, now: Date = Date(),
                    calendar: Calendar = .current) async -> Result<GitHubCardPublishResult, GitHubCardPublishError> {
        guard config.enabled, !config.publishScope.includesJSONL else { return .failure(.reviewRequired) }
        do {
            let plan = try await preparePlan(input: input, agents: [], now: now, calendar: calendar)
            return await publishNow(input: input, approvedPreview: plan, targetBranch: targetBranch, now: now, calendar: calendar)
        } catch let error as GitHubCardPublishError {
            return .failure(error)
        } catch {
            XCTFail("Unexpected failure preparing isolated Git fixture")
            return .failure(.reviewRequired)
        }
    }
}

@MainActor
final class GitHubCardPublisherSafetyTests: XCTestCase {
    private var tempRoot: URL!
    private var mirrorRoot: URL!
    private var suiteName: String!
    private var defaults: UserDefaults!

    private var shanghaiCalendar: Calendar {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai")!
        cal.locale = Locale(identifier: "en_US_POSIX")
        return cal
    }

    override func setUp() async throws {
        try await super.setUp()
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent("fill-ghcard-safety-\(UUID().uuidString)", isDirectory: true)
        mirrorRoot = tempRoot.appendingPathComponent("mirror", isDirectory: true)
        try FileManager.default.createDirectory(at: mirrorRoot, withIntermediateDirectories: true)

        suiteName = "fill.ghcard.safety.tests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: suiteName)!
        defaults.removePersistentDomain(forName: suiteName)
    }

    override func tearDown() async throws {
        if let suiteName {
            defaults?.removePersistentDomain(forName: suiteName)
        }
        if let tempRoot {
            try? FileManager.default.removeItem(at: tempRoot)
        }
        try await super.tearDown()
    }

    func testAutomaticProfileClonesOnlyIntoAppStorageAndWaitsForReview() async throws {
        let (bare, original, runner, store) = try makeFixture(defaultBranch: "trunk")
        let tip = try runGit(["rev-parse", "HEAD"], in: bare)
        let root = tempRoot.appendingPathComponent("ProfileCards")
        let profile = try await GitHubProfile.resolve { path, query in
            if path == "user" { return "octocat" }
            XCTAssertEqual(path, "repos/octocat/octocat")
            XCTAssertTrue(query.contains(".permissions.push == true"))
            return "OctoCat/octocat\ttrunk"
        }
        store.clearRepositoryFolder()
        let suppressed = await store.findProfile(root: root) {
            XCTFail("A deliberate disconnect may not silently rebind")
            return profile
        }
        XCTAssertFalse(suppressed)
        let found = await store.findProfile(explicit: true, root: root) { profile }
        XCTAssertTrue(found, store.lastStatusMessage ?? "Missing feedback")
        XCTAssertFalse(store.config.enabled)
        XCTAssertFalse(store.isAutomatic)
        XCTAssertEqual(store.config.sanitizedRepository, "octocat/octocat")
        XCTAssertEqual(store.localRepoDisplayPath, root.appendingPathComponent("octocat").path)
        XCTAssertTrue(runner.recordedArguments.contains { $0.first == "clone" })
        let preview = await store.preparePublication(input: makeInput())
        let plan = try XCTUnwrap(preview)
        XCTAssertEqual(plan.branch, "trunk")
        XCTAssertEqual(plan.files.count, 4)
        XCTAssertFalse(runner.recordedArguments.contains { ["push", "add", "commit"].contains($0.first ?? "") })
        XCTAssertEqual(try runGit(["rev-parse", "HEAD"], in: bare), tip)
        let outcome = await store.publishNow(input: makeInput(), approvedPreview: plan, enablesSchedule: true)
        if case .failure(let issue) = outcome { XCTFail(issue.localizedDescription) }
        XCTAssertTrue(store.isAutomatic)
        XCTAssertEqual(try runGit(["rev-parse", "HEAD"], in: original), tip)
        XCTAssertEqual(try runGit(["status", "--porcelain"], in: original), "")
        let changed = try runGit(["diff", "--name-only", tip, "HEAD"], in: bare).split(separator: "\n")
        XCTAssertEqual(Set(changed.map(String.init)), Set(plan.files.map(\.path)))
        print("PROFILE-PROOF managed profile: matched owner, non-main branch, no preapproval writes, 4 reviewed files")
    }

    func testAutomaticProfileRejectsOtherOwnersAndMalformedGitHubResponses() async throws {
        for (login, repo) in [("octocat", "else/octocat\tmain"), ("x", ""), ("octocat", "octocat/test\tmain"),
                              ("bad/name", "bad/name\tmain"), ("-team", "name/name\tmain"),
                              ("octocat", "octocat/octocat\t-f"), ("octocat", "octocat/octocat\tmain\nextra")] {
            do {
                _ = try await GitHubProfile.resolve { path, _ in path == "user" ? login : repo }
                XCTFail("Invalid identity accepted")
            } catch is GitHubCardPublishError {}
        }
        XCTAssertTrue(GitHubProfile.isPersonal("Name/name"))
        XCTAssertFalse(GitHubProfile.isPersonal("a/b"))
        XCTAssertFalse(GitHubProfile.isPersonal("../.."))
    }

    func testAutomaticProfileDoesNotReplaceUserChangesOrFollowALink() async throws {
        let (_, original, runner, store) = try makeFixture()
        let profile = try await GitHubProfile.resolve { path, _ in path == "user" ? "octocat" : "octocat/octocat\tmain" }
        store.clearRepositoryFolder()
        let root = tempRoot.appendingPathComponent("ProfileCards")
        let target = root.appendingPathComponent("octocat")
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: target, withDestinationURL: original)
        let linked = await store.findProfile(explicit: true, root: root) { profile }
        XCTAssertFalse(linked)
        try FileManager.default.removeItem(at: target)
        try FileManager.default.copyItem(at: original, to: target)
        try "private".write(to: target.appendingPathComponent("note"), atomically: true, encoding: .utf8)
        let dirty = await store.findProfile(explicit: true, root: root) { profile }
        XCTAssertFalse(dirty)
        XCTAssertEqual(try String(contentsOf: target.appendingPathComponent("note"), encoding: .utf8), "private")
        XCTAssertFalse(store.hasLocalRepository)
        XCTAssertFalse(runner.recordedArguments.contains { ["clone", "push", "add", "commit"].contains($0.first ?? "") })
    }

    func testNewerLedgerWinsOverLatePreviewAndEqualUpdatesAreFree() throws {
        let store = GitHubCardPublisherStore(defaults: defaults, localOnly: true)
        let record = GitHubCardDailyRecord(date: "2026-12-20", antigravity: 200)
        let late = try XCTUnwrap(GitHubCardPublisherStore.LocalHistoryUpdate(
            existing: [], fresh: [.init(date: "2026-12-19", codex: 100)], revision: store.ledgerRevision))
        store.preserveLocalHistory([record])
        let saved = store.ledgerRevision
        store.commitLocalHistory(late)
        XCTAssertEqual(store.cachedDeviceLedger, [record])
        XCTAssertNil(GitHubCardPublisherStore.LocalHistoryUpdate(
            existing: [record], fresh: [record], revision: saved))
        store.preserveLocalHistory([.init(date: record.date, antigravity: 1)])
        XCTAssertEqual(store.ledgerRevision, saved)
        let reopened = GitHubCardPublisherStore(defaults: defaults, localOnly: true)
        XCTAssertEqual(reopened.cachedDeviceLedger, [record])
    }

    func testPreviewRechecksDeviceAndRepositoryBeforeWritingLocalHistory() throws {
        let store = GitHubCardPublisherStore(defaults: defaults, localOnly: true)
        let record = GitHubCardDailyRecord(date: "2026-12-20", codex: 300)
        let other = GitHubCardDailyRecord(date: "2026-12-20", claudeCode: 900)
        store.config.repository = "octocat/octocat"
        store.config.deviceName = "first"
        store.preserveLocalHistory([record])
        let first = try XCTUnwrap(GitHubCardPublisherStore.LocalHistoryUpdate(
            existing: [record], fresh: [other], revision: store.ledgerRevision))
        store.config.deviceName = "second"
        store.commitLocalHistory(first)
        XCTAssertTrue(store.cachedDeviceLedger.isEmpty)
        let second = try XCTUnwrap(GitHubCardPublisherStore.LocalHistoryUpdate(
            existing: [], fresh: [other], revision: store.ledgerRevision))
        store.config.repository = "second/second"
        store.commitLocalHistory(second)
        XCTAssertTrue(store.cachedDeviceLedger.isEmpty)
        store.config.repository = "octocat/octocat"
        store.config.deviceName = "first"
        store.commitLocalHistory(first)
        XCTAssertEqual(store.cachedDeviceLedger, [record])
    }

    // MARK: - Helpers

    @discardableResult
    private func runGit(_ args: [String], in dir: URL) throws -> String {
        let process = Process()
        process.executableURL = URL(fileURLWithPath: "/usr/bin/git")
        process.arguments = args
        process.currentDirectoryURL = dir
        var env = ProcessInfo.processInfo.environment
        env["LC_ALL"] = "C"
        env["GIT_TERMINAL_PROMPT"] = "0"
        process.environment = env

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        try process.run()
        let outData = outPipe.fileHandleForReading.readDataToEndOfFile()
        let errData = errPipe.fileHandleForReading.readDataToEndOfFile()
        process.waitUntilExit()

        let stdout = String(data: outData, encoding: .utf8) ?? ""
        let stderr = String(data: errData, encoding: .utf8) ?? ""
        if process.terminationStatus != 0 {
            XCTFail("git \(args.joined(separator: " ")) failed (\(process.terminationStatus)): \(stderr)\n\(stdout)")
        }
        return stdout.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    private func makeFixture(
        ownerRepo: String = "octocat/octocat",
        defaultBranch: String = "main",
        remoteURLStyle: String = "https",
        overrideCommand: RecordingLocalMirrorGitRunner.CommandOverride? = nil
    ) throws -> (bareRepo: URL, localRepo: URL, runner: RecordingLocalMirrorGitRunner, store: GitHubCardPublisherStore) {
        let bareRepo = mirrorRoot.appendingPathComponent("\(ownerRepo).git", isDirectory: true)
        try FileManager.default.createDirectory(at: bareRepo.deletingLastPathComponent(), withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: bareRepo, withIntermediateDirectories: true)
        try runGit(["init", "--bare", "-b", defaultBranch], in: bareRepo)

        // Seed initial commit in a temporary clone and push to bare repo
        let seedDir = tempRoot.appendingPathComponent("seed-\(UUID().uuidString)", isDirectory: true)
        try runGit(["clone", bareRepo.path, seedDir.path], in: tempRoot)
        try runGit(["config", "user.name", "Test User"], in: seedDir)
        try runGit(["config", "user.email", "test@example.com"], in: seedDir)
        try runGit(["config", "commit.gpgsign", "false"], in: seedDir)
        try "# Profile\n".write(to: seedDir.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        try runGit(["add", "README.md"], in: seedDir)
        try runGit(["commit", "-m", "initial commit"], in: seedDir)
        try runGit(["push", "-u", "origin", defaultBranch], in: seedDir)
        try runGit(["symbolic-ref", "HEAD", "refs/heads/\(defaultBranch)"], in: bareRepo)

        // Create actual local clone
        let localRepo = tempRoot.appendingPathComponent("local-\(UUID().uuidString)", isDirectory: true)
        try runGit(["clone", bareRepo.path, localRepo.path], in: tempRoot)
        try runGit(["config", "user.name", "Test User"], in: localRepo)
        try runGit(["config", "user.email", "test@example.com"], in: localRepo)
        try runGit(["config", "commit.gpgsign", "false"], in: localRepo)

        let configuredRemoteURL: String
        switch remoteURLStyle {
        case "ssh":
            configuredRemoteURL = "git@github.com:\(ownerRepo).git"
        case "ssh-url":
            configuredRemoteURL = "ssh://git@github.com/\(ownerRepo).git"
        default:
            configuredRemoteURL = "https://github.com/\(ownerRepo).git"
        }
        try runGit(["remote", "set-url", "origin", configuredRemoteURL], in: localRepo)

        let runner = RecordingLocalMirrorGitRunner(mirrorRoot: mirrorRoot, overrideCommand: overrideCommand)
        defaults.set(localRepo.path, forKey: "github-card.repo-path.v1")
        let store = GitHubCardPublisherStore(defaults: defaults, gitRunner: runner)
        store.config.enabled = true
        store.config.repository = ownerRepo
        store.config.deviceName = "Mac"
        return (bareRepo, localRepo, runner, store)
    }

    private func makeDate(day: Int) -> Date {
        shanghaiCalendar.date(from: DateComponents(year: 2026, month: 12, day: day, hour: 10, minute: 0))!
    }

    private func makeInput() -> GitHubCardAggregationInput {
        GitHubCardAggregationInput(settings: AppSettings(usdRate: 7.1, displayCurrency: .usd))
    }

    func testRefusesChangedDefaultBranchEvenWithCachedOriginHead() async throws {
        let (bare, local, runner, store) = try makeFixture()
        try runGit(["branch", "homepage"], in: bare)
        try runGit(["symbolic-ref", "HEAD", "refs/heads/homepage"], in: bare)
        let result = await store.publishNow(input: makeInput(), now: makeDate(day: 15), calendar: shanghaiCalendar)
        guard case .failure = result else { return XCTFail("Remote HEAD changed. Expected a stop.") }
        XCTAssertFalse(FileManager.default.fileExists(atPath: local.appendingPathComponent("fill").path))
        XCTAssertFalse(runner.recordedArguments.contains { ["commit", "push"].contains($0.first ?? "") })
    }

    func testSuccessfulProcessWithoutRemoteUpdateIsNotPublication() async throws {
        let (bare, local, _, store) = try makeFixture { arguments, _ in
            guard arguments.first == "push" else { return nil }
            return GitCommandOutput(exitCode: 0, stdout: "Everything up-to-date", stderr: "")
        }
        let before = try runGit(["rev-parse", "HEAD"], in: bare)
        let result = await store.publishNow(input: makeInput(), now: makeDate(day: 15), calendar: shanghaiCalendar)
        XCTAssertEqual(try runGit(["rev-parse", "HEAD"], in: bare), before)
        XCTAssertNotEqual(try runGit(["rev-parse", "HEAD"], in: local), before)
        guard case .failure = result else { return XCTFail("A successful process is not remote confirmation.") }
        XCTAssertNil(store.config.lastPublishedAt)
        XCTAssertTrue(store.lastStatusIsError)
        XCTAssertTrue(store.lastStatusMessage?.contains("本地提交") == true)
    }

    func testNoImplicitRebaseWhenRemoteMoves() async throws {
        let (bare, local, runner, store) = try makeFixture()
        let before = try runGit(["rev-parse", "HEAD"], in: local)
        let peer = tempRoot.appendingPathComponent("peer", isDirectory: true)
        try runGit(["clone", bare.path, peer.path], in: tempRoot)
        try runGit(["-c", "user.name=Peer", "-c", "user.email=peer@example.com", "commit",
                    "--no-gpg-sign", "--allow-empty", "-m", "another user's work"], in: peer)
        try runGit(["push", "origin", "main"], in: peer)
        let result = await store.publishNow(input: makeInput(), now: makeDate(day: 15), calendar: shanghaiCalendar)
        XCTAssertEqual(try runGit(["rev-parse", "HEAD"], in: local), before)
        XCTAssertFalse(FileManager.default.fileExists(atPath: local.appendingPathComponent("fill").path))
        XCTAssertFalse(runner.recordedArguments.contains { ["add", "commit", "rebase", "push"].contains($0.first ?? "") })
        guard case .failure = result else { return XCTFail("Behind must stop before writing.") }
    }

    func testPriorScheduleCannotWriteToRenamedFolder() async throws {
        let (_, _, runner, store) = try makeFixture(defaultBranch: "profile", remoteURLStyle: "ssh-url")
        let input = makeInput()
        let date = makeDate(day: 15)
        let preview = await store.preparePublication(input: input, now: date, calendar: shanghaiCalendar)
        let plan = try XCTUnwrap(preview)
        let result = await store.publishNow(input: input, approvedPreview: plan, enablesSchedule: true,
                                            now: date, calendar: shanghaiCalendar)
        guard case .success = result else { return XCTFail("Fixture did not enable scheduling") }
        let key = "github-card.schedule-approval.v3"
        let saved = try XCTUnwrap(defaults.data(forKey: key))
        var values = try XCTUnwrap(JSONSerialization.jsonObject(with: saved) as? [String: Any])
        for paths in [nil, ["previous/stats.svg"]] as [[String]?] {
            values["targetPaths"] = paths
            defaults.set(try JSONSerialization.data(withJSONObject: values), forKey: key)
            let updated = GitHubCardPublisherStore(defaults: defaults, gitRunner: runner)
            XCTAssertFalse(updated.isAutomatic)
            XCTAssertTrue(updated.scheduleNeedsReview)
            runner.resetRecordedArguments()
            await updated.evaluateDailyAutoPublishIfNeeded(inputProvider: { input }, now: makeDate(day: 17), calendar: shanghaiCalendar)
            XCTAssertTrue(runner.recordedArguments.isEmpty)
        }
    }

    func testFirstApprovalPublishesNowThenSurvivesRestartAndHonorsPause() async throws {
        let (bare, local, runner, store) = try makeFixture(defaultBranch: "profile", remoteURLStyle: "ssh-url")
        store.config.enabled = false
        store.config.theme = .christmas
        store.config.hideZeroSources = true
        store.preserveLocalHistory([
            .init(date: "2026-12-14", claudeCode: 2_400, codex: 8_000, antigravity: 3_500),
            .init(date: "2026-12-15", codex: 41_000, antigravity: 16_000, estimatedCostUSD: 10)
        ])
        let input = makeInput()
        let date = makeDate(day: 15)
        let before = try runGit(["rev-parse", "HEAD"], in: bare)
        let plan = await store.preparePublication(input: input, now: date, calendar: shanghaiCalendar)
        let reviewed = try XCTUnwrap(plan)
        XCTAssertEqual(reviewed.branch, "profile")
        XCTAssertEqual(reviewed.sourceCommit, before)
        XCTAssertEqual(reviewed.files.count, 4)
        XCTAssertFalse(store.isAutomatic)
        XCTAssertFalse(store.config.enabled)
        XCTAssertFalse(runner.recordedArguments.contains { ["fetch", "ls-remote", "add", "commit", "push"].contains($0.first ?? "") })
        let result = await store.publishNow(input: input, approvedPreview: reviewed, enablesSchedule: true,
                                            now: date, calendar: shanghaiCalendar)
        guard case .success(.published) = result else { return XCTFail("First publish failed: \(result)") }
        let after = try runGit(["rev-parse", "HEAD"], in: bare)
        XCTAssertNotEqual(after, before)
        XCTAssertEqual(after, try runGit(["rev-parse", "HEAD"], in: local))
        XCTAssertEqual(try runGit(["show", "HEAD:README.md"], in: bare), "# Profile")
        for item in reviewed.files {
            let contents = try runGit(["show", "HEAD:\(item.path)"], in: bare)
            XCTAssertEqual(contents, item.contents)
            XCTAssertFalse(contents.contains("API 等值"))
            print("PROFILE-PROOF preview == bare \(item.path) bytes=\(contents.utf8.count)")
        }
        print("PROFILE-PROOF \(runner.recordedArguments.first { $0.first == "push" }!.joined(separator: " "))")
        XCTAssertTrue(store.isAutomatic)
        let next = GitHubCardPublisherStore(defaults: defaults, gitRunner: runner)
        XCTAssertTrue(next.isAutomatic)
        XCTAssertEqual(next.scheduledBranch, "profile")
        XCTAssertEqual(next.nextCheckAt, makeDate(day: 16))
        runner.resetRecordedArguments()
        await next.evaluateDailyAutoPublishIfNeeded(inputProvider: { input }, now: date.addingTimeInterval(86_399), calendar: shanghaiCalendar)
        XCTAssertTrue(runner.recordedArguments.isEmpty)
        next.preserveLocalHistory([.init(date: "2026-12-16", antigravity: 10_000)])
        await next.evaluateDailyAutoPublishIfNeeded(inputProvider: { input }, now: makeDate(day: 16), calendar: shanghaiCalendar)
        let scheduledHead = try runGit(["rev-parse", "HEAD"], in: bare)
        XCTAssertNotEqual(scheduledHead, after)
        XCTAssertEqual(try runGit(["rev-parse", "HEAD^"], in: bare), after)
        XCTAssertEqual(runner.recordedArguments.filter { $0.first == "push" }.count, 1)
        XCTAssertEqual(next.config.lastPublishedAt, makeDate(day: 16))
        print("PROFILE-PROOF first=\(after) restart+24h=\(scheduledHead) commits=2")
        next.pauseSchedule()
        let paused = GitHubCardPublisherStore(defaults: defaults, gitRunner: runner)
        runner.resetRecordedArguments()
        await paused.evaluateDailyAutoPublishIfNeeded(inputProvider: { input }, now: makeDate(day: 17), calendar: shanghaiCalendar)
        XCTAssertFalse(paused.isAutomatic)
        XCTAssertTrue(runner.recordedArguments.isEmpty)
        XCTAssertEqual(try runGit(["rev-parse", "HEAD"], in: bare), scheduledHead)
    }

    func testFailedFirstPushKeepsScheduleOffAndRetryNeverPushesAhead() async throws {
        let (bare, local, runner, store) = try makeFixture { args, _ in
            guard args.first == "push" else { return nil }
            return GitCommandOutput(exitCode: 128, stdout: "", stderr: "Permission denied; fixture-private")
        }
        store.config.enabled = false
        let date = makeDate(day: 15)
        let input = makeInput()
        let plan = await store.preparePublication(input: input, now: date, calendar: shanghaiCalendar)
        let first = await store.publishNow(input: input, approvedPreview: try XCTUnwrap(plan), enablesSchedule: true,
                                           now: date, calendar: shanghaiCalendar)
        guard case .failure(.authOrPermissionFailure) = first else { return XCTFail("\(first)") }
        XCTAssertFalse(store.config.autoPublishDaily)
        XCTAssertFalse(store.config.enabled)
        let commit = try runGit(["rev-parse", "HEAD"], in: local)
        XCTAssertNotEqual(try runGit(["rev-parse", "HEAD"], in: bare), commit)
        let restored = GitHubCardPublisherStore(defaults: defaults, gitRunner: runner)
        let message = try XCTUnwrap(restored.lastStatusMessage)
        XCTAssertTrue(restored.lastStatusIsError)
        XCTAssertTrue(message.contains(commit.prefix(10)))
        XCTAssertTrue(message.contains("推送卡片"))
        XCTAssertFalse(message.contains("fixture-private"))
        runner.resetRecordedArguments()
        let retry = await restored.preparePublication(input: input, now: date, calendar: shanghaiCalendar)
        let second = await restored.publishNow(input: input, approvedPreview: try XCTUnwrap(retry), enablesSchedule: true,
                                               now: date, calendar: shanghaiCalendar)
        XCTAssertEqual(second, .failure(.aheadOfRemote(branch: "main", aheadCount: 1)))
        XCTAssertFalse(runner.recordedArguments.contains { ["push", "commit", "rebase"].contains($0.first ?? "") })
        XCTAssertEqual(try runGit(["rev-parse", "HEAD"], in: local), commit)
    }

    func testLocalReviewBlocksTransfersEvenWithExistingAutomaticApproval() async throws {
        let (bare, local, runner, store) = try makeFixture()
        let input = makeInput()
        let date = makeDate(day: 15)
        let preview = await store.preparePublication(input: input, now: date, calendar: shanghaiCalendar)
        await store.publishNow(input: input, approvedPreview: try XCTUnwrap(preview), enablesSchedule: true, now: date, calendar: shanghaiCalendar)
        let before = try runGit(["rev-parse", "HEAD"], in: bare)
        let offline = GitHubCardPublisherStore(defaults: defaults, gitRunner: runner, localOnly: true)
        XCTAssertTrue(offline.isAutomatic)
        runner.resetRecordedArguments()
        let plan = await offline.preparePublication(input: input, now: makeDate(day: 16), calendar: shanghaiCalendar)
        XCTAssertNotNil(plan)
        await offline.testGitConnection()
        await offline.evaluateDailyAutoPublishIfNeeded(inputProvider: { input }, now: makeDate(day: 16), calendar: shanghaiCalendar)
        let blocked = await offline.publishNow(input: input, approvedPreview: try XCTUnwrap(plan))
        let resolved = await offline.findProfile(explicit: true) {
            XCTFail("Review mode must not invoke the GitHub CLI")
            throw GitHubCardPublishError.localReview
        }
        XCTAssertFalse(resolved)
        XCTAssertEqual(blocked, .failure(.localReview))
        XCTAssertFalse(runner.recordedArguments.contains { ["ls-remote", "fetch", "push", "gc", "add", "commit"].contains($0.first ?? "") })
        XCTAssertEqual(try runGit(["rev-parse", "HEAD"], in: bare), before)
        XCTAssertEqual(try runGit(["status", "--porcelain"], in: local), "")
        print("PROFILE-PROOF local review: no network commands, no commits, clean working tree")
    }

    func testLegacyApprovalAndExpandedScopeRequireNewConfirmation() async throws {
        let (_, _, runner, store) = try makeFixture()
        let input = makeInput()
        let date = makeDate(day: 15)
        store.config.autoPublishDaily = true
        defaults.set(Data("{}".utf8), forKey: "github-card.schedule-approval.v2")
        let old = GitHubCardPublisherStore(defaults: defaults, gitRunner: runner)
        XCTAssertTrue(old.scheduleNeedsReview)
        await old.evaluateDailyAutoPublishIfNeeded(inputProvider: { input }, now: date, calendar: shanghaiCalendar)
        XCTAssertTrue(runner.recordedArguments.isEmpty)
        let plan = await old.preparePublication(input: input, now: date, calendar: shanghaiCalendar)
        await old.publishNow(input: input, approvedPreview: try XCTUnwrap(plan), enablesSchedule: true, now: date, calendar: shanghaiCalendar)
        XCTAssertTrue(old.isAutomatic)
        old.config.publishScope = .imagesAndJSONL
        XCTAssertFalse(old.isAutomatic)
        XCTAssertTrue(old.scheduleNeedsReview)
        runner.resetRecordedArguments()
        await old.evaluateDailyAutoPublishIfNeeded(inputProvider: { input }, now: makeDate(day: 16), calendar: shanghaiCalendar)
        XCTAssertTrue(runner.recordedArguments.isEmpty)
    }

    func testChangedCheckoutAfterReviewAndUnreviewedBranchSwitchCannotPublish() async throws {
        let (_, local, runner, store) = try makeFixture()
        let plan = await store.preparePublication(input: makeInput())
        try runGit(["switch", "-c", "other"], in: local)
        let result = await store.publishNow(input: makeInput(), approvedPreview: try XCTUnwrap(plan), enablesSchedule: true)
        XCTAssertEqual(result, .failure(.branchMismatch(current: "other", expected: "main")))
        try runGit(["switch", "main"], in: local)
        try runGit(["commit", "--allow-empty", "-m", "changed since preview"], in: local)
        let changed = await store.publishNow(input: makeInput(), approvedPreview: try XCTUnwrap(plan), enablesSchedule: true)
        guard case .failure = changed else { return XCTFail("Stale commit allowed") }
        XCTAssertFalse(runner.recordedArguments.contains { ["push", "add", "commit", "ls-remote", "fetch"].contains($0.first ?? "") })
        XCTAssertFalse(store.isAutomatic)
    }

    func testRejectsAmbiguousEffectiveURLsAndMirroringBeforeAnyTransfer() async throws {
        let (_, local, runner, store) = try makeFixture()
        for (key, value) in [("remote.origin.pushurl", "git@github.com:octocat/octocat.git"),
                             ("remote.origin.url", "https://github.com/other/test.git"),
                             ("remote.origin.mirror", "true")] {
            if key.hasSuffix("pushurl") { try runGit(["config", "--add", key, value], in: local) }
            try runGit(["config", "--add", key, value], in: local)
            let result = await store.publishNow(input: makeInput())
            XCTAssertEqual(result, .failure(.unsupportedOrigin))
            await store.testGitConnection()
            XCTAssertTrue(store.lastStatusIsError)
            try runGit(["config", "--unset-all", key, value], in: local)
        }
        XCTAssertFalse(runner.recordedArguments.contains { ["push", "ls-remote", "fetch"].contains($0.first ?? "") })
    }

    func testUnrelatedFileArrivingDuringStagingStopsBeforeCommit() async throws {
        let (bare, local, runner, store) = try makeFixture { args, directory in
            guard args.first == "add" else { return nil }
            try "private".write(to: directory.appendingPathComponent("draft.txt"), atomically: true, encoding: .utf8)
            try self.runGit(["add", "draft.txt"], in: directory)
            return nil
        }
        let result = await store.publishNow(input: makeInput())
        XCTAssertEqual(result, .failure(.dirtyWorkingTree(paths: ["draft.txt"])))
        XCTAssertFalse(runner.recordedArguments.contains { ["commit", "push"].contains($0.first ?? "") })
        XCTAssertEqual(try runGit(["rev-parse", "HEAD"], in: local), try runGit(["rev-parse", "HEAD"], in: bare))
        XCTAssertEqual(try runGit(["show", ":draft.txt"], in: local), "private")
    }

    func testIgnoredSymlinkedAndEditedCardsAreNeverOverwritten() async throws {
        for kind in ["ignored", "linked", "modified"] {
            let (_, local, runner, store) = try makeFixture(ownerRepo: "octocat/\(kind)")
            let dir = local.appendingPathComponent("fill")
            let target = dir.appendingPathComponent("stats.svg")
            let external = tempRoot.appendingPathComponent("outside-\(kind)")
            try "keep".write(to: external, atomically: true, encoding: .utf8)
            if kind == "linked" {
                try FileManager.default.createSymbolicLink(at: dir, withDestinationURL: tempRoot)
            } else {
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                try "hand-edited".write(to: target, atomically: true, encoding: .utf8)
                if kind == "ignored" {
                    try "fill/\n".write(to: local.appendingPathComponent(".git/info/exclude"), atomically: true, encoding: .utf8)
                }
            }
            let result = await store.publishNow(input: makeInput())
            guard case .failure = result else { return XCTFail("Overwrote \(kind)") }
            XCTAssertEqual(try String(contentsOf: external, encoding: .utf8), "keep")
            if kind == "linked" { XCTAssertFalse(FileManager.default.fileExists(atPath: target.path)) }
            else { XCTAssertEqual(try String(contentsOf: target, encoding: .utf8), "hand-edited") }
            XCTAssertFalse(runner.recordedArguments.contains { ["add", "commit", "push"].contains($0.first ?? "") })
        }
    }

    func testNoChangeAdvancesCheckOnlyAndSkipsWritesAcrossRelaunch() async throws {
        let (bare, local, runner, store) = try makeFixture()
        store.config.autoPublishIntervalMinutes = 15
        let input = makeInput()
        let date = makeDate(day: 15)
        let plan = await store.preparePublication(input: input, now: date, calendar: shanghaiCalendar)
        await store.publishNow(input: input, approvedPreview: try XCTUnwrap(plan), enablesSchedule: true,
                               now: date, calendar: shanghaiCalendar)
        let before = try runGit(["rev-parse", "HEAD"], in: bare)
        let file = local.appendingPathComponent("fill/stats.svg")
        let created = try file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        runner.resetRecordedArguments()
        let next = date.addingTimeInterval(900)
        await store.evaluateDailyAutoPublishIfNeeded(inputProvider: { input }, now: next, calendar: shanghaiCalendar)
        XCTAssertFalse(runner.recordedArguments.contains { ["add", "commit", "push"].contains($0.first ?? "") })
        XCTAssertEqual(try file.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate, created)
        XCTAssertEqual(try runGit(["rev-parse", "HEAD"], in: bare), before)
        let restored = GitHubCardPublisherStore(defaults: defaults, gitRunner: runner)
        XCTAssertEqual(restored.config.lastPublishedAt, date)
        XCTAssertEqual(restored.lastCheckedAt, next)
        XCTAssertEqual(restored.nextCheckAt, next.addingTimeInterval(900))
        runner.resetRecordedArguments()
        await restored.evaluateDailyAutoPublishIfNeeded(inputProvider: { input }, now: next.addingTimeInterval(61), calendar: shanghaiCalendar)
        XCTAssertTrue(runner.recordedArguments.isEmpty)
    }

    func testScheduledNetworkFailureIsThrottledAndRecoversWithoutDuplicateCommit() async throws {
        @MainActor final class Network { var online = true }
        let network = Network()
        let (bare, _, runner, store) = try makeFixture { args, _ in
            guard args.first == "ls-remote", !network.online else { return nil }
            return GitCommandOutput(exitCode: 128, stdout: "", stderr: "fatal: Could not resolve host: fixture-private.example.com")
        }
        let input = makeInput()
        let date = makeDate(day: 15)
        let plan = await store.preparePublication(input: input, now: date, calendar: shanghaiCalendar)
        await store.publishNow(input: input, approvedPreview: try XCTUnwrap(plan), enablesSchedule: true,
                               now: date, calendar: shanghaiCalendar)
        let before = try runGit(["rev-parse", "HEAD"], in: bare)
        network.online = false
        runner.resetRecordedArguments()
        let due = makeDate(day: 16)
        await store.evaluateDailyAutoPublishIfNeeded(inputProvider: { input }, now: due, calendar: shanghaiCalendar)
        XCTAssertTrue(store.lastStatusIsError)
        XCTAssertTrue(store.lastStatusMessage?.contains("网络连接失败") == true)
        XCTAssertFalse(store.lastStatusMessage?.contains("fixture-private") == true)
        XCTAssertTrue(store.isAutomatic)
        XCTAssertEqual(store.nextCheckAt, due.addingTimeInterval(600))
        runner.resetRecordedArguments()
        network.online = true
        for offset in [60, 180, 599] {
            await store.evaluateDailyAutoPublishIfNeeded(inputProvider: { input }, now: due.addingTimeInterval(TimeInterval(offset)), calendar: shanghaiCalendar)
        }
        XCTAssertTrue(runner.recordedArguments.isEmpty)
        await store.evaluateDailyAutoPublishIfNeeded(inputProvider: { input }, now: due.addingTimeInterval(600), calendar: shanghaiCalendar)
        XCTAssertEqual(runner.recordedArguments.filter { $0.first == "push" }.count, 1)
        XCTAssertEqual(try runGit(["rev-parse", "HEAD^"], in: bare), before)
        XCTAssertFalse(store.lastStatusIsError)
        print("PROFILE-PROOF network loss: no transfer during cooldown, one verified retry after 600s")
    }

    func testScheduledBranchChangeInvalidatesAuthorizationBeforeRemoteRead() async throws {
        let (_, local, runner, store) = try makeFixture()
        let input = makeInput()
        let date = makeDate(day: 15)
        let plan = await store.preparePublication(input: input, now: date, calendar: shanghaiCalendar)
        await store.publishNow(input: input, approvedPreview: try XCTUnwrap(plan), enablesSchedule: true,
                               now: date, calendar: shanghaiCalendar)
        XCTAssertTrue(store.isAutomatic)
        try runGit(["checkout", "-b", "private-notes"], in: local)
        runner.resetRecordedArguments()
        await store.evaluateDailyAutoPublishIfNeeded(inputProvider: { input }, now: makeDate(day: 16), calendar: shanghaiCalendar)
        XCTAssertTrue(store.scheduleNeedsReview)
        XCTAssertFalse(store.isAutomatic)
        XCTAssertFalse(runner.recordedArguments.contains { ["add","commit","push","ls-remote","fetch"].contains($0.first ?? "") })
        XCTAssertTrue(GitHubCardPublisherStore(defaults: defaults, gitRunner: runner).scheduleNeedsReview)
    }

    func testPublisherRechecksOriginAndScopeAfterFetchBeforeWriting() async throws {
        @MainActor final class Holder { weak var store: GitHubCardPublisherStore? }
        for kind in ["origin", "scope"] {
            let holder = Holder()
            let (_, local, runner, store) = try makeFixture(ownerRepo: "octocat/\(kind)") { args, repo in
                guard args.first == "rev-parse", args.last?.contains("refs/remotes/origin/") == true else { return nil }
                if kind == "origin" {
                    try self.runGit(["remote","set-url","--push","origin","git@github.com:example/another.git"], in: repo)
                } else {
                    holder.store?.config.showAPIValue = true
                }
                return nil
            }
            holder.store = store
            let result = await store.publishNow(input: makeInput())
            guard case .failure = result else { return XCTFail("Missed changed \(kind)") }
            XCTAssertFalse(FileManager.default.fileExists(atPath: local.appendingPathComponent("fill").path))
            XCTAssertFalse(runner.recordedArguments.contains { ["add","commit","push"].contains($0.first ?? "") })
        }
    }

    func testBranchRaceBeforeExplicitPushKeepsTheNewLocalCommitUnpublished() async throws {
        let (bare, local, runner, store) = try makeFixture { args, repo in
            guard args.first == "ls-remote", FileManager.default.fileExists(atPath: repo.appendingPathComponent("fill/stats.svg").path) else { return nil }
            return GitCommandOutput(exitCode: 0, stdout: "ref: refs/heads/docs\tHEAD\n", stderr: "")
        }
        let before = try runGit(["rev-parse", "HEAD"], in: bare)
        let result = await store.publishNow(input: makeInput())
        XCTAssertEqual(result, .failure(.branchMismatch(current: "main", expected: "docs")))
        XCTAssertFalse(runner.recordedArguments.contains { $0.first == "push" })
        XCTAssertEqual(try runGit(["rev-parse", "HEAD"], in: bare), before)
        XCTAssertEqual(try runGit(["rev-parse", "HEAD^"], in: local), before)
        XCTAssertTrue(store.lastStatusMessage?.contains("本地提交") == true)
    }

    func testInvalidBookmarkNeverFallsBackToAPathOrReplacesSelection() async throws {
        let (_, local, runner, store) = try makeFixture()
        defaults.set(Data("unusable".utf8), forKey: "github-card.repo-bookmark.v1")
        let plan = await store.preparePublication(input: makeInput())
        XCTAssertNil(plan)
        XCTAssertTrue(store.lastStatusIsError)
        XCTAssertTrue(store.lastStatusMessage?.contains("授权") == true)
        XCTAssertEqual(store.localRepoDisplayPath, local.path)
        XCTAssertTrue(runner.recordedArguments.isEmpty)
    }

    func testRejectsWrongFolderWithoutChangingThePreviousDestination() async throws {
        let (_, local, runner, store) = try makeFixture()
        let another = tempRoot.appendingPathComponent("other")
        try runGit(["clone",local.path,another.path],in:tempRoot)
        try runGit(["remote","set-url","origin","https://github.com/another-user/another-repo.git"],in:another)
        let accepted = await store.setRepositoryFolder(another)
        XCTAssertFalse(accepted)
        XCTAssertEqual(store.config.repository, "octocat/octocat")
        XCTAssertEqual(store.localRepoDisplayPath, local.path)
        XCTAssertTrue(store.lastStatusMessage?.contains("仓库不匹配") == true)
        XCTAssertFalse(runner.recordedArguments.contains { ["add","commit","push","ls-remote","fetch"].contains($0.first ?? "") })
    }

    // MARK: - 验收 1: 预先暂存无关文件 -> 拒绝且不被提交

    func testRejectsPreStagedUnrelatedFileWithoutCommittingOrPushing() async throws {
        let (bareRepo, localRepo, runner, store) = try makeFixture()
        let beforeLocalHead = try runGit(["rev-parse", "HEAD"], in: localRepo)
        let beforeRemoteHead = try runGit(["rev-parse", "refs/heads/main"], in: bareRepo)

        // Pre-stage an unrelated file
        let unrelated = localRepo.appendingPathComponent("secret-notes.txt")
        try "do not commit me\n".write(to: unrelated, atomically: true, encoding: .utf8)
        try runGit(["add", "secret-notes.txt"], in: localRepo)

        let result = await store.publishNow(input: makeInput(), now: makeDate(day: 15), calendar: shanghaiCalendar)

        guard case .failure(let error) = result else {
            return XCTFail("Expected publish to fail when unrelated file is staged, got \(result)")
        }
        XCTAssertEqual(error, .dirtyWorkingTree(paths: ["secret-notes.txt"]))
        XCTAssertTrue(error.localizedDescription.contains("工作区有无关改动"))
        XCTAssertTrue(error.localizedDescription.contains("secret-notes.txt"))

        // Verify nothing was committed, pushed, stashed, or written to fill/
        XCTAssertEqual(try runGit(["rev-parse", "HEAD"], in: localRepo), beforeLocalHead)
        XCTAssertEqual(try runGit(["rev-parse", "refs/heads/main"], in: bareRepo), beforeRemoteHead)
        XCTAssertEqual(try runGit(["diff", "--cached", "--name-only"], in: localRepo), "secret-notes.txt")
        XCTAssertFalse(FileManager.default.fileExists(atPath: localRepo.appendingPathComponent("fill").path))
        XCTAssertFalse(runner.recordedArguments.contains { $0.first == "commit" || $0.first == "push" })
    }

    func testRejectsUnstagedAndUntrackedUnrelatedFilesWithoutAutostash() async throws {
        let (bareRepo, localRepo, runner, store) = try makeFixture()
        let beforeRemoteHead = try runGit(["rev-parse", "refs/heads/main"], in: bareRepo)

        // Unstaged modification
        try "# Modified locally\n".write(to: localRepo.appendingPathComponent("README.md"), atomically: true, encoding: .utf8)
        let res1 = await store.publishNow(input: makeInput(), now: makeDate(day: 15), calendar: shanghaiCalendar)
        XCTAssertEqual(res1, .failure(.dirtyWorkingTree(paths: ["README.md"])))
        XCTAssertEqual(try runGit(["rev-parse", "refs/heads/main"], in: bareRepo), beforeRemoteHead)

        // Restore README, add untracked unrelated file inside fill/
        try runGit(["checkout", "--", "README.md"], in: localRepo)
        let extraDir = localRepo.appendingPathComponent("fill/data", isDirectory: true)
        try FileManager.default.createDirectory(at: extraDir, withIntermediateDirectories: true)
        try "other\n".write(to: extraDir.appendingPathComponent("other-device.jsonl"), atomically: true, encoding: .utf8)

        let res2 = await store.publishNow(input: makeInput(), now: makeDate(day: 15), calendar: shanghaiCalendar)
        XCTAssertEqual(res2, .failure(.dirtyWorkingTree(paths: ["fill/data/other-device.jsonl"])))
        XCTAssertFalse(runner.recordedArguments.contains { $0.contains("--autostash") })
    }

    // MARK: - 验收 2: 本地有未推送提交 (ahead) -> 拒绝且不推送

    func testRejectsLocalAheadCommitWithChangesAndWithoutChanges() async throws {
        let (bareRepo, localRepo, runner, store) = try makeFixture()

        // First publish cleanly so fill/ files exist on both local & remote
        let initial = await store.publishNow(input: makeInput(), now: makeDate(day: 15), calendar: shanghaiCalendar)
        guard case .success(.published(_, commitCreated: true)) = initial else {
            return XCTFail("Expected initial clean publish to succeed, got \(initial)")
        }
        let syncedRemoteHead = try runGit(["rev-parse", "refs/heads/main"], in: bareRepo)

        // Create an unrelated local unpushed commit (ahead by 1)
        try "local draft\n".write(to: localRepo.appendingPathComponent("draft.md"), atomically: true, encoding: .utf8)
        try runGit(["add", "draft.md"], in: localRepo)
        try runGit(["commit", "-m", "wip: local unpushed commit"], in: localRepo)
        let localHeadWithDraft = try runGit(["rev-parse", "HEAD"], in: localRepo)
        XCTAssertNotEqual(localHeadWithDraft, syncedRemoteHead)

        // Case A: Card data unchanged -> must still reject.
        runner.resetRecordedArguments()
        let resNoChange = await store.publishNow(input: makeInput(), now: makeDate(day: 15), calendar: shanghaiCalendar)
        guard case .failure(let errNoChange) = resNoChange else {
            return XCTFail("Expected ahead rejection when card unchanged, got \(resNoChange)")
        }
        XCTAssertEqual(errNoChange, .aheadOfRemote(branch: "main", aheadCount: 1))
        XCTAssertTrue(errNoChange.localizedDescription.contains("有待推送提交"))
        XCTAssertEqual(try runGit(["rev-parse", "refs/heads/main"], in: bareRepo), syncedRemoteHead)
        XCTAssertEqual(try runGit(["rev-parse", "HEAD"], in: localRepo), localHeadWithDraft)
        XCTAssertFalse(runner.recordedArguments.contains { $0.first == "rebase" || $0.first == "push" })

        // Case B: Card data changed (next day) -> must also reject and not push
        runner.resetRecordedArguments()
        let resWithChange = await store.publishNow(input: makeInput(), now: makeDate(day: 16), calendar: shanghaiCalendar)
        XCTAssertEqual(resWithChange, .failure(.aheadOfRemote(branch: "main", aheadCount: 1)))
        XCTAssertEqual(try runGit(["rev-parse", "refs/heads/main"], in: bareRepo), syncedRemoteHead)
        XCTAssertEqual(try runGit(["rev-parse", "HEAD"], in: localRepo), localHeadWithDraft)
        XCTAssertFalse(runner.recordedArguments.contains { $0.first == "commit" || $0.first == "push" })
    }

    func testAheadCheckRefreshesOriginAndIgnoresAnotherRemoteUpstream() async throws {
        let (bareRepo, localRepo, runner, store) = try makeFixture()
        let beforeRemoteHead = try runGit(["rev-parse", "HEAD"], in: bareRepo)
        try runGit(["commit", "--allow-empty", "-m", "unpublished local commit"], in: localRepo)
        let localHead = try runGit(["rev-parse", "HEAD"], in: localRepo)
        try runGit(["remote", "add", "other", bareRepo.path], in: localRepo)
        try runGit(["update-ref", "refs/remotes/other/main", localHead], in: localRepo)
        try runGit(["branch", "--set-upstream-to=other/main"], in: localRepo)

        // First a stale tracking ref, then an absent one with an unrelated upstream.
        try runGit(["update-ref", "refs/remotes/origin/main", localHead], in: localRepo)
        for refExists in [true, false] {
            if !refExists {
                try runGit(["update-ref", "-d", "refs/remotes/origin/main"], in: localRepo)
            }
            runner.resetRecordedArguments()
            let result = await store.publishNow(input: makeInput(), now: makeDate(day: 15), calendar: shanghaiCalendar)
            XCTAssertEqual(result, .failure(.aheadOfRemote(branch: "main", aheadCount: 1)))
            XCTAssertEqual(try runGit(["rev-parse", "refs/remotes/origin/main"], in: localRepo), beforeRemoteHead)
            XCTAssertEqual(try runGit(["rev-parse", "HEAD"], in: bareRepo), beforeRemoteHead)
            XCTAssertFalse(runner.recordedArguments.contains { $0.contains("@{u}") || $0.first == "push" })
        }
    }

    // MARK: - 验收 3: origin 指向别的仓库或切到非默认分支 / detached HEAD -> 拒绝

    func testRejectsMismatchedOriginAndMissingOrigin() async throws {
        let (bareRepo, localRepo, _, store) = try makeFixture(ownerRepo: "octocat/octocat")
        let beforeRemoteHead = try runGit(["rev-parse", "refs/heads/main"], in: bareRepo)

        // Point origin to a different GitHub repository (HTTPS)
        try runGit(["remote", "set-url", "origin", "https://github.com/otheruser/otherrepo.git"], in: localRepo)
        let resHTTPS = await store.publishNow(input: makeInput(), now: makeDate(day: 15), calendar: shanghaiCalendar)
        guard case .failure(let errHTTPS) = resHTTPS else {
            return XCTFail("Expected repositoryMismatch, got \(resHTTPS)")
        }
        XCTAssertEqual(errHTTPS, .repositoryMismatch(expected: "octocat/octocat", actual: "otheruser/otherrepo"))
        XCTAssertTrue(errHTTPS.localizedDescription.contains("仓库不匹配"))

        // Point origin to a different GitHub repository (SSH)
        try runGit(["remote", "set-url", "origin", "git@github.com:otheruser/otherrepo.git"], in: localRepo)
        let resSSH = await store.publishNow(input: makeInput(), now: makeDate(day: 15), calendar: shanghaiCalendar)
        XCTAssertEqual(resSSH, .failure(.repositoryMismatch(expected: "octocat/octocat", actual: "otheruser/otherrepo")))

        // Point origin to non-GitHub host with same owner/repo
        try runGit(["remote", "set-url", "origin", "https://gitlab.com/octocat/octocat.git"], in: localRepo)
        let resNonGH = await store.publishNow(input: makeInput(), now: makeDate(day: 15), calendar: shanghaiCalendar)
        XCTAssertEqual(resNonGH, .failure(.unsupportedOrigin))

        // Remove origin remote
        try runGit(["remote", "remove", "origin"], in: localRepo)
        let resMissing = await store.publishNow(input: makeInput(), now: makeDate(day: 15), calendar: shanghaiCalendar)
        guard case .failure(let errMissing) = resMissing else {
            return XCTFail("Expected originRemoteMissing, got \(resMissing)")
        }
        XCTAssertEqual(errMissing, .originRemoteMissing)
        XCTAssertTrue(errMissing.localizedDescription.contains("仓库不匹配"))
        XCTAssertEqual(try runGit(["rev-parse", "refs/heads/main"], in: bareRepo), beforeRemoteHead)
    }

    func testRejectsNonDefaultBranchAndDetachedHeadAndSupportsExplicitBranch() async throws {
        let (bareRepo, localRepo, _, store) = try makeFixture(defaultBranch: "main")
        let beforeRemoteHead = try runGit(["rev-parse", "refs/heads/main"], in: bareRepo)

        // Switch to a non-default branch
        try runGit(["checkout", "-b", "feature/wip"], in: localRepo)
        let resNonDefault = await store.publishNow(input: makeInput(), now: makeDate(day: 15), calendar: shanghaiCalendar)
        guard case .failure(let errBranch) = resNonDefault else {
            return XCTFail("Expected branchMismatch, got \(resNonDefault)")
        }
        XCTAssertEqual(errBranch, .branchMismatch(current: "feature/wip", expected: "main"))
        XCTAssertTrue(errBranch.localizedDescription.contains("分支不对"))

        // Switch to detached HEAD
        try runGit(["checkout", "--detach", "HEAD"], in: localRepo)
        let resDetached = await store.publishNow(input: makeInput(), now: makeDate(day: 15), calendar: shanghaiCalendar)
        guard case .failure(let errDetached) = resDetached else {
            return XCTFail("Expected detachedHead, got \(resDetached)")
        }
        XCTAssertEqual(errDetached, .detachedHead)
        XCTAssertTrue(errDetached.localizedDescription.contains("分支不对"))
        XCTAssertTrue(errDetached.localizedDescription.contains("detached HEAD"))
        XCTAssertEqual(try runGit(["rev-parse", "refs/heads/main"], in: bareRepo), beforeRemoteHead)

        // Explicitly configured targetBranch mismatches when on main
        try runGit(["checkout", "main"], in: localRepo)
        let resExplicitMismatch = await store.publishNow(
            input: makeInput(),
            targetBranch: "release",
            now: makeDate(day: 15),
            calendar: shanghaiCalendar
        )
        XCTAssertEqual(resExplicitMismatch, .failure(.branchMismatch(current: "main", expected: "release")))
    }

    // MARK: - Four images by default, restricted commit and push

    func testCleanRepositoryPublishesOnlyFourImagesByDefaultWithHTTPSAndSSH() async throws {
        for style in ["https", "ssh"] {
            let (bareRepo, localRepo, runner, store) = try makeFixture(
                ownerRepo: "OctoCat/Profile-\(style.uppercased())",
                defaultBranch: "main",
                remoteURLStyle: style
            )
            // Also delete local origin/HEAD on the SSH run to verify `ls-remote --symref` fallback
            if style == "ssh" {
                try runGit(["remote", "set-head", "origin", "-d"], in: localRepo)
            }
            try runGit(["config", "push.followTags", "true"], in: localRepo)
            try runGit(["tag", "-a", "local-only", "-m", "local tag"], in: localRepo)

            let res = await store.publishNow(input: makeInput(), now: makeDate(day: 15), calendar: shanghaiCalendar)
            guard case .success(.published(_, commitCreated: true)) = res else {
                return XCTFail("Expected clean publish (\(style)) to succeed, got \(res)")
            }

            // Remote HEAD must match local HEAD
            let localHead = try runGit(["rev-parse", "HEAD"], in: localRepo)
            let remoteHead = try runGit(["rev-parse", "refs/heads/main"], in: bareRepo)
            XCTAssertEqual(localHead, remoteHead)
            XCTAssertEqual(try runGit(["tag", "--list"], in: bareRepo), "")

            // Commit must contain only the four SVGs.
            let committedFiles = Set(
                try runGit(["show", "--name-only", "--pretty=format:", "HEAD"], in: bareRepo)
                    .split(whereSeparator: \.isNewline)
                    .map(String.init)
                    .filter { !$0.isEmpty }
            )
            let expectedFiles: Set<String> = [
                "fill/stats.svg",
                "fill/stats-dark.svg",
                "fill/daily.svg",
                "fill/daily-dark.svg"
            ]
            XCTAssertEqual(committedFiles, expectedFiles)

            // Audit exact git commands executed
            let commands = runner.recordedArguments
            let commitCmd = commands.first { $0.first == "commit" }
            XCTAssertNotNil(commitCmd)
            XCTAssertTrue(commitCmd?.contains("--only") == true)
            XCTAssertTrue(commitCmd?.contains("--") == true)
            for file in expectedFiles {
                XCTAssertTrue(commitCmd?.contains(file) == true, "Missing pathspec \(file) in \(String(describing: commitCmd))")
            }

            XCTAssertFalse(commands.contains { $0.first == "rebase" })
            XCTAssertTrue(commands.contains { $0.first == "ls-remote" && $0.contains("--symref") })
            XCTAssertFalse(commands.contains { $0.contains("--autostash") })

            let pushCmd = commands.first { $0.first == "push" }
            XCTAssertEqual(pushCmd, ["push", "--no-follow-tags", "--no-recurse-submodules", "origin", "\(localHead):refs/heads/main"])
            XCTAssertFalse(commands.contains { $0 == ["push"] })
            XCTAssertFalse(commands.contains { $0.contains("--force") || $0.contains("-f") || $0.contains("--force-with-lease") })

            // Second publish with unchanged data -> upToDate without commit, rebase, or push.
            runner.resetRecordedArguments()
            let resUpToDate = await store.publishNow(input: makeInput(), now: makeDate(day: 15), calendar: shanghaiCalendar)
            guard case .success(.upToDate) = resUpToDate else {
                return XCTFail("Expected upToDate on unchanged data, got \(resUpToDate)")
            }
            XCTAssertFalse(runner.recordedArguments.contains { $0.first == "commit" || $0.first == "rebase" || $0.first == "push" })
            XCTAssertEqual(try runGit(["rev-parse", "refs/heads/main"], in: bareRepo), remoteHead)
        }
    }

    func testDetailsRequireConfirmationAndMatchThePreviewWithPrivateHistoryPreserved() async throws {
        let (bareRepo, localRepo, _, store) = try makeFixture()
        let dataDirectory = localRepo.appendingPathComponent("fill/data", isDirectory: true)
        try FileManager.default.createDirectory(at: dataDirectory, withIntermediateDirectories: true)
        let legacyPath = "fill/data/Mac.jsonl"
        let legacy = """
        {"date":"2026-12-15","codex":1000000,"cursor":900000,"estimated_cost_usd":42.5}
        """
        let legacyURL = localRepo.appendingPathComponent(legacyPath)
        try legacy.write(to: legacyURL, atomically: true, encoding: .utf8)
        try runGit(["add", "--", legacyPath], in: localRepo)
        try runGit(["commit", "-m", "seed old daily file"], in: localRepo)
        let gitArg = "-c"
        let mapping = "url.\(mirrorRoot.path)/.insteadOf=https://github.com/"
        try runGit([gitArg, mapping, "push", "origin", "main"], in: localRepo)

        store.config.visibleSources = [.codex]
        store.config.showAPIValue = false
        store.config.publishScope = .imagesAndJSONL
        let now = makeDate(day: 15)
        let unconfirmed = await store.publishNow(input: makeInput(), now: now, calendar: shanghaiCalendar)
        XCTAssertEqual(unconfirmed, .failure(.reviewRequired))

        let preview = await store.preparePublication(
            input: makeInput(), availableThirdPartyAgents: [], now: now, calendar: shanghaiCalendar
        )
        let reviewed = try XCTUnwrap(preview)
        XCTAssertTrue(reviewed.containsExistingDetails)
        XCTAssertEqual(reviewed.bundle.summary.cumulativeTokens, 1_000_000)
        XCTAssertEqual(reviewed.files.count, 5)
        let result = await store.publishNow(
            input: makeInput(), approvedPreview: reviewed, now: now, calendar: shanghaiCalendar
        )
        guard case .success(.published) = result else { return XCTFail("Expected the confirmed file list to publish.") }
        let jsonl = try runGit(["show", "HEAD:fill/usage.jsonl"], in: bareRepo)
        XCTAssertEqual(jsonl, reviewed.bundle.publicJSONL?.trimmingCharacters(in: .newlines))
        XCTAssertTrue(jsonl.contains("\"codex\":1000000"))
        XCTAssertFalse(jsonl.contains("cursor"))
        XCTAssertFalse(jsonl.contains("cost"))
        XCTAssertEqual(try String(contentsOf: legacyURL, encoding: .utf8), legacy)
        XCTAssertEqual(store.cachedDeviceLedger.first?.cursor, 900_000)

        store.config.publishScope = .images
        let next = await store.preparePublication(
            input: makeInput(), availableThirdPartyAgents: [], now: makeDate(day: 16), calendar: shanghaiCalendar
        )
        let imagesOnly = try XCTUnwrap(next)
        XCTAssertTrue(imagesOnly.containsExistingDetails)
        XCTAssertEqual(imagesOnly.files.count, 4)
        XCTAssertNil(imagesOnly.bundle.publicJSONL)
        let reloaded = GitHubCardPublisherStore(defaults: defaults)
        XCTAssertEqual(reloaded.cachedDeviceLedger.first?.cursor, 900_000)
    }

    func testStaleDisclosureCannotPublishExpandedSettingsAndPushURLIsValidated() async throws {
        let (bareRepo, localRepo, _, store) = try makeFixture()
        let before = try runGit(["rev-parse", "HEAD"], in: bareRepo)
        let now = makeDate(day: 15)
        let preview = await store.preparePublication(
            input: makeInput(), availableThirdPartyAgents: [], now: now, calendar: shanghaiCalendar
        )
        let reviewed = try XCTUnwrap(preview)
        store.config.showAPIValue = true
        let stale = await store.publishNow(input: makeInput(), approvedPreview: reviewed, now: now, calendar: shanghaiCalendar)
        XCTAssertEqual(stale, .failure(.reviewRequired))
        XCTAssertEqual(try runGit(["rev-parse", "HEAD"], in: bareRepo), before)

        try runGit(["remote", "set-url", "--push", "origin", "https://github.com/example/not-the-profile.git"], in: localRepo)
        let mismatched = await store.publishNow(input: makeInput(), now: now, calendar: shanghaiCalendar)
        XCTAssertEqual(mismatched, .failure(.repositoryMismatch(expected: "octocat/octocat", actual: "example/not-the-profile")))
        XCTAssertEqual(try runGit(["rev-parse", "HEAD"], in: bareRepo), before)
    }

    func testPushRejectsAnAdditionalLocalCommitCreatedAfterPreflight() async throws {
        let (bareRepo, localRepo, runner, store) = try makeFixture { arguments, directory in
            guard Array(arguments.prefix(2)) == ["cat-file", "commit"] else { return nil }
            try self.runGit(["commit", "--allow-empty", "-m", "extra local commit"], in: directory)
            return nil
        }
        let before = try runGit(["rev-parse", "HEAD"], in: bareRepo)
        let result = await store.publishNow(input: makeInput(), now: makeDate(day: 15), calendar: shanghaiCalendar)

        XCTAssertEqual(result, .failure(.publicationCommitMismatch))
        XCTAssertEqual(try runGit(["rev-list", "--count", "\(before)..HEAD"], in: localRepo), "2")
        XCTAssertEqual(try runGit(["rev-parse", "HEAD"], in: bareRepo), before)
        XCTAssertFalse(runner.recordedArguments.contains { $0.first == "push" })
    }

    func testPushRejectsAnUnexpectedPathOrChangedPreviewBytesInTheOnlyCommit() async throws {
        for (repository, tamperedPath) in [
            ("octocat/extra-path", "draft.txt"),
            ("octocat/rewritten-card", "fill/stats.svg")
        ] {
            let (bareRepo, localRepo, runner, store) = try makeFixture(ownerRepo: repository) { arguments, directory in
                guard Array(arguments.prefix(2)) == ["cat-file", "commit"] else { return nil }
                try "synthetic draft\n".write(to: directory.appendingPathComponent(tamperedPath), atomically: true, encoding: .utf8)
                try self.runGit(["add", "--", tamperedPath], in: directory)
                try self.runGit(["commit", "--amend", "--no-edit"], in: directory)
                return nil
            }
            let before = try runGit(["rev-parse", "HEAD"], in: bareRepo)
            let now = makeDate(day: 15)
            let preview = await store.preparePublication(
                input: makeInput(), availableThirdPartyAgents: [], now: now, calendar: shanghaiCalendar
            )
            let reviewed = try XCTUnwrap(preview)

            let result = await store.publishNow(input: makeInput(), approvedPreview: reviewed, now: now, calendar: shanghaiCalendar)

            XCTAssertEqual(result, .failure(.publicationCommitMismatch))
            XCTAssertEqual(try runGit(["rev-list", "--count", "\(before)..HEAD"], in: localRepo), "1")
            XCTAssertEqual(try runGit(["rev-parse", "HEAD"], in: bareRepo), before)
            XCTAssertFalse(runner.recordedArguments.contains { $0.first == "push" })
        }
    }

    func testPushUsesTheVerifiedCommitWhenTheLocalBranchMoves() async throws {
        let (bareRepo, localRepo, runner, store) = try makeFixture { arguments, directory in
            guard arguments.first == "push" else { return nil }
            let path = "unpublished-draft.txt"
            try "synthetic draft\n".write(to: directory.appendingPathComponent(path), atomically: true, encoding: .utf8)
            try self.runGit(["add", "--", path], in: directory)
            try self.runGit(["commit", "-m", "local commit after verification"], in: directory)
            return nil
        }
        let before = try runGit(["rev-parse", "HEAD"], in: bareRepo)
        let result = await store.publishNow(input: makeInput(), now: makeDate(day: 15), calendar: shanghaiCalendar)

        guard case .success(.published) = result else { return XCTFail("Expected the verified commit to publish.") }
        let published = try runGit(["rev-parse", "HEAD"], in: bareRepo)
        XCTAssertEqual(published, try runGit(["rev-parse", "HEAD^"], in: localRepo))
        XCTAssertEqual(try runGit(["rev-list", "--count", "\(before)..HEAD"], in: bareRepo), "1")
        XCTAssertFalse(try runGit(["ls-tree", "--name-only", "HEAD"], in: bareRepo).contains("unpublished-draft.txt"))
        XCTAssertEqual(runner.recordedArguments.first(where: { $0.first == "push" })?.last, "\(published):refs/heads/main")
    }

    func testConnectionStatusOmitsURLSecretsAndGitOutputOnFailure() async throws {
        let remote = "https://fixture-user:fixture-password@github.com/octocat/octocat.git?token=fixture-query#fixture-fragment"
        let (_, _, _, successStore) = try makeFixture(ownerRepo: "octocat/status-success") { arguments, _ in
            switch arguments.first {
            case "remote": return GitCommandOutput(exitCode: 0, stdout: remote, stderr: "")
            case "ls-remote": return GitCommandOutput(exitCode: 0, stdout: "", stderr: "")
            default: return nil
            }
        }
        await successStore.testGitConnection()
        let successStatus = try XCTUnwrap(successStore.lastStatusMessage)
        XCTAssertTrue(successStore.lastStatusIsError)
        XCTAssertTrue(successStatus.contains("仓库不匹配"))
        XCTAssertFalse(successStatus.contains("fixture-"))

        let (_, _, _, failingStore) = try makeFixture(ownerRepo: "octocat/status-failure") { arguments, _ in
            guard arguments.first == "ls-remote" else { return nil }
            return GitCommandOutput(
                exitCode: 128, stdout: "fixture-private-value",
                stderr: "fatal: Authentication failed for '\(remote)'"
            )
        }
        await failingStore.testGitConnection()
        let failureStatus = try XCTUnwrap(failingStore.lastStatusMessage)
        XCTAssertTrue(failureStatus.contains("Git 认证或仓库权限失败"))
        XCTAssertTrue(failureStatus.contains("128"))
        XCTAssertFalse(failureStatus.contains("fixture-"))
    }

    // MARK: - Never rewrite a diverged or behind checkout

    func testConflictingRemoteUpdateStopsBeforeEditingTheWorkingTree() async throws {
        let (bareRepo, localRepo, _, store) = try makeFixture()

        // 1. Initial publish so fill/stats.svg exists on remote
        let initial = await store.publishNow(input: makeInput(), now: makeDate(day: 15), calendar: shanghaiCalendar)
        guard case .success(.published(_, commitCreated: true)) = initial else {
            return XCTFail("Expected initial publish to succeed, got \(initial)")
        }

        // 2. Conflicting update pushed to bareRepo from another clone
        let peerDir = tempRoot.appendingPathComponent("peer-\(UUID().uuidString)", isDirectory: true)
        try runGit(["clone", bareRepo.path, peerDir.path], in: tempRoot)
        try runGit(["config", "user.name", "Peer"], in: peerDir)
        try runGit(["config", "user.email", "peer@example.com"], in: peerDir)
        try runGit(["config", "commit.gpgsign", "false"], in: peerDir)
        try "<svg>conflicting remote edit</svg>\n".write(
            to: peerDir.appendingPathComponent("fill/stats.svg"),
            atomically: true,
            encoding: .utf8
        )
        try runGit(["add", "fill/stats.svg"], in: peerDir)
        try runGit(["commit", "-m", "remote conflicting svg change"], in: peerDir)
        try runGit(["push", "origin", "main"], in: peerDir)

        let before = try runGit(["rev-parse", "HEAD"], in: localRepo)
        let conflictRes = await store.publishNow(input: makeInput(), now: makeDate(day: 16), calendar: shanghaiCalendar)
        XCTAssertEqual(conflictRes, .failure(.behindRemote(branch: "main")))
        XCTAssertEqual(try runGit(["rev-parse", "HEAD"], in: localRepo), before)
        XCTAssertEqual(try runGit(["status", "--porcelain"], in: localRepo), "")
        let gitDir = localRepo.appendingPathComponent(".git", isDirectory: true)
        XCTAssertFalse(FileManager.default.fileExists(atPath: gitDir.appendingPathComponent("rebase-merge").path))
        XCTAssertFalse(FileManager.default.fileExists(atPath: gitDir.appendingPathComponent("rebase-apply").path))
    }

    // MARK: - Unit Tests for Pure Parsers

    func testURLAndPorcelainZParsers() {
        XCTAssertEqual(GitHubCardPublisherStore.parseGitHubRepository(from: "git@github.com:octocat/Hello-World.git"), "octocat/Hello-World")
        XCTAssertEqual(GitHubCardPublisherStore.parseGitHubRepository(from: "git@github.com:octocat/Hello-World"), "octocat/Hello-World")
        XCTAssertEqual(GitHubCardPublisherStore.parseGitHubRepository(from: "ssh://git@github.com/octocat/Hello-World.git"), "octocat/Hello-World")
        XCTAssertEqual(GitHubCardPublisherStore.parseGitHubRepository(from: "https://github.com/octocat/Hello-World.git"), "octocat/Hello-World")
        XCTAssertEqual(GitHubCardPublisherStore.parseGitHubRepository(from: "https://github.com/octocat/Hello-World/"), "octocat/Hello-World")
        XCTAssertEqual(GitHubCardPublisherStore.parseGitHubRepository(from: "https://user:secret@github.com/octocat/Hello-World.git"), "octocat/Hello-World")
        XCTAssertNil(GitHubCardPublisherStore.parseGitHubRepository(from: "https://gitlab.com/octocat/Hello-World.git"))
        XCTAssertNil(GitHubCardPublisherStore.parseGitHubRepository(from: "https://github.com/octocat/Hello-World/extra"))
        XCTAssertEqual(
            GitHubCardPublisherStore.sanitizedRemoteDescription("https://user:fixture-secret@github.com/a/b.git?token=fixture-query#fixture-fragment"),
            "https://github.com/a/b.git"
        )
        XCTAssertEqual(
            GitHubCardPublisherStore.sanitizedRemoteDescription("private-user@github.com:a/b.git"),
            "github.com:a/b.git"
        )
        XCTAssertEqual(GitHubCardPublisherStore.sanitizedRemoteDescription("invalid address with fixture-secret"), "origin")

        let allowed: Set<String> = [
            "fill/stats.svg",
            "fill/stats-dark.svg",
            "fill/daily.svg",
            "fill/daily-dark.svg",
            "fill/data/Mac.jsonl"
        ]
        let porcelainClean = " M fill/stats.svg\0?? fill/data/Mac.jsonl\0"
        XCTAssertEqual(GitHubCardPublisherStore.parseUnexpectedPorcelainZPaths(porcelainClean, allowedFiles: allowed), [])

        let porcelainDirty = " M fill/stats.svg\0R  new name.txt\0old name.txt\0?? 中文 笔记.md\0"
        XCTAssertEqual(
            GitHubCardPublisherStore.parseUnexpectedPorcelainZPaths(porcelainDirty, allowedFiles: allowed),
            ["new name.txt", "old name.txt", "中文 笔记.md"]
        )

        let symref = "ref: refs/heads/master\tHEAD\n1234567890abcdef\tHEAD\n"
        XCTAssertEqual(GitHubCardPublisherStore.parseDefaultBranch(fromSymrefOutput: symref), "master")
    }
}
