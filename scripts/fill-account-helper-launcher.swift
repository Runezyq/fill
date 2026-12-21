import AppKit
import Darwin
import Foundation

// Older installs may already have an always-on LaunchAgent. Starting another
// supervisor makes launchd retry a cleanly exited worker every ten seconds.
enum AccountServiceOwner {
    static let label = "app.fill.quota.account-helper"

    static func matches(_ plist: [String: Any], node: String, worker: String, state: String) -> Bool {
        guard plist["Label"] as? String == label, plist["KeepAlive"] as? Bool == true,
              let args = plist["ProgramArguments"] as? [String], args.count == 3 else { return false }
        let expected = [node, worker, state]
        for (argument, path) in zip(args, expected) {
            guard argument.hasPrefix("/"), path.hasPrefix("/"),
                  URL(fileURLWithPath: argument).resolvingSymlinksInPath().standardizedFileURL.path ==
                  URL(fileURLWithPath: path).resolvingSymlinksInPath().standardizedFileURL.path else { return false }
        }
        return true
    }

    static func launchdOwnsWorker(node: String, worker: String, state: String) -> Bool {
        let file = FileManager.default.homeDirectoryForCurrentUser
            .appendingPathComponent("Library/LaunchAgents/\(label).plist")
        guard let data = try? Data(contentsOf: file),
              let info = try? PropertyListSerialization.propertyList(from: data, format: nil) as? [String: Any],
              matches(info, node: node, worker: worker, state: state) else { return false }
        // A plist by itself doesn't establish that the service is loaded.
        let probe = Process()
        probe.executableURL = URL(fileURLWithPath: "/bin/launchctl")
        probe.arguments = ["print", "gui/\(getuid())/\(label)"]
        probe.standardOutput = FileHandle.nullDevice
        probe.standardError = FileHandle.nullDevice
        do { try probe.run() } catch { return false }
        probe.waitUntilExit()
        return probe.terminationReason == .exit && probe.terminationStatus == 0
    }
}

// Lightweight non-sandboxed helper embedded at:
//   盏 · Fill.app/Contents/Helpers/FillAccountHelper.app
// Uses NSApplication.shared (.prohibited activation policy) so LaunchServices / NSWorkspace.openApplication
// completes immediately without AppleEvent timeout (-1712) and never appears in the Dock or steals focus.

final class AccountHelperAppDelegate: NSObject, NSApplicationDelegate {
    private static let lockFileName = "account-helper.pid"
    private var stateDir: URL!
    private var childProcess: Process?
    private var termSource: DispatchSourceSignal?
    private var intSource: DispatchSourceSignal?

    func applicationDidFinishLaunching(_ notification: Notification) {
        let args = Array(CommandLine.arguments.dropFirst())
        stateDir = Self.resolveStateDir(from: args)
        try? FileManager.default.createDirectory(at: stateDir, withIntermediateDirectories: true)

        if args.contains("--stop") {
            Self.stopExisting(in: stateDir)
            NSApp.terminate(nil)
            return
        }

        // Single-instance check: if an existing helper process is already alive, exit cleanly right away.
        if Self.readAlivePID(in: stateDir) != nil {
            NSApp.terminate(nil)
            return
        }

        guard let nodePath = Self.locateNode(), let workerScript = Self.locateWorkerScript() else {
            Self.writeUnavailableStatus(in: stateDir, reason: "未找到 Node.js 或内置脚本")
            NSApp.terminate(nil)
            return
        }

        if AccountServiceOwner.launchdOwnsWorker(node: nodePath, worker: workerScript, state: stateDir.path) {
            NSApp.terminate(nil)
            return
        }
        Self.writePID(getpid(), in: stateDir)

        signal(SIGTERM, SIG_IGN)
        signal(SIGINT, SIG_IGN)
        let term = DispatchSource.makeSignalSource(signal: SIGTERM, queue: .main)
        term.setEventHandler { [weak self] in
            self?.shutdownAndExit()
        }
        term.resume()
        termSource = term

        let intr = DispatchSource.makeSignalSource(signal: SIGINT, queue: .main)
        intr.setEventHandler { [weak self] in
            self?.shutdownAndExit()
        }
        intr.resume()
        intSource = intr

        let dirPath = stateDir.path
        DispatchQueue.global(qos: .utility).async { [weak self] in
            while true {
                let proc = Process()
                proc.executableURL = URL(fileURLWithPath: nodePath)
                proc.arguments = [workerScript, dirPath]
                proc.standardOutput = FileHandle.nullDevice
                proc.standardError = FileHandle.nullDevice
                var env = ProcessInfo.processInfo.environment
                let extraPaths = "/opt/homebrew/bin:/usr/local/bin:/usr/bin:/bin:/usr/sbin:/sbin"
                env["PATH"] = env["PATH"].map { "\(extraPaths):\($0)" } ?? extraPaths
                proc.environment = env
                self?.childProcess = proc

                do {
                    try proc.run()
                    proc.waitUntilExit()
                } catch {
                    Self.writeUnavailableStatus(in: URL(fileURLWithPath: dirPath), reason: error.localizedDescription)
                    Self.removePID(in: URL(fileURLWithPath: dirPath))
                    DispatchQueue.main.async { NSApp.terminate(nil) }
                    return
                }

                if proc.terminationStatus == 0 {
                    Self.removePID(in: URL(fileURLWithPath: dirPath))
                    DispatchQueue.main.async { NSApp.terminate(nil) }
                    return
                }
                Thread.sleep(forTimeInterval: 3.0)
            }
        }
    }

