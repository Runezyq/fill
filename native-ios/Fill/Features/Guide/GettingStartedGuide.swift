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
    @AppStorage(AppLocalization.storageKey) private var language = "system"
    @AppStorage("features.billing-planning.enabled.v1") private var ledger = true
    #if os(macOS)
    private enum Step: Hashable { case connect, modules }
    @State private var step: Step = .connect
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    #else
    @AppStorage("features.pro-workspace.enabled.v1") private var heatmap = true
    @AppStorage("features.api-budget.enabled.v1") private var budgets = true
    @AppStorage("features.team-studio.enabled.v1") private var team = false
    #endif
    private var english: Bool { AppLocalization.isEnglish(preference: language) }

    var body: some View {
        #if os(macOS)
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 14) {
                Image(nsImage: NSApp.applicationIconImage)
                    .resizable().interpolation(.high).frame(width: 48, height: 48)
                    .accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 4) {
                    Text(english ? "Welcome to Fill" : "欢迎使用盏")
                        .font(.title2.weight(.semibold))
                    Text(english ? "You can reopen this guide from Settings." : "之后可在「设置」中重新打开引导。")
                        .font(.callout).foregroundStyle(.secondary)
                }
                Spacer()
                languageMenu
            }
            .padding(.horizontal, 24).padding(.vertical, 18)
            CohesiveSegmentedBar(items: [
                .init(Step.connect, title: english ? "Connect a tool" : "接入工具"),
                .init(Step.modules, title: english ? "Features" : "功能模块")
            ], selection: $step, expandsHorizontally: true, label: "设置方式")
                .frame(width: 248)
                .padding(.horizontal, 24).padding(.bottom, 14)
            Divider()
            ZStack {
                FirstToolConnection(english: english)
                    .opacity(step == .connect ? 1 : 0)
                    .disabled(step != .connect)
                    .accessibilityHidden(step != .connect)
                if step == .modules {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 12) {
                            BuiltInModuleList(showCacheActions: false)
                            if let issue = ModuleLibrary.shared.issue {
                                Text(issue).font(.callout).foregroundStyle(.orange)
                            }
                            if ModuleLibrary.shared.needsQuotas { AgentDisclosure() }
                        }
                        .padding(.horizontal, 28).padding(.vertical, 8)
                    }
                    .transition(.opacity)
                }
            }
            .animation(FillMotion.page(reduceMotion: reduceMotion), value: step)
            Divider()
            HStack(spacing: 14) {
                currencyMenu
                Spacer()
                if ModuleLibrary.shared.features.contains("ledger") {
                    Button(english ? "Add a service" : "添加服务", action: onAddAccount)
                        .buttonStyle(ContinuumGlassButtonStyle())
                        .accessibilityIdentifier("welcome.add-account")
                }
                Button(ModuleLibrary.shared.enabled.isEmpty ? (english ? "Skip for now" : "暂时跳过")
                                                            : (english ? "Done" : "完成"), action: onDismiss)
                    .buttonStyle(ContinuumGlassButtonStyle(prominent: true))
                    .keyboardShortcut(.defaultAction)
                    .accessibilityIdentifier("welcome.skip")
            }
            .padding(.horizontal, 26).frame(height: 70)
        }
        .frame(width: 620, height: min(620, (NSScreen.main?.visibleFrame.height ?? 760) - 70))
        .onExitCommand(perform: onDismiss)
        #else
        NavigationStack {
            Form {
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(english ? "Welcome to Fill" : "欢迎使用 Fill")
                            .font(.title2.weight(.semibold))
                        Text(english ? "Check usage synced from your Mac or start a personal ledger on this phone." :
                             "同步 Mac 上的用量，或从手机上的第一笔订阅开始。")
                            .font(.body).foregroundStyle(.secondary)
                    }.padding(.vertical, 8)
                }.listRowBackground(Color.clear).listRowInsets(EdgeInsets())
                Section {
                    languageMenu
                    currencyMenu
                }
                Section {
                    Toggle(english ? "Subscriptions and reports" : "订阅账本与月报", isOn: $ledger)
                    Toggle(english ? "Usage heatmap" : "用量热力图", isOn: $heatmap)
                    Toggle(english ? "API budget" : "API 预算", isOn: $budgets)
                    Toggle(english ? "Team summary" : "团队用量摘要", isOn: $team)
                } footer: {
                    Text(english ? "To see quota from your Mac, connect the same folder in Settings." :
                            "在「设置」里连接与 Mac 相同的同步文件夹，即可查看额度。")
                }
                if ledger {
                    Section {
                        Button(english ? "Add a service" : "添加第一项服务", action: onAddAccount)
                            .accessibilityIdentifier("welcome.add-account")
                    }
                }
            }
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) {
                    Button(english ? "Done" : "完成", action: onDismiss)
                        .accessibilityIdentifier("welcome.skip")
                }
            }
        }
        #endif
    }

    private var languageMenu: some View {
        Picker("应用语言", selection: $language) {
            Text("跟随系统").tag("system")
            Text("简体中文").tag("zh-Hans")
            Text("English").tag("en")
        }
        .pickerStyle(.menu)
        #if os(macOS)
        .labelsHidden().fixedSize()
        #endif
        .accessibilityIdentifier("welcome.language")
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
                ForEach(DevTaskSource.allCases, id: \.self) { source in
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
                          english ? "See the current step for each connected tool. Press Esc to close search." :
                            "在「活动」里看正在运行和等待确认的任务。搜索 Agent 时按 Esc 可回到原来的页面。")
                }
                if modules.spending {
                    guide("gauge.with.dots.needle.50percent", 3, english ? "Spending alerts" : "设置用量提醒",
                          english ? "Set a daily API amount or a weekly shared limit under Usage & Alerts. Send a test to check delivery." :
                            "在「用量与提醒」里设置 Codex API 每日金额、Antigravity 共享周用量，点「发送测试」核对系统通知。")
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
                guide("externaldrive", 3, english ? "Back up your ledger" : "备份与恢复",
                      english ? "Open Backup & Restore in Settings. Export your current ledger before importing a backup." :
                        "在设置的「备份与恢复」中导出当前账本。导入旧备份前，先核对内容和日期。")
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
