#if os(macOS)
import AppKit
import SwiftUI

struct ThirdPartyAgentPromptView: View {
    @Environment(AgentBridgeMonitorStore.self) private var agentBridge
    @AppStorage(AppLocalization.storageKey) private var appLanguage = "system"
    @State private var copied = false

    private var prompt: String {
        AppLocalization.tr("第三方 Agent 接入提示词正文", preference: appLanguage)
    }

    private var bridgeDirectoryLabel: String {
        if let dir = agentBridge.bridgeDirectory {
            return (dir.path as NSString).abbreviatingWithTildeInPath
        }
        return "~/\(AgentBridgeMonitorStore.defaultBridgeRelativePath)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("给 Agent 发送提示词")
                .font(.headline)
            Text("复制后粘贴到任意 Agent（如 DeepSeek Harness）。接入后会自动出现在上方「显示的 Agent」中，支持实时监测、菜单栏显示与 GitHub 卡片，全程本地只读、0 模型调用、0 Token。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button {
                    NSPasteboard.general.clearContents()
                    copied = NSPasteboard.general.setString(prompt, forType: .string)
                } label: {
                    Label(copied ? "已复制" : "复制提示词", systemImage: copied ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.small)
                .accessibilityIdentifier("settings.agent-bridge.copy-prompt")

                Button {
                    Task { await agentBridge.refresh() }
                } label: {
                    Label("重新检测接入", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(agentBridge.isBridgeConnecting)
                .accessibilityIdentifier("settings.agent-bridge.refresh")

                Button("选择目录…") {
                    agentBridge.chooseBridgeDirectory()
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
                .disabled(agentBridge.isBridgeConnecting)
                .accessibilityIdentifier("settings.agent-bridge.choose-dir")
            }

            HStack(spacing: 6) {
                Image(systemName: agentBridge.bridgeDirectory != nil ? "checkmark.circle.fill" : "folder")
                    .font(.caption)
                    .foregroundStyle(agentBridge.bridgeDirectory != nil ? BrandPalette.accent : .secondary)
                Text("自动监听目录：\(bridgeDirectoryLabel)")
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                if !agentBridge.discoveredAgents.isEmpty {
                    Text("· 已发现 \(agentBridge.discoveredAgents.count) 个")
                        .font(.caption2.weight(.semibold))
                        .foregroundStyle(BrandPalette.accent)
                }
            }

            if let issue = agentBridge.bridgeIssue {
                Text(issue)
                    .font(.caption)
                    .foregroundStyle(.orange)
            } else if !agentBridge.rejectedBridgeAgentIDs.isEmpty {
                Text("以下桥接文件格式有误，请检查 JSON 规范：\(agentBridge.rejectedBridgeAgentIDs.joined(separator: ", "))")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }

            DisclosureGroup("预览完整提示词") {
                Text(prompt)
                    .font(.callout)
                    .textSelection(.enabled)
                    .fixedSize(horizontal: false, vertical: true)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.top, 8)
            }
            .accessibilityIdentifier("settings.agent-bridge.prompt-preview")
        }
        .onChange(of: appLanguage) { _, _ in copied = false }
    }
}
#endif
