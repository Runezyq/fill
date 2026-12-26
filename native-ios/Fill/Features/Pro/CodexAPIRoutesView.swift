#if os(macOS)
import SwiftUI
import FillCore

struct CodexAPIRoutesView: View {
    enum Mode {
        case full
        case actionsOnly
        case panelOnly
    }

    let prominentLogin: Bool
    var mode: Mode = .full
    @Environment(MultiAccountStore.self) private var accounts
    @Environment(CodexMonitorStore.self) private var monitor
    @State private var sheet: Sheet?
    @State private var removing: CodexAPIAccount?

    private enum Sheet: String, Identifiable {
        case add, importCCSwitch
        var id: String { rawValue }
    }

    private var subscriptions: [ManagedAccountProfile] {
        accounts.profiles(for: .codex).filter { $0.hasVaultSnapshot && !$0.isManualSlot }
    }

    private var canManage: Bool {
        accounts.preferences.allowCodexQuickSwitch && accounts.isHelperConnected &&
            accounts.apiAction == nil && !accounts.isAddingAccount && !accounts.isSwitching
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if mode != .actionsOnly {
                CodexAPIUsagePanel()
                if !accounts.codexAPIAccounts.isEmpty || monitor.billing.route != nil {
                    switchRouteMenu
                } else {
                    Text("未配置 Codex API 线路 · 点左侧「添加 API 密钥」或「从 CC Switch 导入」")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2)
                }
            }
            if mode != .panelOnly {
                ViewThatFits(in: .horizontal) {
                    HStack(spacing: 6) { primaryActionControls }
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            AccountLoginButton(provider: .codex, prominent: prominentLogin)
                            Button { sheet = .add } label: { Label("API 密钥", systemImage: "key") }
                                .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                                .accessibilityIdentifier("codex.api.add").disabled(!canManage)
                        }
                        Button { sheet = .importCCSwitch } label: { Label("从 CC Switch 导入", systemImage: "square.and.arrow.down") }
                            .buttonStyle(ContinuumGlassButtonStyle(size: .small))
                            .accessibilityIdentifier("codex.api.import").disabled(!canManage)
                    }
                }
            }
            if mode != .actionsOnly, let action = accounts.apiAction, action != "listCCSwitchCodex" {
                HStack {
                    ProgressView().controlSize(.small)
                    Text(action == "addCodexAPI" ? "请在账号助手的安全窗口中输入密钥…" : "正在处理入口…")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
        }
        .workspaceSheet(item: $sheet) { item in
            switch item {
            case .add: AddCodexAPIView()
            case .importCCSwitch: ImportCCSwitchView()
            }
        }
        .alert("移除这个 API 入口？", isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
               presenting: removing) { api in
            Button("移除", role: .destructive) { accounts.sendAPIAction("deleteCodexAPI", target: api.id) }
            Button("取消", role: .cancel) {}
        } message: { api in
            Text("将移除本机保存的「\(api.name)」及密钥。服务商处的密钥不会被撤销。")
        }
    }

    @ViewBuilder private var primaryActionControls: some View {
        AccountLoginButton(provider: .codex, prominent: prominentLogin)
        Button { sheet = .add } label: { Label("API 密钥", systemImage: "key") }
            .buttonStyle(ContinuumGlassButtonStyle(size: .small))
            .accessibilityIdentifier("codex.api.add").disabled(!canManage)
        Button { sheet = .importCCSwitch } label: { Label("CC Switch", systemImage: "square.and.arrow.down") }
            .buttonStyle(ContinuumGlassButtonStyle(size: .small))
            .accessibilityIdentifier("codex.api.import").disabled(!canManage)
    }

    @ViewBuilder private var switchRouteMenu: some View {
        Menu {
            if !accounts.codexAPIAccounts.isEmpty {
                Section("已保存的 API") {
                    ForEach(accounts.codexAPIAccounts) { api in
                        let current = accounts.activeCodexAPI?.id == api.id
                        Button {
                            accounts.sendAPIAction("switchCodexAPI", target: api.id)
                        } label: {
                            Label(api.name, systemImage: current ? "checkmark" : "key")
                        }.disabled(current)
                    }
                }
            }
            if monitor.billing.route != nil {
                if accounts.codexCanRestoreSubscription {
                    Button("切回原订阅") { accounts.sendAPIAction("restoreCodexSubscription") }
                }
                if !subscriptions.isEmpty {
                    Section("OpenAI 订阅") {
                        ForEach(subscriptions) { profile in
                            Button(accounts.accountCaption(profile)) { accounts.requestSwitch(provider: .codex, to: profile.id) }
                        }
                    }
                }
            }
            let inactive = accounts.codexAPIAccounts.filter { $0.id != accounts.activeCodexAPI?.id }
            if !inactive.isEmpty {
                Menu("移除已保存的入口") {
                    ForEach(inactive) { api in Button(api.name) { removing = api } }
                }
            }
        } label: { Label("切换入口", systemImage: "arrow.left.arrow.right") }
        .fixedSize().disabled(!canManage || (accounts.codexAPIAccounts.isEmpty && subscriptions.isEmpty && !accounts.codexCanRestoreSubscription))
        .accessibilityIdentifier("codex.api.switch")
    }
}

