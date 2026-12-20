import Foundation

/// User-facing display currency decoupled from the ledger's legacy `Currency` enum.
/// Built-in primary options are CNY and USD; any ISO 4217 code (or custom code/symbol) is supported.
public struct DisplayCurrency: Codable, Hashable, Equatable, Sendable, Identifiable {
    public let code: String
    public let symbol: String?

    public var id: String { code }

    public static let cny = DisplayCurrency(code: "CNY", symbol: "¥")
    public static let usd = DisplayCurrency(code: "USD", symbol: "$")
    public static let jpy = DisplayCurrency(code: "JPY", symbol: "JP¥")

    /// Curated popular currencies for the custom currency picker.
    public static let presetCatalog: [DisplayCurrency] = [
        DisplayCurrency(code: "EUR", symbol: "€"),
        DisplayCurrency(code: "GBP", symbol: "£"),
        DisplayCurrency(code: "HKD", symbol: "HK$"),
        DisplayCurrency(code: "TWD", symbol: "NT$"),
        DisplayCurrency(code: "JPY", symbol: "JP¥"),
        DisplayCurrency(code: "KRW", symbol: "₩"),
        DisplayCurrency(code: "SGD", symbol: "S$"),
        DisplayCurrency(code: "CAD", symbol: "CA$"),
        DisplayCurrency(code: "AUD", symbol: "A$"),
        DisplayCurrency(code: "CHF", symbol: "CHF "),
        DisplayCurrency(code: "THB", symbol: "฿"),
        DisplayCurrency(code: "MYR", symbol: "RM"),
        DisplayCurrency(code: "INR", symbol: "₹"),
        DisplayCurrency(code: "NZD", symbol: "NZ$"),
        DisplayCurrency(code: "BRL", symbol: "R$"),
        DisplayCurrency(code: "MXN", symbol: "MX$")
    ]

    /// Currency codes natively published by ECB / Frankfurter (`/v1/latest?base=USD`).
    public static let frankfurterSupportedCodes: Set<String> = [
        "AUD", "BGN", "BRL", "CAD", "CHF", "CNY", "CZK", "DKK", "EUR", "GBP",
        "HKD", "HUF", "IDR", "ILS", "INR", "ISK", "JPY", "KRW", "MXN", "MYR",
        "NOK", "NZD", "PHP", "PLN", "RON", "SEK", "SGD", "THB", "TRY", "USD", "ZAR"
    ]

    public init(code: String, symbol: String? = nil) {
        let cleaned = Self.normalizedCode(code)
        self.code = cleaned.isEmpty ? "USD" : cleaned
        let trimmedSymbol = symbol?.trimmingCharacters(in: .whitespacesAndNewlines)
        self.symbol = (trimmedSymbol?.isEmpty == false) ? String(trimmedSymbol!.prefix(6)) : nil
    }

    public init(currency: Currency) {
        switch currency {
        case .cny: self = .cny
        case .usd: self = .usd
        case .jpy: self = .jpy
        }
    }

    public static func normalizedCode(_ raw: String) -> String {
        let filtered = raw.uppercased().filter { $0.isASCII && $0.isLetter }
        return String(filtered.prefix(6))
    }

    public var legacyCurrency: Currency? {
        Currency(rawValue: code)
    }

    public var isPrimaryBuiltIn: Bool {
        code == "CNY" || code == "USD"
    }

    public var isFrankfurterSupported: Bool {
        Self.frankfurterSupportedCodes.contains(code)
    }

    public var zeroFractionDigits: Bool {
        switch code {
        case "JPY", "KRW", "ISK", "HUF", "IDR", "VND", "CLP":
            return true
        default:
            return false
        }
    }

    public var resolvedSymbol: String {
        if let symbol, !symbol.isEmpty {
            return symbol
        }
        return Self.defaultSymbol(for: code)
    }

    public static func defaultSymbol(for code: String) -> String {
        switch code.uppercased() {
        case "CNY": return "¥"
        case "USD": return "$"
        case "EUR": return "€"
        case "GBP": return "£"
        case "JPY": return "JP¥"
        case "HKD": return "HK$"
        case "TWD": return "NT$"
        case "KRW": return "₩"
        case "SGD": return "S$"
        case "CAD": return "CA$"
        case "AUD": return "A$"
        case "NZD": return "NZ$"
        case "CHF": return "CHF "
        case "THB": return "฿"
        case "MYR": return "RM"
        case "INR": return "₹"
        case "BRL": return "R$"
        case "MXN": return "MX$"
        case "PHP": return "₱"
        case "TRY": return "₺"
        case "PLN": return "zł"
        case "SEK", "NOK", "DKK": return "kr "
        default: return "\(code.uppercased()) "
        }
    }

    public var localizedName: String {
        switch code {
        case "CNY": return "人民币"
        case "USD": return "美元"
        case "EUR": return "欧元"
        case "GBP": return "英镑"
        case "HKD": return "港币"
        case "TWD": return "新台币"
        case "JPY": return "日元"
        case "KRW": return "韩元"
        case "SGD": return "新加坡元"
        case "CAD": return "加元"
        case "AUD": return "澳元"
        case "NZD": return "新西兰元"
        case "CHF": return "瑞士法郎"
        case "THB": return "泰铢"
        case "MYR": return "马来西亚林吉特"
        case "INR": return "印度卢比"
        case "BRL": return "巴西雷亚尔"
        case "MXN": return "墨西哥比索"
        default: return code
        }
    }

    public var displayName: String {
        let name = localizedName
        return name == code ? code : "\(name) \(code)"
    }

    public var shortLabel: String {
        let sym = resolvedSymbol.trimmingCharacters(in: .whitespaces)
        switch code {
        case "CNY": return "人民币 ¥"
        case "USD": return "美元 $"
        default:
            if sym.uppercased() == code { return code }
            return "\(code) \(sym)"
        }
    }
}
