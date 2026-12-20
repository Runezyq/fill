#if os(macOS)
import AppKit
import SwiftUI
import TokenfieldCore

/// Fill 2.8 — Automation Hooks & Open Read-Only Custom Agent Plugins settings view.
struct AutomationAndPluginsView: View {
    @Environment(TaskAutomationHookStore.self) private var hooks
    @Environment(CustomAgentPluginStore.self) private var pluginStore

    @State private var newRuleName = ""
    @State private var newTrigger: AutomationTrigger = .taskCompleted
    @State private var newActionKind: AutomationActionKind = .systemSound
    @State private var newTargetValue = "Glass"

    @State private var jsonDraft = ""
    @State private var pluginMessage: String?

    var body: some View {
        @Bindable var hooks = hooks
        @Bindable var pluginStore = pluginStore

        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                automationSection
                customPluginsSection
            }
            .padding(24)
            .frame(maxWidth: 820, alignment: .leading)
            .frame(maxWidth: .infinity)
        }
        .background { AppBackdrop() }
        .localizedNavigationTitle("自动化与插件")
        .task { await pluginStore.refreshStatuses() }
    }

    // MARK: - Automation Hooks

    private var automationSection: some View {
        @Bindable var hooks = hooks

        return ContinuumCard(padding: 18, cornerRadius: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text("任务自动化钩子").font(.headline)
                    }
                    Text("在长任务完成、审批卡住或额度恢复时，自动运行 Apple 快捷指令、播提示音或触发本地 Webhook。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }

            if let note = hooks.lastExecutionNote {
                Label(note, systemImage: "bolt.circle.fill")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(BrandPalette.accent)
            }

            VStack(spacing: 8) {
                ForEach($hooks.rules) { $rule in
                    HStack(spacing: 10) {
                        Toggle("", isOn: $rule.enabled)
                            .labelsHidden()
                            .toggleStyle(.switch)

                        VStack(alignment: .leading, spacing: 2) {
                            Text(rule.name).font(.subheadline.weight(.semibold))
                            Text("\(rule.trigger.displayName) → \(rule.actionKind.displayName)（\(rule.targetValue)）")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                                .lineLimit(1)
                        }

                        Spacer()

                        Button("测试") { hooks.testRule(rule) }
                            .buttonStyle(ContinuumGlassButtonStyle())

                        Button(role: .destructive) {
                            hooks.removeRule(id: rule.id)
                        } label: {
                            Image(systemName: "trash")
                                .font(.caption)
                        }
                        .buttonStyle(.plain)
                        .foregroundStyle(.secondary)
                    }
                    .padding(10)
                    .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 10) {
                Text("新增规则").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                HStack(spacing: 8) {
                    TextField("规则名称", text: $newRuleName)
                        .textFieldStyle(.roundedBorder)
                    Picker("触发", selection: $newTrigger) {
                        ForEach(AutomationTrigger.allCases) { t in Text(t.displayName).tag(t) }
                    }
                    .labelsHidden()
                    Picker("动作", selection: $newActionKind) {
                        ForEach(AutomationActionKind.allCases) { a in Text(a.displayName).tag(a) }
                    }
                    .labelsHidden()
                }
                HStack(spacing: 8) {
                    TextField(newActionKind.targetPlaceholder, text: $newTargetValue)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.caption, design: .monospaced))
                    Button("添加规则") {
                        let name = newRuleName.trimmingCharacters(in: .whitespacesAndNewlines)
                        let target = newTargetValue.trimmingCharacters(in: .whitespacesAndNewlines)
                        guard !target.isEmpty else { return }
                        hooks.addRule(AutomationHookRule(
                            name: name.isEmpty ? "\(newTrigger.displayName)·\(newActionKind.displayName)" : name,
                            enabled: true,
                            trigger: newTrigger,
                            actionKind: newActionKind,
                            targetValue: target
                        ))
                        newRuleName = ""
                    }
                    .buttonStyle(ContinuumGlassButtonStyle(prominent: true))
                    .disabled(newTargetValue.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }
            }
        }
    }

    // MARK: - Open Custom Read-Only Plugins

    private var customPluginsSection: some View {
        @Bindable var pluginStore = pluginStore

        return ContinuumCard(padding: 18, cornerRadius: 18) {
            HStack {
                VStack(alignment: .leading, spacing: 2) {
                    Text("开放只读 Agent 插件（2.8 生态）").font(.headline)
                    Text("通过轻量 JSON 规范扩展 Windsurf / Cline / OpenCode / Ollama 等工具，仅扫描文件修改时间，绝不读取内容。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
                Button {
                    Task { await pluginStore.refreshStatuses() }
                } label: {
                    Label(pluginStore.isScanning ? "扫描中…" : "刷新状态", systemImage: "arrow.clockwise")
                }
                .buttonStyle(ContinuumGlassButtonStyle())
                .disabled(pluginStore.isScanning)
            }

            HStack(spacing: 8) {
                Text("一键预设：").font(.caption).foregroundStyle(.secondary)
                ForEach(CustomAgentPluginSpec.communityPresets) { preset in
                    Button {
                        pluginStore.addPreset(preset)
                    } label: {
                        Label(preset.name, systemImage: preset.symbol)
                            .font(.caption.weight(.medium))
                    }
                    .buttonStyle(ContinuumGlassButtonStyle())
                }
            }

            if !pluginStore.plugins.isEmpty {
                VStack(spacing: 8) {
                    ForEach($pluginStore.plugins) { $spec in
                        let status = pluginStore.statuses[spec.id]
                        HStack(spacing: 10) {
                            Toggle("", isOn: $spec.enabled)
                                .labelsHidden()
                                .toggleStyle(.switch)
                            Image(systemName: spec.symbol)
                                .font(.caption.weight(.semibold))
                                .foregroundStyle((status?.isLive == true) ? BrandPalette.accent : .secondary)
                                .frame(width: 24, height: 24)
                                .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 7))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(spec.name).font(.subheadline.weight(.semibold))
                                Text("\(spec.directoryPath) · \(status?.statusText ?? "等待扫描")")
                                    .font(.caption2.monospaced())
                                    .foregroundStyle(.secondary)
                                    .lineLimit(1)
                            }
                            Spacer()
                            Button(role: .destructive) {
                                pluginStore.remove(id: spec.id)
                            } label: {
                                Image(systemName: "trash").font(.caption)
                            }
                            .buttonStyle(.plain)
                            .foregroundStyle(.secondary)
                        }
                        .padding(10)
                        .background(Color.primary.opacity(0.03), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                    }
                }
            }

            Divider()

            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text("JSON 插件导入 / 导出").font(.caption.weight(.bold)).foregroundStyle(.secondary)
                    Spacer()
                    Button("导出当前 JSON 到剪贴板") {
                        NSPasteboard.general.clearContents()
                        NSPasteboard.general.setString(pluginStore.exportJSON(), forType: .string)
                        pluginMessage = "已复制插件配置 JSON 到剪贴板。"
                    }
                    .font(.caption.weight(.semibold))
                    .buttonStyle(.plain)
                    .foregroundStyle(BrandPalette.accent)
                }

                HStack(spacing: 8) {
                    TextField("粘贴社区自定义插件 JSON…", text: $jsonDraft)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.caption, design: .monospaced))
                    Button("导入 JSON") {
                        let count = pluginStore.importFromJSON(jsonDraft)
                        if count > 0 {
                            pluginMessage = "已导入 \(count) 个插件配置。"
                            jsonDraft = ""
                        } else {
                            pluginMessage = "JSON 格式无效，需包含 name 与 directoryPath 字段。"
                        }
                    }
                    .buttonStyle(ContinuumGlassButtonStyle())
                    .disabled(jsonDraft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                }

                if let pluginMessage {
                    Text(pluginMessage)
                        .font(.caption)
                        .foregroundStyle(BrandPalette.accent)
                }
            }
        }
    }
}
#endif
