import Foundation

/// A billing scope is a client-side route. Upstream identities and rate-limit headers
/// can rotate per request on a shared proxy and must never create accounts.
public struct CodexBillingRoute: Equatable, Sendable {
    public enum Scope: String, Codable, Sendable {
        /// Logs share one provider ID even if the upstream credentials change.
        case provider
        /// The account helper assigned a dedicated provider ID to this account.
        case managedAccount
    }

    public let id: String
    public let provider: String
    public let name: String
    public let scope: Scope

    public init?(id: String, provider: String, name: String) {
        self.init(id: id, provider: provider, name: name, scope: .provider)
    }

    public init?(id: String, provider: String, name: String, scope: Scope) {
        guard Self.validID(id), Self.validID(provider) else { return nil }
        self.id = id
        self.provider = provider
        self.name = String(name.filter { !$0.isNewline && !$0.isASCIIControl }.prefix(60))
        self.scope = scope
    }

    public static func validID(_ value: String) -> Bool {
        (1...96).contains(value.utf8.count) && value.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || [45, 95, 46].contains($0)
        } && value != "." && value != ".." && !value.lowercased().hasPrefix("sk-")
    }

    public enum Mode: String, Codable, CaseIterable, Sendable {
        case automatic, api, subscription
    }

    public static func resolve(mode: Mode, helper: Self?, subscription: Bool, sessions: [CodexSessionSnapshot]) -> Self? {
        if mode == .subscription { return nil }
        if let helper { return helper }
        if mode == .automatic && subscription { return nil }
        // The built-in provider is also used by ChatGPT. An explicit override
        // enables official API accounting without opening auth.json in the app.
        let latest = sessions.filter { $0.modelProvider != nil }.max {
            ($0.lastActivityAt ?? $0.startedAt ?? .distantPast) < ($1.lastActivityAt ?? $1.startedAt ?? .distantPast)
        }
        let provider = latest?.modelProvider ?? "openai"
        if mode == .automatic && provider.lowercased() == "openai" { return nil }
        return Self(id: provider, provider: provider, name: provider == "openai" ? "OpenAI API" : provider)
    }
}

private extension Character {
    var isASCIIControl: Bool { asciiValue.map { $0 < 32 || $0 == 127 } ?? false }
}

public struct CodexBillingPolicy: Codable, Equatable, Sendable {
    public var currency = "USD"
    public var threshold: Double?
    public var rates: AgentModelPricing?
    public var manualDay: String?
    public var manualAmount: Double?
    public init() {}
}

/// Absolute, same-day total, never an increment. A repeated import is idempotent.
public struct CodexAgentBill: Codable, Equatable, Sendable {
    public let version: Int
    public let route: String
    public let day: String
    public let amount: Double
    public let currency: String

    public static func read(from root: URL, route: String, day: String) -> Self? {
        guard CodexBillingRoute.validID(route),
              (try? root.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) == false,
              let data = try? AgentBridgeReader.readReport(at: root.appendingPathComponent(route + ".json"), maximum: 4096),
              let payload = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              Set(payload.keys) == ["version", "route", "day", "amount", "currency"],
              let value = try? JSONDecoder().decode(Self.self, from: data), value.version == 1,
              value.route == route, value.day == day, ["USD", "CNY"].contains(value.currency),
              validAmount(value.amount) else { return nil }
        return value
    }

    public static func validAmount(_ amount: Double) -> Bool {
        amount.isFinite && (0...100_000_000).contains(amount)
    }
}

public struct CodexAPISpend: Equatable, Sendable {
    public enum Source: String, Sendable { case manual = "手填", agent = "Agent 上报", estimate = "估算", unavailable = "待补录" }
    public let route: CodexBillingRoute
    public let day: String
    public let tokens: Int64?
    public let partial: Bool
    public let amount: Double?
    public let currency: String
    public let source: Source
    public let threshold: Double?

