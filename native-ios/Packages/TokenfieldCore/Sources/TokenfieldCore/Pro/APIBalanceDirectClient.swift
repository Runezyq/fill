import Foundation

/// Read-only direct API balance & spend providers supported in Fill 2.9.2+.
/// API keys are stored strictly in the local system Keychain and never sent to any third-party proxy.
public enum DirectBalanceProvider: String, CaseIterable, Codable, Identifiable, Sendable {
    case deepseek
    case openrouter
    case siliconflow
    case moonshot

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .deepseek: return "DeepSeek API"
        case .openrouter: return "OpenRouter"
        case .siliconflow: return "硅基流动 SiliconFlow"
        case .moonshot: return "Moonshot / Kimi"
        }
    }

    public var shortName: String {
        switch self {
        case .deepseek: return "DeepSeek"
        case .openrouter: return "OpenRouter"
        case .siliconflow: return "硅基流动"
        case .moonshot: return "Kimi API"
        }
    }

    public var defaultCurrency: Currency {
        switch self {
        case .openrouter: return .usd
        case .deepseek, .siliconflow, .moonshot: return .cny
        }
    }

    public var endpointURL: URL {
        switch self {
        case .deepseek: return URL(string: "https://api.deepseek.com/user/balance")!
        case .openrouter: return URL(string: "https://openrouter.ai/api/v1/credits")!
        case .siliconflow: return URL(string: "https://api.siliconflow.cn/v1/user/info")!
        case .moonshot: return URL(string: "https://api.moonshot.cn/v1/users/me/balance")!
        }
    }

    public var consoleURL: URL {
        switch self {
        case .deepseek: return URL(string: "https://platform.deepseek.com/api_keys")!
        case .openrouter: return URL(string: "https://openrouter.ai/settings/keys")!
        case .siliconflow: return URL(string: "https://cloud.siliconflow.cn/account/ak")!
        case .moonshot: return URL(string: "https://platform.moonshot.cn/console/api-keys")!
        }
    }

    public var keyHint: String {
        switch self {
        case .deepseek: return "sk-..."
        case .openrouter: return "sk-or-v1-..."
        case .siliconflow: return "sk-..."
        case .moonshot: return "sk-..."
        }
    }

    public func validatesKey(_ raw: String) -> Bool {
        let key = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard key.count >= 8, key.utf8.count <= 512 else { return false }
        return key.range(of: #"^[a-zA-Z0-9._:-]+$"#, options: .regularExpression) != nil
    }
}

public struct DirectAPIBalanceReading: Codable, Equatable, Identifiable, Sendable {
    public var id: String { provider.rawValue }
    public var provider: DirectBalanceProvider
    public var balanceAmount: Double
    public var currency: Currency
    public var monthlyUsageAmount: Double?
    public var creditLimitAmount: Double?
    public var isAvailable: Bool
    public var checkedAt: Date

    public init(
        provider: DirectBalanceProvider,
        balanceAmount: Double,
        currency: Currency,
        monthlyUsageAmount: Double? = nil,
        creditLimitAmount: Double? = nil,
        isAvailable: Bool = true,
        checkedAt: Date = Date()
    ) {
        self.provider = provider
        self.balanceAmount = balanceAmount.isFinite ? balanceAmount : 0
        self.currency = currency
        self.monthlyUsageAmount = monthlyUsageAmount.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        self.creditLimitAmount = creditLimitAmount.flatMap { $0.isFinite && $0 >= 0 ? $0 : nil }
        self.isAvailable = isAvailable
        self.checkedAt = checkedAt
    }

    public func balanceInCNY(settings: AppSettings) -> Double {
        Finance.cny(balanceAmount, currency: currency, rate: settings.usdRate, jpyRate: settings.jpyRate)
    }

    public func monthlyUsageInCNY(settings: AppSettings) -> Double? {
        guard let monthlyUsageAmount else { return nil }
        return Finance.cny(monthlyUsageAmount, currency: currency, rate: settings.usdRate, jpyRate: settings.jpyRate)
    }
}

