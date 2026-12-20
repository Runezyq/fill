#if os(macOS)
import AppKit
import SwiftUI
import TokenfieldCore

struct ThirdPartyAgentPricingSheet: View {
    enum ModeTab: String, CaseIterable, Identifiable {
        case preset = "内置常用模型"
        case custom = "手动改价"
        case aiWrite = "AI 自动写入"
        var id: String { rawValue }
    }

    let agentID: String
    let agentDisplayName: String
    let liveReport: AgentBridgeReport?

    @Environment(AppStore.self) private var store
    @Environment(ThirdPartyAgentPricingStore.self) private var pricingStore
    @Environment(AgentBridgeMonitorStore.self) private var agentBridge
    @Environment(\.dismiss) private var dismiss

    @State private var tab: ModeTab = .preset
    @State private var searchText = ""
    @State private var selectedPresetID: String?
    @State private var customModelName = ""
    @State private var customCurrencyCode = "CNY"
    @State private var inputPriceText = ""
    @State private var cachedPriceText = ""
    @State private var outputPriceText = ""

    @State private var copiedPrompt = false
    @State private var aiReplyText = ""
    @State private var statusNote: String?

    private var allPresets: [BuiltInModelPricePreset] {
        BuiltInAgentModelCatalog.allPresets(catalog: store.catalog)
    }

    private var filteredPresets: [BuiltInModelPricePreset] {
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !q.isEmpty else { return allPresets }
        return allPresets.filter { preset in
            preset.displayName.lowercased().contains(q)
                || preset.providerName.lowercased().contains(q)
                || preset.id.lowercased().contains(q)
                || preset.aliases.contains(where: { $0.lowercased().contains(q) })
        }
    }

    private var parsedAIReply: AgentPricingAIPromptHelper.ParsedPricing? {
        AgentPricingAIPromptHelper.parseAIJSON(aiReplyText)
    }

    private var currentCustomPricing: AgentModelPricing? {
        guard let inp = Double(inputPriceText.trimmingCharacters(in: .whitespacesAndNewlines)),
              let out = Double(outputPriceText.trimmingCharacters(in: .whitespacesAndNewlines)),
              inp.isFinite, out.isFinite, inp >= 0, out >= 0 else { return nil }
        let cachedTrimmed = cachedPriceText.trimmingCharacters(in: .whitespacesAndNewlines)
        let cached: Double?
        if cachedTrimmed.isEmpty {
            cached = nil
        } else if let c = Double(cachedTrimmed), c.isFinite, c >= 0 {
            cached = c
        } else {
            return nil
        }
        let pricing = AgentModelPricing(
            inputPerMillion: inp,
            cachedInputPerMillion: cached,
            outputPerMillion: out,
            currencyCode: customCurrencyCode
        )
        return pricing.isValid ? pricing : nil
    }

    private var aiPromptText: String {
        AgentPricingAIPromptHelper.prompt(
            agentID: agentID,
            agentName: agentDisplayName,
            currentModel: liveReport?.dailyUsage.first?.model ?? liveReport?.pricing?.model
        )
    }

