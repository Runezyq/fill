#if os(macOS)
import Foundation
import Observation
import TokenfieldCore

@MainActor @Observable
final class ClaudeCodeMonitorStore {
    private let engine: LocalDirectoryMonitorEngine<ClaudeCodeMonitorSnapshot, ClaudeCodeLogReader>

    var snapshot: ClaudeCodeMonitorSnapshot? { engine.snapshot }
    var directory: URL? { engine.directory }
    var issue: String? { engine.issue }
    var isExplicitlyDisconnected: Bool { engine.isExplicitlyDisconnected }
    var hasHealthyLog: Bool { engine.hasHealthyLog }
    var isRefreshing: Bool { engine.isRefreshing }
    var isConnecting: Bool { engine.isConnecting }
    var automaticallyConnected: Bool { engine.automaticallyConnected }

    var onStatusChange: (() -> Void)? {
        get { engine.onStatusChange }
        set { engine.onStatusChange = newValue }
    }

    init(
        defaults: UserDefaults = .standard,
        resolver: (@Sendable (Data) async throws -> URL)? = nil,
        discovery: (@Sendable () async throws -> URL?)? = nil,
        bookmarkCreator: (@Sendable (URL) throws -> Data)? = nil
    ) {
        let config = LocalDirectoryMonitorEngine<ClaudeCodeMonitorSnapshot, ClaudeCodeLogReader>.Configuration(
            bookmarkKey: "claudecode.monitor.readonly-folder.v1",
            automaticDisabledKey: "claudecode.monitor.automatic-disabled.v1",
            panelTitle: "连接本机 Claude Code",
            panelMessage: "选择 Claude Code 数据目录（通常为 ~/.claude）或其中的 projects 文件夹。仅提取任务阶段和工具名称，不读取对话正文。可按 ⌘⇧G 输入路径。",
            defaultRelativePath: ".claude",
            staleBookmarkMessage: "Claude Code 目录授权已失效，请重新选择 ~/.claude。",
            automaticFailureMessage: nil,
            manualFailurePrefix: "无法连接 Claude Code 目录：",
            replacementFailurePrefix: "新目录连接失败，仍使用原来的 Claude Code 目录。",
            refreshIssuePrefix: "Claude Code 读取暂停，请检查目录授权或重新连接。",
            idleHeartbeatSeconds: 18.0,
            makeReader: { ClaudeCodeLogReader(rootURL: $0) },
            refreshReader: { try await $0.refresh() },
            watchTargets: { await $0.watchTargets() },
            hasActiveSession: { snapshot, now in
                snapshot.sessions.contains { [.running, .waitingForApproval, .waitingForInput].contains($0.phase(at: now)) }
            }
        )
        let discover = discovery ?? {
            await Task.detached(priority: .utility) {
                if let custom = ProcessInfo.processInfo.environment["TOKENFIELD_CLAUDE_DIR"], !custom.isEmpty {
                    let url = URL(fileURLWithPath: custom, isDirectory: true)
                    let projects = url.lastPathComponent == "projects" ? url : url.appendingPathComponent("projects", isDirectory: true)
                    var isDir: ObjCBool = false
                    return (FileManager.default.fileExists(atPath: projects.path, isDirectory: &isDir) && isDir.boolValue) ? url : nil
                }
                guard let home = CodexMonitorStore.userHomeDirectory() else { return nil }
                let projects = home
                    .appendingPathComponent(".claude", isDirectory: true)
                    .appendingPathComponent("projects", isDirectory: true)
                var isDir: ObjCBool = false
                return (FileManager.default.fileExists(atPath: projects.path, isDirectory: &isDir) && isDir.boolValue) ? projects : nil
            }.value
        }
        engine = LocalDirectoryMonitorEngine(
            config: config,
            defaults: defaults,
            resolver: resolver,
            discovery: discover,
            bookmarkCreator: bookmarkCreator
        )
    }

    func connectAutomatically() async { await engine.connectAutomatically() }
    func setModuleActive(_ enabled: Bool) { engine.setModuleActive(enabled) }
    func restore() async { await engine.restore() }
    func chooseDirectory() { engine.chooseDirectory() }
    func connectSelectedDirectory(_ url: URL) async { await engine.connectSelectedDirectory(url) }
    func refresh() async { await engine.refresh() }
    func setForeground(_ value: Bool) { engine.setForeground(value) }
    func disconnect() { engine.disconnect() }
}
#endif
