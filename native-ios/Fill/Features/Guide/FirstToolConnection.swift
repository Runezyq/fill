#if os(macOS)
import SwiftUI
import FillCore

struct FirstToolConnection: View {
    let english: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var highlight
    @State private var selected: DevTaskSource = .codex
    @State private var tried = Set<DevTaskSource>()
    @State private var pending: DevTaskSource?
    @State private var recheck: Task<Void, Never>?
    @State private var hovered: DevTaskSource?
    private var connection = LocalToolConnection()

    var body: some View {
        HStack(spacing: 0) {
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(LocalToolConnection.tools, id: \.self) { tool in
                        sourceButton(tool)
                    }
                }.padding(12)
            }.frame(width: 202)
            Divider()
            ScrollView {
                let facts = connection.evidence(selected, at: Date(), attempted: tried.contains(selected),
                                                working: pending == selected)
                detail(facts)
                    .id(selected)
                    .transition(FillMotion.contentSwap(reduceMotion: reduceMotion))
            }
            .frame(maxWidth: .infinity)
            .animation(FillMotion.page(reduceMotion: reduceMotion), value: selected)
        }
        .onDisappear { recheck?.cancel() }
    }

    private func sourceButton(_ source: DevTaskSource) -> some View {
        let chosen = selected == source
        return Button {
            withAnimation(FillMotion.selection(reduceMotion: reduceMotion)) { selected = source }
        } label: {
            HStack(spacing: 9) {
                ToolMark(id: source.rawValue, size: 23)
                    .scaleEffect(hovered == source && !reduceMotion ? 1.08 : 1)
                Text(verbatim: source.displayName).font(.body.weight(chosen ? .semibold : .regular))
                    .lineLimit(1).minimumScaleFactor(0.87)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 10).frame(height: 38)
            .background {
                if chosen {
                    RoundedRectangle(cornerRadius: 10).fill(Color.primary.opacity(0.08))
                        .overlay(
                            RoundedRectangle(cornerRadius: 10)
                                .strokeBorder(Color.primary.opacity(0.16), lineWidth: 1)
                        )
                        .matchedGeometryEffect(id: "tool", in: highlight)
                } else if hovered == source {
                    RoundedRectangle(cornerRadius: 10).fill(.quaternary.opacity(0.55))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(WorkspacePressStyle())
        .onHover { inside in
            withAnimation(FillMotion.interactive(reduceMotion: reduceMotion)) {
                if inside { hovered = source } else if hovered == source { hovered = nil }
            }
        }
        .accessibilityAddTraits(chosen ? .isSelected : [])
        .accessibilityIdentifier("welcome.tool." + source.rawValue)
    }

    private func detail(_ facts: ConnectionEvidence) -> some View {
        let modules = ModuleLibrary.shared
        let status = message(facts)
        let choose = [.noFolder, .access, .empty, .partial].contains(facts.state)
        return VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 12) {
                ToolMark(id: selected.rawValue, size: 42)
                VStack(alignment: .leading, spacing: 4) {
                    Text(verbatim: selected.displayName).font(.title2.weight(.semibold))
                    Text(english ? "Read-only access on this Mac" : "只读 · 在这台 Mac 上检查")
                        .font(.callout).foregroundStyle(.secondary)
                }
            }
            Divider()
            VStack(alignment: .leading, spacing: 7) {
                HStack(spacing: 7) {
                    if facts.state == .checking { ProgressView().controlSize(.small) }
                    else if facts.state == .ready {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(BrandPalette.signal)
                    } else if choose {
                        Image(systemName: "exclamationmark.circle").foregroundStyle(BrandPalette.warning)
                    }
                    Text(verbatim: status.title).font(.headline)
                        .accessibilityIdentifier("welcome.status")
                }
                Text(verbatim: status.action)
                    .font(.body).foregroundStyle(.secondary).lineSpacing(3)
                    .fixedSize(horizontal: false, vertical: true)
                if let date = facts.observedAt, facts.state == .ready || facts.state == .partial {
                    Text((english ? "Latest record  " : "最近记录  ") + date.formatted(date: .abbreviated, time: .standard))
                        .font(.callout.monospacedDigit())
                } else if let date = facts.checkedAt, facts.state == .empty {
                    Text((english ? "Checked  " : "检查时间  ") + date.formatted(date: .abbreviated, time: .standard))
                        .font(.callout.monospacedDigit())
                }
                if let issue = modules.issue {
                    Text(verbatim: issue).font(.callout).foregroundStyle(BrandPalette.critical)
                }
            }.frame(minHeight: 83, alignment: .topLeading)
            .animation(FillMotion.selection(reduceMotion: reduceMotion), value: facts.state)
            VStack(alignment: .leading, spacing: 5) {
                Text(english ? "Default location" : "默认位置").font(.caption).foregroundStyle(.secondary)
                Text(verbatim: LocalToolConnection.defaultPath(selected))
                    .font(.callout.monospaced()).textSelection(.enabled).fixedSize(horizontal: false, vertical: true)
            }
            HStack(spacing: 10) {
                if choose {
                    Button(english ? "Choose folder…" : "选择目录…") { connection.requestAccess(selected) }
                        .buttonStyle(ContinuumGlassButtonStyle(prominent: facts.state != .empty))
                        .accessibilityIdentifier("welcome.choose-folder")
                }
                if facts.state != .access {
                    Button(facts.state == .idle ? (english ? "Connect" : "接入并检查") :
                            (english ? "Check again" : "重新检查")) {
                        let tool = selected
                        pending = tool
                        tried.insert(tool)
                        let task = Task { @MainActor in
                            defer { pending = nil }
                            await connection.connect(tool, prior: facts.state)
                        }
                        recheck = facts.state == .empty ? task : nil
                    }
                    .buttonStyle(ContinuumGlassButtonStyle(prominent: !choose || facts.state == .empty))
                    .disabled(pending != nil || facts.state == .checking)
                    .accessibilityIdentifier("welcome.check")
                }
            }
            .frame(minHeight: 34)
            if !modules.needsAgents {
                Text(english ? "Connecting enables Activity. You can change features at any time." :
                     "接入将开启「活动」。其他功能可以按需打开。")
                    .font(.callout).foregroundStyle(.secondary)
            }
        }
        .padding(26)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func message(_ info: ConnectionEvidence) -> (title: String, action: String) {
        let app = selected.displayName
        switch info.state {
        case .idle:
            return (english ? "Connect \(app)" : "从 \(app) 开始",
                    english ? "Look for local activity and available usage records. No API key is needed." :
                    "从本机记录里查找任务进度和可用的用量数据。无需填写密钥。")
        case .checking:
            return (english ? "Checking this Mac…" : "正在检查本机记录",
                    english ? "Looking for records. This may take a few seconds." : "正在查找记录，可能需要几秒钟。")
        case .noFolder:
            return (english ? "No folder found" : "没有找到数据目录",
                    english ? "Use \(app) once, then check again or choose its data folder." :
                    "在 \(app) 中完成一次任务后重试。如果数据保存在别处，可手动选择目录。")
        case .access:
            return (english ? "Unable to read this folder" : "无法读取目录",
                    english ? "Check the folder and choose it again to renew read access. Existing records stay intact." :
                    "检查目录是否仍然存在，再选择正确的目录授予读取权限。原有记录会保留。")
        case .empty:
            return (english ? "Connected, no records yet" : "已接入，暂无记录",
                    english ? "Complete one task in \(app) and check again." : "目录可读。在 \(app) 中完成一次任务后，再点「重新检查」。")
        case .partial:
            if selected == .antigravity, let reason = connection.antigravity.report(at: Date()).problems.first {
                return (english ? "Quota data incomplete" : "额度信息不完整",
                        english ? "Check the Antigravity quota helper and retry." : reason.message + "。可在概览的「读数来源」里逐项核对。")
            }
            return (english ? "Incomplete records" : "部分记录未能读取",
                    english ? "Check access and refresh after the next task." : "检查目录授权，并在下一个任务结束后重新检查。")
        case .ready:
            return (english ? "Records found" : "已读到本机记录",
                    english ? "Open Overview to inspect the readings and their sources." :
                    "点「完成」进入概览。点「读数来源」可核对时间和计算依据。")
        }
    }
}
#endif
