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
    @AppStorage(AppLocalization.storageKey) private var language = "system"
    @AppStorage("features.billing-planning.enabled.v1") private var ledger = true
    @State private var movingForward = true
    @State private var userPickedLanguage = false
    #if os(macOS)
    private enum Step: Int, CaseIterable { case language = 0, agents = 1, features = 2 }
    @State private var step: Step = .language
    #else
    private enum IOSStep: Int, CaseIterable { case language = 0, features = 1 }
    @State private var iosStep: IOSStep = .language
    @AppStorage("features.pro-workspace.enabled.v1") private var heatmap = true
    @AppStorage("features.api-budget.enabled.v1") private var budgets = true
    @AppStorage("features.team-studio.enabled.v1") private var team = false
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
                    move(to: step == .features ? .agents : .language)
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
                    move(to: step == .language ? .agents : .features)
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
        Form {
            Section {
                Toggle(english ? "Subscriptions and reports" : "订阅账本与月报", isOn: $ledger)
                Toggle(english ? "Usage heatmap" : "用量热力图", isOn: $heatmap)
                Toggle(english ? "API budget" : "API 预算", isOn: $budgets)
                Toggle(english ? "Team summary" : "团队用量摘要", isOn: $team)
            } footer: {
                Text(english
                     ? "To see quota from your Mac, connect the same folder in Settings."
                     : "在「设置」里连接与 Mac 相同的同步文件夹，即可查看额度。")
            }
            if ledger {
                Section {
                    Button(english ? "Add a service" : "添加第一项服务", action: onAddAccount)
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

struct GettingStartedGuide: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.fillJumpToTab) private var jumpToTab
    @AppStorage("features.billing-planning.enabled.v1") private var ledger = true
    var onDone: (() -> Void)? = nil
    private var english: Bool { AppLocalization.isEnglish() }

    var body: some View {
        ExperiencePage(maximumWidth: 710) { _ in
            VStack(alignment: .leading, spacing: 18) {
                Text(english ? "Where to begin" : "从哪里开始")
                    .font(.title2.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    .accessibilityIdentifier("guide.title")
                #if os(macOS)
                let modules = ModuleLibrary.shared
                guide("square.grid.2x2", 3, english ? "Choose tools" : "选择功能",
                      english ? "Open General → Modules to select tools or import a local dashboard card." :
                        "在「通用 → 功能模块」里开关工具。想自己做概览卡片，可以在「扩展」里复制给 Agent 的提示词。")
                if modules.activity {
                    guide("waveform.path.ecg", 4, english ? "Activity" : "查看任务进度",
                          english ? "See the current step for each connected tool." :
                            "在「活动」里看正在运行和等待确认的任务。")
                }
                if modules.spending {
                    guide("gauge.with.dots.needle.50percent", 3, english ? "Spending alerts" : "设置用量提醒",
                          english ? "Set a daily API amount or a weekly shared limit in Settings → General. Send a test to check delivery." :
                            "在「设置 → 通用」里设置 Codex API 每日金额、Antigravity 共享周用量，点「发送测试」核对系统通知。")
                }
                if modules.accounts {
                    guide("person.2", 11, english ? "Manage accounts" : "添加账号和入口",
                          english ? "Add an OpenAI subscription or an API. Select a CC Switch provider to import." :
                            "到「账号」添加 OpenAI 订阅或 API。也可以从 CC Switch 选取入口，确认后再保存。")
                }
                if modules.features.contains("calendar") {
                    guide("calendar", 5, english ? "Reset calendar" : "查看重置日历",
                          english ? "Compare upcoming reset times in the calendar." : "对照各个工具的重置时间，安排接下来的任务。")
                }
                if modules.sharing {
                    guide("square.and.arrow.up", 10, english ? "Share a card" : "导出用量卡片",
                          english ? "Choose a theme and check the preview before saving a PNG." :
                            "在「分享」选好主题和工具，确认预览后保存 PNG。发布到 GitHub 前，再核对一次公开内容。")
                }
                #else
                guide("gauge.with.dots.needle.50percent", 4, english ? "Check your quota" : "在手机查看额度",
                      english ? "Connect the same sync folder as your Mac in Settings. Check when each limit was last updated." :
                        "在设置中连接与 Mac 相同的同步文件夹。查看 5 小时和 7 天的读数时，先看更新时间。")
                #endif
                if ledger {
                    #if os(macOS)
                    guide("wallet.pass", 1, english ? "Subscriptions" : "管理订阅",
                          english ? "Add a service in Ledger to track monthly costs and renewal dates." :
                            "在账本里添加服务，查看本月花费和下次续费日期。")
                    #else
                    guide("wallet.pass", 0, english ? "Subscriptions" : "管理订阅",
                          english ? "Add a service in Overview to track monthly costs and renewal dates." :
                            "在概览里添加服务，查看本月花费和下次续费日期。")
                    #endif
                }
                if let onDone {
                    Button(english ? "Done" : "知道了", action: onDone)
                        .modifier(PrimaryActionStyle())
                }
            }
        }
        .localizedNavigationTitle("使用指南").nativeInlineTitle()
    }

    private func guide(_ symbol: String, _ target: Int, _ title: String, _ detail: String) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Label(title, systemImage: symbol).font(.headline)
                Spacer()
                if let jumpToTab {
                    Button(english ? "Open" : "打开") {
                        if let onDone { onDone() } else { dismiss() }
                        jumpToTab(target)
                    }
                    .buttonStyle(ContinuumGlassButtonStyle())
                    .accessibilityLabel((english ? "Open " : "打开") + title)
                }
            }
            Text(detail).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            Divider().padding(.top, 10)
        }
    }
}
