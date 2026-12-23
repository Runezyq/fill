#if os(macOS)
import SwiftUI

private struct NavigateDestinationKey: FocusedValueKey {
    typealias Value = (Int) -> Void
}
private struct NewAccountActionKey: FocusedValueKey {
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
private struct OpenWelcomeActionKey: FocusedValueKey {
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
    var openWelcomeAction: (() -> Void)? {
        get { self[OpenWelcomeActionKey.self] }
        set { self[OpenWelcomeActionKey.self] = newValue }
    }
    var checkUpdatesAction: (() -> Void)? {
        get { self[CheckUpdatesActionKey.self] }
        set { self[CheckUpdatesActionKey.self] = newValue }
    }
}

struct DesktopCommands: Commands {
    @AppStorage(AppLocalization.storageKey) private var appLanguage = "system"
    @FocusedValue(\.navigateDestination) private var navigate
    @FocusedValue(\.newAccountAction) private var addAccount
    @FocusedValue(\.refreshAllAgentsAction) private var refreshAllAgents
    @FocusedValue(\.openAboutAction) private var openAbout
    @FocusedValue(\.openGuideAction) private var openGuide
    @FocusedValue(\.openWelcomeAction) private var openWelcome
    @FocusedValue(\.checkUpdatesAction) private var checkUpdates
    @Environment(\.openURL) private var openURL

    private func t(_ key: String) -> String {
        AppLocalization.tr(key, preference: appLanguage)
    }

    var body: some Commands {
        CommandGroup(replacing: .appInfo) {
            Button(t("关于 盏 · Fill")) { openAbout?() }
                .disabled(openAbout == nil)
            Button(t("检查更新…")) { checkUpdates?() }
                .disabled(checkUpdates == nil)
        }
        CommandGroup(replacing: .appSettings) {
            Button(t("设置…")) { navigate?(3) }
                .keyboardShortcut(",", modifiers: .command)
                .disabled(navigate == nil)
        }
        CommandGroup(replacing: .newItem) {
            Button(t("添加 AI 服务…")) { addAccount?() }
                .keyboardShortcut("n", modifiers: .command)
                .disabled(addAccount == nil)
            Button(t("立即刷新全部 Agent")) { refreshAllAgents?() }
                .keyboardShortcut("r", modifiers: .command)
                .disabled(refreshAllAgents == nil)
        }
        CommandMenu(t("前往")) {
            Button(t("概览")) { navigate?(0) }.keyboardShortcut("1", modifiers: .command)
            Button(t("活动")) { navigate?(4) }.keyboardShortcut("2", modifiers: .command)
            Button(t("算力日历")) { navigate?(5) }.keyboardShortcut("3", modifiers: .command)
            Button(t("账号")) { navigate?(11) }.keyboardShortcut("6", modifiers: .command)
            Divider()
            Button(t("分享")) { navigate?(10) }.keyboardShortcut("4", modifiers: .command)
            Button(t("账本")) { navigate?(1) }.keyboardShortcut("5", modifiers: .command)
        }
        SidebarCommands()
        CommandGroup(replacing: .help) {
            Button(t("使用指南")) { openGuide?() }
                .disabled(openGuide == nil)
            Button(t("欢迎引导…")) { openWelcome?() }
                .disabled(openWelcome == nil)
            Divider()
            Button(t("Fill 官网与文档")) {
                if let url = URL(string: "https://runezyq.github.io/fill/") {
                    openURL(url)
                }
            }
            Button(t("GitHub 开源仓库")) {
                if let url = URL(string: "https://github.com/Runezyq/fill") {
                    openURL(url)
                }
            }
        }
    }
}
#endif
