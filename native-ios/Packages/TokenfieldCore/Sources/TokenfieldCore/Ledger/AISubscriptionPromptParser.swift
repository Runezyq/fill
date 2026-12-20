import Foundation

public enum AISubscriptionPromptTemplate {
    /// Prompt users can paste into Antigravity or any AI (optionally with a billing screenshot/email)
    /// so the AI outputs a clean, machine-readable summary that Fill imports in one tap.
    public static let promptText = """
    请根据我的账号信息、订阅确认邮件或账单截图，提取以下订阅与额度重置信息，并严格按照下方格式只输出这一段（不要多余解释；无法确认的字段填 unknown）：

    TOKENFIELD_SUBSCRIPTION
    service: Antigravity (Gemini)
    provider: gemini
    cost: 19.99
    currency: USD
    billing: subscription
    reset_cycle: hours
    reset_hours: 5
    renew_date: YYYY-MM-DD
    reset_anchor: YYYY-MM-DDTHH:MM:00+08:00
    weekly_reset_anchor: YYYY-MM-DDTHH:MM:00+08:00
    note: 备注（如日区/美区订阅、套餐名称等）

    填写规则：
    1. currency 仅填 CNY、USD 或 JPY（如日区订阅请直接填 JPY 和实际日元金额）。
    2. reset_cycle 仅填 hours、weekly、monthly 或 none。
    3. renew_date 填下次续费或扣款日期（YYYY-MM-DD）；5小时重置时刻填 reset_anchor，7天周重置时刻填 weekly_reset_anchor。
    """
}

public struct ParsedAISubscription: Equatable, Sendable {
    public let name: String
    public let provider: String
    public let monthlyCost: Double
    public let currency: Currency
    public let billing: Billing
    public let resetKind: ResetKind
    public let resetHours: Double?
    public let renewAt: String?
    public let resetAnchor: String?
    public let weeklyResetAnchor: String?
    public let note: String

    public func applying(to existing: Account?, now: Date = Date()) -> Account {
        if var account = existing {
            if !name.isEmpty { account.name = name }
            account.provider = provider
            account.billing = billing
            account.monthlyCost = monthlyCost
            account.currency = currency
            if let renewAt { account.renewAt = renewAt }
            account.resetKind = resetKind
            if let resetHours { account.resetHours = resetHours }
            if let resetAnchor { account.resetAnchor = resetAnchor }
            if let weeklyResetAnchor { account.weeklyResetAnchor = weeklyResetAnchor }
            if !note.isEmpty { account.note = note }
            return account
        }
        return Account(
            name: name.isEmpty ? "Antigravity (Gemini)" : name,
            provider: provider,
            billing: billing,
            monthlyCost: monthlyCost,
            currency: currency,
            renewAt: renewAt,
            resetKind: resetKind,
            resetHours: resetHours ?? 5,
            resetAnchor: resetAnchor,
            weeklyResetAnchor: weeklyResetAnchor,
            notifyReset: resetKind != .none || weeklyResetAnchor != nil,
            note: note.isEmpty ? "通过 AI 提示词导入" : note,
            createdAt: DateCodec.iso(now)
        )
    }
}

public enum AISubscriptionPromptParser {
    public static func parse(_ rawInput: String, now: Date = Date()) -> ParsedAISubscription? {
        let trimmed = rawInput.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return nil }

        // 1. Try extracting a JSON object first (supports ```json ... ``` fenced blocks too)
        if let jsonMap = extractJSONMap(from: trimmed), let parsed = build(from: jsonMap, now: now) {
            return parsed
        }

