#if os(macOS)
import AppKit
import SwiftUI
import FillCore

struct SharedUsageNotices: View {
    @Environment(CodexMonitorStore.self) private var monitor

    var body: some View {
        ForEach(monitor.billing.notices) { notice in
            HStack(spacing: 10) {
                Image(systemName: "bell.badge.fill").foregroundStyle(.orange)
                Text(notice.text).font(.body).fixedSize(horizontal: false, vertical: true)
                Spacer(minLength: 4)
                Button("知道了") { monitor.billing.dismiss(notice) }
                    .controlSize(.small)
                    .help("本周期内不再提示这条提醒")
            }
            .padding(12)
            .background(.orange.opacity(0.09), in: RoundedRectangle(cornerRadius: 12))
        }
    }
}

struct UsageBudgetButton: View {
    @Environment(CodexMonitorStore.self) private var monitor
    @State private var editing = false
    var compact = false

    var body: some View {
        if ModuleLibrary.shared.spending {
            Button { editing = true } label: {
                if compact {
                    Label("计费与提醒", systemImage: "slider.horizontal.3")
                        .font(.callout)
                } else {
                    SettingsLinkRow(title: "API 花费与共享额度提醒",
                                    subtitle: "记录 Codex 花费，设置每日预算和 Antigravity 周用量提醒",
                                    symbol: "bell.badge")
                }
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("usage-budget.edit")
            .workspaceSheet(isPresented: $editing) { UsageBudgetEditor(store: monitor.billing) }
        }
    }
}

/// One projection for the live dashboard and the account switcher.
struct CodexAPIUsagePanel: View {
    @Environment(CodexMonitorStore.self) private var monitor

    var body: some View {
        if let spend = monitor.billing.spend {
            VStack(alignment: .leading, spacing: 9) {
                HStack {
                    Label(spend.route.name, systemImage: "bolt.horizontal.circle")
                        .font(.headline).lineLimit(1).help(spend.route.name)
                    Spacer(minLength: 6)
                    UsageBudgetButton(compact: true).foregroundStyle(BrandPalette.accent)
                }
                HStack(alignment: .top, spacing: 16) {
                    metric("今日 Token", spend.tokenLabel)
                    metric("今日花费", spend.amountLabel)
                }
                if let limit = spend.threshold, let amount = spend.amount, limit > 0 {
                    ProgressView(value: min(amount / limit, 1))
                        .tint(amount >= limit ? .orange : BrandPalette.accent)
                        .accessibilityLabel("今日预算使用比例")
                    Text("提醒线 \(CodexAPISpend.money(limit, currency: spend.currency)) · \(spend.source.rawValue)")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text(spend.amount == nil ? "可填写账单或设置单价" : "金额来源 · \(spend.source.rawValue)")
                        .font(.caption).foregroundStyle(.secondary)
                }
                if spend.route.scope == .provider {
                    Text("同一提供商标识下的用量合并统计").font(.caption).foregroundStyle(.secondary)
                }
                if spend.partial { Text("仅含本机可核对的部分日志").font(.caption).foregroundStyle(.secondary) }
            }
            .padding(14)
            .background(.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 14))
            .accessibilityIdentifier("codex.api.usage")
        }
    }

