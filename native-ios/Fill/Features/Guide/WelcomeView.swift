import SwiftUI
import FillCore
#if os(macOS)
import AppKit
#endif

/// First launch and Settings use the same module selection and currency writer.
struct WelcomeView: View {
    let onAddAccount: () -> Void
    let onDismiss: () -> Void
    @Environment(AppStore.self) private var store
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #if os(macOS)
    @Environment(DynamicIslandPreferences.self) private var island
    #endif
    @AppStorage(AppLocalization.storageKey) private var language = "system"
    @AppStorage("features.billing-planning.enabled.v1") private var ledger = true
    @State private var movingForward = true
    @State private var userPickedLanguage = false
    #if os(macOS)
    private enum Step: Int, CaseIterable { case language = 0, agents = 1, menuBar = 2, features = 3 }
    @State private var step: Step = .language
    #else
    private enum IOSStep: Int, CaseIterable { case language = 0, features = 1 }
    @State private var iosStep: IOSStep = .language
    #endif
    private var english: Bool { AppLocalization.isEnglish(preference: language) }
    private var detectedSystemIsEnglish: Bool { AppLocalization.systemLanguageCode == "en" }

    private var languageBinding: Binding<String> {
        AppLocalization.languageBinding(for: $language) { next in
            userPickedLanguage = true
            guard !store.settings.useCustomDisplayCurrency else { return }
            let target = SystemLocaleDefaults.defaultCurrency(forLanguagePreference: next)
            if store.settings.displayCurrency != target {
                _ = store.setDisplayCurrency(target)
            }
        }
    }

