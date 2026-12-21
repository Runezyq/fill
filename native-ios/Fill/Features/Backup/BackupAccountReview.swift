import SwiftUI
import FillCore

struct BackupAccountReview: View {
    let review: LedgerRestoreReview
    @State private var limit = 5
    private typealias Terms = LedgerRestoreReview.Terms

    var body: some View {
        if !review.rows.isEmpty {
            NativeCard {
                VStack(alignment: .leading, spacing: 6) {
                    Text("备份中有 \(review.subscriptionCount) 份订阅")
                        .font(.headline).accessibilityAddTraits(.isHeader)
                    ForEach(review.fees, id: \.currency) { fee in
                        Text(verbatim: fee.currency.rawValue + " " +
                             (fee.monthlyAmount.map { Self.decimal($0, fee.currency) + " / 月" } ?? "请核对单笔月费"))
                            .font(.title2.weight(.semibold)).monospacedDigit()
                            .fixedSize(horizontal: false, vertical: true)
                    }
                    if review.rows.contains(where: { $0.after.map { $0.billing != .subscription } ?? false }) {
                        Text("按量费用和充值单列，不计入订阅月费。").font(.caption).foregroundStyle(.secondary)
                    }
                }
                ForEach(review.rows.prefix(limit)) { row in
                    Divider()
                    if let terms = row.after ?? row.before {
                        entry(row, terms: terms)
                    }
                }
                if review.rows.count > limit {
                    Button("再查看 \(min(20, review.rows.count - limit)) 项") { limit += 20 }
                        .accessibilityIdentifier("backup.preview.more")
                }
            }
            .accessibilityIdentifier("backup.preview.accounts")
        }
    }

    private func entry(_ row: LedgerRestoreReview.Row, terms: Terms) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            HStack(alignment: .firstTextBaseline, spacing: 10) {
                Text(verbatim: name(terms)).fontWeight(.semibold).lineLimit(2).truncationMode(.middle)
                Spacer(minLength: 0)
                change(row.change).font(.callout.weight(.medium)).fixedSize()
            }
            Text(verbatim: description(terms)).font(.subheadline.monospacedDigit())
            if let previous = row.before, row.change == .modify, previous != terms {
                Text(verbatim: "当前　" + (name(previous) == name(terms) ? "" : name(previous) + " · ") + description(previous))
                    .font(.callout.monospacedDigit()).foregroundStyle(.secondary)
            }
            if row.otherDetailsChanged {
                Text("其他账号信息有变化。").font(.caption).foregroundStyle(.secondary)
            }
        }
        .fixedSize(horizontal: false, vertical: true)
        .accessibilityElement(children: .combine)
    }

    @ViewBuilder private func change(_ change: LedgerRestoreReview.Change) -> some View {
        switch change {
        case .add: Text("新增").foregroundStyle(Color.accentColor)
        case .remove: Text("将移除").foregroundStyle(.red)
        case .modify: Text("将更新").foregroundStyle(Color.accentColor)
        case .keep: Text("不变").foregroundStyle(.secondary)
        case .uncompared: Text("来自备份").foregroundStyle(.secondary)
        }
    }

    private func name(_ terms: Terms) -> String {
        let name = terms.name.trimmingCharacters(in: .whitespacesAndNewlines)
        let provider = Catalog.bundled.provider(terms.provider).name
        return name.isEmpty ? provider : name
    }

    private func description(_ terms: Terms) -> String {
        let provider = Catalog.bundled.provider(terms.provider).name
        var fields = name(terms) == provider ? [] : [provider]
        fields.append(terms.billing.costLabel + " " + amount(terms.cost, terms.currency))
        if terms.billing == .subscription {
            if let date = terms.renewal {
                let format = Date.FormatStyle.dateTime.locale(Locale(identifier: "zh_CN"))
                    .year().month(.twoDigits).day(.twoDigits).hour(.twoDigits(amPM: .omitted)).minute(.twoDigits)
                fields.append("续费 " + date.formatted(format))
            } else {
                fields.append("未填续费日")
            }
        }
        if terms.billing == .balance, let value = terms.balance {
            fields.append("余额 " + amount(value, terms.currency))
        }
        return fields.joined(separator: " · ")
    }

    private func amount(_ value: Double, _ currency: Currency) -> String {
        let code = currency.rawValue + " "
        guard let exact = Decimal(string: String(value), locale: Locale(identifier: "en_US_POSIX")),
              Double(NSDecimalNumber(decimal: exact).stringValue) == value else { return code + String(value) }
        return code + Self.decimal(exact, currency)
    }

    private static func decimal(_ amount: Decimal, _ currency: Currency) -> String {
        // Keep sub-cent charges and do not confuse CNY with JPY.
        let text = NSDecimalNumber(decimal: amount).stringValue
        if text.count > 22 { return String(NSDecimalNumber(decimal: amount).doubleValue) }
        if currency == .jpy { return text }
        guard let dot = text.firstIndex(of: ".") else { return text + ".00" }
        return text[dot...].count == 2 ? text + "0" : text
    }
}

#if os(macOS)
/// Only existing, in-memory reader state is consulted. The ledger's service
/// is a hint at most. A provider match cannot identify an installed account.
struct BackupConnectionReview: View {
    let providers: Set<String>
    private var connection = LocalToolConnection()

    private var tools: [DevTaskSource] {
        LocalToolConnection.tools.filter { tool in
            switch tool {
            case .codex: providers.contains("chatgpt")
            case .antigravity: providers.contains("gemini") || providers.contains("antigravity")
            case .claudeCode: providers.contains("claude")
            case .geminiCLI: providers.contains("gemini")
            case .cursor: providers.contains("cursor")
            case .thirdParty(let id, _):
                switch LocalAgentKind(rawValue: id) {
                case .deepSeekHarness: providers.contains("deepseek")
                case .miniMaxCode: providers.contains("minimax")
                case .qwenCode: providers.contains("qwen")
                case .workBuddy: providers.contains("workbuddy")
                case nil: false
                }
            }
        }
    }

    var body: some View {
        if !providers.isEmpty {
            NativeCard {
                SectionHeading(title: "本机连接", subtitle: "恢复账本不会带入登录信息、密钥或目录授权。")
                let related = tools
                if !related.isEmpty {
                    VStack(spacing: 10) {
                        ForEach(related, id: \.self) { tool in
                            HStack(spacing: 10) {
                                ToolMark(id: tool.rawValue, size: 22)
                                Text(verbatim: tool.displayName)
                                Spacer(minLength: 6)
                                Text(verbatim: state(tool)).foregroundStyle(.secondary)
                            }
                            .accessibilityElement(children: .combine)
                        }
                    }
                    Text("按服务列出可能用到的工具。请自行核对账号，需要接入时打开「设置」中的引导。")
                        .font(.callout).foregroundStyle(.secondary).fixedSize(horizontal: false, vertical: true)
                } else {
                    Text("没有直接对应的工具。可在「设置」中按需接入。").font(.callout).foregroundStyle(.secondary)
                }
            }
            .accessibilityIdentifier("backup.preview.connections")
        }
    }

    private func state(_ tool: DevTaskSource) -> String {
        guard ModuleLibrary.shared.needsQuotas, connection.visibility.shouldMonitor(tool) else { return "未开启读取" }
        switch connection.evidence(tool, at: Date(), attempted: false, working: false).state {
        case .ready: return "本机有记录"
        case .partial: return "部分记录可用"
        case .empty: return "已接入，暂无记录"
        case .checking: return "检查中"
        case .access: return "请检查目录授权"
        case .idle, .noFolder: return "未接入"
        }
    }
}
#endif
