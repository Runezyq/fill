#if os(macOS)
import Foundation
import TokenfieldCore

extension GitHubCardPublisherStore {
    // MARK: - Pre-Publish Safety Validators

    /// Parses a GitHub remote URL (SSH or HTTPS) into normalized `owner/repo`.
    /// Returns `nil` if the URL is not a valid GitHub repository URL.
    nonisolated static func parseGitHubRepository(from remoteURL: String) -> String? {
        let trimmed = remoteURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        let host: String
        let rawPath: String

        if trimmed.contains("://") {
            guard let components = URLComponents(string: trimmed),
                  let scheme = components.scheme?.lowercased(),
                  ["https", "http", "ssh", "git"].contains(scheme),
                  let urlHost = components.host else {
                return nil
            }
            host = urlHost.lowercased()
            rawPath = components.path
        } else if let colonIndex = trimmed.firstIndex(of: ":") {
            let hostAndUser = String(trimmed[..<colonIndex])
            let afterColon = String(trimmed[trimmed.index(after: colonIndex)...])
            if let atIndex = hostAndUser.lastIndex(of: "@") {
                host = String(hostAndUser[hostAndUser.index(after: atIndex)...]).lowercased()
            } else {
                host = hostAndUser.lowercased()
            }
            rawPath = afterColon
        } else {
            return nil
        }

        guard host == "github.com" || host == "www.github.com" else {
            return nil
        }

        var path = rawPath.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        if path.lowercased().hasSuffix(".git") {
            path = String(path.dropLast(4))
        }
        path = path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))

        let parts = path.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
        guard parts.count == 2 else { return nil }
        let owner = parts[0]
        let repo = parts[1]
        let allowed = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789._-")
        guard !owner.isEmpty, !repo.isEmpty,
              owner != ".", owner != "..", repo != ".", repo != "..",
              owner.unicodeScalars.allSatisfy({ allowed.contains($0) }),
              repo.unicodeScalars.allSatisfy({ allowed.contains($0) }) else {
            return nil
        }
        return "\(owner)/\(repo)"
    }

    /// Strips credentials, queries, and fragments from recognizable remote addresses.
    nonisolated static func sanitizedRemoteDescription(_ remoteURL: String) -> String {
        let trimmed = remoteURL.trimmingCharacters(in: .whitespacesAndNewlines)
        guard trimmed.rangeOfCharacter(from: .controlCharacters) == nil else { return "origin" }
        if trimmed.contains("://") {
            guard var components = URLComponents(string: trimmed),
                  let scheme = components.scheme?.lowercased(),
                  ["https", "http", "ssh", "git"].contains(scheme),
                  components.host?.isEmpty == false else { return "origin" }
            components.user = nil
            components.password = nil
            components.query = nil
            components.fragment = nil
            return components.string ?? "origin"
        }

        let address = trimmed.prefix { $0 != "?" && $0 != "#" }
        guard let separator = address.firstIndex(of: ":") else { return "origin" }
        let host = address[..<separator].split(separator: "@").last ?? ""
        let path = address[address.index(after: separator)...]
        let hostCharacters = CharacterSet(charactersIn: "abcdefghijklmnopqrstuvwxyzABCDEFGHIJKLMNOPQRSTUVWXYZ0123456789.-")
        let pathCharacters = hostCharacters.union(CharacterSet(charactersIn: "/_"))
        guard !host.isEmpty, host.unicodeScalars.allSatisfy({ hostCharacters.contains($0) }),
              !path.isEmpty, path.unicodeScalars.allSatisfy({ pathCharacters.contains($0) }) else { return "origin" }
        return "\(host):\(path)"
    }

    /// Parses `git status --porcelain=v1 -z -uall` output and returns any paths outside `allowedFiles`.
    nonisolated static func parseUnexpectedPorcelainZPaths(
        _ output: String,
        allowedFiles: Set<String>
    ) -> [String] {
        let tokens = output.split(separator: "\0", omittingEmptySubsequences: true)
        var unexpected: [String] = []
        var seen: Set<String> = []

        func recordIfUnexpected(_ path: String) {
            guard !path.isEmpty, !allowedFiles.contains(path), seen.insert(path).inserted else { return }
            unexpected.append(path)
        }

        var i = 0
        while i < tokens.count {
            let entry = tokens[i]
            guard entry.count >= 4 else {
                i += 1
                continue
            }
            let x = entry[entry.startIndex]
            let y = entry[entry.index(after: entry.startIndex)]
            let path1 = String(entry.dropFirst(3))
            recordIfUnexpected(path1)

            if x == "R" || x == "C" || y == "R" || y == "C" {
                if i + 1 < tokens.count {
                    let path2 = String(tokens[i + 1])
                    recordIfUnexpected(path2)
                }
                i += 2
            } else {
                i += 1
            }
        }
        return unexpected
    }

    /// Extracts the default branch name from `git ls-remote --symref origin HEAD` stdout.
    nonisolated static func parseDefaultBranch(fromSymrefOutput output: String) -> String? {
        for rawLine in output.split(whereSeparator: \.isNewline) {
            let line = rawLine.trimmingCharacters(in: .whitespacesAndNewlines)
            guard line.hasPrefix("ref: ") else { continue }
            let rest = String(line.dropFirst(5))
            let fields = rest.split(whereSeparator: { $0 == "\t" || $0 == " " }).map(String.init)
            guard fields.count >= 2, fields[1] == "HEAD" else { continue }
            let ref = fields[0]
            let prefix = "refs/heads/"
            if ref.hasPrefix(prefix) {
                let branch = String(ref.dropFirst(prefix.count))
                if !branch.isEmpty {
                    return branch
                }
            }
        }
        return nil
    }

    func checkedGit(_ arguments: [String], in repo: URL) async throws -> String {
        let output = try await gitRunner.run(arguments: arguments, in: repo)
        guard output.exitCode == 0 else {
            throw classifyGitError(step: "git \(arguments[0])", output: output)
        }
        return output.stdout
    }

    func validateRoot(_ repo: URL) async throws {
        guard FileManager.default.fileExists(atPath: repo.appendingPathComponent(".git").path) else {
            throw GitHubCardPublishError.notAGitRepository
        }
        let root = try await gitRunner.run(arguments: ["rev-parse", "--show-toplevel"], in: repo)
        guard root.exitCode == 0, root.stdout.hasSuffix("\n"),
              URL(fileURLWithPath: String(root.stdout.dropLast())).resolvingSymlinksInPath().path
                == repo.resolvingSymlinksInPath().path else {
            throw GitHubCardPublishError.notAGitRepository
        }
    }

    /// Check the effective URLs Git will use, including any pushInsteadOf changes.
    /// Never display arbitrary raw Git output (which may contain credentials).
    func discoverRepository(in repo: URL) async throws -> String {
        try await validateRoot(repo)
        let origin = try await gitRunner.run(arguments: ["remote", "get-url", "--all", "origin"], in: repo)
        guard origin.exitCode == 0 else { throw GitHubCardPublishError.originRemoteMissing }
        let slug = try Self.singleOrigin(origin.stdout)
        let push = try await checkedGit(["remote", "get-url", "--push", "--all", "origin"], in: repo)
        let destination = try Self.singleOrigin(push)
        guard destination.lowercased() == slug.lowercased() else {
            throw GitHubCardPublishError.repositoryMismatch(expected: slug, actual: destination)
        }
        let mirror = try await gitRunner.run(arguments: ["config", "--bool", "--get", "remote.origin.mirror"], in: repo)
        guard mirror.exitCode == 1 || (mirror.exitCode == 0 && mirror.stdout == "false\n") else {
            throw GitHubCardPublishError.unsupportedOrigin
        }
        return slug
    }

    private nonisolated static func singleOrigin(_ output: String) throws -> String {
        let url = output.hasSuffix("\n") ? String(output.dropLast()) : output
        guard !url.isEmpty else { throw GitHubCardPublishError.originRemoteMissing }
        guard url.range(of: #"^(?:https://github\.com/|ssh://git@github\.com/|git@github\.com:)[A-Za-z0-9._-]+/[A-Za-z0-9._-]+/?\z"#,
                        options: [.regularExpression, .caseInsensitive]) != nil,
              let slug = parseGitHubRepository(from: url) else {
            throw GitHubCardPublishError.unsupportedOrigin
        }
        return slug
    }

    func validateOriginRepository(expected: String, in repo: URL) async throws {
        let slug = try await discoverRepository(in: repo)
        guard slug.lowercased() == expected.lowercased() else {
            throw GitHubCardPublishError.repositoryMismatch(expected: expected, actual: slug)
        }
    }

    func validateCurrentBranch(configuredBranch: String?, in repoURL: URL) async throws -> String {
        let out = try await gitRunner.run(arguments: ["symbolic-ref", "--quiet", "HEAD"], in: repoURL)
        let prefix = "refs/heads/"
        guard out.exitCode == 0, out.stdout.hasPrefix(prefix), out.stdout.hasSuffix("\n") else {
            throw GitHubCardPublishError.detachedHead
        }
        let current = String(out.stdout.dropFirst(prefix.count).dropLast())
        guard !current.isEmpty, !current.hasPrefix("-"), !current.contains("\n") else {
            throw GitHubCardPublishError.detachedHead
        }
        if let expected = configuredBranch, expected != current {
            throw GitHubCardPublishError.branchMismatch(current: current, expected: expected)
        }
        return current
    }

    /// Local origin/HEAD may be stale. Ask for HEAD and its exact ref together,
    /// and require both to name the same object before writing or showing success.
    func remoteHead(branch: String, in repo: URL) async throws -> String {
        let ref = "refs/heads/\(branch)"
        let raw = try await checkedGit(["ls-remote", "--symref", "origin", "HEAD", ref], in: repo)
        guard let name = Self.parseDefaultBranch(fromSymrefOutput: raw) else {
            throw GitHubCardPublishError.defaultBranchUnavailable("")
        }
        guard name == branch else {
            throw GitHubCardPublishError.branchMismatch(current: branch, expected: name)
        }
        let refs = raw.split(separator: "\n").map { $0.split(separator: "\t") }
        let tips = refs.filter { $0.count == 2 && $0[1] == ref }
        guard tips.count == 1, let tip = tips.first?.first, [40, 64].contains(tip.utf8.count),
              tip.utf8.allSatisfy({ "0123456789abcdef".utf8.contains($0) }),
              refs.contains(where: { $0.count == 2 && $0[0] == tip && $0[1] == "HEAD" }) else {
            throw GitHubCardPublishError.remoteChanged
        }
        return String(tip)
    }

    func validateCleanWorkingTree(allowing allowed: Set<String> = [], in repo: URL) async throws {
        if let operation = await detectInProgressGitOperation(in: repo) {
            throw GitHubCardPublishError.gitConflict("请先处理 \(operation)。")
        }
        let raw = try await checkedGit(["status", "--porcelain=v1", "-z", "-uall", "--ignore-submodules=none"], in: repo)
        guard !raw.isEmpty else { return }
        let unexpected = Self.parseUnexpectedPorcelainZPaths(raw, allowedFiles: allowed)
        if !unexpected.isEmpty {
            if unexpected.allSatisfy({ GitHubCardPublicationPreview.targetPaths.contains($0) }) {
                throw GitHubCardPublishError.editedCards
            }
            throw GitHubCardPublishError.dirtyWorkingTree(paths: unexpected)
        }
        // During staging allow only ordinary adds/edits of the exact target paths.
        guard !allowed.isEmpty, raw.hasSuffix("\0"),
              raw.split(separator: "\0").allSatisfy({ entry in
                  ["A  ", "M  "].contains(String(entry.prefix(3))) && allowed.contains(String(entry.dropFirst(3)))
              }) else { throw GitHubCardPublishError.editedCards }
    }

    func synchronizeCheck(branch: String, in repo: URL) async throws -> String {
        let tip = try await remoteHead(branch: branch, in: repo)
        let fetched = try await fetchOriginBranch(branch, in: repo)
        guard tip == fetched else { throw GitHubCardPublishError.remoteChanged }
        let local = try await resolveCommit("HEAD", in: repo)
        if local != tip {
            let count = try await checkedGit(["rev-list", "--count", "\(tip)..\(local)"], in: repo)
            guard let ahead = Int(count.trimmingCharacters(in: .whitespacesAndNewlines)), ahead >= 0 else {
                throw GitHubCardPublishError.remoteChanged
            }
            if ahead > 0 {
                throw GitHubCardPublishError.aheadOfRemote(branch: branch, aheadCount: ahead)
            }
            throw GitHubCardPublishError.behindRemote(branch: branch)
        }
        let tracking = try await checkedGit(["for-each-ref", "--format=%(upstream)", "refs/heads/\(branch)"], in: repo)
        guard tracking == "\n" || tracking == "refs/remotes/origin/\(branch)\n" else {
            throw GitHubCardPublishError.gitCommandFailed(step: "检查分支", detail: "本地分支跟踪的不是 origin/\(branch)，请先核对。")
        }
        return tip
    }

    func validateWritableTargets(_ paths: [String], in repo: URL) async throws {
        let ignored = try await gitRunner.run(arguments: ["check-ignore", "--"] + paths, in: repo)
        guard ignored.exitCode == 1 else { throw GitHubCardPublishError.unsafePaths }
        let flags = try await checkedGit(["ls-files", "-v", "-z", "--"] + paths, in: repo)
        guard flags.split(separator: "\0").allSatisfy({ $0.hasPrefix("H ") }) else {
            throw GitHubCardPublishError.unsafePaths
        }
        let attrs = try await checkedGit(["check-attr", "-z", "filter", "working-tree-encoding", "--"] + paths, in: repo)
        let fields = attrs.split(separator: "\0")
        guard fields.count == 6 * paths.count,
              stride(from: 2, to: fields.count, by: 3).allSatisfy({ ["unspecified", "unset"].contains(String(fields[$0])) }) else {
            throw GitHubCardPublishError.unsafePaths
        }
    }

    private func fetchOriginBranch(_ branch: String, in repoURL: URL) async throws -> String {
        // Refresh only the origin tracking ref, including a stale tip left by a prior rewrite.
        // This is never used for pushing and never overwrites a local branch.
        let trackingRef = "refs/remotes/origin/\(branch)"
        let fetchOut = try await gitRunner.run(
            arguments: ["fetch", "--no-tags", "--no-recurse-submodules", "--refmap=", "origin", "+refs/heads/\(branch):\(trackingRef)"],
            in: repoURL
        )
        guard fetchOut.exitCode == 0 else {
            throw classifyGitError(step: "git fetch", output: fetchOut)
        }
        return try await resolveCommit(trackingRef, in: repoURL)
    }

    func resolveCommit(_ reference: String, in repoURL: URL) async throws -> String {
        let output = try await gitRunner.run(
            arguments: ["rev-parse", "--verify", "--end-of-options", "\(reference)^{commit}"],
            in: repoURL
        )
        guard output.exitCode == 0 else {
            throw classifyGitError(step: "git rev-parse", output: output)
        }
        let commit = output.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
        guard [40, 64].contains(commit.utf8.count), commit.utf8.allSatisfy({ "0123456789abcdef".utf8.contains($0) }) else {
            throw GitHubCardPublishError.gitCommandFailed(step: "git rev-parse", detail: "无法确认 Git 提交 ID。")
        }
        return commit
    }

    func verifyPublicationCommit(
        against remoteCommit: String,
        files: [(path: String, contents: String)],
        message: String,
        in repoURL: URL
    ) async throws -> String? {
        let commit = try await resolveCommit("HEAD", in: repoURL)
        let paths = files.map(\.path)
        if commit != remoteCommit {
            // Read the actual commit headers so a local graft cannot hide extra parents.
            let rawCommit = try await gitRunner.run(arguments: ["cat-file", "commit", commit], in: repoURL)
            guard rawCommit.exitCode == 0 else {
                throw classifyGitError(step: "git cat-file", output: rawCommit)
            }
            guard let body = rawCommit.stdout.range(of: "\n\n") else {
                throw GitHubCardPublishError.publicationCommitMismatch
            }
            let parentHeaders = rawCommit.stdout[..<body.lowerBound].split(separator: "\n")
                .filter { $0.hasPrefix("parent ") }
                .map(String.init)
            guard parentHeaders == ["parent \(remoteCommit)"], rawCommit.stdout[body.upperBound...] == "\(message)\n" else {
                throw GitHubCardPublishError.publicationCommitMismatch
            }

            let diff = try await gitRunner.run(
                arguments: ["diff-tree", "--no-commit-id", "--no-renames", "--ignore-submodules=none", "--name-only", "-r", "-z", remoteCommit, commit, "--"],
                in: repoURL
            )
            guard diff.exitCode == 0 else {
                throw classifyGitError(step: "git diff-tree", output: diff)
            }
            let changedPaths = Set(diff.stdout.split(separator: "\0").map(String.init))
            guard !changedPaths.isEmpty, changedPaths.isSubset(of: paths) else {
                throw GitHubCardPublishError.publicationCommitMismatch
            }
        }

        let tree = try await gitRunner.run(arguments: ["ls-tree", "--full-tree", "-z", commit, "--"] + paths, in: repoURL)
        guard tree.exitCode == 0 else {
            throw classifyGitError(step: "git ls-tree", output: tree)
        }
        let entries = tree.stdout.split(separator: "\0")
        guard entries.count == files.count,
              entries.allSatisfy({ $0.hasPrefix("100644 blob ") || $0.hasPrefix("100755 blob ") }) else {
            throw GitHubCardPublishError.publicationCommitMismatch
        }
        for file in files {
            let blob = try await gitRunner.run(arguments: ["cat-file", "blob", "\(commit):\(file.path)"], in: repoURL)
            guard blob.exitCode == 0 else {
                throw classifyGitError(step: "git cat-file", output: blob)
            }
            guard blob.stdout.utf8.elementsEqual(file.contents.utf8) else {
                throw GitHubCardPublishError.publicationCommitMismatch
            }
        }
        return commit == remoteCommit ? nil : commit
    }

    private func resolveGitDirectory(in repoURL: URL) async -> URL {
        if let out = try? await gitRunner.run(arguments: ["rev-parse", "--git-dir"], in: repoURL),
           out.exitCode == 0 {
            let raw = out.stdout.trimmingCharacters(in: .whitespacesAndNewlines)
            if !raw.isEmpty {
                if raw.hasPrefix("/") {
                    return URL(fileURLWithPath: raw, isDirectory: true)
                }
                return repoURL.appendingPathComponent(raw, isDirectory: true)
            }
        }
        return repoURL.appendingPathComponent(".git", isDirectory: true)
    }

    private func detectInProgressGitOperation(in repoURL: URL) async -> String? {
        let fm = FileManager.default
        let gitDir = await resolveGitDirectory(in: repoURL)
        if fm.fileExists(atPath: gitDir.appendingPathComponent("rebase-merge").path)
            || fm.fileExists(atPath: gitDir.appendingPathComponent("rebase-apply").path) {
            return "rebase（变基）"
        }
        if fm.fileExists(atPath: gitDir.appendingPathComponent("MERGE_HEAD").path) {
            return "merge（合并）"
        }
        if fm.fileExists(atPath: gitDir.appendingPathComponent("CHERRY_PICK_HEAD").path) {
            return "cherry-pick"
        }
        for name in ["REVERT_HEAD", "sequencer", "index.lock", "BISECT_START"] {
            if fm.fileExists(atPath: gitDir.appendingPathComponent(name).path) { return name }
        }
        return nil
    }

    func classifyGitError(step: String, output: GitCommandOutput) -> GitHubCardPublishError {
        // Remote helpers and hooks can print credentials or file contents alongside their errors.
        let lower = output.combinedOutput.lowercased()
        let detail = "Git 退出码 \(output.exitCode)。"
        if lower.contains("permission denied")
            || lower.contains("publickey")
            || lower.contains("authentication failed")
            || lower.contains("could not read username")
            || lower.contains("operation not permitted")
            || lower.contains("repository not found")
            || lower.contains("403")
            || lower.contains("access denied")
            || lower.contains("host key verification failed") {
            return .authOrPermissionFailure(detail)
        }
        if lower.contains("could not resolve host")
            || lower.contains("failed to connect")
            || lower.contains("connection timed out")
            || lower.contains("operation timed out")
            || lower.contains("network is unreachable")
            || lower.contains("connection reset")
            || lower.contains("could not read from remote")
            || lower.contains("unable to access") {
            return .networkFailure(detail)
        }
        if lower.contains("conflict")
            || lower.contains("could not apply")
            || lower.contains("cannot pull with rebase")
            || lower.contains("unstaged changes")
            || lower.contains("non-fast-forward")
            || lower.contains("failed to push some refs") {
            return .gitConflict(detail)
        }
        return .gitCommandFailed(step: step, detail: detail)
    }
}
#endif
