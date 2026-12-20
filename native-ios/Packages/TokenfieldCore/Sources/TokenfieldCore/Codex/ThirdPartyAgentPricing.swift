import Foundation

/// Per-million-token API pricing for a third-party Agent or model.
public struct AgentModelPricing: Codable, Equatable, Hashable, Sendable {
    public var inputPerMillion: Double
    public var cachedInputPerMillion: Double?
    public var outputPerMillion: Double
    public var currencyCode: String

    public init(
        inputPerMillion: Double,
        cachedInputPerMillion: Double? = nil,
        outputPerMillion: Double,
        currencyCode: String = "USD"
    ) {
        self.inputPerMillion = max(0, inputPerMillion.isFinite ? inputPerMillion : 0)
        if let c = cachedInputPerMillion, c.isFinite, c >= 0 {
            self.cachedInputPerMillion = c
        } else {
            self.cachedInputPerMillion = nil
        }
        self.outputPerMillion = max(0, outputPerMillion.isFinite ? outputPerMillion : 0)
        let normalized = DisplayCurrency.normalizedCode(currencyCode)
        self.currencyCode = normalized.isEmpty ? "USD" : normalized
    }

    public var isValid: Bool {
        inputPerMillion.isFinite && outputPerMillion.isFinite
            && (0...100_000).contains(inputPerMillion)
            && (0...100_000).contains(outputPerMillion)
            && (cachedInputPerMillion.map { $0.isFinite && (0...100_000).contains($0) } ?? true)
            && (inputPerMillion > 0 || outputPerMillion > 0 || (cachedInputPerMillion ?? 0) > 0)
    }

    public var displayCurrency: DisplayCurrency {
        DisplayCurrency(code: currencyCode)
    }

    public var summaryText: String {
        let sym = displayCurrency.resolvedSymbol
        let inp = Self.fmt(inputPerMillion)
        let out = Self.fmt(outputPerMillion)
        if let cache = cachedInputPerMillion {
            return "输入 \(sym)\(inp) · 缓存 \(sym)\(Self.fmt(cache)) · 输出 \(sym)\(out) / 1M"
        }
        return "输入 \(sym)\(inp) · 输出 \(sym)\(out) / 1M"
    }

    private static func fmt(_ value: Double) -> String {
        value.formatted(.number.grouping(.never).precision(.fractionLength(0...3)).locale(Locale(identifier: "en_US_POSIX")))
    }
}

/// Curated built-in model preset combining `Catalog.bundled.models` and common coding Agent models.
public struct BuiltInModelPricePreset: Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public let providerKey: String
    public let providerName: String
    public let displayName: String
    public let aliases: [String]
    public let pricing: AgentModelPricing
    public let checkedDate: String

    public init(
        id: String,
        providerKey: String,
        providerName: String,
        displayName: String,
        aliases: [String] = [],
        pricing: AgentModelPricing,
        checkedDate: String
    ) {
        self.id = id
        self.providerKey = providerKey
        self.providerName = providerName
        self.displayName = displayName
        self.aliases = aliases
        self.pricing = pricing
        self.checkedDate = checkedDate
    }

    public var fullLabel: String {
        if displayName.localizedCaseInsensitiveContains(providerName) {
            return displayName
        }
        return "\(providerName) · \(displayName)"
    }
}

/// Persisted pricing configuration for one third-party Agent (`agentId`).
public struct ThirdPartyAgentPricingConfig: Codable, Equatable, Hashable, Sendable {
    public enum Mode: String, Codable, Equatable, Hashable, Sendable {
        case auto
        case preset
        case custom
    }

    public var mode: Mode
    public var presetModelID: String?
    public var customPricing: AgentModelPricing?
    public var customModelName: String?

    public init(
        mode: Mode = .auto,
        presetModelID: String? = nil,
        customPricing: AgentModelPricing? = nil,
        customModelName: String? = nil
    ) {
        self.mode = mode
        self.presetModelID = presetModelID
        self.customPricing = customPricing
        self.customModelName = customModelName
    }

    public static let auto = ThirdPartyAgentPricingConfig(mode: .auto)
}

