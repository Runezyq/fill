import Foundation
import Observation
import TokenfieldCore

@MainActor protocol ExchangeRateClient {
    func fetch(now: Date) async throws -> USDExchangeRateQuote
    func fetchMultiCurrency(now: Date) async throws -> MultiCurrencyExchangeRateQuote
    func fetchAllRates(now: Date) async throws -> ExchangeRateTable
}

extension ExchangeRateClient {
    func fetchMultiCurrency(now: Date) async throws -> MultiCurrencyExchangeRateQuote {
        let usd = try await fetch(now: now)
        return MultiCurrencyExchangeRateQuote(date: usd.date, usdToCNY: usd.rate, jpyToCNY: AppSettings.defaultJPYRate)
    }

    func fetchAllRates(now: Date) async throws -> ExchangeRateTable {
        let multi = try await fetchMultiCurrency(now: now)
        let jpyPerUSD = multi.jpyToCNY > 0 ? (multi.usdToCNY / multi.jpyToCNY) : (multi.usdToCNY / AppSettings.defaultJPYRate)
        return ExchangeRateTable(date: multi.date, base: "USD", rates: ["CNY": multi.usdToCNY, "JPY": jpyPerUSD])
    }
}

@MainActor struct FrankfurterExchangeRateClient: ExchangeRateClient {
    func fetch(now: Date) async throws -> USDExchangeRateQuote {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 12
        configuration.timeoutIntervalForResource = 15
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let url = URL(string: "https://api.frankfurter.dev/v2/providers/ecb/rate/USD/CNY")!
        let (data, response) = try await session.data(from: url)
        guard (response as? HTTPURLResponse)?.statusCode == 200, data.count <= 16_384 else { throw URLError(.badServerResponse) }
        return try USDExchangeRateQuote.decode(data, now: now)
    }

    func fetchMultiCurrency(now: Date) async throws -> MultiCurrencyExchangeRateQuote {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 12
        configuration.timeoutIntervalForResource = 15
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let url = URL(string: "https://api.frankfurter.dev/v1/latest?base=USD&symbols=CNY,JPY")!
        if let (data, response) = try? await session.data(from: url),
           (response as? HTTPURLResponse)?.statusCode == 200,
           data.count <= 16_384,
           let parsed = try? MultiCurrencyExchangeRateQuote.decode(data, now: now) {
            return parsed
        }
        let fallback = try await fetch(now: now)
        return MultiCurrencyExchangeRateQuote(date: fallback.date, usdToCNY: fallback.rate, jpyToCNY: AppSettings.defaultJPYRate)
    }
    func fetchAllRates(now: Date) async throws -> ExchangeRateTable {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 12
        configuration.timeoutIntervalForResource = 15
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        let session = URLSession(configuration: configuration)
        defer { session.finishTasksAndInvalidate() }
        let url = URL(string: "https://api.frankfurter.dev/v1/latest?base=USD")!
        if let (data, response) = try? await session.data(from: url),
           (response as? HTTPURLResponse)?.statusCode == 200,
           data.count <= 32_768,
           let parsed = try? ExchangeRateTable.decode(data, now: now) {
            return parsed
        }
        let multi = try await fetchMultiCurrency(now: now)
        let jpyPerUSD = multi.jpyToCNY > 0 ? (multi.usdToCNY / multi.jpyToCNY) : (multi.usdToCNY / AppSettings.defaultJPYRate)
        return ExchangeRateTable(date: multi.date, base: "USD", rates: ["CNY": multi.usdToCNY, "JPY": jpyPerUSD])
    }
}

