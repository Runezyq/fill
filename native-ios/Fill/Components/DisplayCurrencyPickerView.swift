import SwiftUI
import FillCore

/// Reusable custom display currency editor sheet shared by Settings ("默认显示币种")
/// and GitHub Card ("卡片币种"). Supports all ECB/Frankfurter currencies + manual ISO/symbol/rate entry.
struct CustomDisplayCurrencySheet: View {
    let initialCurrency: DisplayCurrency
    let settings: AppSettings
    let onApply: (DisplayCurrency, Double?) -> Void

    @Environment(\.dismiss) private var dismiss
    @State private var codeText: String
    @State private var symbolText: String
    @State private var manualRateText: String

    init(
        initialCurrency: DisplayCurrency,
        settings: AppSettings,
        onApply: @escaping (DisplayCurrency, Double?) -> Void
    ) {
        self.initialCurrency = initialCurrency
        self.settings = settings
        self.onApply = onApply
        let initialCode = initialCurrency.isPrimaryBuiltIn ? "EUR" : initialCurrency.code
        let initialSym = initialCurrency.isPrimaryBuiltIn
            ? DisplayCurrency.defaultSymbol(for: "EUR")
            : (initialCurrency.symbol ?? DisplayCurrency.defaultSymbol(for: initialCode))
        _codeText = State(initialValue: initialCode)
        _symbolText = State(initialValue: initialSym)
        if let existingManual = settings.customCurrencyRatesPerUSD[initialCode] {
            _manualRateText = State(initialValue: existingManual.formatted(.number.grouping(.never).precision(.fractionLength(0...4))))
        } else {
            _manualRateText = State(initialValue: "")
        }
    }

    private var normalizedCode: String {
        DisplayCurrency.normalizedCode(codeText)
    }

    private var candidateCurrency: DisplayCurrency {
        let code = normalizedCode.isEmpty ? "EUR" : normalizedCode
        let sym = symbolText.trimmingCharacters(in: .whitespacesAndNewlines)
        return DisplayCurrency(code: code, symbol: sym.isEmpty ? nil : sym)
    }

    private var ecbRatePerUSD: Double? {
        guard !normalizedCode.isEmpty else { return nil }
        if normalizedCode == "USD" { return 1.0 }
        if let r = settings.exchangeRatesPerUSD[normalizedCode], r.isFinite, r > 0 { return r }
        if normalizedCode == "CNY" { return settings.usdRate }
        if normalizedCode == "JPY", settings.jpyRate > 0 { return settings.usdRate / settings.jpyRate }
        return nil
    }

    private var parsedManualRate: Double? {
        let trimmed = manualRateText.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, let v = Double(trimmed), v.isFinite, v > 0 else { return nil }
        return v
    }

    private var effectiveRatePerUSD: Double? {
        parsedManualRate ?? ecbRatePerUSD
    }

    private var needsManualRate: Bool {
        !normalizedCode.isEmpty && normalizedCode != "USD" && effectiveRatePerUSD == nil
    }

    private var canSave: Bool {
        guard normalizedCode.count >= 2 else { return false }
        if !manualRateText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && parsedManualRate == nil {
            return false
        }
        return true
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 8) {
                Image(systemName: "dollarsign.arrow.circlepath")
                    .foregroundStyle(BrandPalette.accent)
                Text("自定义显示币种")
                    .font(.headline)
            }