    public var tokenLabel: String {
        guard let tokens else { return "待上报" }
        return (partial ? "≥ " : "") + AntigravityQuotaBridgeSnapshot.formatTokens(tokens)
    }
    public static func money(_ amount: Double, currency: String) -> String {
        let sign = currency == "CNY" ? "¥" : "$"
        if amount > 0 && amount < 0.0001 { return "<" + sign + "0.0001" }
        return sign + amount.formatted(.number.precision(.fractionLength(2...4)))
    }
    public var amountLabel: String {
        guard let amount else { return "待补录" }
        return (source == .estimate ? (partial ? "≥ " : "≈ ") : "") + Self.money(amount, currency: currency)
    }

    public static func project(route: CodexBillingRoute, sessions: [CodexSessionSnapshot],
                               policy: CodexBillingPolicy, agent: CodexAgentBill?, settings: AppSettings,
                               now: Date, calendar: Calendar = .current) -> Self {
        project(route: route, sessions: sessions, policy: policy, agent: agent, settings: settings,
                now: now, calendar: calendar, isUsageScanLimited: false)
    }

    public static func project(route: CodexBillingRoute, sessions: [CodexSessionSnapshot],
                               policy: CodexBillingPolicy, agent: CodexAgentBill?, settings: AppSettings,
                               now: Date, calendar: Calendar = .current, isUsageScanLimited: Bool) -> Self {
        let cal = DateCodec.gregorianCalendar(calendar)
        let day = DateCodec.day(now, calendar: cal)
        let usesSharedOpenAIIdentifier = route.provider.lowercased() == "openai"
        var partial = isUsageScanLimited
        var rows: [CodexDailyUsage] = []
        for session in sessions where session.modelProvider == route.provider {
            let observedToday = session.dailyUsage.filter { cal.isDate($0.day, inSameDayAs: now) }
            let missingToday = session.isDailyUsagePartial
                && (session.lastActivityAt ?? session.startedAt).map { cal.isDate($0, inSameDayAs: now) } == true

            if session.hasAmbiguousUsageProvider {
                partial = partial || missingToday || !observedToday.isEmpty
                continue
            }
            if usesSharedOpenAIIdentifier {
                guard let subscription = session.hasSubscriptionIdentity else {
                    partial = partial || missingToday || !observedToday.isEmpty
                    continue
                }
                if subscription { continue }
            }
            partial = partial || missingToday || observedToday.contains(where: \.isPartial)
            rows.append(contentsOf: observedToday.filter { $0.total > 0 })
        }
        var total: Int64 = 0
        for row in rows {
            let (sum, overflow) = total.addingReportingOverflow(row.total)
            total = overflow ? Int64.max : sum
            partial = partial || overflow
        }
        func result(_ amount: Double?, _ source: Source) -> Self {
            Self(route: route, day: day, tokens: rows.isEmpty ? nil : total, partial: partial,
                 amount: amount, currency: policy.currency, source: source, threshold: policy.threshold)
        }
        if policy.manualDay == day, let amount = policy.manualAmount, CodexAgentBill.validAmount(amount) {
            return result(amount, .manual)
        }
        let rate = Finance.ratePerUSD(for: policy.currency, settings: settings)
        if let agent, agent.route == route.id, agent.day == day, CodexAgentBill.validAmount(agent.amount) {
            if agent.currency == policy.currency { return result(agent.amount, .agent) }
            if let rate, let usd = Finance.toUSD(agent.amount, fromCode: agent.currency, settings: settings) {
                let amount = usd * rate
                if amount.isFinite, rate > 0 { return result(amount, .agent) }
            }
        }
        guard !rows.isEmpty, let rate, rate.isFinite, rate > 0 else { return result(nil, .unavailable) }
        var cost = 0.0
        for row in rows {
            let price = policy.rates ?? CodexUsagePricing.rate(for: row.model, in: CodexUsagePricing.bundledRates)
            guard let usd = CodexUsagePricing.costUSD(row, day: day, pricing: price, settings: settings) else {
                return result(nil, .unavailable)
            }
            cost += usd * rate
        }
        return cost.isFinite ? result(cost, .estimate) : result(nil, .unavailable)
    }
}