public enum DirectAPIBalanceError: Error, LocalizedError, Equatable, Sendable {
    case invalidKey
    case unauthorized
    case unavailable(Int?)
    case invalidResponse
    case keychain

    public var errorDescription: String? {
        switch self {
        case .invalidKey: return "API Key 格式无效，请检查是否包含多余空格。"
        case .unauthorized: return "API Key 鉴权失败（401/403），请检查密钥是否有效或具备余额查询权限。"
        case .unavailable(let code):
            if let code { return "服务商接口返回 HTTP \(code)，请稍后重试。" }
            return "网络暂不可用，请检查网络连接后重试。"
        case .invalidResponse: return "返回格式异常，无法解析余额字段。"
        case .keychain: return "无法访问系统钥匙串。"
        }
    }
}

/// Pure deterministic parser for read-only balance JSON payloads across supported API platforms.
public enum APIBalanceResponseParser {
    public static func parse(
        provider: DirectBalanceProvider,
        data: Data,
        now: Date = Date()
    ) throws -> DirectAPIBalanceReading {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw DirectAPIBalanceError.invalidResponse
        }

        switch provider {
        case .deepseek:
            return try parseDeepSeek(root: root, now: now)
        case .openrouter:
            return try parseOpenRouter(root: root, now: now)
        case .siliconflow:
            return try parseSiliconFlow(root: root, now: now)
        case .moonshot:
            return try parseMoonshot(root: root, now: now)
        }
    }

    private static func parseDeepSeek(root: [String: Any], now: Date) throws -> DirectAPIBalanceReading {
        guard let infos = root["balance_infos"] as? [[String: Any]], !infos.isEmpty else {
            throw DirectAPIBalanceError.invalidResponse
        }
        let isAvailable = (root["is_available"] as? Bool) ?? true
        // Prefer CNY entry when present; otherwise pick first valid currency
        let selected = infos.first { (($0["currency"] as? String)?.uppercased() == "CNY") } ?? infos[0]
        let rawCurrency = (selected["currency"] as? String)?.uppercased() ?? "CNY"
        let currency = Currency(rawValue: rawCurrency) ?? .cny
        guard let total = extractNumber(selected["total_balance"]) else {
            throw DirectAPIBalanceError.invalidResponse
        }
        return DirectAPIBalanceReading(
            provider: .deepseek,
            balanceAmount: max(0, total),
            currency: currency,
            monthlyUsageAmount: nil,
            creditLimitAmount: nil,
            isAvailable: isAvailable,
            checkedAt: now
        )
    }

    private static func parseOpenRouter(root: [String: Any], now: Date) throws -> DirectAPIBalanceReading {
        let box = (root["data"] as? [String: Any]) ?? root
        if let totalCredits = extractNumber(box["total_credits"]) {
            let totalUsage = max(0, extractNumber(box["total_usage"]) ?? 0)
            let remaining = max(0, totalCredits - totalUsage)
            return DirectAPIBalanceReading(
                provider: .openrouter,
                balanceAmount: remaining,
                currency: .usd,
                monthlyUsageAmount: extractNumber(box["usage_monthly"]) ?? totalUsage,
                creditLimitAmount: totalCredits,
                isAvailable: remaining > 0 || totalCredits == 0,
                checkedAt: now
            )
        }
        if let limitRemaining = extractNumber(box["limit_remaining"]) {
            let usageMonthly = extractNumber(box["usage_monthly"]) ?? extractNumber(box["usage"])
            return DirectAPIBalanceReading(
                provider: .openrouter,
                balanceAmount: max(0, limitRemaining),
                currency: .usd,
                monthlyUsageAmount: usageMonthly,
                creditLimitAmount: extractNumber(box["limit"]),
                isAvailable: limitRemaining > 0,
                checkedAt: now
            )
        }
        throw DirectAPIBalanceError.invalidResponse
    }

    private static func parseSiliconFlow(root: [String: Any], now: Date) throws -> DirectAPIBalanceReading {
        let box = (root["data"] as? [String: Any]) ?? root
        guard let balance = extractNumber(box["totalBalance"])
                ?? extractNumber(box["balance"])
                ?? extractNumber(box["chargeBalance"]) else {
            throw DirectAPIBalanceError.invalidResponse
        }
        let statusStr = (box["status"] as? String)?.lowercased() ?? "normal"
        return DirectAPIBalanceReading(
            provider: .siliconflow,
            balanceAmount: max(0, balance),
            currency: .cny,
            monthlyUsageAmount: nil,
            creditLimitAmount: nil,
            isAvailable: statusStr != "disabled" && balance > 0,
            checkedAt: now
        )
    }

    private static func parseMoonshot(root: [String: Any], now: Date) throws -> DirectAPIBalanceReading {
        let box = (root["data"] as? [String: Any]) ?? root
        guard let available = extractNumber(box["available_balance"])
                ?? extractNumber(box["cash_balance"]) else {
            throw DirectAPIBalanceError.invalidResponse
        }
        return DirectAPIBalanceReading(
            provider: .moonshot,
            balanceAmount: max(0, available),
            currency: .cny,
            monthlyUsageAmount: nil,
            creditLimitAmount: nil,
            isAvailable: available > 0,
            checkedAt: now
        )
    }

    private static func extractNumber(_ value: Any?) -> Double? {
        if let d = value as? Double, d.isFinite { return d }
        if let i = value as? Int { return Double(i) }
        if let n = value as? NSNumber {
            let d = n.doubleValue
            return d.isFinite ? d : nil
        }
        if let s = value as? String {
            let cleaned = s.trimmingCharacters(in: .whitespacesAndNewlines)
            if let d = Double(cleaned), d.isFinite { return d }
        }
        return nil
    }
}