public enum BuiltInAgentModelCatalog {
    /// Complete ordered list of built-in common model prices (sourced from `Catalog.bundled` + popular coding presets).
    public static func allPresets(catalog: Catalog = .bundled) -> [BuiltInModelPricePreset] {
        var result: [BuiltInModelPricePreset] = []
        var seen: Set<String> = []

        for model in catalog.models {
            guard seen.insert(model.id.lowercased()).inserted else { continue }
            let provider = catalog.provider(model.provider)
            result.append(BuiltInModelPricePreset(
                id: model.id,
                providerKey: model.provider,
                providerName: provider.name,
                displayName: model.name,
                aliases: extraAliases(for: model.id),
                pricing: AgentModelPricing(
                    inputPerMillion: model.input,
                    cachedInputPerMillion: model.cachedInput,
                    outputPerMillion: model.output,
                    currencyCode: model.currency.rawValue
                ),
                checkedDate: model.checked
            ))
        }

        for extra in supplementalPresets {
            if seen.insert(extra.id.lowercased()).inserted {
                result.append(extra)
            }
        }
        return result
    }

    public static func preset(id: String, catalog: Catalog = .bundled) -> BuiltInModelPricePreset? {
        let needle = id.lowercased()
        return allPresets(catalog: catalog).first { $0.id.lowercased() == needle }
    }

    /// Normalizes a model identifier (lowercases, strips provider prefix & trailing date/build suffix)
    /// and matches by exact ID/alias first, then longest prefix match.
    public static func match(
        modelName: String?,
        agentID: String? = nil,
        catalog: Catalog = .bundled
    ) -> BuiltInModelPricePreset? {
        let presets = allPresets(catalog: catalog)
        if let raw = modelName?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty {
            let normalized = normalizeModelName(raw)
            // 1. Exact ID or alias
            for preset in presets {
                if normalizeModelName(preset.id) == normalized || normalizeModelName(preset.displayName) == normalized {
                    return preset
                }
                if preset.aliases.contains(where: { normalizeModelName($0) == normalized }) {
                    return preset
                }
            }
            // 2. Longest prefix / containment match across IDs & aliases
            var bestMatch: (preset: BuiltInModelPricePreset, score: Int)?
            for preset in presets {
                let candidates = [preset.id, preset.displayName] + preset.aliases
                for candidate in candidates {
                    let normCand = normalizeModelName(candidate)
                    guard normCand.count >= 4 else { continue }
                    if normalized.hasPrefix(normCand) || normCand.hasPrefix(normalized) || normalized.contains(normCand) {
                        let score = normCand.count
                        if bestMatch == nil || score > bestMatch!.score {
                            bestMatch = (preset, score)
                        }
                    }
                }
            }
            if let best = bestMatch {
                return best.preset
            }
        }

        // 3. Conservative single-provider agent fallback (never guesses for multi-model routers like opencode).
        if let agentID = agentID?.lowercased() {
            if agentID == "deepseek-harness" || agentID == "deepseek" {
                return preset(id: "deepseek-flash", catalog: catalog) ?? preset(id: "deepseek-v4-pro", catalog: catalog)
            }
            if agentID == "qwen-code" {
                return preset(id: "qwen3.7-plus", catalog: catalog) ?? preset(id: "qwen3-coder", catalog: catalog)
            }
            if agentID == "minimax-code" {
                return preset(id: "minimax-m3", catalog: catalog)
            }
            if agentID == "kimi-cli" || agentID == "kimi-code" {
                return preset(id: "kimi-k2.6", catalog: catalog)
            }
        }
        return nil
    }

    public static func normalizeModelName(_ raw: String) -> String {
        var s = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if let slash = s.lastIndex(of: "/") {
            s = String(s[s.index(after: slash)...])
        }
        s = s.replacingOccurrences(of: "_", with: "-")
        s = s.replacingOccurrences(of: " ", with: "-")
        // Strip trailing date / snapshot suffixes like -20260501, -2026-05-01, -1017, -latest, -preview
        let patterns = [
            #"-\d{4}-\d{2}-\d{2}$"#,
            #"-\d{8}$"#,
            #"-\d{4}$"#,
            #"-latest$"#
        ]
        for pattern in patterns {
            s = s.replacingOccurrences(of: pattern, with: "", options: .regularExpression)
        }
        return s
    }

