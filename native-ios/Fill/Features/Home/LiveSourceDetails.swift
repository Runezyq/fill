#if os(macOS)
import SwiftUI
import FillCore

struct LiveSourceDetails: View {
    @Environment(FolderSyncService.self) private var sync
    @Environment(CodexMonitorStore.self) private var codex
    @Environment(AntigravityMonitorStore.self) private var antigravity
    @Environment(AgentVisibilityPreferences.self) private var visibility
    private typealias Report = AntigravityQuotaReport

    var body: some View {
        let hasCodex = visibility.isEnabled(.codex) && ModuleLibrary.shared.needsQuotas
        let hasGravity = visibility.isEnabled(.antigravity) && ModuleLibrary.shared.needsQuotas
        if hasCodex || hasGravity {
            // Redraw on expiry while this sheet is visible. No interaction with a provider.
            TimelineView(.periodic(from: .now, by: 1)) { context in
                let now = context.date
                VStack(alignment: .leading, spacing: 12) {
                    if hasCodex { codexDetails(at: now) }
                    if hasCodex && hasGravity { Divider() }
                    if hasGravity { gravityDetails(antigravity.report(at: now)) }
                }
            }
        } else {
            Text("当前没有启用 Codex 或 Antigravity。可在「设置」中重新打开引导接入工具。")
                .fixedSize(horizontal: false, vertical: true)
        }
    }

    private func heading(_ tool: DevTaskSource, detail: String) -> some View {
        HStack(spacing: 10) {
            ToolMark(id: tool.rawValue, size: 28)
            VStack(alignment: .leading, spacing: 3) {
                Text(verbatim: tool.displayName).font(.headline)
                Text(verbatim: detail).font(.callout).foregroundStyle(.secondary)
            }
        }
    }

    @ViewBuilder private func codexDetails(at now: Date) -> some View {
        let api = codex.billing.route != nil
        VStack(alignment: .leading, spacing: 7) {
            heading(.codex, detail: api ? "API · 本机用量与费用记录" : "订阅窗口 · 每个窗口采用时间最近的有效上报")
            if codex.isConnecting {
                Text("正在连接，等待新的读数。").foregroundStyle(.secondary)
            } else {
                if api {
                    if let spend = codex.billing.spend, spend.day == DateCodec.day(now) {
                        HStack {
                            Text("今天 · \(spend.source.rawValue)")
                            Spacer()
                            Text(verbatim: spend.amountLabel).fontWeight(.semibold).monospacedDigit()
                        }
                        Text(verbatim: spendReason(spend)).font(.callout).foregroundStyle(.secondary)
                    } else {
                        Text("尚未取得今天的费用记录，可在「用量与提醒」中核对。").font(.callout)
                    }
                } else {
                    let quota = codex.workspaceQuota(syncedUsage: sync.sharedUsage, now: now)
                    HStack(alignment: .top, spacing: 12) {
                        codexWindow("5 小时", quota.fiveHour, quota.fiveHourOrigin, now)
                        codexWindow("周额度", quota.weekly, quota.weeklyOrigin, now)
                    }
                }
                if let session = codex.latestModelSession(at: now) {
                    let speed = codex.speed(for: session, at: now)
                    let title = session.model ?? "模型未上报"
                    HStack(spacing: 8) {
                        Text("最近会话").foregroundStyle(.secondary)
                        Text(verbatim: title).lineLimit(1).truncationMode(.middle)
                        Spacer(minLength: 2)
                        Text(verbatim: speed?.label ?? "档位未上报").monospacedDigit().fixedSize()
                    }
                    Text(verbatim: speed?.detail ?? "套餐和模型名无法确定倍速，等待带有档位的用量记录。")
                        .font(.callout).foregroundStyle(.secondary)
                }
                if codex.issue != nil || codex.directory == nil {
                    Text(codex.defaultFolderMissing ? "未找到会话目录。完成一次任务后，在引导中重新检查。" :
                            "本机会话日志暂不可用，可在引导中选择 Codex 目录。")
                        .font(.callout).foregroundStyle(BrandPalette.warning)
                }
            }
        }
    }