    private var todayUsage: AgentBridgeReport.DailyUsage? {
        liveReport?.usage(for: Date())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(alignment: .center, spacing: 10) {
                Image(systemName: "tag.circle.fill")
                    .font(.title3)
                    .foregroundStyle(BrandPalette.accent)
                VStack(alignment: .leading, spacing: 2) {
                    Text("\(agentDisplayName) · 模型定价")
                        .font(.headline)
                    Text("设置单价后，将在概览、设置页、菜单栏与 GitHub 卡片中优先显示「今日花费」（按 100 万 Token 折算，估算参考）。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                Spacer()
            }

            if let report = liveReport, let today = todayUsage {
                todayPreviewBanner(report: report, today: today)
            }

            CohesiveSegmentedBar(
                items: ModeTab.allCases.map { .init($0, title: $0.rawValue) },
                selection: $tab,
                expandsHorizontally: true
            )

            Group {
                switch tab {
                case .preset:
                    presetPickerBody
                case .custom:
                    customEditorBody
                case .aiWrite:
                    aiWriteBody
                }
            }
            .switchingPane(tab)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            if let statusNote {
                Label(statusNote, systemImage: "checkmark.circle.fill")
                    .font(.caption)
                    .foregroundStyle(BrandPalette.accent)
            }

            Divider()

            HStack {
                Button("恢复自动匹配") {
                    pricingStore.clearConfig(for: agentID)
                    dismiss()
                }
                .buttonStyle(.bordered)

                Spacer()

                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)

                Button(primaryActionTitle) {
                    applyCurrentTab()
                }
                .buttonStyle(.borderedProminent)
                .disabled(!canApplyCurrentTab)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        .frame(width: 540, height: 560)
        .onAppear(perform: loadInitialState)
    }

    private func todayPreviewBanner(report: AgentBridgeReport, today: AgentBridgeReport.DailyUsage) -> some View {
        let previewConfig: ThirdPartyAgentPricingConfig = {
            switch tab {
            case .preset:
                if let id = selectedPresetID { return .init(mode: .preset, presetModelID: id) }
                return pricingStore.config(for: agentID)
            case .custom:
                if let p = currentCustomPricing {
                    return .init(mode: .custom, customPricing: p, customModelName: customModelName.isEmpty ? nil : customModelName)
                }
                return pricingStore.config(for: agentID)
            case .aiWrite:
                if let parsed = parsedAIReply {
                    return .init(mode: .custom, customPricing: parsed.pricing, customModelName: parsed.modelName)
                }
                return pricingStore.config(for: agentID)
            }
        }()
        let resolved = AgentCostResolver.resolve(
            usage: today,
            report: report,
            userConfig: previewConfig,
            catalog: store.catalog,
            settings: store.settings
        )
        return HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 2) {
                Text("今日花费实时预览")
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                Text(AgentBridgeUsageLabels.compactTokensAndRequests(today))
                    .font(.caption2.monospacedDigit())
                    .foregroundStyle(.secondary)
            }
            Spacer()
            if let resolved {
                let money = NativeFormat.displayMoney(usd: resolved.costUSD, settings: store.settings)
                VStack(alignment: .trailing, spacing: 2) {
                    Text(resolved.isEstimated ? "约 \(money)" : money)
                        .font(.headline.monospacedDigit())
                        .foregroundStyle(BrandPalette.accent)
                    if let label = resolved.modelLabel {
                        Text(label)
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                    }
                }
            } else {
                Text("未定价 · 请选择模型或输入单价")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 8)
        .background(Color.primary.opacity(0.045), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private var presetPickerBody: some View {
        VStack(alignment: .leading, spacing: 8) {
            TextField("搜索常用模型（如 DeepSeek / Claude / GPT / Gemini / Qwen / Kimi / MiniMax）", text: $searchText)
                .textFieldStyle(.roundedBorder)

            ScrollView {
                LazyVStack(spacing: 6) {
                    ForEach(filteredPresets) { preset in
                        let selected = selectedPresetID == preset.id
                        Button {
                            selectedPresetID = preset.id
                        } label: {
                            HStack(spacing: 10) {
                                VStack(alignment: .leading, spacing: 2) {
                                    HStack(spacing: 6) {
                                        Text(preset.fullLabel)
                                            .font(.subheadline.weight(.medium))
                                            .foregroundStyle(.primary)
                                        Text(preset.checkedDate)
                                            .font(.caption2.monospacedDigit())
                                            .foregroundStyle(.tertiary)
                                    }
                                    Text(preset.pricing.summaryText)
                                        .font(.caption.monospacedDigit())
                                        .foregroundStyle(.secondary)
                                }
                                Spacer()
                                Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                                    .foregroundStyle(selected ? BrandPalette.accent : Color.secondary.opacity(0.4))
                            }
                            .padding(.horizontal, 10)
                            .padding(.vertical, 8)
                            .background(
                                selected ? BrandPalette.accent.opacity(0.11) : Color.primary.opacity(0.03),
                                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 9, style: .continuous)
                                    .strokeBorder(selected ? BrandPalette.accent.opacity(0.6) : Color.clear, lineWidth: 1)
                            )
                        }
                        .buttonStyle(WorkspacePressStyle())
                    }
                }
            }
        }
    }

    private var customEditorBody: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("模型名称（选填）")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    TextField("例如 deepseek-chat / claude-sonnet", text: $customModelName)
                        .textFieldStyle(.roundedBorder)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("计价币种")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Picker("", selection: $customCurrencyCode) {
                        Text("人民币 CNY").tag("CNY")
                        Text("美元 USD").tag("USD")
                        if let custom = store.settings.customDisplayCurrency, !custom.isPrimaryBuiltIn {
                            Text(custom.displayName).tag(custom.code)
                        }
                    }
                    .labelsHidden()
                    .frame(width: 130)
                }
            }

