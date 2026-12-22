#if os(macOS)
import Foundation
import FillCore

struct GitCommandOutput: Sendable {
    let exitCode: Int32
    let stdout: String
    let stderr: String

    var combinedOutput: String {
        [stdout, stderr]
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .filter { !$0.isEmpty }
            .joined(separator: "\n")
    }
}

protocol GitCommandRunning: Sendable {
    func run(arguments: [String], in directory: URL) async throws -> GitCommandOutput
}

/// Read both pipes concurrently. A stuck transport or an inherited open pipe must
/// never block the next user action indefinitely. Truncation is always an error.
private final class GitPipeReader: @unchecked Sendable {
    private let lock = NSLock()
    private var bytes = Data()
    private var overflow = false
    private let limit = 16 * 1024 * 1024

    func start(_ pipe: Pipe, group: DispatchGroup) {
        group.enter()
        DispatchQueue.global(qos: .utility).async { [self] in
            defer { group.leave() }
            let file = pipe.fileHandleForReading
            do {
                while let chunk = try file.read(upToCount: 64 * 1024), !chunk.isEmpty {
                    lock.withLock {
                        if bytes.count + chunk.count > limit { overflow = true }
                        else if !overflow { bytes.append(chunk) }
                    }
                }
            } catch {
                lock.withLock { overflow = true }
            }
        }
    }

    func value() throws -> String {
        try lock.withLock {
            guard !overflow, let value = String(data: bytes, encoding: .utf8) else {
                throw GitHubCardPublishError.gitCommandFailed(step: "读取 Git 输出", detail: "结果过大或编码无效，请检查本地仓库。")
            }
            return value
        }
    }
}

struct SystemGitCommandRunner: GitCommandRunning {
    /// Resolves a real Mach-O `git` binary instead of macOS's `/usr/bin/git` xcrun shim,
    /// because `xcrun` explicitly refuses to execute inside an App Sandbox.
    private static func resolveGitExecutable() -> (executable: URL, execPath: String?) {
        let fm = FileManager.default
        let candidates = [
            "/Library/Developer/CommandLineTools/usr/bin/git",
            "/Applications/Xcode.app/Contents/Developer/usr/bin/git",
            "/Applications/Xcode-beta.app/Contents/Developer/usr/bin/git",
            "/opt/homebrew/bin/git",
            "/usr/local/bin/git"
        ]
        for path in candidates where fm.isExecutableFile(atPath: path) {
            let url = URL(fileURLWithPath: path)
            let prefixDir = url.deletingLastPathComponent().deletingLastPathComponent()
            let gitCore = prefixDir.appendingPathComponent("libexec/git-core", isDirectory: true).path
            var isDir: ObjCBool = false
            let execPath = (fm.fileExists(atPath: gitCore, isDirectory: &isDir) && isDir.boolValue) ? gitCore : nil
            return (url, execPath)
        }
        return (URL(fileURLWithPath: "/usr/bin/git"), nil)
    }

    func run(arguments: [String], in directory: URL) async throws -> GitCommandOutput {
        // Hard safety guard: never permit force-push flags.
        precondition(
            !arguments.contains("--force")
                && !arguments.contains("-f")
                && !arguments.contains("--force-with-lease")
                && !arguments.contains("--force-if-includes"),
            "Force push is strictly forbidden in Fill GitHubCard publisher."
        )

        return try await Self.capture(arguments: arguments, directory: directory)
    }

    static func capture(arguments: [String], directory: URL, gh: URL? = nil) async throws -> GitCommandOutput {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .userInitiated).async {
                continuation.resume(with: Result { try Self.runProcess(arguments: arguments, directory: directory, gh: gh) })
            }
        }
    }

    private static func runProcess(arguments: [String], directory: URL, gh: URL?) throws -> GitCommandOutput {
        let resolved = Self.resolveGitExecutable()
        let process = Process()
        process.executableURL = gh ?? resolved.executable
        process.arguments = arguments
        process.currentDirectoryURL = directory

        var env = ProcessInfo.processInfo.environment
        // Always use the selected checkout, even when launched from a Git client.
        for key in ["GIT_DIR", "GIT_WORK_TREE", "GIT_INDEX_FILE", "GIT_COMMON_DIR", "GIT_NAMESPACE",
                    "GIT_PREFIX", "GIT_OBJECT_DIRECTORY", "GIT_ALTERNATE_OBJECT_DIRECTORIES",
                    "GIT_CONFIG_COUNT", "GIT_CONFIG_PARAMETERS", "GIT_EXEC_PATH"] {
            env.removeValue(forKey: key)
        }
        env["GIT_OPTIONAL_LOCKS"] = "0"
        env["GIT_NO_LAZY_FETCH"] = "1"
        env["GIT_TERMINAL_PROMPT"] = "0"
        env["GIT_NO_REPLACE_OBJECTS"] = "1"
        env["GIT_HTTP_LOW_SPEED_LIMIT"] = "1000"
        env["GIT_HTTP_LOW_SPEED_TIME"] = "25"
        if env["GIT_SSH_COMMAND"] == nil {
            env["GIT_SSH_COMMAND"] = "ssh -o BatchMode=yes -o ConnectTimeout=15"
        }
        env["LC_ALL"] = "C"
        let gitBinDir = resolved.executable.deletingLastPathComponent().path
        let basePath = env["PATH"] ?? "/usr/bin:/bin:/usr/sbin:/sbin"
        env["PATH"] = "\(gitBinDir):/opt/homebrew/bin:/usr/local/bin:\(basePath)"
        if let execPath = resolved.execPath {
            env["GIT_EXEC_PATH"] = execPath
        }
        if let realHome = CodexMonitorStore.userHomeDirectory()?.path {
            env["HOME"] = realHome
        }
        if gh != nil {
            for key in ["GH_TOKEN", "GITHUB_TOKEN", "GH_HOST", "GH_REPO", "GH_DEBUG", "GH_CONFIG_DIR"] {
                env.removeValue(forKey: key)
            }
            env["GH_PROMPT_DISABLED"] = "1"
            env["GH_NO_UPDATE_NOTIFIER"] = "1"
            env["GH_NO_EXTENSION_UPDATE_NOTIFIER"] = "1"
        }
        process.environment = env

        let outPipe = Pipe()
        let errPipe = Pipe()
        process.standardOutput = outPipe
        process.standardError = errPipe

        let readers = DispatchGroup()
        let output = GitPipeReader()
        let errors = GitPipeReader()
        let finished = DispatchSemaphore(value: 0)
        process.standardInput = FileHandle.nullDevice
        process.terminationHandler = { _ in finished.signal() }
        try process.run()
        output.start(outPipe, group: readers)
        errors.start(errPipe, group: readers)

        if finished.wait(timeout: .now() + (gh == nil ? 75 : 12)) == .timedOut {
            if process.isRunning { process.terminate() }
            throw GitHubCardPublishError.commandTimeout
        }
        guard readers.wait(timeout: .now() + 5) == .success else {
            throw GitHubCardPublishError.commandTimeout
        }
        return try GitCommandOutput(exitCode: process.terminationStatus, stdout: output.value(), stderr: errors.value())
    }
}
#endif
