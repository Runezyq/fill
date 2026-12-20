#if os(macOS)
import ServiceManagement
import SwiftUI

struct LaunchAtLoginSettings: View {
    @Environment(\.scenePhase) private var scenePhase
    @State private var manager = MacLaunchAndDockManager.shared

    var body: some View {
        Section {
            Toggle("不常驻 Dock 栏", isOn: Binding(get: {
                manager.hideDockIcon
            }, set: { hidden in
                manager.hideDockIcon = hidden
            }))
            .accessibilityIdentifier("settings.hide-dock-icon")

            Toggle("开机自启（菜单栏胶囊）", isOn: Binding(get: {
                manager.isLaunchAtLoginEnabled
            }, set: { enabled in
                Task { await manager.setLaunchAtLogin(enabled) }
            }))
            .disabled(manager.isUpdatingLaunch)
            .accessibilityIdentifier("settings.launch-at-login")

            if manager.requiresSystemApproval {
                Text("在系统设置中允许 盏 · Fill 登录时打开。")
                    .foregroundStyle(.secondary)
                Button("打开登录项设置") { manager.openSystemLoginItemsSettings() }
            }
            if let issue = manager.launchIssue {
                Label(issue, systemImage: "exclamationmark.circle")
                    .font(.subheadline)
            }
        } header: {
            Text("启动与程序坞")
        } footer: {
            Text(manager.launchStatusSummary)
        }
        .onAppear { manager.refreshLaunchStatus() }
        .onChange(of: scenePhase) { _, phase in if phase == .active { manager.refreshLaunchStatus() } }
    }
}
#endif