struct AddCodexAPIView: View {
    @Environment(MultiAccountStore.self) private var accounts
    @Environment(\.dismiss) private var dismiss
    @State private var official = true
    @State private var name = ""
    @State private var url = ""
    @State private var model = ""

    private var displayName: String { name.isEmpty && official ? "OpenAI API" : name.trimmingCharacters(in: .whitespaces) }
    private var validModel: Bool { model.isEmpty || CodexAPIForm.validModel(model) }
    private var valid: Bool {
        CodexAPIForm.validLabel(displayName) && (official || CodexAPIForm.validEndpoint(url))
            && validModel
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            Text("添加 Codex API").font(.title3.weight(.semibold))
            CohesiveSegmentedBar(items: [.init(true, "OpenAI 官方"), .init(false, "兼容 API")],
                                 selection: $official, expandsHorizontally: true, label: "服务")
            EditorCard {
                TextField("名称", text: $name, prompt: Text(official ? "OpenAI API" : "例如 Sub2API"))
                    .textFieldStyle(.roundedBorder)
                if !official {
                    TextField("Base URL", text: $url, prompt: Text("https://api.example.com/v1"))
                        .textFieldStyle(.roundedBorder)
                }
                TextField("模型", text: $model, prompt: Text("留空沿用当前模型"))
                    .textFieldStyle(.roundedBorder)
            }
            if !validModel {
                Text("请输入服务商提供的模型 ID，不能含有空格。").font(.callout).foregroundStyle(.orange)
            }
            if !official && !url.isEmpty && !CodexAPIForm.validEndpoint(url) {
                Text("请使用 HTTPS 或本机回环地址，地址中不能包含参数或密钥。").font(.callout).foregroundStyle(.orange)
            }
            Label("下一步由本机账号助手单独收取密钥。保存后可在「切换入口」中启用。", systemImage: "lock")
                .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
            HStack {
                Spacer()
                Button("取消") { dismiss() }.workspaceAction().keyboardShortcut(.cancelAction)
                Button("下一步") {
                    accounts.sendAPIAction("addCodexAPI", name: displayName, baseURL: official ? nil : url,
                                           model: model.isEmpty ? nil : model)
                    if accounts.apiAction != nil { dismiss() }
                }.workspaceAction(prominent: true).keyboardShortcut(.defaultAction).disabled(!valid || accounts.apiAction != nil)
            }
        }.padding(22).frame(width: 440)
    }
}

struct ImportCCSwitchView: View {
    @Environment(MultiAccountStore.self) private var accounts
    @Environment(\.dismiss) private var dismiss
    @State private var selection: Set<String> = []
    @State private var login: CCSwitchCodexCandidate?