    private func spendReason(_ spend: CodexAPISpend) -> String {
        let reason = switch spend.source {
        case .manual: "金额来自手动填写。"
        case .agent: "金额来自 Agent 提交的本机记录。"
        case .estimate: "按本机记录估算，实付以服务商账单为准。"
        case .unavailable: "缺少金额或计价依据，可填写当天费用。"
        }
        return reason + (spend.partial ? "只包含可核对的部分。" : "")
    }

    private func codexWindow(_ name: String, _ sample: SharedUsageSummary.Codex?,
                             _ origin: CodexWorkspaceQuota.Origin?, _ now: Date) -> some View {
        let source = switch origin {
        case .synced: "同步摘要"
        case .account: "账号额度"
        case .session: "会话日志"
        case nil: "未上报"
        }
        let expired = sample != nil && sample?.remainingInCurrentWindow(at: now) == nil
        return window(name: name + " · " + source, remaining: sample?.remaining,
                      observed: sample?.observedAt, reset: sample?.resetsAt,
                      problem: expired ? "窗口已过期，等待新的上报" : nil)
    }

    private func gravityDetails(_ report: Report) -> some View {
        let file = report.official ? "官方额度摘要 · account-quota.json" :
            (report.samples.isEmpty ? "等待本机额度摘要" : "本机桥接 · quota-bridge.json")
        return VStack(alignment: .leading, spacing: 8) {
            heading(.antigravity, detail: file)
            if report.samples.isEmpty, report.problems.count == 1, let issue = report.problems.first {
                Text(verbatim: issue.message).foregroundStyle(BrandPalette.warning)
                Text("接入后可分别核对 Gemini 和 Claude / GPT 的 5 小时与周额度。")
                    .font(.callout).foregroundStyle(.secondary)
            } else {
                ForEach(report.pools) { pool in
                    Text(verbatim: pool.title).font(.body.weight(.medium))
                    HStack(alignment: .top, spacing: 12) {
                        gravityWindow("5 小时", pool.fiveHour)
                        gravityWindow("周额度", pool.weekly)
                    }
                }
                if report.pools.contains(where: { pool in
                    [pool.fiveHour, pool.weekly].contains { $0.sample != nil && $0.issue != nil }
                }) {
                    Text("标有「上次」的数值仅供核对，恢复读取后会自动更新。")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
        }
    }

    private func gravityWindow(_ label: String, _ cell: Report.Cell) -> some View {
        window(name: label, remaining: cell.sample?.remaining, observed: cell.sample?.observedAt,
               reset: cell.sample?.resetsAt, problem: cell.issue?.message)
    }

    private func window(name: String, remaining: Double?, observed: Date?, reset: Date?, problem: String?) -> some View {
        VStack(alignment: .leading, spacing: 3) {
            HStack(alignment: .firstTextBaseline, spacing: 5) {
                FillMark(remaining: problem == nil ? remaining : nil).frame(width: 16, height: 16)
                Text(verbatim: name).foregroundStyle(.secondary)
                Spacer(minLength: 2)
                if let remaining {
                    Text(verbatim: (problem == nil ? "余 " : "上次 ") + Report.percent(remaining))
                        .font(.body.weight(.semibold)).foregroundStyle(problem == nil ? Color.primary : Color.secondary)
                }
            }.lineLimit(1).minimumScaleFactor(0.85)
            if let observed {
                Text("上报  \(OverviewReceipt.time(observed))")
                Text(verbatim: reset.map { "重置  " + OverviewReceipt.time($0) } ?? "重置时间未上报")
            } else if problem == nil {
                Text("等待账号或任务上报额度。").foregroundStyle(.secondary)
            }
            if let problem { Text(verbatim: problem).foregroundStyle(BrandPalette.warning) }
        }
        .font(.callout).monospacedDigit().fixedSize(horizontal: false, vertical: true)
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .padding(.horizontal, 12).padding(.vertical, 9).background(.quaternary.opacity(0.38), in: RoundedRectangle(cornerRadius: 12))
    }
}
#endif
