import Foundation

public struct USDExchangeRateQuote: Codable, Equatable, Sendable {
    public let date: String
    public let rate: Double
    public static let source = "ECB · Frankfurter"

    public static func decode(_ data: Data, now: Date) throws -> Self {
        struct Response: Decodable { let date: String; let base: String; let quote: String; let rate: Double }
        let response = try JSONDecoder().decode(Response.self, from: data)
        let value = Self(date: response.date, rate: response.rate)
        guard response.base == "USD", response.quote == "CNY", value.isValid(at: now) else {
            throw CocoaError(.coderReadCorrupt)
        }
        return value
    }

    public func isValid(at now: Date) -> Bool {
        guard rate.isFinite, rate > 0 else { return false }
        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = TimeZone(secondsFromGMT: 0)
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        guard let day = formatter.date(from: date), formatter.string(from: day) == date else { return false }
        return day <= now && now.timeIntervalSince(day) <= 14 * 86400
    }
}

/// Multi-currency reference quote providing both USD→CNY and JPY→CNY rates from ECB / Frankfurter.
public struct MultiCurrencyExchangeRateQuote: Codable, Equatable, Sendable {
    public let date: String
    public let usdToCNY: Double
    public let jpyToCNY: Double
    public static let source = "ECB · Frankfurter"

    public init(date: String, usdToCNY: Double, jpyToCNY: Double) {
        self.date = date
        self.usdToCNY = usdToCNY
        self.jpyToCNY = jpyToCNY
    }

    /// Decodes Frankfurter `/v1/latest?base=USD&symbols=CNY,JPY` response.
    public static func decode(_ data: Data, now: Date) throws -> Self {
        struct LatestResponse: Decodable {
            let date: String
            let base: String
            let rates: [String: Double]
        }
        let response = try JSONDecoder().decode(LatestResponse.self, from: data)
        guard response.base == "USD",
              let cny = response.rates["CNY"],
              let jpy = response.rates["JPY"],
              cny.isFinite, cny > 0, jpy.isFinite, jpy > 0 else {
            throw CocoaError(.coderReadCorrupt)
        }
        let value = Self(date: response.date, usdToCNY: cny, jpyToCNY: cny / jpy)
        guard value.isValid(at: now) else { throw CocoaError(.coderReadCorrupt) }
        return value
    }

    public func isValid(at now: Date) -> Bool {
        guard usdToCNY.isFinite, usdToCNY > 0, jpyToCNY.isFinite, jpyToCNY > 0 else { return false }
        return USDExchangeRateQuote(date: date, rate: usdToCNY).isValid(at: now)
    }

    public var usdQuote: USDExchangeRateQuote {
        USDExchangeRateQuote(date: date, rate: usdToCNY)
    }
}

/// Full ECB / Frankfurter USD-based exchange rate table (`/v1/latest?base=USD`).
public struct ExchangeRateTable: Codable, Equatable, Sendable {
    public let date: String
    public let base: String
    public let rates: [String: Double]
    public static let source = "ECB · Frankfurter"

    public init(date: String, base: String = "USD", rates: [String: Double]) {
        self.date = date
        self.base = base.uppercased()
        var clean: [String: Double] = ["USD": 1.0]
        for (key, value) in rates {
            let code = DisplayCurrency.normalizedCode(key)
            if !code.isEmpty, value.isFinite, value > 0 {
                clean[code] = value
            }
        }
        self.rates = clean
    }

    /// Decodes Frankfurter `/v1/latest?base=USD` response containing all ECB reference currencies.
    public static func decode(_ data: Data, now: Date) throws -> Self {
        struct LatestResponse: Decodable {
            let date: String
            let base: String
            let rates: [String: Double]
        }
        let response = try JSONDecoder().decode(LatestResponse.self, from: data)
        guard response.base.uppercased() == "USD",
              let cny = response.rates["CNY"],
              cny.isFinite, cny > 0 else {
            throw CocoaError(.coderReadCorrupt)
        }
        let table = Self(date: response.date, base: "USD", rates: response.rates)
        guard table.isValid(at: now) else { throw CocoaError(.coderReadCorrupt) }
        return table
    }

    public func isValid(at now: Date) -> Bool {
        guard base == "USD", let cny = rates["CNY"], cny.isFinite, cny > 0 else { return false }
        return USDExchangeRateQuote(date: date, rate: cny).isValid(at: now)
    }

    public var usdToCNY: Double {
        rates["CNY"] ?? 7.1
    }

    public var jpyToCNY: Double {
        if let jpy = rates["JPY"], jpy.isFinite, jpy > 0 {
            return usdToCNY / jpy
        }
        return AppSettings.defaultJPYRate
    }

    public var usdQuote: USDExchangeRateQuote {
        USDExchangeRateQuote(date: date, rate: usdToCNY)
    }

    public var multiQuote: MultiCurrencyExchangeRateQuote {
        MultiCurrencyExchangeRateQuote(date: date, usdToCNY: usdToCNY, jpyToCNY: jpyToCNY)
    }
}