@MainActor @Observable
final class ExchangeRateStore {
    private struct Cache: Codable { let quote: USDExchangeRateQuote; let fetchedAt: Date }
    private struct MultiCache: Codable { let quote: MultiCurrencyExchangeRateQuote; let fetchedAt: Date }
    private struct TableCache: Codable { let table: ExchangeRateTable; let fetchedAt: Date }
    private(set) var isAutomatic: Bool
    private(set) var quote: USDExchangeRateQuote?
    private(set) var multiQuote: MultiCurrencyExchangeRateQuote?
    private(set) var rateTable: ExchangeRateTable?
    private(set) var fetchedAt: Date?
    private(set) var isRefreshing = false
    private(set) var lastIssue: String?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let client: any ExchangeRateClient
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var lastAttempt: Date?
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var work: Task<USDExchangeRateQuote, Error>?
    @ObservationIgnored private var multiWork: Task<MultiCurrencyExchangeRateQuote, Error>?
    @ObservationIgnored private var tableWork: Task<ExchangeRateTable, Error>?
    private static let modeKey = "exchange-rate.automatic.v1"
    private static let cacheKey = "exchange-rate.ecb-usd-cny.v1"
    private static let multiCacheKey = "exchange-rate.ecb-multi-cny-usd-jpy.v1"
    private static let tableCacheKey = "exchange-rate.ecb-all-usd.v1"

    init(defaults: UserDefaults = .standard, client: (any ExchangeRateClient)? = nil, now: @escaping () -> Date = { Date() }) {
        self.defaults = defaults; self.client = client ?? FrankfurterExchangeRateClient(); self.now = now
        isAutomatic = defaults.object(forKey: Self.modeKey) as? Bool ?? true
        if let data = defaults.data(forKey: Self.tableCacheKey), data.count <= 32_768,
           let cache = try? JSONDecoder().decode(TableCache.self, from: data),
           cache.table.isValid(at: now()), cache.fetchedAt <= now() {
            rateTable = cache.table
            multiQuote = cache.table.multiQuote
            quote = cache.table.usdQuote
            fetchedAt = cache.fetchedAt
        } else if let data = defaults.data(forKey: Self.multiCacheKey), data.count <= 16_384,
           let cache = try? JSONDecoder().decode(MultiCache.self, from: data),
           cache.quote.isValid(at: now()), cache.fetchedAt <= now() {
            multiQuote = cache.quote
            quote = cache.quote.usdQuote
            fetchedAt = cache.fetchedAt
        } else if let data = defaults.data(forKey: Self.cacheKey), data.count <= 16_384,
           let cache = try? JSONDecoder().decode(Cache.self, from: data),
           cache.quote.isValid(at: now()), cache.fetchedAt <= now() {
            quote = cache.quote; fetchedAt = cache.fetchedAt
        }
    }

    func setAutomatic(_ value: Bool) {
        guard value != isAutomatic else { return }
        isAutomatic = value; defaults.set(value, forKey: Self.modeKey)
        generation &+= 1; work?.cancel(); work = nil; multiWork?.cancel(); multiWork = nil; tableWork?.cancel(); tableWork = nil; isRefreshing = false
        lastIssue = nil; lastAttempt = nil
    }

    func refreshAllRatesIfNeeded(force: Bool = false, apply: (ExchangeRateTable) -> Bool) async {
        guard isAutomatic, !isRefreshing else { return }
        let current = now()
        if !force, let rateTable, rateTable.isValid(at: current), let fetchedAt, current >= fetchedAt,
           current.timeIntervalSince(fetchedAt) < 6 * 3600 {
            if !apply(rateTable) { lastIssue = "参考汇率已获取，但设置未能保存，请重试。" }
            return
        }
        if !force, let lastAttempt, current.timeIntervalSince(lastAttempt) < 900 { return }
        generation &+= 1
        let ticket = generation
        lastAttempt = current; isRefreshing = true; lastIssue = nil
        let task = Task { @MainActor [client] in try await client.fetchAllRates(now: current) }
        tableWork = task
        defer { if ticket == generation { isRefreshing = false; tableWork = nil } }
        do {
            let result = try await task.value
            guard ticket == generation, isAutomatic, result.isValid(at: now()) else { return }
            guard apply(result) else { lastIssue = "参考汇率已获取，但设置未能保存，请重试。"; return }
            rateTable = result
            multiQuote = result.multiQuote
            quote = result.usdQuote
            fetchedAt = now()
            if let data = try? JSONEncoder().encode(TableCache(table: result, fetchedAt: now())) {
                defaults.set(data, forKey: Self.tableCacheKey)
            }
            if let multi = try? JSONEncoder().encode(MultiCache(quote: result.multiQuote, fetchedAt: now())) {
                defaults.set(multi, forKey: Self.multiCacheKey)
            }
            if let legacy = try? JSONEncoder().encode(Cache(quote: result.usdQuote, fetchedAt: now())) {
                defaults.set(legacy, forKey: Self.cacheKey)
            }
        } catch {
            guard ticket == generation else { return }
            if error is CancellationError || (error as? URLError)?.code == .cancelled { lastAttempt = nil }
            else { lastIssue = "暂时无法同步，继续使用现有汇率。" }
        }
    }