    private func metric(_ title: String, _ value: String) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.callout).foregroundStyle(BrandPalette.readingLabel)
            Text(value).font(.title2.weight(.semibold)).monospacedDigit().minimumScaleFactor(0.75).lineLimit(1)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct UsageBudgetEditor: View {
    let store: UsageBudgetStore
    private let day: String
    @Environment(\.dismiss) private var dismiss
    @State private var mode: CodexBillingRoute.Mode
    @State private var weekly: Bool
    @State private var percentage: Int
    @State private var route: CodexBillingRoute?
    @State private var currency = "USD"
    @State private var actual = ""
    @State private var threshold = ""
    @State private var input = ""
    @State private var cached = ""
    @State private var output = ""
    @State private var useRates = false
    @State private var daily = false
    @State private var copied = false

    init(store: UsageBudgetStore) {
        self.store = store
        day = DateCodec.day(Date())
        _mode = State(initialValue: store.preferences.mode)
        _weekly = State(initialValue: store.preferences.weeklyThreshold != nil)
        _percentage = State(initialValue: store.preferences.weeklyThreshold ?? 80)
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("花费与共享额度").font(.title3.weight(.semibold)).foregroundStyle(BrandPalette.ink)
                    Text("记录实付、单价与共享额度提醒").font(.caption).foregroundStyle(.secondary)
                }
                Spacer()
                Button("取消") { dismiss() }
                    .buttonStyle(ContinuumGlassButtonStyle(size: .small)).keyboardShortcut(.cancelAction)
                Button("保存", action: save)
                    .buttonStyle(ContinuumGlassButtonStyle(prominent: true, size: .small))
                    .keyboardShortcut(.defaultAction).disabled(issue != nil)
            }.padding(.horizontal, 20).padding(.vertical, 14)
            Divider()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    DetailSectionCard(title: "Codex 计费方式", footer: "根据本机日志识别入口。官方 API 与订阅共用 openai 标识时，可在这里指定显示方式。此选项不会切换登录。") {
                        HStack(spacing: 12) {
                            Text("计费方式").font(.callout).foregroundStyle(.secondary)
                            Spacer()
                            Picker("Codex 计费方式", selection: $mode) {
                                Text("自动识别").tag(CodexBillingRoute.Mode.automatic)
                                Text("API").tag(CodexBillingRoute.Mode.api)
                                Text("订阅").tag(CodexBillingRoute.Mode.subscription)
                            }.labelsHidden().frame(width: 170)
                        }
                        if let route {
                            Divider()
                            HStack(spacing: 12) {
                                Text("计费入口").font(.callout).foregroundStyle(.secondary)
                                Spacer()
                                Text(verbatim: route.name).font(.callout.weight(.medium)).monospacedDigit()
                            }
                            if route.scope == .provider {
                                Text("Token 归属：按提供商标识汇总").font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    }
                    if let route { billingFields(route) }
                    DetailSectionCard(title: "Antigravity 周用量提醒", footer: "按每个模型池的共享周额度分别提醒。共享读数包含其他成员的用量。允许系统通知后，首次达到提醒线会发送通知。也可在应用和菜单栏查看。") {
                        Toggle("Antigravity 周用量提醒", isOn: $weekly).toggleStyle(.switch)
                        if weekly {
                            HStack(spacing: 12) {
                                Text("已用 \(percentage)% 时提醒").font(.callout)
                                Spacer()
                                Stepper("", value: $percentage, in: 1...100).labelsHidden()
                                Text("\(percentage)%").font(.callout.weight(.medium)).monospacedDigit().frame(width: 44, alignment: .trailing)
                            }
                        }
                    }
                    if let issue { Text(issue).font(.callout).foregroundStyle(.orange) }
                }
                .padding(.horizontal, 20)
                .padding(.vertical, 18)
            }
        }
        .frame(width: 530, height: 590)
        .onChange(of: mode, initial: true) { _, _ in loadRoute() }
    }

    @ViewBuilder private func billingFields(_ route: CodexBillingRoute) -> some View {
        DetailSectionCard(title: "Codex · \(day)", footer: "按本机日期归零。今日实付优先，其次为 Agent 累计上报，再按单价估算。切换币种请同步修改金额和单价。") {
            HStack(spacing: 12) {
                Text("账单币种").font(.callout).foregroundStyle(.secondary)
                Spacer()
                Picker("账单币种", selection: $currency) {
                    Text("人民币 · CNY").tag("CNY")
                    Text("美元 · USD").tag("USD")
                }.labelsHidden().frame(width: 160)
            }
            Divider()
            HStack(spacing: 12) {
                Text("今日实付").font(.callout)
                Spacer(minLength: 8)
                TextField("今日实付", text: $actual, prompt: Text("留空使用上报或估算"))
                    .textFieldStyle(.roundedBorder).frame(width: 210)
            }
            Toggle("每日花费提醒", isOn: $daily).toggleStyle(.switch)
            if daily {
                HStack(spacing: 12) {
                    Text("达到金额").font(.callout)
                    Spacer(minLength: 8)
                    TextField("达到金额", text: $threshold, prompt: Text("输入正数"))
                        .textFieldStyle(.roundedBorder).frame(width: 210)
                }
            }
            Divider()
            Toggle("使用自定义单价", isOn: $useRates).toggleStyle(.switch)
            if useRates {
                VStack(spacing: 8) {
                    fieldRow("输入 / 百万 Token", text: $input)
                    fieldRow("缓存输入 / 百万 Token", text: $cached, prompt: "留空沿用输入价")
                    fieldRow("输出 / 百万 Token", text: $output)
                }
            }
            Divider()
            Button {
                let text = """
                请在本机创建 ~/\(FillStorage.bridge)/codex-spend/ 目录（如不存在），把我确认的 \(day) 当日累计实付金额原子写入该目录下的 \(route.id).json。把占位值替换成非负 JSON 数字，未提供金额先问我。不要读取或写入密钥、请求、账号或对话。
                {"version":1,"route":"\(route.id)","day":"\(day)","amount":<当日累计实付>,"currency":"\(currency)"}
                """
                NSPasteboard.general.clearContents()
                copied = NSPasteboard.general.setString(text, forType: .string)
            } label: {
                Label(copied ? "已复制 Agent 填写说明" : "复制给 Agent 的填写说明", systemImage: copied ? "checkmark" : "doc.on.doc")
            }
            .buttonStyle(ContinuumGlassButtonStyle(size: .small))
            .onChange(of: currency) { _, _ in copied = false }
        }
    }

    private func fieldRow(_ title: String, text: Binding<String>, prompt: String? = nil) -> some View {
        HStack(spacing: 12) {
            Text(LocalizedStringKey(title)).font(.callout).foregroundStyle(.secondary)
            Spacer(minLength: 8)
            TextField(LocalizedStringKey(title), text: text, prompt: prompt.map { Text(LocalizedStringKey($0)) })
                .textFieldStyle(.roundedBorder).frame(width: 210)
        }
    }

    private func loadRoute() {
        route = store.proposedRoute(mode)
        let policy = route.flatMap { store.preferences.policies[$0.id] } ?? .init()
        currency = policy.currency
        actual = policy.manualDay == day ? string(policy.manualAmount) : ""
        daily = policy.threshold != nil
        threshold = string(policy.threshold)
        useRates = policy.rates != nil
        input = string(policy.rates?.inputPerMillion)
        cached = string(policy.rates?.cachedInputPerMillion)
        output = string(policy.rates?.outputPerMillion)
        copied = false
    }

    private func string(_ value: Double?) -> String { value.map { String($0) } ?? "" }
    private func number(_ text: String, max: Double = 100_000_000) -> Double? {
        guard let amount = Double(text.trimmingCharacters(in: .whitespaces)), amount.isFinite,
              amount >= 0, amount <= max else { return nil }
        return amount
    }

    private var price: AgentModelPricing? {
        guard useRates, let i = number(input, max: 100_000), let o = number(output, max: 100_000),
              cached.isEmpty || number(cached, max: 100_000) != nil else { return nil }
        let value = AgentModelPricing(inputPerMillion: i, cachedInputPerMillion: number(cached),
                                      outputPerMillion: o, currencyCode: currency)
        return value.isValid ? value : nil
    }

    private var issue: String? {
        guard route != nil else { return nil }
        if route != store.proposedRoute(mode) || day != DateCodec.day(Date()) { return "入口或日期已变化，请重新打开设置。" }
        if !actual.isEmpty && number(actual) == nil { return "今日实付应为非负数。" }
        if daily && (number(threshold) ?? 0) <= 0 { return "请填写大于零的提醒金额。" }
        if useRates && price == nil { return "请检查输入、缓存和输出单价，至少一项应大于零。" }
        return nil
    }

    private func save() {
        guard issue == nil else { return }
        var preferences = store.preferences
        preferences.mode = mode
        preferences.weeklyThreshold = weekly ? percentage : nil
        if let route {
            var policy = CodexBillingPolicy()
            policy.currency = currency
            policy.manualDay = actual.isEmpty ? nil : day
            policy.manualAmount = number(actual)
            policy.threshold = daily ? number(threshold) : nil
            policy.rates = price
            preferences.policies[route.id] = policy
        }
        store.save(preferences)
        dismiss()
    }
}
#endif