            HStack(spacing: 10) {
                priceField(title: "输入单价 / 1M", placeholder: "如 2.0", text: $inputPriceText)
                priceField(title: "缓存命中 / 1M（选填）", placeholder: "如 0.2", text: $cachedPriceText)
                priceField(title: "输出单价 / 1M", placeholder: "如 8.0", text: $outputPriceText)
            }

            Text("说明：单价按「每 100 万 Token」填写。若当前模型在下方内置表里有接近版本，可先在「内置常用模型」点选后再切回这里微调。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            if let selectedPresetID,
               let preset = BuiltInAgentModelCatalog.preset(id: selectedPresetID, catalog: store.catalog) {
                Button("载入「\(preset.displayName)」单价到输入框") {
                    customModelName = preset.displayName
                    customCurrencyCode = preset.pricing.currencyCode
                    inputPriceText = formatEditableNumber(preset.pricing.inputPerMillion)
                    cachedPriceText = preset.pricing.cachedInputPerMillion.map(formatEditableNumber) ?? ""
                    outputPriceText = formatEditableNumber(preset.pricing.outputPerMillion)
                }
                .buttonStyle(.bordered)
                .controlSize(.small)
            }
        }
    }

    private func priceField(title: String, placeholder: String, text: Binding<String>) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(title)
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
            TextField(placeholder, text: text)
                .textFieldStyle(.roundedBorder)
                .font(.system(.body, design: .monospaced))
        }
    }

    private var aiWriteBody: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("复制提示词发给任意 AI（或直接发给该第三方 Agent），AI 可直接写入本机桥接文件 `~/.tokenfield/agent-bridge/\(agentID).json`，或返回 JSON 贴到下方一键导入。")
                .font(.caption)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)

            HStack(spacing: 8) {
                Button {
                    NSPasteboard.general.clearContents()
                    copiedPrompt = NSPasteboard.general.setString(aiPromptText, forType: .string)
                } label: {
                    Label(copiedPrompt ? "已复制填价提示词" : "复制 AI 填价提示词", systemImage: copiedPrompt ? "checkmark" : "doc.on.doc")
                }
                .buttonStyle(.borderedProminent)

                Button {
                    Task {
                        await agentBridge.refresh()
                        statusNote = "已重新读取本机桥接文件"
                    }
                } label: {
                    Label("刷新桥接文件", systemImage: "arrow.clockwise")
                }
                .buttonStyle(.bordered)
            }

            if let hint = liveReport?.pricing {
                let p = AgentModelPricing(
                    inputPerMillion: hint.inputPerMillion,
                    cachedInputPerMillion: hint.cachedInputPerMillion,
                    outputPerMillion: hint.outputPerMillion,
                    currencyCode: hint.currency ?? "USD"
                )
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.seal.fill")
                        .foregroundStyle(BrandPalette.signal)
                    Text("已检测到桥接文件内置单价：\(hint.model ?? agentDisplayName)（\(p.summaryText)）")
                        .font(.caption)
                        .foregroundStyle(.primary)
                }
                .padding(8)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(BrandPalette.signal.opacity(0.08), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("或者粘贴 AI 返回的 JSON：")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    Button("从剪贴板粘贴") {
                        if let str = NSPasteboard.general.string(forType: .string) {
                            aiReplyText = str
                        }
                    }
                    .buttonStyle(WorkspacePressStyle())
                    .font(.caption)
                    .foregroundStyle(BrandPalette.accent)
                }
                TextEditor(text: $aiReplyText)
                    .font(.system(.caption, design: .monospaced))
                    .frame(height: 110)
                    .padding(6)
                    .background(Color.primary.opacity(0.04), in: RoundedRectangle(cornerRadius: 8, style: .continuous))
            }

            if let parsed = parsedAIReply {
                HStack(spacing: 6) {
                    Image(systemName: "checkmark.circle.fill")
                        .foregroundStyle(BrandPalette.accent)
                    Text("解析成功：\(parsed.modelName ?? agentDisplayName) · \(parsed.pricing.summaryText)")
                        .font(.caption)
                }
            } else if !aiReplyText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Label("未能识别合法的定价 JSON（需要 inputPerMillion、outputPerMillion 且为非负数值）。", systemImage: "exclamationmark.triangle")
                    .font(.caption)
                    .foregroundStyle(.orange)
            }
        }
    }

    private var primaryActionTitle: String {
        switch tab {
        case .preset: return "应用所选模型"
        case .custom: return "保存自定义单价"
        case .aiWrite: return "确认写入 AI 单价"
        }
    }

    private var canApplyCurrentTab: Bool {
        switch tab {
        case .preset: return selectedPresetID != nil
        case .custom: return currentCustomPricing != nil
        case .aiWrite: return parsedAIReply != nil
        }
    }

    private func loadInitialState() {
        let existing = pricingStore.config(for: agentID)
        switch existing.mode {
        case .preset:
            tab = .preset
            selectedPresetID = existing.presetModelID
        case .custom:
            tab = .custom
            customModelName = existing.customModelName ?? ""
            if let p = existing.customPricing {
                customCurrencyCode = p.currencyCode
                inputPriceText = formatEditableNumber(p.inputPerMillion)
                cachedPriceText = p.cachedInputPerMillion.map(formatEditableNumber) ?? ""
                outputPriceText = formatEditableNumber(p.outputPerMillion)
            }
        case .auto:
            tab = .preset
            if let matched = BuiltInAgentModelCatalog.match(
                modelName: liveReport?.dailyUsage.first?.model,
                agentID: agentID,
                catalog: store.catalog
            ) {
                selectedPresetID = matched.id
            }
        }
    }

    private func applyCurrentTab() {
        switch tab {
        case .preset:
            guard let id = selectedPresetID else { return }
            pricingStore.setConfig(ThirdPartyAgentPricingConfig(mode: .preset, presetModelID: id), for: agentID)
            dismiss()
        case .custom:
            guard let p = currentCustomPricing else { return }
            let trimmedName = customModelName.trimmingCharacters(in: .whitespacesAndNewlines)
            pricingStore.setConfig(
                ThirdPartyAgentPricingConfig(
                    mode: .custom,
                    customPricing: p,
                    customModelName: trimmedName.isEmpty ? nil : trimmedName
                ),
                for: agentID
            )
            dismiss()
        case .aiWrite:
            guard let parsed = parsedAIReply else { return }
            pricingStore.setConfig(
                ThirdPartyAgentPricingConfig(
                    mode: .custom,
                    customPricing: parsed.pricing,
                    customModelName: parsed.modelName
                ),
                for: agentID
            )
            dismiss()
        }
    }

    private func formatEditableNumber(_ value: Double) -> String {
        value.formatted(.number.grouping(.never).precision(.fractionLength(0...4)).locale(Locale(identifier: "en_US_POSIX")))
    }
}
#endif