    func refreshMultiCurrencyIfNeeded(force: Bool = false, apply: (Double, Double) -> Bool) async {
        guard isAutomatic, !isRefreshing else { return }
        let current = now()
        if !force, let multiQuote, multiQuote.isValid(at: current), let fetchedAt, current >= fetchedAt,
           current.timeIntervalSince(fetchedAt) < 6 * 3600 {
            if !apply(multiQuote.usdToCNY, multiQuote.jpyToCNY) { lastIssue = "参考汇率已获取，但设置未能保存，请重试。" }
            return
        }
        if !force, let lastAttempt, current.timeIntervalSince(lastAttempt) < 900 { return }
        generation &+= 1
        let ticket = generation
        lastAttempt = current; isRefreshing = true; lastIssue = nil
        let task = Task { @MainActor [client] in try await client.fetchMultiCurrency(now: current) }
        multiWork = task
        defer { if ticket == generation { isRefreshing = false; multiWork = nil } }
        do {
            let result = try await task.value
            guard ticket == generation, isAutomatic, result.isValid(at: now()) else { return }
            guard apply(result.usdToCNY, result.jpyToCNY) else { lastIssue = "参考汇率已获取，但设置未能保存，请重试。"; return }
            multiQuote = result
            quote = result.usdQuote
            fetchedAt = now()
            if let data = try? JSONEncoder().encode(MultiCache(quote: result, fetchedAt: now())) {
                defaults.set(data, forKey: Self.multiCacheKey)
            }
            if let legacy = try? JSONEncoder().encode(Cache(quote: result.usdQuote, fetchedAt: now())) {
                defaults.set(legacy, forKey: Self.cacheKey)
            }
        } catch {
            guard ticket == generation else { return }
            if error is CancellationError || (error as? URLError)?.code == .cancelled { lastAttempt = nil }
            else { lastIssue = "暂时无法同步，继续使用现有汇率。" }
        }
    }

    func refreshIfNeeded(force: Bool = false, apply: (Double) -> Bool) async {
        guard isAutomatic, !isRefreshing else { return }
        let current = now()
        if !force, let quote, quote.isValid(at: current), let fetchedAt, current >= fetchedAt,
           current.timeIntervalSince(fetchedAt) < 6 * 3600 {
            if !apply(quote.rate) { lastIssue = "参考汇率已获取，但设置未能保存，请重试。" }
            return
        }
        if !force, let lastAttempt, current.timeIntervalSince(lastAttempt) < 900 { return }
        generation &+= 1
        let ticket = generation
        lastAttempt = current; isRefreshing = true; lastIssue = nil
        let task = Task { @MainActor [client] in try await client.fetch(now: current) }
        work = task
        defer { if ticket == generation { isRefreshing = false; work = nil } }
        do {
            let result = try await task.value
            guard ticket == generation, isAutomatic, result.isValid(at: now()) else { return }
            guard apply(result.rate) else { lastIssue = "参考汇率已获取，但设置未能保存，请重试。"; return }
            quote = result; fetchedAt = now()
            if let data = try? JSONEncoder().encode(Cache(quote: result, fetchedAt: now())) { defaults.set(data, forKey: Self.cacheKey) }
        } catch {
            guard ticket == generation else { return }
            if error is CancellationError || (error as? URLError)?.code == .cancelled { lastAttempt = nil }
            else { lastIssue = "暂时无法同步，继续使用现有汇率。可点击立即更新重试。" }
        }
    }
    deinit { work?.cancel(); multiWork?.cancel(); tableWork?.cancel() }
}