    private static func extraAliases(for id: String) -> [String] {
        switch id.lowercased() {
        case "deepseek-v4-pro": return ["deepseek-v4", "deepseek-reasoner", "deepseek-r2"]
        case "deepseek-flash": return ["deepseek-v4.1-flash", "deepseek-v4-flash", "deepseek-chat"]
        case "claude-opus-5.5": return ["claude-opus-5-5", "opus-5.5", "claude-opus"]
        case "claude-sonnet-5.5": return ["claude-sonnet-5-5", "sonnet-5.5", "claude-sonnet"]
        case "claude-haiku-5.5": return ["claude-haiku-5-5", "haiku-5.5", "claude-haiku"]
        case "gemini-3.1-pro": return ["gemini-3.1-pro-preview", "gemini-pro"]
        case "gemini-3.8-flash": return ["gemini-flash"]
        case "qwen3.7-plus": return ["qwen-plus", "qwen3-coder-plus", "qwen3-coder"]
        case "qwen3.8-max": return ["qwen-max", "qwen3-max"]
        case "kimi-k2.6": return ["kimi-k2", "moonshot-v1"]
        case "glm-5.3": return ["glm-5", "glm-4.7", "glm-4-plus"]
        case "minimax-m3": return ["minimax-m2.5", "minimax-m2", "minimax-text"]
        default: return []
        }
    }

    private static let supplementalPresets: [BuiltInModelPricePreset] = [
        BuiltInModelPricePreset(
            id: "deepseek-v3.2",
            providerKey: "deepseek",
            providerName: "DeepSeek",
            displayName: "DeepSeek V3.2 (Chat / Reasoner)",
            aliases: ["deepseek-v3", "deepseek-v3-0324", "deepseek-r1"],
            pricing: AgentModelPricing(inputPerMillion: 2.0, cachedInputPerMillion: 0.2, outputPerMillion: 3.0, currencyCode: "CNY"),
            checkedDate: "2026-10-31"
        ),
        BuiltInModelPricePreset(
            id: "gpt-5.2",
            providerKey: "chatgpt",
            providerName: "OpenAI",
            displayName: "GPT-5.2",
            aliases: ["gpt-5", "gpt-5.1", "gpt-5-codex"],
            pricing: AgentModelPricing(inputPerMillion: 1.75, cachedInputPerMillion: 0.175, outputPerMillion: 14.0, currencyCode: "USD"),
            checkedDate: "2026-10-31"
        ),
        BuiltInModelPricePreset(
            id: "gpt-4.1",
            providerKey: "chatgpt",
            providerName: "OpenAI",
            displayName: "GPT-4.1",
            aliases: ["gpt-4.1-mini", "gpt-4o"],
            pricing: AgentModelPricing(inputPerMillion: 2.0, cachedInputPerMillion: 0.5, outputPerMillion: 8.0, currencyCode: "USD"),
            checkedDate: "2026-10-31"
        ),
        BuiltInModelPricePreset(
            id: "o4-mini",
            providerKey: "chatgpt",
            providerName: "OpenAI",
            displayName: "o4-mini",
            aliases: ["o3-mini"],
            pricing: AgentModelPricing(inputPerMillion: 1.1, cachedInputPerMillion: 0.275, outputPerMillion: 4.4, currencyCode: "USD"),
            checkedDate: "2026-10-31"
        ),
        BuiltInModelPricePreset(
            id: "claude-sonnet-4.5",
            providerKey: "claude",
            providerName: "Claude",
            displayName: "Claude Sonnet 4.5 / 4",
            aliases: ["claude-sonnet-4", "claude-4-sonnet", "claude-3-7-sonnet"],
            pricing: AgentModelPricing(inputPerMillion: 3.0, cachedInputPerMillion: 0.3, outputPerMillion: 15.0, currencyCode: "USD"),
            checkedDate: "2026-10-31"
        ),
        BuiltInModelPricePreset(
            id: "gemini-2.5-pro",
            providerKey: "gemini",
            providerName: "Gemini",
            displayName: "Gemini 2.5 Pro",
            aliases: ["gemini-2.5-pro-preview", "gemini-2.5-pro-exp"],
            pricing: AgentModelPricing(inputPerMillion: 1.25, cachedInputPerMillion: 0.3125, outputPerMillion: 10.0, currencyCode: "USD"),
            checkedDate: "2026-10-31"
        ),
        BuiltInModelPricePreset(
            id: "gemini-2.5-flash",
            providerKey: "gemini",
            providerName: "Gemini",
            displayName: "Gemini 2.5 Flash",
            aliases: ["gemini-2.5-flash-preview"],
            pricing: AgentModelPricing(inputPerMillion: 0.3, cachedInputPerMillion: 0.075, outputPerMillion: 2.5, currencyCode: "USD"),
            checkedDate: "2026-10-31"
        )
    ]
}