    private var logins: [CCSwitchCodexCandidate] { accounts.ccSwitchCandidates.filter(\.requiresLogin) }
    private var routes: [CCSwitchCodexCandidate] { accounts.ccSwitchCandidates.filter(\.importsKey) }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                ToolMark(id: "codex", size: 32)
                Text("从 CC Switch 导入").font(.title2.weight(.semibold))
                Spacer()
                Button { reload() } label: { Image(systemName: "arrow.clockwise") }
                    .buttonStyle(ContinuumGlassButtonStyle())
                    .help("重新读取").accessibilityLabel("重新读取")
                    .disabled(accounts.apiAction != nil)
            }
            Group {
                if accounts.apiAction == "listCCSwitchCodex" {
                    ProgressView("读取本机入口…").controlSize(.small)
                } else if let issue = accounts.apiIssue {
                    Label(issue, systemImage: "exclamationmark.circle").foregroundStyle(.secondary)
                } else {
                    ScrollView {
                        VStack(alignment: .leading, spacing: 16) {
                            if !logins.isEmpty {
                                groupHeader("OpenAI 登录", count: logins.count)
                                ForEach(Array(logins.enumerated()), id: \.element.id) { index, item in
                                    HStack(spacing: 12) {
                                        entryLabel(item, in: logins, index: index)
                                        Spacer(minLength: 6)
                                        Button("登录添加") { login = item }
                                            .buttonStyle(ContinuumGlassButtonStyle())
                                            .disabled(accounts.isAddingAccount || accounts.isSwitching)
                                    }
                                }
                                Text("使用 OpenAI 授权添加，当前 Codex 登录保持不变。不会复制 CC Switch 的登录凭据。")
                                    .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                            }
                            if !routes.isEmpty {
                                if !logins.isEmpty { Divider() }
                                groupHeader("API 入口", count: routes.count)
                                ForEach(Array(routes.enumerated()), id: \.element.id) { index, item in
                                    Toggle(isOn: Binding(get: { selection.contains(item.id) }, set: {
                                        if $0 { selection.insert(item.id) } else { selection.remove(item.id) }
                                    })) {
                                        HStack {
                                            entryLabel(item, in: routes, index: index)
                                            Spacer(minLength: 6)
                                            Text(item.endpointHost).font(.callout).lineLimit(1).foregroundStyle(.secondary)
                                        }.contentShape(Rectangle())
                                    }.toggleStyle(.checkbox)
                                }
                                Text("仅保存勾选的 API，不会切换当前入口或改写 CC Switch。")
                                    .font(.callout).foregroundStyle(.secondary)
                            }
                        }
                        .padding(.vertical, 6).padding(.horizontal, 4)
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 236, maxHeight: .infinity)
            Divider()
            HStack {
                Spacer()
                Button("关闭") { dismiss() }.keyboardShortcut(.cancelAction)
                    .buttonStyle(ContinuumGlassButtonStyle())
                if !routes.isEmpty {
                    Button("导入所选 API（\(selection.count)）") {
                        accounts.sendAPIAction("importCCSwitchCodex", candidates: selection.sorted())
                        if accounts.apiAction != nil { dismiss() }
                    }
                    .buttonStyle(ContinuumGlassButtonStyle(prominent: true))
                    .disabled(selection.isEmpty || accounts.apiAction != nil)
                    .keyboardShortcut(.defaultAction)
                }
            }
        }
        .padding(24).frame(width: 520, height: 448)
        .onAppear { reload() }
        .alert("使用 OpenAI 登录？", isPresented: Binding(
            get: { login != nil }, set: { if !$0 { login = nil } }
        ), presenting: login) { item in
            Button("继续登录") {
                accounts.loginAndAddAccount(provider: .codex, from: item)
                dismiss()
            }
            Button("取消", role: .cancel) {}
        } message: { item in
            Text("请在浏览器中选择「\(item.name)」对应的账号。名称只用作本地别名，身份以实际登录为准。")
        }
    }

    private func groupHeader(_ name: LocalizedStringKey, count: Int) -> some View {
        HStack(spacing: 6) {
            Text(name).font(.headline)
            Text(verbatim: "\(count)").font(.body.monospacedDigit()).foregroundStyle(.secondary)
        }
    }

    private func entryLabel(_ item: CCSwitchCodexCandidate, in group: [CCSwitchCodexCandidate], index: Int) -> some View {
        let needsIndex = group.lazy.filter { $0.name == item.name }.prefix(2).count > 1
        return HStack(spacing: 8) {
            Text(verbatim: item.name + (needsIndex ? " · \(index + 1)" : ""))
                .lineLimit(1).truncationMode(.middle)
            if item.isCurrent {
                Text("当前使用").font(.caption.weight(.medium)).foregroundStyle(.secondary)
                    .help("CC Switch 当前使用的入口")
            }
        }
    }

    private func reload() {
        selection.removeAll()
        accounts.sendAPIAction("listCCSwitchCodex")
    }
}
#endif