            VStack(alignment: .leading, spacing: 6) {
                Text("常用币种快选（自动同步 Frankfurter / ECB 汇率）")
                    .font(.caption.weight(.medium))
                    .foregroundStyle(.secondary)
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 84), spacing: 6)], spacing: 6) {
                    ForEach(DisplayCurrency.presetCatalog) { preset in
                        let selected = normalizedCode == preset.code
                        Button {
                            codeText = preset.code
                            symbolText = preset.resolvedSymbol.trimmingCharacters(in: .whitespaces)
                            if let manual = settings.customCurrencyRatesPerUSD[preset.code] {
                                manualRateText = manual.formatted(.number.grouping(.never).precision(.fractionLength(0...4)))
                            } else {
                                manualRateText = ""
                            }
                        } label: {
                            HStack(spacing: 4) {
                                Text(preset.code)
                                    .font(.caption.weight(.semibold).monospaced())
                                Text(preset.resolvedSymbol.trimmingCharacters(in: .whitespaces))
                                    .font(.caption2)
                                    #if os(macOS)
                                    .foregroundStyle(Color.primary.opacity(selected ? 0.9 : 0.69))
                                    #else
                                    .foregroundStyle(selected ? Color.white.opacity(0.9) : .secondary)
                                    #endif
                            }
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 6)
                            .padding(.horizontal, 6)
                            #if os(macOS)
                            .foregroundStyle(.primary)
                            .background {
                                if selected {
                                    SelectionLens(radius: 8)
                                } else {
                                    RoundedRectangle(cornerRadius: 8).fill(Color.primary.opacity(0.05))
                                }
                            }
                            #else
                            .background(
                                selected ? BrandPalette.accent : Color.primary.opacity(0.05),
                                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
                            )
                            .foregroundStyle(selected ? Color.white : Color.primary)
                            #endif
                        }
                        .buttonStyle(.plain)
                        .accessibilityAddTraits(selected ? .isSelected : [])
                    }
                }
            }

            Divider()

            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("币种代码（ISO 4217）")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    TextField("例如 EUR / GBP / HKD", text: $codeText)
                        .textFieldStyle(.roundedBorder)
                        .font(.system(.body, design: .monospaced))
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text("显示符号（选填）")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    TextField(DisplayCurrency.defaultSymbol(for: normalizedCode.isEmpty ? "EUR" : normalizedCode), text: $symbolText)
                        .textFieldStyle(.roundedBorder)
                }
                .frame(width: 110)
            }

            VStack(alignment: .leading, spacing: 4) {
                HStack {
                    Text("手动汇率覆盖（选填：1 USD = ? \(normalizedCode.isEmpty ? "目标币种" : normalizedCode)）")
                        .font(.caption.weight(.medium))
                        .foregroundStyle(.secondary)
                    Spacer()
                    if let ecb = ecbRatePerUSD {
                        Text("接口参考：\(ecb.formatted(.number.precision(.fractionLength(2...4))))")
                            .font(.caption2.monospacedDigit())
                            .foregroundStyle(.secondary)
                    }
                }
                TextField(
                    ecbRatePerUSD.map { "留空自动跟随接口（\($0.formatted(.number.precision(.fractionLength(2...4))))）" } ?? "请输入 1 USD 兑换数额（如 TWD 约 32.5）",
                    text: $manualRateText
                )
                .textFieldStyle(.roundedBorder)
                .font(.system(.body, design: .monospaced))

                if needsManualRate {
                    Label(
                        candidateCurrency.isFrankfurterSupported
                            ? "暂未缓存该币种接口汇率，保存后可点击刷新或先手动填写。"
                            : "Frankfurter (ECB) 暂未提供 \(normalizedCode) 汇率，请手动填写，未填时将回退显示 USD。",
                        systemImage: "exclamationmark.triangle"
                    )
                    .font(.caption2)
                    .foregroundStyle(.orange)
                    .fixedSize(horizontal: false, vertical: true)
                }
            }

            HStack {
                Text("预览：\(Finance.formatMoney(12.34 * (effectiveRatePerUSD ?? 1), displayCurrency: effectiveRatePerUSD == nil && normalizedCode != "USD" ? .usd : candidateCurrency))")
                    .font(.caption.monospacedDigit())
                    .foregroundStyle(.secondary)
                Spacer()
                Button("取消") { dismiss() }
                    .keyboardShortcut(.cancelAction)
                Button("确认使用") {
                    onApply(candidateCurrency, parsedManualRate)
                    dismiss()
                }
                .buttonStyle(ContinuumGlassButtonStyle(prominent: true, size: nil))
                .disabled(!canSave)
                .keyboardShortcut(.defaultAction)
            }
        }
        .padding(20)
        #if os(macOS)
        .frame(width: 440)
        #endif
    }
}