public enum AgentCostSource: String, Equatable, Sendable {
    case bridgeReportedCost
    case userCustomPricing
    case userPresetModel
    case bridgePricingHint
    case autoMatchedModel
}

public struct ResolvedAgentDayCost: Equatable, Sendable {
    public let costUSD: Double
    public let source: AgentCostSource
    public let modelLabel: String?
    public let isEstimated: Bool

    public init(costUSD: Double, source: AgentCostSource, modelLabel: String?, isEstimated: Bool) {
        self.costUSD = max(0, costUSD.isFinite ? costUSD : 0)
        self.source = source
        self.modelLabel = modelLabel
        self.isEstimated = isEstimated
    }
}

/// Single source of truth for third-party Agent daily spend resolution.
/// 4-tier priority:
/// 1. Direct cost reported by bridge JSON (`costUSD` or `cost` + `currency`)
/// 2. User-configured pricing for this `agentId` (`.custom` or `.preset`)
/// 3. Pricing hint written into bridge JSON (`report.pricing`) by the Agent / AI
/// 4. Auto-matched built-in model catalog preset (from `dailyUsage.model` or single-provider agent ID)
public enum AgentCostResolver {
    public static func resolve(
        usage: AgentBridgeReport.DailyUsage,
        report: AgentBridgeReport,
        userConfig: ThirdPartyAgentPricingConfig?,
        catalog: Catalog = .bundled,
        settings: AppSettings
    ) -> ResolvedAgentDayCost? {
        // Tier 1: Direct bridge-reported cost
        if let directUSD = usage.costUSD, directUSD.isFinite, directUSD >= 0 {
            return ResolvedAgentDayCost(
                costUSD: directUSD,
                source: .bridgeReportedCost,
                modelLabel: usage.model ?? report.pricing?.model,
                isEstimated: false
            )
        }
        if let directCost = usage.cost, directCost.isFinite, directCost >= 0 {
            let code = usage.currency ?? report.pricing?.currency ?? "USD"
            if let usd = Finance.toUSD(directCost, fromCode: code, settings: settings) {
                return ResolvedAgentDayCost(
                    costUSD: usd,
                    source: .bridgeReportedCost,
                    modelLabel: usage.model ?? report.pricing?.model,
                    isEstimated: false
                )
            }
        }

        // Tier 2: User-configured pricing (custom or selected preset)
        if let cfg = userConfig {
            switch cfg.mode {
            case .custom:
                if let custom = cfg.customPricing, custom.isValid,
                   let usd = tokenCostUSD(usage: usage, pricing: custom, settings: settings) {
                    return ResolvedAgentDayCost(
                        costUSD: usd,
                        source: .userCustomPricing,
                        modelLabel: cfg.customModelName ?? usage.model,
                        isEstimated: true
                    )
                }
            case .preset:
                if let modelID = cfg.presetModelID,
                   let preset = BuiltInAgentModelCatalog.preset(id: modelID, catalog: catalog),
                   let usd = tokenCostUSD(usage: usage, pricing: preset.pricing, settings: settings) {
                    return ResolvedAgentDayCost(
                        costUSD: usd,
                        source: .userPresetModel,
                        modelLabel: preset.displayName,
                        isEstimated: true
                    )
                }
            case .auto:
                break
            }
        }

        // Tier 3: Bridge JSON pricing hint (AI auto-written directly into bridge file)
        if let hint = report.pricing {
            let pricing = AgentModelPricing(
                inputPerMillion: hint.inputPerMillion,
                cachedInputPerMillion: hint.cachedInputPerMillion,
                outputPerMillion: hint.outputPerMillion,
                currencyCode: hint.currency ?? "USD"
            )
            if pricing.isValid, let usd = tokenCostUSD(usage: usage, pricing: pricing, settings: settings) {
                return ResolvedAgentDayCost(
                    costUSD: usd,
                    source: .bridgePricingHint,
                    modelLabel: hint.model ?? usage.model,
                    isEstimated: true
                )
            }
        }

        // Tier 4: Auto-match built-in model preset
        if let preset = BuiltInAgentModelCatalog.match(modelName: usage.model, agentID: report.id, catalog: catalog),
           let usd = tokenCostUSD(usage: usage, pricing: preset.pricing, settings: settings) {
            return ResolvedAgentDayCost(
                costUSD: usd,
                source: .autoMatchedModel,
                modelLabel: preset.displayName,
                isEstimated: true
            )
        }

        return nil
    }