    var body: some View {
        #if os(macOS)
        VStack(spacing: 0) {
            if isRunningFromDiskImage {
                diskImageNoticeStrip
                Divider()
            }
            macTopBar
            ZStack {
                Group {
                    switch step {
                    case .language:
                        macLanguageStep
                    case .agents:
                        macAgentsStep
                    case .menuBar:
                        macMenuBarStep
                    case .features:
                        macFeaturesStep
                    }
                }
                .id(step)
                .transition(FillMotion.paneTransition(forward: movingForward, reduceMotion: reduceMotion))
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .animation(FillMotion.page(reduceMotion: reduceMotion), value: step)
            Divider()
            macBottomBar
        }
        .frame(width: 640, height: min(520, (NSScreen.main?.visibleFrame.height ?? 760) - 70))
        .onExitCommand(perform: onDismiss)
        #else
        NavigationStack {
            ZStack {
                Group {
                    switch iosStep {
                    case .language:
                        iosLanguageStep
                    case .features:
                        iosFeaturesStep
                    }
                }
                .id(iosStep)
                .transition(FillMotion.paneTransition(forward: movingForward, reduceMotion: reduceMotion))
            }
            .animation(FillMotion.page(reduceMotion: reduceMotion), value: iosStep)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if iosStep == .features {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(english ? "Back" : "上一步") {
                            moveIOS(to: .language)
                        }
                        .accessibilityIdentifier("welcome.back")
                    }
                    ToolbarItem(placement: .confirmationAction) {
                        Button(english ? "Get Started" : "开始使用", action: onDismiss)
                            .accessibilityIdentifier("welcome.skip")
                    }
                } else {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(english ? "Skip" : "跳过", action: onDismiss)
                            .accessibilityIdentifier("welcome.skip")
                    }
                }
            }
        }
        #endif
    }

    #if os(macOS)
    private var isRunningFromDiskImage: Bool {
        if ProcessInfo.processInfo.arguments.contains("--ui-testing") { return false }
        let url = Bundle.main.bundleURL
        if url.path.contains("/AppTranslocation/") { return true }
        let values = try? url.resourceValues(forKeys: [.volumeIsReadOnlyKey])
        return values?.volumeIsReadOnly == true
    }

    private var installerHelperURL: URL? {
        let candidate = Bundle.main.bundleURL
            .deletingLastPathComponent()
            .appendingPathComponent("安装 盏 · Fill.app")
        return FileManager.default.fileExists(atPath: candidate.path) ? candidate : nil
    }

    private var diskImageNoticeStrip: some View {
        HStack(spacing: 10) {
            Image(systemName: "externaldrive")
                .font(.caption)
                .foregroundStyle(.secondary)
            Text(english
                 ? "Running from the disk image. Move Fill to Applications first."
                 : "当前正在安装包中运行，建议先移入「应用程序」")
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(1)
            Spacer(minLength: 8)
            if let helperURL = installerHelperURL {
                Button(english ? "Open Installer" : "打开安装助手") {
                    NSWorkspace.shared.open(helperURL)
                }
                .buttonStyle(ContinuumGlassButtonStyle(size: .small))
            }
        }
        .padding(.horizontal, 28)
        .padding(.vertical, 9)
        .background(Color.primary.opacity(0.05))
    }

    private var macTopBar: some View {
        HStack {
            HStack(spacing: 6) {
                ForEach(Step.allCases, id: \.rawValue) { item in
                    let isActive = item == step
                    let canJumpBack = item.rawValue < step.rawValue
                    Button {
                        if canJumpBack { move(to: item) }
                    } label: {
                        Capsule(style: .continuous)
                            .fill(isActive ? Color.primary : Color.primary.opacity(0.18))
                            .frame(width: isActive ? 18 : 5, height: 5)
                            .contentShape(Rectangle().inset(by: -6))
                    }
                    .buttonStyle(.plain)
                    .disabled(!canJumpBack)
                    .accessibilityLabel(stepLabel(item))
                    .accessibilityAddTraits(isActive ? .isSelected : [])
                }
            }
            .animation(FillMotion.selection(reduceMotion: reduceMotion), value: step)

            Spacer()

            if step != .features {
                Button(english ? "Skip" : "跳过", action: onDismiss)
                    .buttonStyle(.plain)
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .accessibilityIdentifier("welcome.skip")
            }
        }
        .padding(.horizontal, 28)
        .frame(height: 52)
    }

    private var macLanguageStep: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 10)
            Image(nsImage: NSApp.applicationIconImage)
                .resizable()
                .interpolation(.high)
                .frame(width: 36, height: 36)
                .padding(.bottom, 10)
                .accessibilityHidden(true)

            GreetingGlyphStage(
                resolvedEnglish: english,
                userPickedLanguage: userPickedLanguage,
                fontSize: 54
            )

            Text(english
                 ? "Agent quotas and live progress, quiet in your menu bar"
                 : "在菜单栏看清 Agent 额度与任务进度")
                .font(.callout)
                .foregroundStyle(.secondary)
                .padding(.top, 2)
                .padding(.bottom, 22)

            CohesiveSegmentedBar(
                items: [
                    .init("system", english ? "System" : "跟随系统"),
                    .init("zh-Hans", "简体中文"),
                    .init("en", "English")
                ],
                selection: languageBinding,
                expandsHorizontally: true,
                label: "应用语言",
                compact: true
            )
            .frame(width: 340)
            .accessibilityIdentifier("welcome.language")

            if language == "system" {
                Text(detectedHintText)
                    .font(.caption)
                    .foregroundStyle(.tertiary)
                    .padding(.top, 8)
            }

            currencyMenu
                .padding(.top, 16)
            Spacer(minLength: 14)
        }
        .padding(.horizontal, 28)
    }

    private var macAgentsStep: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(english ? "Connect Local Agents" : "接入本机 Agent")
                    .font(.title3.weight(.semibold))
                Text(english
                     ? "Read-only access to local session folders. No API key needed."
                     : "只读读取本机会话目录，无需填写 API 密钥")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 28)
            .padding(.top, 4)
            .padding(.bottom, 12)
            Divider()
            FirstToolConnection(english: english)
        }
    }

    private var macMenuBarStep: some View {
        @Bindable var islandBind = island
        return VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(english ? "Menu Bar When Idle" : "菜单栏空闲显示")
                    .font(.title3.weight(.semibold))
                Text(english
                     ? "Choose how Fill rests in your menu bar when no Agent is running. You can change this anytime in Settings."
                     : "选择没有 Agent 运行时，盏在菜单栏里的停留方式。之后可随时在「设置」修改。")
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .padding(.horizontal, 28)
            .padding(.top, 4)
            .padding(.bottom, 12)
            Divider()
            VStack(spacing: 10) {
                ForEach(DynamicIslandPreferences.IdleBehavior.allCases) { option in
                    let selected = island.idleBehavior == option
                    Button {
                        withAnimation(FillMotion.selection(reduceMotion: reduceMotion)) {
                            islandBind.idleBehavior = option
                        }
                    } label: {
                        HStack(spacing: 14) {
                            welcomeMenuBarPreview(option)
                                .frame(width: 96, height: 34)
                            VStack(alignment: .leading, spacing: 3) {
                                HStack(spacing: 6) {
                                    Text(english ? option.englishTitle : option.title)
                                        .font(.body.weight(.semibold))
                                        .foregroundStyle(.primary)
                                    if option == .compactVessel {
                                        Text(english ? "Recommended" : "推荐")
                                            .font(.caption2.weight(.medium))
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Text(english ? option.englishSummary : option.summary)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                                    .fixedSize(horizontal: false, vertical: true)
                            }
                            Spacer(minLength: 6)
                            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                .font(.body.weight(.medium))
                                .foregroundStyle(selected ? Color.primary : Color.secondary.opacity(0.45))
                        }
                        .padding(.horizontal, 14)
                        .padding(.vertical, 12)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .fill(Color.primary.opacity(selected ? 0.08 : 0.03))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                .strokeBorder(Color.primary.opacity(selected ? 0.28 : 0.08), lineWidth: selected ? 1.1 : 0.75)
                        )
                        .contentShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("welcome.menubar.\(option.rawValue)")
                    .accessibilityAddTraits(selected ? .isSelected : [])
                }
            }
            .padding(.horizontal, 28)
            .padding(.vertical, 16)
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder
    private func welcomeMenuBarPreview(_ option: DynamicIslandPreferences.IdleBehavior) -> some View {
        ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(Color.primary.opacity(0.05))
                .overlay(
                    RoundedRectangle(cornerRadius: 8, style: .continuous)
                        .strokeBorder(Color.primary.opacity(0.08), lineWidth: 0.75)
                )
            switch option {
            case .compactVessel:
                FillMark(remaining: 82)
                    .foregroundStyle(.primary)
                    .frame(width: 17, height: 17)
            case .keepExpanded:
                HStack(spacing: 5) {
                    FillMark(remaining: 82)
                        .foregroundStyle(.primary)
                        .frame(width: 15, height: 15)
                    Text("82%")
                        .font(.system(size: 11.5, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(.primary)
                }
            case .hide:
                Image(systemName: "eye.slash")
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.tertiary)
            }
        }
        .accessibilityHidden(true)
    }

    private var macFeaturesStep: some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(alignment: .leading, spacing: 4) {
                Text(english ? "Choose Features" : "选择功能模块")
                    .font(.title3.weight(.semibold))
                Text(english
                     ? "Change anytime in Settings. Turning off a module keeps your data."
                     : "可随时在「设置 → 通用」中开关，关闭模块不会删除已有记录")
                    .font(.callout)
                    .foregroundStyle(.secondary)
            }
            .padding(.horizontal, 28)
            .padding(.top, 4)
            .padding(.bottom, 12)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 12) {
                    BuiltInModuleList(showCacheActions: false)
                    if let issue = ModuleLibrary.shared.issue {
                        Text(issue).font(.callout).foregroundStyle(.orange)
                    }
                    if ModuleLibrary.shared.needsQuotas { AgentDisclosure() }
                }
                .padding(.horizontal, 28)
                .padding(.vertical, 8)
            }
        }
    }

    private var macBottomBar: some View {
        HStack(spacing: 12) {
            if step != .language {
                Button(english ? "Back" : "上一步") {
                    if let prev = Step(rawValue: step.rawValue - 1) {
                        move(to: prev)
                    }
                }
                .buttonStyle(ContinuumGlassButtonStyle())
                .accessibilityIdentifier("welcome.back")
            }
            Spacer()
            if step == .features && ModuleLibrary.shared.features.contains("ledger") {
                Button(english ? "Add a service" : "添加服务", action: onAddAccount)
                    .buttonStyle(ContinuumGlassButtonStyle())
                    .accessibilityIdentifier("welcome.add-account")
            }
            if step == .features {
                Button(
                    ModuleLibrary.shared.enabled.isEmpty
                        ? (english ? "Enter Overview" : "先看看概览")
                        : (english ? "Get Started" : "开始使用"),
                    action: onDismiss
                )
                .buttonStyle(ContinuumGlassButtonStyle(prominent: true))
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("welcome.skip")
            } else {
                Button(english ? "Continue" : "继续") {
                    if let next = Step(rawValue: step.rawValue + 1) {
                        move(to: next)
                    }
                }
                .buttonStyle(ContinuumGlassButtonStyle(prominent: true))
                .keyboardShortcut(.defaultAction)
                .accessibilityIdentifier("welcome.next")
            }
        }
        .padding(.horizontal, 28)
        .frame(height: 68)
    }

    private func move(to next: Step) {
        movingForward = next.rawValue >= step.rawValue
        withAnimation(FillMotion.page(reduceMotion: reduceMotion)) {
            step = next
        }
    }

    private func stepLabel(_ item: Step) -> String {
        switch item {
        case .language: return english ? "Language" : "语言"
        case .agents: return english ? "Local Agents" : "接入 Agent"
        case .menuBar: return english ? "Menu Bar" : "菜单栏"
        case .features: return english ? "Features" : "功能模块"
        }
    }
    #else
    private var iosLanguageStep: some View {
        VStack(spacing: 0) {
            Spacer(minLength: 24)
            GreetingGlyphStage(
                resolvedEnglish: english,
                userPickedLanguage: userPickedLanguage,
                fontSize: 46
            )
            Text(english
                 ? "Check usage synced from your Mac or start a personal ledger on this phone."
                 : "同步 Mac 上的用量，或从手机上的第一笔订阅开始。")
                .font(.callout)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
                .padding(.top, 4)
                .padding(.bottom, 28)

            VStack(spacing: 14) {
                CohesiveSegmentedBar(
                    items: [
                        .init("system", english ? "System" : "跟随系统"),
                        .init("zh-Hans", "简体中文"),
                        .init("en", "English")
                    ],
                    selection: languageBinding,
                    expandsHorizontally: true,
                    label: "应用语言"
                )
                .accessibilityIdentifier("welcome.language")

                if language == "system" {
                    Text(detectedHintText)
                        .font(.caption)
                        .foregroundStyle(.tertiary)
                }

                currencyMenu
                    .padding(.top, 6)
            }
            .padding(.horizontal, 24)

            Spacer(minLength: 24)

            Button {
                moveIOS(to: .features)
            } label: {
                Text(english ? "Continue" : "继续")
                    .frame(maxWidth: .infinity)
            }
            .buttonStyle(ContinuumGlassButtonStyle(prominent: true))
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
            .accessibilityIdentifier("welcome.next")
        }
    }

    private var iosFeaturesStep: some View {
        EditorScroll(maxWidth: 560) {
            EditorCard(footer: english
                       ? "To see quota from your Mac, connect the same folder in Settings."
                       : "在「设置」里连接与 Mac 相同的同步文件夹，即可查看额度。") {
                Toggle(english ? "Subscriptions and reports" : "订阅账本与月报", isOn: $ledger)
                    .toggleStyle(.switch)
            }
            if ledger {
                EditorCard {
                    Button(english ? "Add a service" : "添加第一项服务", action: onAddAccount)
                        .buttonStyle(ContinuumGlassButtonStyle(prominent: true))
                        .accessibilityIdentifier("welcome.add-account")
                }
            }
        }
    }

    private func moveIOS(to next: IOSStep) {
        movingForward = next.rawValue >= iosStep.rawValue
        withAnimation(FillMotion.page(reduceMotion: reduceMotion)) {
            iosStep = next
        }
    }
    #endif

    private var detectedHintText: String {
        if english {
            return "Detected system language: \(detectedSystemIsEnglish ? "English" : "Simplified Chinese")"
        } else {
            return "已识别系统语言：\(detectedSystemIsEnglish ? "English" : "简体中文")"
        }
    }

    private var currencyMenu: some View {
        Picker(english ? "Currency" : "显示币种", selection: Binding(
            get: { store.settings.effectiveDisplayCurrency.code },
            set: { if let currency = Currency(rawValue: $0) { _ = store.setDisplayCurrency(currency) } }
        )) {
            ForEach(Currency.allCases, id: \.rawValue) { value in
                Text(verbatim: value.rawValue).tag(value.rawValue)
            }
            if Currency(rawValue: store.settings.effectiveDisplayCurrency.code) == nil {
                Text(verbatim: store.settings.effectiveDisplayCurrency.code).tag(store.settings.effectiveDisplayCurrency.code)
            }
        }
        .pickerStyle(.menu).fixedSize(horizontal: true, vertical: false)
        .accessibilityIdentifier("welcome.currency")
    }
}

#if os(macOS)
private struct AgentDisclosure: View {
    @Environment(AgentVisibilityPreferences.self) private var visibility
    var body: some View {
        DisclosureGroup("监测的本地 Agent") {
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 146), spacing: 10)], spacing: 12) {
                ForEach([DevTaskSource.codex, .antigravity, .claudeCode], id: \.self) { source in
                    Toggle(isOn: Binding(
                        get: { visibility.isEnabled(source) },
                        set: { visibility.setEnabled(source, $0) }
                    )) {
                        HStack {
                            ToolMark(id: source.rawValue, size: 18)
                            Text(verbatim: source.displayName)
                            Spacer(minLength: 0)
                        }
                    }.toggleStyle(.checkbox)
                }
            }
            .padding(.vertical, 12)
        }.padding(.bottom, 10)
    }
}
#endif