public struct APIBudgetAlertItem: Equatable, Identifiable, Sendable {
    public var id: String
    public var title: String
    public var body: String

    public init(id: String, title: String, body: String) {
        self.id = id
        self.title = title
        self.body = body
    }
}

/// Evaluates low API direct balances and monthly budget overrun alerts with cooldown deduplication.
public enum APIBudgetAlertEvaluator {
    public static func evaluate(
        snapshot: APIBudgetSnapshot,
        directBalances: [DirectAPIBalanceReading],
        lowBalanceThresholdCNY: Double,
        settings: AppSettings,
        lastAlertedAt: inout [String: Date],
        cooldownSeconds: TimeInterval = 12 * 3600,
        now: Date = Date()
    ) -> [APIBudgetAlertItem] {
        var alerts: [APIBudgetAlertItem] = []

        func canAlert(_ key: String) -> Bool {
            if let last = lastAlertedAt[key], now.timeIntervalSince(last) < cooldownSeconds {
                return false
            }
            return true
        }

        // 1. Direct API balance below threshold
        let safeThreshold = max(0, lowBalanceThresholdCNY.isFinite ? lowBalanceThresholdCNY : 20)
        if safeThreshold > 0 {
            for reading in directBalances {
                let cny = reading.balanceInCNY(settings: settings)
                let key = "low-balance:\(reading.provider.rawValue)"
                if cny <= safeThreshold, canAlert(key) {
                    let formatted = Finance.formatMoney(reading.balanceAmount, currency: reading.currency)
                    alerts.append(APIBudgetAlertItem(
                        id: key,
                        title: "\(reading.provider.shortName) 余额不足预警",
                        body: "当前可用余额仅剩 \(formatted)（约 ¥\(String(format: "%.2f", cny))），已低于设定的 ¥\(Int(safeThreshold.rounded())) 警戒线。"
                    ))
                    lastAlertedAt[key] = now
                }
            }
        }

        // 2. Monthly soft budget exceeded
        let capKey = "budget-exceeded"
        if snapshot.status == .exceeded, canAlert(capKey) {
            alerts.append(APIBudgetAlertItem(
                id: capKey,
                title: "API 月度软预算已超红线",
                body: "本月累计按量花费约 ¥\(String(format: "%.2f", snapshot.monthSpendCNY))，已超出设定的 ¥\(Int(snapshot.monthlyLimitCNY.rounded())) 软预算红线。"
            ))
            lastAlertedAt[capKey] = now
        }

        return alerts
    }
}