    /// Computes USD cost from token counts and per-1M pricing.
    /// Cache convention: when both `inputTokens` and `cachedTokens` are present and `inputTokens >= cachedTokens`,
    /// `inputTokens` is treated as total input including cached tokens (`billableInput = inputTokens - cachedTokens`).
    /// When only `totalTokens` is available, uses a coding-agent split (15% uncached input, 75% cached input, 10% output).
    public static func tokenCostUSD(
        usage: AgentBridgeReport.DailyUsage,
        pricing: AgentModelPricing,
        settings: AppSettings
    ) -> Double? {
        guard pricing.isValid else { return nil }
        let cachedPrice = pricing.cachedInputPerMillion ?? pricing.inputPerMillion
        let rawInPricingCurrency: Double

        if usage.inputTokens != nil || usage.outputTokens != nil || usage.cachedTokens != nil {
            let rawInput = max(0, usage.inputTokens ?? 0)
            let rawCached = max(0, usage.cachedTokens ?? 0)
            let rawOutput = max(0, usage.outputTokens ?? 0)
            let uncachedInput: Int64
            let cachedInput: Int64
            if rawInput >= rawCached {
                uncachedInput = rawInput - rawCached
                cachedInput = rawCached
            } else {
                uncachedInput = rawInput
                cachedInput = rawCached
            }
            guard uncachedInput > 0 || cachedInput > 0 || rawOutput > 0 else { return nil }
            rawInPricingCurrency = (
                Double(uncachedInput) * pricing.inputPerMillion
                + Double(cachedInput) * cachedPrice
                + Double(rawOutput) * pricing.outputPerMillion
            ) / 1_000_000.0
        } else if let total = usage.totalTokens, total > 0 {
            let totalD = Double(total)
            rawInPricingCurrency = (
                totalD * 0.15 * pricing.inputPerMillion
                + totalD * 0.75 * cachedPrice
                + totalD * 0.10 * pricing.outputPerMillion
            ) / 1_000_000.0
        } else {
            return nil
        }

        guard rawInPricingCurrency.isFinite, rawInPricingCurrency >= 0 else { return nil }
        return Finance.toUSD(rawInPricingCurrency, fromCode: pricing.currencyCode, settings: settings)
    }
}

/// Generates safe zero-key AI prompts and strictly validates pasted JSON pricing replies.
public enum AgentPricingAIPromptHelper {
    public struct ParsedPricing: Equatable, Sendable {
        public let modelName: String?
        public let pricing: AgentModelPricing
    }

