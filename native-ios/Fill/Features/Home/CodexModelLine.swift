#if os(macOS)
import SwiftUI
import FillCore

extension CodexMonitorStore {
    func latestModelSession(at now: Date) -> CodexSessionSnapshot? {
        guard !isConnecting, issue == nil, let sessions = snapshot?.sessions else { return nil }
        return sessions.first(where: { [.running, .waitingForApproval, .waitingForInput].contains($0.phase(at: now)) })
            ?? sessions.first(where: { $0.model != nil })
    }
}

/// The latest session is a point-in-time reading. The coverage line below
/// refers to the entire selected interval, including other models.
struct CodexModelLine: View {
    let session: CodexSessionSnapshot
    let speed: CodexSpeed?
    let now: Date
    let coverage: UsageTrend.Source?
    let catalog: Catalog
    let period: String
    let isCost: Bool
    @State private var showsSource = false

    private var model: APIModel? {
        guard let key = session.model?.lowercased() else { return nil }
        return catalog.models.first { $0.provider == "chatgpt" && ($0.id.lowercased() == key || $0.name.lowercased() == key) }
    }

    private var isLive: Bool {
        [.running, .waitingForInput, .waitingForApproval].contains(session.phase(at: now))
    }

    private var unpriced: Int64 {
        guard let coverage else { return 0 }
        return max(0, coverage.tokens - coverage.estimate.pricedTokens)
    }

    private var infoTitle: String {
        if isCost && unpriced > 0 { return coverage?.estimate.usd == nil ? "未计价原因" : "部分计价" }
        return isCost ? "计价说明" : "模型与档位"
    }

    var body: some View {
        HStack(spacing: 8) {
            ToolMark(id: "codex", size: 18)
            Text(isLive ? "Codex" : "最近使用").foregroundStyle(.secondary).fixedSize()
            Text(verbatim: model?.name ?? session.model ?? "模型未上报")
                .fontWeight(.medium).lineLimit(1).truncationMode(.middle)
            if let speed {
                Label(speed.label, systemImage: "gauge.with.dots.needle.67percent")
                    .monospacedDigit().fixedSize().foregroundStyle(.secondary).help(speed.detail)
            } else if isLive {
                Text("档位未上报").foregroundStyle(.secondary)
            }
            Spacer(minLength: 2)
            Button { showsSource.toggle() } label: {
                Label(infoTitle, systemImage: "info.circle").foregroundStyle(.secondary)
            }
            .fixedSize()
            .buttonStyle(WorkspacePressStyle())
            .accessibilityIdentifier("overview.codex.details")
            .popover(isPresented: $showsSource, arrowEdge: .bottom) {
                notes
            }
        }
        .font(.callout)
        .padding(.top, 2)
        .frame(minHeight: 25)
        .accessibilityElement(children: .contain)
    }

    private var notes: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text(isLive ? "当前 Codex 会话" : "最近的 Codex 会话").font(.headline)
            Text(verbatim: model?.name ?? session.model ?? "模型未上报").fontWeight(.medium)
            Text(speed?.detail ?? "没有可核对的服务档位。仅凭账号套餐和模型名称无法判断倍速。")
                .foregroundStyle(.secondary)
            Divider()
            Text("近 \(period) · Codex API 等值").font(.headline)
            if let coverage, coverage.tokens > 0 {
                Text("已计价 \(coverage.estimate.pricedTokens.formatted()) / \(coverage.tokens.formatted()) Token")
                    .monospacedDigit()
                if unpriced > 0 {
                    Text("其中 \(unpriced.formatted()) Token 缺少匹配的模型单价或完整的输入、缓存、输出明细。保留用量，费用留空。")
                }
            } else {
                Text("这个时段没有可核对的 Codex 用量。")
            }
            if let model, model.currency == .usd, let cached = model.cachedInput {
                let rates = [model.input, cached, model.output].map { $0.formatted(.number.precision(.fractionLength(0...5))) }
                Text("\(model.name) 每百万 Token（美元）\n输入 \(rates[0])　缓存 \(rates[1])　输出 \(rates[2])")
                    .font(.callout).monospacedDigit()
            } else if session.model != nil && model == nil {
                Text("当前价格目录未收录这个模型，可在设置里检查单价。")
            }
            Text("各笔用量按记录的模型分别估算。内置价格按标准短上下文计算，倍速不直接乘入金额。订阅额度和实付金额另计。")
                .foregroundStyle(.secondary)
        }
        .font(.callout)
        .fixedSize(horizontal: false, vertical: true)
        .frame(width: 304, alignment: .leading)
        .padding(18)
    }
}
#endif
