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
private struct OpenWelcomeActionKey: FocusedValueKey {
    typealias Value = () -> Void
}
private struct OpenPrivacyDisclaimerActionKey: FocusedValueKey {
    typealias Value = () -> Void
}
private struct OpenSyncFolderActionKey: FocusedValueKey {
    typealias Value = () -> Void
}
private struct OpenPricingCatalogActionKey: FocusedValueKey {
    typealias Value = () -> Void
}
private struct OpenModulesActionKey: FocusedValueKey {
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
    var openWelcomeAction: (() -> Void)? {
        get { self[OpenWelcomeActionKey.self] }
        set { self[OpenWelcomeActionKey.self] = newValue }
    }
    var openPrivacyDisclaimerAction: (() -> Void)? {
        get { self[OpenPrivacyDisclaimerActionKey.self] }
        set { self[OpenPrivacyDisclaimerActionKey.self] = newValue }
    }
    var openSyncFolderAction: (() -> Void)? {
        get { self[OpenSyncFolderActionKey.self] }
        set { self[OpenSyncFolderActionKey.self] = newValue }
    }
    var openPricingCatalogAction: (() -> Void)? {
        get { self[OpenPricingCatalogActionKey.self] }
        set { self[OpenPricingCatalogActionKey.self] = newValue }
    }
    var openModulesAction: (() -> Void)? {
        get { self[OpenModulesActionKey.self] }
        set { self[OpenModulesActionKey.self] = newValue }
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
    @FocusedValue(\.openWelcomeAction) private var openWelcome
    @FocusedValue(\.openPrivacyDisclaimerAction) private var openPrivacyDisclaimer
    @FocusedValue(\.openSyncFolderAction) private var openSyncFolder
    @FocusedValue(\.openPricingCatalogAction) private var openPricingCatalog
    @FocusedValue(\.openModulesAction) private var openModules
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
            Button(t("Agent 联动与自动同步…")) {
                NotificationCenter.default.post(name: .fillOpenAgentHub, object: nil)
            }
            .keyboardShortcut("a", modifiers: [.command, .shift])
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
            Button(t("账号")) { navigate?(11) }.keyboardShortcut("6", modifiers: .command)
            Divider()
            Button(t("分享")) { navigate?(10) }.keyboardShortcut("4", modifiers: .command)
            Button(t("账本")) { navigate?(1) }.keyboardShortcut("5", modifiers: .command)
        }
        SidebarCommands()
        CommandGroup(replacing: .help) {
            Button(t("关于 盏 · Fill")) { openAbout?() }
                .disabled(openAbout == nil)
            Button(t("检查更新…")) { checkUpdates?() }
                .disabled(checkUpdates == nil)
            Divider()
            Button(t("同步文件夹…")) { openSyncFolder?() }
                .disabled(openSyncFolder == nil)
            Button(t("价格目录…")) { openPricingCatalog?() }
                .disabled(openPricingCatalog == nil)
            Button(t("功能模块…")) { openModules?() }
                .disabled(openModules == nil)
            Divider()
            Button(t("隐私与免责声明…")) { openPrivacyDisclaimer?() }
                .disabled(openPrivacyDisclaimer == nil)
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
