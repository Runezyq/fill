#if os(macOS)
import AppKit
import SwiftUI
import TokenfieldCore

struct LocalCacheControls: View {
    @State private var target: AgentCachePlan?
    @State private var message: String?
    @State private var checking = false
    @State private var task: Task<Void, Never>?

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("支持 Codex、ChatGPT、Claude、Antigravity 和 Cursor。请选择应用支持目录下的 GPUCache 文件夹。")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Button(checking ? "正在检查…" : "选择渲染缓存…", action: choose)
                .buttonStyle(ContinuumGlassButtonStyle()).disabled(checking)
            if let message { Text(verbatim: message).font(.callout).fixedSize(horizontal: false, vertical: true) }
        }
        .onDisappear { task?.cancel(); target = nil }
        .alert("移至废纸篓？", isPresented: Binding(get: { target != nil }, set: { if !$0 { target = nil } }),
               presenting: target) { plan in
            Button("移至废纸篓", role: .destructive) { trash(plan) }
            Button("取消", role: .cancel) {}
        } message: { plan in
            Text("\(plan.agent)/GPUCache · \(plan.count) 个文件 · \(ByteCountFormatter.string(fromByteCount: plan.size, countStyle: .file))\n下次启动应用时会重建渲染缓存。")
        }
    }

    private func choose() {
        guard let base = CodexMonitorStore.userHomeDirectory()?.appendingPathComponent("Library/Application Support", isDirectory: true) else {
            message = "未找到应用支持目录。"; return
        }
        let panel = NSOpenPanel()
        panel.title = "选择渲染缓存"
        panel.prompt = "检查"
        panel.directoryURL = base
        panel.canChooseDirectories = true
        panel.canChooseFiles = false
        panel.allowsMultipleSelection = false
        panel.resolvesAliases = false
        panel.begin { response in
            guard response == .OK, let url = panel.url, ModuleLibrary.shared.features.contains("cache.preview") else { return }
            checking = true
            message = nil
            task = Task { @MainActor in
                defer { checking = false }
                do {
                    let plan = try await Task.detached(priority: .utility) {
                        let access = url.startAccessingSecurityScopedResource()
                        defer { if access { url.stopAccessingSecurityScopedResource() } }
                        return try AgentCachePlan(selected: url, applicationSupport: base)
                    }.value
                    guard !Task.isCancelled, ModuleLibrary.shared.features.contains("cache.preview") else { return }
                    guard !running(plan.agent) else { throw AgentCachePlan.Problem.running }
                    target = plan
                } catch { message = error.localizedDescription }
            }
        }
    }

    private func running(_ name: String) -> Bool {
        let names = (name == "Codex" || name == "ChatGPT") ? ["Codex", "ChatGPT"] : [name]
        return NSWorkspace.shared.runningApplications.contains { app in
            names.contains { item in
                app.localizedName?.localizedCaseInsensitiveContains(item) == true ||
                app.bundleURL?.lastPathComponent.localizedCaseInsensitiveContains(item) == true
            }
        }
    }

    private func trash(_ plan: AgentCachePlan) {
        guard ModuleLibrary.shared.features.contains("cache.trash") else { return }
        let access = plan.url.startAccessingSecurityScopedResource()
        defer { if access { plan.url.stopAccessingSecurityScopedResource() } }
        do {
            try plan.moveToTrash { running(plan.agent) }
            message = "\(plan.agent) 渲染缓存已移至废纸篓。"
        } catch { message = error.localizedDescription }
    }
}
#endif
