#if os(macOS)
import Foundation
import Observation
import FillCore

/// Read-only Gemini CLI local monitor built on the shared 2.0 `LocalDirectoryMonitorEngine`.
@MainActor @Observable
final class GeminiCLIMonitorStore {
    private let engine: LocalDirectoryMonitorEngine<ExternalAgentMonitorSnapshot, GeminiCLILogReader>

    var snapshot: ExternalAgentMonitorSnapshot? { engine.snapshot }
    var directory: URL? { engine.directory }
    var issue: String? { engine.issue }
    var hasHealthyLog: Bool { engine.hasHealthyLog }
    var isConnecting: Bool { engine.isConnecting }
    var isExplicitlyDisconnected: Bool { engine.isExplicitlyDisconnected }

    var onStatusChange: (() -> Void)? {
        get { engine.onStatusChange }
        set { engine.onStatusChange = newValue }
    }

    init(defaults: UserDefaults = .standard) {
        let config = LocalDirectoryMonitorEngine<ExternalAgentMonitorSnapshot, GeminiCLILogReader>.Configuration(
            bookmarkKey: "geminicli.monitor.readonly-folder.v1",
            automaticDisabledKey: "geminicli.monitor.automatic-disabled.v1",
            panelTitle: "连接本机 Gemini CLI",
            panelMessage: "选择 Gemini CLI 本地目录（通常为 ~/.gemini/tmp）。仅读取会话时间与工具名，不保存对话正文。",
            defaultRelativePath: ".gemini/tmp",
            staleBookmarkMessage: "Gemini CLI 目录授权已失效，请重新选择 ~/.gemini/tmp。",
            automaticFailureMessage: nil,
            manualFailurePrefix: "无法连接 Gemini CLI 目录：",
            replacementFailurePrefix: "新目录连接失败，仍使用原来的 Gemini CLI 目录。",
            refreshIssuePrefix: "Gemini CLI 读取暂停，请检查目录授权。",
            idleHeartbeatSeconds: 20.0,
            makeReader: { GeminiCLILogReader(rootURL: $0) },
            refreshReader: { try await $0.refresh() },
            watchTargets: { await $0.watchTargets() },
            hasActiveSession: { snapshot, now in
                snapshot.sessions.contains { [.running, .waitingForApproval, .waitingForInput].contains($0.phase(at: now)) }
            }
        )
        let discover: @Sendable () async throws -> URL? = {
            await Task.detached(priority: .utility) {
                guard let home = CodexMonitorStore.userHomeDirectory() else { return nil }
                let dir = home.appendingPathComponent(".gemini/tmp", isDirectory: true)
                var isDir: ObjCBool = false
                return (FileManager.default.fileExists(atPath: dir.path, isDirectory: &isDir) && isDir.boolValue) ? dir : nil
            }.value
        }
        engine = LocalDirectoryMonitorEngine(config: config, defaults: defaults, discovery: discover)
    }

    func connectAutomatically() async { await engine.connectAutomatically() }
    func setModuleActive(_ enabled: Bool) { engine.setModuleActive(enabled) }
    func restore() async { await engine.restore() }
    func chooseDirectory() { engine.chooseDirectory() }
    func refresh() async { await engine.refresh() }
    func setForeground(_ value: Bool) { engine.setForeground(value) }
    func disconnect() { engine.disconnect() }
}

/// Read-only Cursor workspace activity monitor built on `LocalDirectoryMonitorEngine`.
@MainActor @Observable
final class CursorMonitorStore {
    private let engine: LocalDirectoryMonitorEngine<ExternalAgentMonitorSnapshot, CursorWorkspaceLogReader>

    var snapshot: ExternalAgentMonitorSnapshot? { engine.snapshot }
    var directory: URL? { engine.directory }
    var issue: String? { engine.issue }
    var hasHealthyLog: Bool { engine.hasHealthyLog }
    var isConnecting: Bool { engine.isConnecting }
    var isExplicitlyDisconnected: Bool { engine.isExplicitlyDisconnected }

    var onStatusChange: (() -> Void)? {
        get { engine.onStatusChange }
        set { engine.onStatusChange = newValue }
    }

    init(defaults: UserDefaults = .standard) {
        let config = LocalDirectoryMonitorEngine<ExternalAgentMonitorSnapshot, CursorWorkspaceLogReader>.Configuration(
            bookmarkKey: "cursor.monitor.readonly-folder.v1",
            automaticDisabledKey: "cursor.monitor.automatic-disabled.v1",
            panelTitle: "连接本机 Cursor 工作区",
            panelMessage: "选择 Cursor 数据目录（通常为 ~/Library/Application Support/Cursor/User/workspaceStorage）。仅读取工作区名称与修改时间，不读取源码或对话。",
            defaultRelativePath: "Library/Application Support/Cursor/User/workspaceStorage",
            staleBookmarkMessage: "Cursor 目录授权已失效，请重新选择 workspaceStorage 目录。",
            automaticFailureMessage: nil,
            manualFailurePrefix: "无法连接 Cursor 目录：",
            replacementFailurePrefix: "新目录连接失败，仍使用原来的 Cursor 目录。",
            refreshIssuePrefix: "Cursor 读取暂停，请检查目录授权。",
            idleHeartbeatSeconds: 20.0,
            makeReader: { CursorWorkspaceLogReader(rootURL: $0) },
            refreshReader: { try await $0.refresh() },
            watchTargets: { await $0.watchTargets() },
            hasActiveSession: { snapshot, now in
                snapshot.sessions.contains { [.running, .waitingForApproval, .waitingForInput].contains($0.phase(at: now)) }
            }
        )
        let discover: @Sendable () async throws -> URL? = {
            await Task.detached(priority: .utility) {
                guard let home = CodexMonitorStore.userHomeDirectory() else { return nil }
                let dir = home.appendingPathComponent("Library/Application Support/Cursor/User/workspaceStorage", isDirectory: true)
                var isDir: ObjCBool = false
                return (FileManager.default.fileExists(atPath: dir.path, isDirectory: &isDir) && isDir.boolValue) ? dir : nil
            }.value
        }
        engine = LocalDirectoryMonitorEngine(config: config, defaults: defaults, discovery: discover)
    }

    func connectAutomatically() async { await engine.connectAutomatically() }
    func setModuleActive(_ enabled: Bool) { engine.setModuleActive(enabled) }
    func restore() async { await engine.restore() }
    func chooseDirectory() { engine.chooseDirectory() }
    func refresh() async { await engine.refresh() }
    func setForeground(_ value: Bool) { engine.setForeground(value) }
    func disconnect() { engine.disconnect() }
}
#endif
