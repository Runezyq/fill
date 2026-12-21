#if os(macOS)
import SwiftUI

private struct NavigateDestinationKey: FocusedValueKey {
    typealias Value = (Int) -> Void
}
private struct NewAccountActionKey: FocusedValueKey {
    typealias Value = () -> Void
}
private struct OpenQuickSwitcherActionKey: FocusedValueKey {
    typealias Value = () -> Void
}
private struct RefreshAllAgentsActionKey: FocusedValueKey {
    typealias Value = () -> Void
}
private struct OpenAboutActionKey: FocusedValueKey {
    typealias Value = () -> Void
}
private struct OpenGuideActionKey: FocusedValueKey {
    typealias Value = () -> Void
}
private struct CheckUpdatesActionKey: FocusedValueKey {
    typealias Value = () -> Void
}

extension FocusedValues {
    var navigateDestination: ((Int) -> Void)? {
        get { self[NavigateDestinationKey.self] }
        set { self[NavigateDestinationKey.self] = newValue }
    }
    var newAccountAction: (() -> Void)? {
        get { self[NewAccountActionKey.self] }
        set { self[NewAccountActionKey.self] = newValue }
    }
    var openQuickSwitcherAction: (() -> Void)? {
        get { self[OpenQuickSwitcherActionKey.self] }
        set { self[OpenQuickSwitcherActionKey.self] = newValue }
    }
    var refreshAllAgentsAction: (() -> Void)? {
        get { self[RefreshAllAgentsActionKey.self] }
        set { self[RefreshAllAgentsActionKey.self] = newValue }
    }
    var openAboutAction: (() -> Void)? {
        get { self[OpenAboutActionKey.self] }
        set { self[OpenAboutActionKey.self] = newValue }
    }
    var openGuideAction: (() -> Void)? {
        get { self[OpenGuideActionKey.self] }
        set { self[OpenGuideActionKey.self] = newValue }
    }
    var checkUpdatesAction: (() -> Void)? {
        get { self[CheckUpdatesActionKey.self] }
        set { self[CheckUpdatesActionKey.self] = newValue }
    }
}

struct DesktopCommands: Commands {
    @FocusedValue(\.navigateDestination) private var navigate
    @FocusedValue(\.newAccountAction) private var addAccount
    @FocusedValue(\.openQuickSwitcherAction) private var openQuickSwitcher
    @FocusedValue(\.refreshAllAgentsAction) private var refreshAllAgents
    @FocusedValue(\.openAboutAction) private var openAbout
    @FocusedValue(\.openGuideAction) private var openGuide
    @FocusedValue(\.checkUpdatesAction) private var checkUpdates
    @Environment(\.openURL) private var openURL

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button("关于 盏 · Fill") { openAbout?() }
                .disabled(openAbout == nil)
            Button("检查更新…") { checkUpdates?() }
                .disabled(checkUpdates == nil)
        }
        CommandGroup(replacing: .appSettings) {
            Button("设置…") { navigate?(3) }
                .keyboardShortcut(",", modifiers: .command)
                .disabled(navigate == nil)
        }
        CommandGroup(replacing: .newItem) {
            Button("添加 AI 服务…") { addAccount?() }
                .keyboardShortcut("n", modifiers: .command)
                .disabled(addAccount == nil)
            Button("立即刷新全部 Agent") { refreshAllAgents?() }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(refreshAllAgents == nil)
            Divider()
            Button("快速切换 Agent") { openQuickSwitcher?() }
                .keyboardShortcut("k", modifiers: [.command, .shift])
                .disabled(openQuickSwitcher == nil)
        }
        CommandMenu("前往") {
            Button("概览") { navigate?(0) }.keyboardShortcut("1", modifiers: .command)
            Button("活动") { navigate?(4) }.keyboardShortcut("2", modifiers: .command)
            Button("算力日历") { navigate?(5) }.keyboardShortcut("3", modifiers: .command)
            Button("账号") { navigate?(11) }.keyboardShortcut("6", modifiers: .command)
            Divider()
            Button("分享") { navigate?(10) }.keyboardShortcut("4", modifiers: .command)
            Button("账本") { navigate?(1) }.keyboardShortcut("5", modifiers: .command)
        }
        SidebarCommands()
        CommandGroup(replacing: .help) {
            Button("使用指南") { openGuide?() }
                .disabled(openGuide == nil)
            Divider()
            Button("Fill 官网与文档") {
                if let url = URL(string: "https://runezyq.github.io/fill/") {
                    openURL(url)
                }
            }
            Button("GitHub 开源仓库") {
                if let url = URL(string: "https://github.com/Runezyq/fill") {
                    openURL(url)
                }
            }
        }
    }
}
#endif