        // 2. Fall back to key: value line parsing (supports English & Chinese keys)
        var map: [String: String] = [:]
        for rawLine in trimmed.components(separatedBy: .newlines) {
            let line = rawLine
                .trimmingCharacters(in: .whitespacesAndNewlines)
                .replacingOccurrences(of: #"^[-*•]\s*"#, with: "", options: .regularExpression)
            guard !line.isEmpty,
                  !line.hasPrefix("```"),
                  line.uppercased() != "TOKENFIELD_SUBSCRIPTION" else { continue }
            guard let sepRange = line.range(of: #"[:：]"#, options: .regularExpression) else { continue }
            let rawKey = String(line[..<sepRange.lowerBound]).trimmingCharacters(in: .whitespacesAndNewlines)
            let rawVal = String(line[sepRange.upperBound...]).trimmingCharacters(in: .whitespacesAndNewlines)
            let key = normalizeKey(rawKey)
            if !key.isEmpty, !rawVal.isEmpty {
                map[key] = rawVal
            }
        }
        return build(from: map, now: now)
    }

    private static func extractJSONMap(from text: String) -> [String: String]? {
        guard let start = text.firstIndex(of: "{"),
              let end = text.lastIndex(of: "}"),
              start < end else { return nil }
        let slice = String(text[start...end])
        guard let data = slice.data(using: .utf8),
              let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else { return nil }
        var map: [String: String] = [:]
        for (k, v) in raw {
            let key = normalizeKey(k)
            if let s = v as? String { map[key] = s }
            else if let n = v as? NSNumber { map[key] = n.stringValue }
        }
        return map
    }

    private static func normalizeKey(_ raw: String) -> String {
        let lower = raw.lowercased()
            .replacingOccurrences(of: "`", with: "")
            .replacingOccurrences(of: "\"", with: "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        switch lower {
        case "service", "name", "服务", "服务名", "服务名称", "名称", "账号": return "service"
        case "provider", "服务商", "平台": return "provider"
        case "cost", "price", "monthly_cost", "amount", "费用", "月费", "价格", "金额", "花费": return "cost"
        case "currency", "币种", "货币": return "currency"
        case "billing", "计费", "计费方式", "付费方式": return "billing"
        case "reset_cycle", "reset_kind", "reset", "重置周期", "周期": return "reset_cycle"
        case "reset_hours", "hours", "重置小时", "小时间隔": return "reset_hours"
        case "renew_date", "renew_at", "renewal", "订阅日期", "续费日期", "下次续费", "扣款日期": return "renew_date"
        case "reset_anchor", "reset_time", "reset_at", "重置时间", "下次重置", "5h重置": return "reset_anchor"
        case "weekly_reset_anchor", "weekly_reset", "weekly_reset_at", "7d重置", "周重置", "周重置时间": return "weekly_reset_anchor"
        case "note", "notes", "备注", "说明": return "note"
        default: return lower
        }
    }

    private static func build(from map: [String: String], now: Date) -> ParsedAISubscription? {
        func clean(_ key: String) -> String? {
            guard let v = map[key]?.trimmingCharacters(in: .whitespacesAndNewlines), !v.isEmpty else { return nil }
            let lower = v.lowercased()
            if ["unknown", "n/a", "none", "未知", "无", "暂无", "yyyy-mm-dd"].contains(lower) { return nil }
            return v
        }

        let service = clean("service")
        let rawCostText = clean("cost")
        let rawRenew = clean("renew_date")
        let rawAnchor = clean("reset_anchor")
        let rawWeeklyAnchor = clean("weekly_reset_anchor")
        guard service != nil || rawCostText != nil || rawRenew != nil || rawAnchor != nil || rawWeeklyAnchor != nil else { return nil }

        let (parsedCost, inferredCurrencyFromCost) = parseAmountAndCurrency(rawCostText)
        let explicitCurrency = parseCurrency(clean("currency"))
        let currency = explicitCurrency ?? inferredCurrencyFromCost ?? .usd

        let name = service ?? "Antigravity (Gemini)"
        let provider = inferProvider(explicit: clean("provider"), serviceName: name)
        let billing = parseBilling(clean("billing"))
        let resetKind = parseResetKind(map["reset_cycle"])
        let resetHours = parseDouble(clean("reset_hours")).flatMap { $0 > 0 ? $0 : nil }
        let renewAt = normalizeDateString(rawRenew)
        let resetAnchor = normalizeDateString(rawAnchor)
        let weeklyResetAnchor = normalizeDateString(rawWeeklyAnchor)

        return ParsedAISubscription(
            name: String(name.prefix(120)),
            provider: provider,
            monthlyCost: max(0, parsedCost ?? 0),
            currency: currency,
            billing: billing,
            // Dates describe renewal/anchor metadata, not consent to track resets.
            // parseResetKind already defaults an omitted cycle to monthly.
            resetKind: resetKind,
            resetHours: resetHours,
            renewAt: renewAt,
            resetAnchor: resetAnchor,
            weeklyResetAnchor: weeklyResetAnchor,
            note: String((clean("note") ?? "").prefix(240))
        )
    }

    private static func parseAmountAndCurrency(_ raw: String?) -> (Double?, Currency?) {
        guard let raw else { return (nil, nil) }
        var detected: Currency?
        let upper = raw.uppercased()
        if upper.contains("JPY") || upper.contains("JP¥") || raw.contains("日元") || raw.contains("円") {
            detected = .jpy
        } else if upper.contains("USD") || raw.contains("$") || raw.contains("美元") {
            detected = .usd
        } else if upper.contains("CNY") || upper.contains("RMB") || raw.contains("¥") || raw.contains("￥") || raw.contains("人民币") || raw.contains("元") {
            detected = .cny
        }
        let cleaned = raw.replacingOccurrences(of: ",", with: "")
        guard let range = cleaned.range(of: #"[0-9]+(?:\.[0-9]+)?"#, options: .regularExpression),
              let value = Double(cleaned[range]), value.isFinite else {
            return (nil, detected)
        }
        return (value, detected)
    }

    private static func parseCurrency(_ raw: String?) -> Currency? {
        guard let raw else { return nil }
        let upper = raw.uppercased()
        if upper.contains("JPY") || upper.contains("JP¥") || raw.contains("日元") || raw.contains("円") { return .jpy }
        if upper.contains("USD") || raw.contains("$") || raw.contains("美元") { return .usd }
        if upper.contains("CNY") || upper.contains("RMB") || raw.contains("人民币") || raw.contains("¥") { return .cny }
        return nil
    }

    private static func parseBilling(_ raw: String?) -> Billing {
        guard let raw else { return .subscription }
        let lower = raw.lowercased()
        if lower.contains("payg") || raw.contains("按量") { return .payg }
        if lower.contains("balance") || raw.contains("余额") || raw.contains("充值") { return .balance }
        return .subscription
    }

    private static func parseResetKind(_ raw: String?) -> ResetKind {
        guard let raw else { return .monthly }
        let lower = raw.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
        if lower.contains("hour") || raw.contains("小时") { return .hours }
        if lower.contains("week") || raw.contains("周") { return .weekly }
        if lower.contains("month") || raw.contains("月") { return .monthly }
        if lower == "none" || raw.contains("不追踪") { return .none }
        return .monthly
    }

    private static func parseDouble(_ raw: String?) -> Double? {
        guard let raw else { return nil }
        guard let range = raw.range(of: #"[0-9]+(?:\.[0-9]+)?"#, options: .regularExpression),
              let val = Double(raw[range]), val.isFinite else { return nil }
        return val
    }

    private static func normalizeDateString(_ raw: String?) -> String? {
        guard let raw else { return nil }
        let normalized = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            .replacingOccurrences(of: "/", with: "-")
            .replacingOccurrences(of: " ", with: "T")
        if let _ = DateCodec.date(normalized) { return normalized }
        if let range = normalized.range(of: #"\d{4}-\d{2}-\d{2}"#, options: .regularExpression) {
            let day = String(normalized[range])
            if DateCodec.date(day) != nil { return day }
        }
        return nil
    }

    private static func inferProvider(explicit: String?, serviceName: String) -> String {
        let combined = ((explicit ?? "") + " " + serviceName).lowercased()
        if combined.contains("antigravity") || combined.contains("gemini") || combined.contains("google") { return "gemini" }
        if combined.contains("codex") || combined.contains("chatgpt") || combined.contains("openai") { return "chatgpt" }
        if combined.contains("claude") || combined.contains("anthropic") { return "claude" }
        if combined.contains("deepseek") { return "deepseek" }
        if combined.contains("kimi") || combined.contains("moonshot") { return "kimi" }
        if combined.contains("glm") || combined.contains("zhipu") { return "glm" }
        if combined.contains("qwen") { return "qwen" }
        if combined.contains("minimax") { return "minimax" }
        if let explicit, !explicit.isEmpty { return String(explicit.lowercased().prefix(32)) }
        return "custom"
    }
}