    func applicationWillTerminate(_ notification: Notification) {
        childProcess?.terminate()
        if let stateDir {
            Self.removePID(in: stateDir)
        }
    }

    private func shutdownAndExit() {
        childProcess?.terminate()
        if let stateDir {
            Self.removePID(in: stateDir)
        }
        NSApp.terminate(nil)
    }

    private static func resolveStateDir(from args: [String]) -> URL {
        if let idx = args.firstIndex(of: "--state-dir"), idx + 1 < args.count {
            return URL(fileURLWithPath: args[idx + 1], isDirectory: true)
        }
        let home = FileManager.default.homeDirectoryForCurrentUser
        let configured = Bundle.main.object(forInfoDictionaryKey: "FillExistingStore") as? String
        let store = configured.flatMap {
            $0.range(of: "^[A-Za-z][A-Za-z0-9]{0,39}$", options: .regularExpression) == nil ? nil : $0
        } ?? "Fill"
        return home.appendingPathComponent(
            "Library/Containers/app.fill.quota/Data/Library/Application Support/\(store)",
            isDirectory: true
        )
    }

    private static func locateNode() -> String? {
        let candidates = [
            "/opt/homebrew/bin/node",
            "/usr/local/bin/node",
            FileManager.default.homeDirectoryForCurrentUser.appendingPathComponent(".local/bin/node").path
        ]
        for path in candidates where FileManager.default.isExecutableFile(atPath: path) {
            return path
        }
        let proc = Process()
        proc.executableURL = URL(fileURLWithPath: "/usr/bin/which")
        proc.arguments = ["node"]
        let pipe = Pipe()
        proc.standardOutput = pipe
        proc.standardError = FileHandle.nullDevice
        try? proc.run()
        proc.waitUntilExit()
        if proc.terminationStatus == 0 {
            let data = pipe.fileHandleForReading.readDataToEndOfFile()
            if let found = String(data: data, encoding: .utf8)?.trimmingCharacters(in: .whitespacesAndNewlines),
               !found.isEmpty,
               FileManager.default.isExecutableFile(atPath: found) {
                return found
            }
        }
        return nil
    }

    private static func locateWorkerScript() -> String? {
        let helperBundle = Bundle.main.bundleURL
        let contentsDir = helperBundle.deletingLastPathComponent().deletingLastPathComponent()
        let bundled = contentsDir.appendingPathComponent("Resources/fill-account-helper.mjs").path
        if FileManager.default.isReadableFile(atPath: bundled) {
            return bundled
        }
        let installed = "/Applications/盏 · Fill.app/Contents/Resources/fill-account-helper.mjs"
        if FileManager.default.isReadableFile(atPath: installed) {
            return installed
        }
        return nil
    }

    private static func pidURL(in stateDir: URL) -> URL {
        stateDir.appendingPathComponent(lockFileName)
    }

