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

            HStack(spacing: 8) {
                Image(systemName: agentBridge.bridgeDirectory != nil ? "checkmark.circle.fill" : "folder")
                    .font(.caption)
                    .foregroundStyle(agentBridge.bridgeDirectory != nil ? BrandPalette.accent : .secondary)
                Text(verbatim: bridgeDirectoryLabel)
                    .font(.caption2.monospaced())
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .truncationMode(.middle)
                Spacer(minLength: 4)
                Button("更改…") {
                    agentBridge.chooseBridgeDirectory()
                }
                .workspaceAction()
                .controlSize(.small)
                .disabled(agentBridge.isBridgeConnecting)
                .accessibilityIdentifier("settings.agent-bridge.choose-dir")
            }

            if let issue = agentBridge.bridgeIssue {
                Text(issue)
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .lineLimit(2)
            } else if !agentBridge.rejectedBridgeAgentIDs.isEmpty {
                Text("以下桥接文件格式有误：\(agentBridge.rejectedBridgeAgentIDs.joined(separator: ", "))")
                    .font(.caption)
                    .foregroundStyle(.orange)
                    .lineLimit(2)
            }

            Text(prompt)
                .font(.caption)
                .foregroundStyle(.secondary)
                .lineLimit(2)
                .truncationMode(.tail)
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
                .help(prompt)
                .accessibilityIdentifier("settings.agent-bridge.prompt-preview")
        }
        .onChange(of: appLanguage) { _, _ in copied = false }
    }
}
#endif