    public static func prompt(agentID: String, agentName: String, currentModel: String?) -> String {
        let modelHint = currentModel.map { "（当前检测到模型：\($0)）" } ?? ""
        return """
        请帮我填写 盏 · Fill 中第三方 Agent「\(agentName)」\(modelHint)的模型 API 定价，用于在本机按 Token 折算今日花费。不要包含任何 API Key 或私人地址。

        你有两种方式任选其一：
        方式 A（推荐，直接写入本机桥接文件）：在 `~/.tokenfield/agent-bridge/\(agentID).json` 的顶层加入或更新 `pricing` 字段（如果每日记录能直接算出美元费用，也可以在 `dailyUsage[]` 里直接写 `costUSD`）：
        ```json
        "pricing": {
          "model": "模型名称（如 deepseek-chat / claude-sonnet-5.5）",
          "currency": "CNY 或 USD",
          "inputPerMillion": 2.0,
          "cachedInputPerMillion": 0.2,
          "outputPerMillion": 8.0
        }
        ```

        方式 B（直接回复下方 JSON，我将复制粘贴回 Fill）：
        ```json
        {
          "model": "模型名称",
          "currency": "CNY 或 USD",
          "inputPerMillion": 2.0,
          "cachedInputPerMillion": 0.2,
          "outputPerMillion": 8.0
        }
        ```
        说明：单价单位为「每 100 万 Token（per 1M tokens）」；`inputTokens` 约定包含 `cachedTokens`（计费时会自动扣除缓存部分）。
        """
    }

    /// Extracts and strictly validates a JSON pricing object from an AI reply.
    /// Rejects negatives, NaN, infinities, and out-of-range values (> 100,000 per 1M tokens).
    public static func parseAIJSON(_ raw: String) -> ParsedPricing? {
        let trimmed = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty, trimmed.utf8.count <= 32_768 else { return nil }

        let candidates = extractJSONObjects(from: trimmed)
        for candidate in candidates {
            guard let data = candidate.data(using: .utf8),
                  let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
                continue
            }
            // Support either top-level pricing object or wrapper `{ "pricing": { ... } }`
            let target = (obj["pricing"] as? [String: Any]) ?? obj
            guard let input = readFiniteNonNegative(target["inputPerMillion"] ?? target["input"]),
                  let output = readFiniteNonNegative(target["outputPerMillion"] ?? target["output"]),
                  input <= 100_000, output <= 100_000 else {
                continue
            }
            let cachedRaw = target["cachedInputPerMillion"] ?? target["cachedInput"] ?? target["cacheReadPerMillion"]
            let cached: Double?
            if let cachedRaw, !(cachedRaw is NSNull) {
                guard let parsedCached = readFiniteNonNegative(cachedRaw), parsedCached <= 100_000 else {
                    continue
                }
                cached = parsedCached
            } else {
                cached = nil
            }
            let currencyRaw = (target["currency"] as? String) ?? (target["currencyCode"] as? String) ?? "USD"
            let currency = DisplayCurrency.normalizedCode(currencyRaw)
            let pricing = AgentModelPricing(
                inputPerMillion: input,
                cachedInputPerMillion: cached,
                outputPerMillion: output,
                currencyCode: currency.isEmpty ? "USD" : currency
            )
            guard pricing.isValid else { continue }
            let modelName = (target["model"] as? String)?
                .trimmingCharacters(in: .whitespacesAndNewlines)
            return ParsedPricing(
                modelName: (modelName?.isEmpty == false) ? String(modelName!.prefix(80)) : nil,
                pricing: pricing
            )
        }
        return nil
    }

    private static func readFiniteNonNegative(_ raw: Any?) -> Double? {
        if let n = raw as? NSNumber {
            // Reject booleans bridged as NSNumber
            if CFGetTypeID(n) == CFBooleanGetTypeID() { return nil }
            let d = n.doubleValue
            return (d.isFinite && d >= 0) ? d : nil
        }
        if let s = raw as? String, let d = Double(s.trimmingCharacters(in: .whitespacesAndNewlines)),
           d.isFinite, d >= 0 {
            return d
        }
        return nil
    }

    private static func extractJSONObjects(from text: String) -> [String] {
        var results: [String] = []
        let chars = Array(text)
        var depth = 0
        var startIndex: Int?
        var inString = false
        var escaped = false

        for i in chars.indices {
            let ch = chars[i]
            if inString {
                if escaped {
                    escaped = false
                } else if ch == "\\" {
                    escaped = true
                } else if ch == "\"" {
                    inString = false
                }
                continue
            }
            if ch == "\"" {
                inString = true
            } else if ch == "{" {
                if depth == 0 { startIndex = i }
                depth += 1
            } else if ch == "}" {
                if depth > 0 {
                    depth -= 1
                    if depth == 0, let start = startIndex {
                        results.append(String(chars[start...i]))
                        startIndex = nil
                    }
                }
            }
        }
        return results
    }
}
