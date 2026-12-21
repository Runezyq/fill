import Foundation

public struct SpendSlice: Codable, Equatable, Sendable, Identifiable {
    public var account: Account
    public var cny: Double
    public var color: String
    public var id: Int { account.id }
    public init(account: Account, cny: Double, color: String) { self.account = account; self.cny = cny; self.color = color }
}
public enum Finance {
    public static func cny(_ amount: Double, currency: Currency, rate: Double, jpyRate: Double = AppSettings.defaultJPYRate) -> Double {
        switch currency {
        case .cny: return amount
        case .usd: return amount * rate
        case .jpy: return amount * jpyRate
        }
    }

    public static func fromCNY(_ cnyAmount: Double, to target: Currency, settings: AppSettings) -> Double {
        switch target {
        case .cny: return cnyAmount
        case .usd: return settings.usdRate > 0 ? cnyAmount / settings.usdRate : cnyAmount
        case .jpy: return settings.jpyRate > 0 ? cnyAmount / settings.jpyRate : cnyAmount
        }
    }

    public static func convert(_ amount: Double, from source: Currency, to target: Currency, settings: AppSettings) -> Double {
        if source == target { return amount }
        let inCNY = cny(amount, currency: source, rate: settings.usdRate, jpyRate: settings.jpyRate)
        return fromCNY(inCNY, to: target, settings: settings)
    }

    public static func formatMoney(_ amount: Double, currency: Currency) -> String {
        formatMoney(amount, displayCurrency: DisplayCurrency(currency: currency), grouped: false)
    }

    public struct MoneyConversionResult: Equatable, Sendable {
        public let amount: Double
        public let currency: DisplayCurrency
        public let isFallbackUSD: Bool

        public init(amount: Double, currency: DisplayCurrency, isFallbackUSD: Bool = false) {
            self.amount = amount
            self.currency = currency
            self.isFallbackUSD = isFallbackUSD
        }
    }

    /// Resolves `1 USD = rate <CODE>` with priority: USD(1) -> user custom manual rate -> Frankfurter ECB table -> legacy usdRate/jpyRate.
    public static func ratePerUSD(for code: String, settings: AppSettings) -> Double? {
        let normalized = DisplayCurrency.normalizedCode(code)
        guard !normalized.isEmpty else { return nil }
        if normalized == "USD" { return 1.0 }
        if let manual = settings.customCurrencyRatesPerUSD[normalized], manual.isFinite, manual > 0 {
            return manual
        }
        if let cached = settings.exchangeRatesPerUSD[normalized], cached.isFinite, cached > 0 {
            return cached
        }
        if normalized == "CNY", settings.usdRate.isFinite, settings.usdRate > 0 {
            return settings.usdRate
        }
        if normalized == "JPY", settings.usdRate.isFinite, settings.usdRate > 0, settings.jpyRate.isFinite, settings.jpyRate > 0 {
            return settings.usdRate / settings.jpyRate
        }
        return nil
    }

    public static func hasRate(for code: String, settings: AppSettings) -> Bool {
        ratePerUSD(for: code, settings: settings) != nil
    }

    /// Converts an amount in any currency code to USD. Returns nil if the source currency has no known rate.
    public static func toUSD(_ amount: Double, fromCode: String, settings: AppSettings) -> Double? {
        guard amount.isFinite else { return nil }
        guard let fromRate = ratePerUSD(for: fromCode, settings: settings), fromRate > 0 else { return nil }
        return amount / fromRate
    }

    /// Converts USD to any `DisplayCurrency`. Falls back to USD (never 0) when the target rate is unavailable.
    public static func convertFromUSD(_ usdAmount: Double, to target: DisplayCurrency, settings: AppSettings) -> MoneyConversionResult {
        let safeUSD = usdAmount.isFinite ? usdAmount : 0
        if target.code == "USD" {
            return MoneyConversionResult(amount: safeUSD, currency: target, isFallbackUSD: false)
        }
        if let targetRate = ratePerUSD(for: target.code, settings: settings), targetRate > 0 {
            return MoneyConversionResult(amount: safeUSD * targetRate, currency: target, isFallbackUSD: false)
        }
        return MoneyConversionResult(amount: safeUSD, currency: .usd, isFallbackUSD: true)
    }

    /// Converts CNY to any `DisplayCurrency`. Falls back to USD when target rate is unavailable.
    public static func convertFromCNY(_ cnyAmount: Double, to target: DisplayCurrency, settings: AppSettings) -> MoneyConversionResult {
        let safeCNY = cnyAmount.isFinite ? cnyAmount : 0
        if target.code == "CNY" {
            return MoneyConversionResult(amount: safeCNY, currency: target, isFallbackUSD: false)
        }
        let usdRate = settings.usdRate.isFinite && settings.usdRate > 0 ? settings.usdRate : 7.1
        return convertFromUSD(safeCNY / usdRate, to: target, settings: settings)
    }

    /// Converts from a legacy ledger `Currency` to any `DisplayCurrency`.
    public static func convertToDisplay(_ amount: Double, from source: Currency, to target: DisplayCurrency, settings: AppSettings) -> MoneyConversionResult {
        let inCNY = cny(amount, currency: source, rate: settings.usdRate, jpyRate: settings.jpyRate)
        return convertFromCNY(inCNY, to: target, settings: settings)
    }

    /// Unified money formatter respecting currency fraction digits (e.g. 0 decimals for JPY/KRW, 2 decimals for CNY/USD/EUR).
    public static func formatMoney(_ amount: Double, displayCurrency: DisplayCurrency, grouped: Bool = false) -> String {
        let safe = amount.isFinite ? amount : 0
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = grouped
        formatter.groupingSeparator = ","
        formatter.groupingSize = 3
        formatter.locale = Locale(identifier: "en_US_POSIX")
        if displayCurrency.zeroFractionDigits {
            formatter.minimumFractionDigits = 0
            formatter.maximumFractionDigits = 0
            let num = formatter.string(from: NSNumber(value: safe.rounded())) ?? "\(Int(safe.rounded()))"
            return "\(displayCurrency.resolvedSymbol)\(num)"
        } else {
            formatter.minimumFractionDigits = 2
            formatter.maximumFractionDigits = 2
            let num = formatter.string(from: NSNumber(value: safe)) ?? String(format: "%.2f", safe)
            return "\(displayCurrency.resolvedSymbol)\(num)"
        }
    }

    public static func monthlySpend(accounts: [Account], settings: AppSettings, catalog: Catalog = .bundled) -> [SpendSlice] {
        accounts.map {
            SpendSlice(account: $0, cny: cny($0.monthlyCost, currency: $0.currency, rate: settings.usdRate, jpyRate: settings.jpyRate), color: catalog.provider($0.provider).color)
        }.sorted { $0.cny == $1.cny ? $0.id < $1.id : $0.cny > $1.cny }
    }
}