enum CodexUsagePricing {
    static let bundledRates = modelRates(catalog: .bundled)

    static func modelRates(catalog: Catalog) -> [String: AgentModelPricing] {
        var rates: [String: AgentModelPricing] = [:]
        var ambiguous: Set<String> = []
        for preset in BuiltInAgentModelCatalog.allPresets(catalog: catalog) {
            // The broader agent matcher groups similar models, including variants with different prices.
            for name in [preset.id, preset.displayName] {
                let key = modelKey(name)
                if let rate = rates[key], rate != preset.pricing { ambiguous.insert(key) }
                rates[key] = preset.pricing
            }
        }
        return rates.filter { !ambiguous.contains($0.key) }
    }

    static func rate(for model: String?, in rates: [String: AgentModelPricing]) -> AgentModelPricing? {
        guard let model, !modelKey(model).isEmpty else { return nil }
        return rates[modelKey(model)]
    }

    static func costUSD(_ item: CodexDailyUsage, day: String, pricing: AgentModelPricing?, settings: AppSettings) -> Double? {
        let (measured, overflow) = item.input.addingReportingOverflow(item.output)
        guard let pricing, item.hasCompleteBreakdown, item.total > 0, item.input >= 0, item.output >= 0,
              item.cachedInput >= 0, item.cachedInput <= item.input, !overflow, measured == item.total,
              let usd = AgentCostResolver.tokenCostUSD(
                usage: .init(date: day, totalTokens: item.total, requests: nil, inputTokens: item.input,
                             cachedTokens: item.cachedInput, outputTokens: item.output),
                pricing: pricing, settings: settings
              ), usd.isFinite else { return nil }
        return usd
    }

    private static func modelKey(_ name: String) -> String {
        name.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
    }
}

/// Persistent in-app notices. Acknowledgement belongs to one source, boundary and threshold.
/// A shared pool describes the account's consumption, never an individual family member's share.
public struct SharedUsageNotice: Identifiable, Equatable, Sendable {
    public let id: String
    public let text: String
    public let shortText: String

    public static func evaluate(spend: CodexAPISpend?, antigravity: AntigravityLiveQuota?,
                                weeklyThreshold: Int?, scope: String = "local", now: Date) -> [Self] {
        var result: [Self] = []
        if let spend, let limit = spend.threshold, limit.isFinite, limit > 0,
           let amount = spend.amount, amount >= limit {
            let budget = CodexAPISpend.money(limit, currency: spend.currency)
            result.append(Self(id: "api/\(spend.route.id)/\(spend.day)/\(spend.currency)/\(limit)",
                               text: "Codex · \(spend.route.name) 今日\(spend.source.rawValue) \(spend.amountLabel)，已达到 \(budget) 提醒线。",
                               shortText: "API \(spend.amountLabel)"))
        }
        guard let limit = weeklyThreshold, (1...100).contains(limit) else { return result }
        for pool in antigravity?.pools ?? [] {
            guard let week = pool.readings.weekly?.fresh(at: now, maximumAge: 12 * 3_600),
                  let reset = week.resetsAt, reset > now, reset.timeIntervalSince(now) <= 8 * 86_400 else { continue }
            let used = 100 - week.remaining
            guard used >= Double(limit) else { continue }
            let percent = used.formatted(.number.precision(.fractionLength(0...1))) + "%"
            result.append(Self(id: "agy/\(scope)/\(pool.id)/\(Int(reset.timeIntervalSince1970))/\(limit)",
                               text: "Antigravity · \(pool.title) 共享周额度已用 \(percent)，已达到 \(limit)% 提醒线，请留意用量。",
                               shortText: "\(pool.title) 周 \(percent)"))
        }
        return result
    }
}
