#if os(macOS)
import AppKit
import SwiftUI

struct ThirdPartyAgentPromptView: View {
    @Environment(AgentBridgeMonitorStore.self) private var agentBridge
    @AppStorage(AppLocalization.storageKey) private var appLanguage = "system"
    @State private var copied = false

    private var prompt: String {
        AppLocalization.tr("第三方 Agent 接入提示词正文", preference: appLanguage)
            .replacingOccurrences(of: "~/.fill/agent-bridge", with: "~/\(AgentBridgeMonitorStore.defaultBridgeRelativePath)")
    }

    private var bridgeDirectoryLabel: String {
        if let dir = agentBridge.bridgeDirectory {
            return (dir.path as NSString).abbreviatingWithTildeInPath
        }
        return "~/\(AgentBridgeMonitorStore.defaultBridgeRelativePath)"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            Text("也可以复制提示词，让 Agent 在本机接入。")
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
                .workspaceAction(prominent: true)
                .controlSize(.small)
                .accessibilityIdentifier("settings.agent-bridge.copy-prompt")

                Button {
                    Task { await agentBridge.refresh() }
                } label: {
                    Label("重新检测接入", systemImage: "arrow.clockwise")
                }
                .workspaceAction()
                .controlSize(.small)
                .disabled(agentBridge.isBridgeConnecting)
                .accessibilityIdentifier("settings.agent-bridge.refresh")

            }

            DisclosureGroup("桥接目录") {
                HStack {
                    Button("更改目录…") {
                        agentBridge.chooseBridgeDirectory()
                    }
                    .workspaceAction()
                    .controlSize(.small)
                    .disabled(agentBridge.isBridgeConnecting)
                    .accessibilityIdentifier("settings.agent-bridge.choose-dir")
                    Image(systemName: agentBridge.bridgeDirectory != nil ? "checkmark.circle.fill" : "folder")
                        .font(.caption)
                        .foregroundStyle(agentBridge.bridgeDirectory != nil ? BrandPalette.accent : .secondary)
                    Text(verbatim: bridgeDirectoryLabel)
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
                .padding(.top, 6)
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