    private static func readAlivePID(in stateDir: URL) -> pid_t? {
        guard let text = try? String(contentsOf: pidURL(in: stateDir), encoding: .utf8),
              let pid = pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)),
              pid > 1,
              pid != getpid(),
              let app = NSRunningApplication(processIdentifier: pid), !app.isTerminated,
              app.bundleIdentifier == AccountServiceOwner.label,
              let executable = app.executableURL, let expected = Bundle.main.executableURL,
              executable.resolvingSymlinksInPath() == expected.resolvingSymlinksInPath() else { return nil }
        return pid
    }

    private static func writePID(_ pid: pid_t, in stateDir: URL) {
        try? "\(pid)\n".write(to: pidURL(in: stateDir), atomically: true, encoding: .utf8)
    }

    private static func removePID(in stateDir: URL) {
        // A short-lived second launcher must not unlink another launcher's PID.
        let url = pidURL(in: stateDir)
        guard let text = try? String(contentsOf: url, encoding: .utf8),
              pid_t(text.trimmingCharacters(in: .whitespacesAndNewlines)) == getpid() else { return }
        try? FileManager.default.removeItem(at: url)
    }

    private static func stopExisting(in stateDir: URL) {
        if let pid = readAlivePID(in: stateDir) {
            kill(pid, SIGTERM)
        }
    }

    private static func writeUnavailableStatus(in stateDir: URL, reason: String) {
        let url = stateDir.appendingPathComponent("account-helper-status.json")
        let payload: [String: Any] = [
            "version": 1,
            "heartbeat": 0,
            "lastDriftWarning": reason
        ]
        if let data = try? JSONSerialization.data(withJSONObject: payload) {
            try? data.write(to: url, options: .atomic)
        }
    }
}

@MainActor
private func promptForCodexAPIKey(endpoint: String) -> Int32 {
    var output = stat()
    guard fstat(STDOUT_FILENO, &output) == 0 else { return 2 }
    let type = output.st_mode & mode_t(S_IFMT)
    guard type == mode_t(S_IFIFO) || type == mode_t(S_IFSOCK) else { return 2 }

    let app = NSApplication.shared
    app.setActivationPolicy(.accessory)
    app.activate()

    let field = NSSecureTextField(frame: NSRect(x: 0, y: 0, width: 290, height: 25))
    field.placeholderString = "API Key"
    field.setAccessibilityLabel("Codex API Key")
    let alert = NSAlert()
    alert.messageText = "添加 Codex API Key"
    alert.informativeText = "此密钥将用于 \(endpoint)。请选择该服务签发的密钥。"
    alert.addButton(withTitle: "保存")
    alert.addButton(withTitle: "取消")
    alert.accessoryView = field
    alert.window.initialFirstResponder = field
    alert.window.recalculateKeyViewLoop()
    guard alert.runModal() == .alertFirstButtonReturn else { return 1 }

    let key = field.stringValue.trimmingCharacters(in: .whitespacesAndNewlines)
    field.stringValue = ""
    guard (8...8192).contains(key.utf8.count), key.utf8.allSatisfy({ (33...126).contains($0) }) else { return 2 }
    FileHandle.standardOutput.write(Data(key.utf8))
    return 0
}

#if FILL_ACCOUNT_OWNER_TESTS
let node = "/opt/homebrew/bin/node", worker = "/example/accounts.mjs", state = "/example/store"
let fixture: [String: Any] = ["Label": AccountServiceOwner.label, "KeepAlive": true,
                              "ProgramArguments": [node, worker, state]]
func matchesOwner(_ fields: [String: Any]) -> Bool {
    AccountServiceOwner.matches(fields, node: node, worker: worker, state: state)
}
precondition(matchesOwner(fixture))
for args in [[node, worker], [node, worker, "/other"], [node, "/other", state], ["/other", worker, state]] {
    precondition(!matchesOwner(fixture.merging(["ProgramArguments": args]) { _, value in value }))
}
precondition(!matchesOwner(fixture.merging(["KeepAlive": false]) { _, value in value }))
precondition(!matchesOwner(fixture.merging(["Label": "other"]) { _, value in value }))
print("PASS account service ownership 7/7")
#else
if CommandLine.arguments.count == 3, CommandLine.arguments[1] == "--prompt-codex-api-key" {
    // This synchronous executable entry point runs on the main thread, before NSApplication.run().
    let result = MainActor.assumeIsolated {
        promptForCodexAPIKey(endpoint: CommandLine.arguments[2])
    }
    exit(result)
}

let app = NSApplication.shared
app.setActivationPolicy(.prohibited)
let delegate = AccountHelperAppDelegate()
app.delegate = delegate
app.run()
#endif
