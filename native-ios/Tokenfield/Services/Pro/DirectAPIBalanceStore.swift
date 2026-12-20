import Foundation
import Observation
import Security
import TokenfieldCore

/// Local Keychain storage for read-only API balance keys (never synced to iCloud or external servers).
enum DirectAPIBalanceKeychain {
    private static func query(for provider: DirectBalanceProvider) -> [String: Any] {
        var query: [String: Any] = [
            kSecClass as String: kSecClassGenericPassword,
            kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "app.fill.quota") + ".direct-api-balance",
            kSecAttrAccount as String: provider.rawValue,
            kSecAttrSynchronizable as String: false
        ]
        #if os(iOS)
        query[kSecUseDataProtectionKeychain as String] = true
        #endif
        return query
    }

    static func load(_ provider: DirectBalanceProvider) throws -> String? {
        let request = query(for: provider).merging([kSecReturnData as String: true]) { _, new in new }
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data, let key = String(data: data, encoding: .utf8) else {
            throw DirectAPIBalanceError.keychain
        }
        return key
    }

    static func save(_ key: String, for provider: DirectBalanceProvider) throws {
        let request = query(for: provider)
        var attributes: [String: Any] = [kSecValueData as String: Data(key.utf8)]
        var status = SecItemUpdate(request as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            #if os(iOS)
            attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            #endif
            status = SecItemAdd(request.merging(attributes) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw DirectAPIBalanceError.keychain }
    }

    static func remove(_ provider: DirectBalanceProvider) throws {
        let status = SecItemDelete(query(for: provider) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw DirectAPIBalanceError.keychain }
    }
}

/// Manages direct read-only balance fetching for DeepSeek / OpenRouter / SiliconFlow / Moonshot.
@MainActor
@Observable
final class DirectAPIBalanceStore {
    private final class RejectRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(
            _ session: URLSession,
            task: URLSessionTask,
            willPerformHTTPRedirection response: HTTPURLResponse,
            newRequest: URLRequest,
            completionHandler: @escaping (URLRequest?) -> Void
        ) {
            completionHandler(nil)
        }
    }

    private static let readingsKey = "api-balance.readings.v1"
    private static let alertsCooldownKey = "api-balance.alert-cooldown.v1"
    private static let dailyDeltasKey = "api-balance.daily-deltas.v1"

    private let defaults: UserDefaults
    private let session: URLSession
    private var lastAlertedAt: [String: Date] = [:]

    private(set) var readings: [DirectBalanceProvider: DirectAPIBalanceReading] = [:]
    private(set) var balanceDeltas: [APISpendBalanceDeltaRecord] = []
    private(set) var configuredProviders: Set<DirectBalanceProvider> = []
    private(set) var errors: [DirectBalanceProvider: String] = [:]
    private(set) var refreshingProviders: Set<DirectBalanceProvider> = []

    var isRefreshingAny: Bool { !refreshingProviders.isEmpty }

    var allReadingsSorted: [DirectAPIBalanceReading] {
        DirectBalanceProvider.allCases.compactMap { readings[$0] }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let cfg = URLSessionConfiguration.ephemeral
        cfg.timeoutIntervalForRequest = 10
        cfg.timeoutIntervalForResource = 15
        self.session = URLSession(configuration: cfg, delegate: RejectRedirects(), delegateQueue: nil)

        if let data = defaults.data(forKey: Self.readingsKey),
           let decoded = try? JSONDecoder().decode([DirectAPIBalanceReading].self, from: data) {
            for item in decoded {
                readings[item.provider] = item
            }
        }
        if let data = defaults.data(forKey: Self.alertsCooldownKey),
           let decoded = try? JSONDecoder().decode([String: Date].self, from: data) {
            lastAlertedAt = decoded
        }
        if let data = defaults.data(forKey: Self.dailyDeltasKey),
           let decoded = try? JSONDecoder().decode([APISpendBalanceDeltaRecord].self, from: data) {
            balanceDeltas = decoded
        }
        refreshConfiguredSet()
    }

    func refreshConfiguredSet() {
        var found: Set<DirectBalanceProvider> = []
        for provider in DirectBalanceProvider.allCases {
            if let key = try? DirectAPIBalanceKeychain.load(provider), !key.isEmpty {
                found.insert(provider)
            }
        }
        configuredProviders = found
    }

    func connect(provider: DirectBalanceProvider, apiKey rawKey: String) async -> Bool {
        let key = rawKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard provider.validatesKey(key) else {
            errors[provider] = DirectAPIBalanceError.invalidKey.localizedDescription
            return false
        }
        refreshingProviders.insert(provider)
        errors[provider] = nil
        defer { refreshingProviders.remove(provider) }

        do {
            let reading = try await fetch(provider: provider, apiKey: key)
            try DirectAPIBalanceKeychain.save(key, for: provider)
            configuredProviders.insert(provider)
            readings[provider] = reading
            persistReadings()
            return true
        } catch {
            errors[provider] = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
            return false
        }
    }

    func disconnect(provider: DirectBalanceProvider) {
        try? DirectAPIBalanceKeychain.remove(provider)
        configuredProviders.remove(provider)
        readings.removeValue(forKey: provider)
        errors.removeValue(forKey: provider)
        persistReadings()
    }

    func refresh(provider: DirectBalanceProvider, settings: AppSettings = AppSettings()) async {
        guard let key = try? DirectAPIBalanceKeychain.load(provider), !key.isEmpty else {
            configuredProviders.remove(provider)
            return
        }
        guard !refreshingProviders.contains(provider) else { return }
        refreshingProviders.insert(provider)
        errors[provider] = nil
        defer { refreshingProviders.remove(provider) }

        do {
            let previous = readings[provider]
            let reading = try await fetch(provider: provider, apiKey: key)
            readings[provider] = reading
            let delta = APISpendAnomalyEngine.recordBalanceDelta(
                previous: previous,
                current: reading,
                settings: settings,
                records: &balanceDeltas
            )
            if delta > 0 {
                persistDeltas()
            }
            persistReadings()
        } catch {
            errors[provider] = (error as? LocalizedError)?.errorDescription ?? error.localizedDescription
        }
    }

    func refreshAllConfigured(settings: AppSettings = AppSettings()) async {
        refreshConfiguredSet()
        for provider in DirectBalanceProvider.allCases where configuredProviders.contains(provider) {
            await refresh(provider: provider, settings: settings)
        }
    }

    func shouldSendSpikeAlert(dayKey: String, now: Date = Date(), cooldownSeconds: TimeInterval = 12 * 3600) -> Bool {
        let key = "spend-spike-\(dayKey)"
        if let last = lastAlertedAt[key], now.timeIntervalSince(last) < cooldownSeconds {
            return false
        }
        lastAlertedAt[key] = now
        if let data = try? JSONEncoder().encode(lastAlertedAt) {
            defaults.set(data, forKey: Self.alertsCooldownKey)
        }
        return true
    }

    func evaluateAlerts(
        snapshot: APIBudgetSnapshot,
        lowBalanceThresholdCNY: Double,
        settings: AppSettings,
        now: Date = Date()
    ) -> [APIBudgetAlertItem] {
        let previous = lastAlertedAt
        let alerts = APIBudgetAlertEvaluator.evaluate(
            snapshot: snapshot,
            directBalances: allReadingsSorted,
            lowBalanceThresholdCNY: lowBalanceThresholdCNY,
            settings: settings,
            lastAlertedAt: &lastAlertedAt,
            now: now
        )
        if lastAlertedAt != previous {
            if let data = try? JSONEncoder().encode(lastAlertedAt) {
                defaults.set(data, forKey: Self.alertsCooldownKey)
            }
        }
        return alerts
    }

    private func fetch(provider: DirectBalanceProvider, apiKey: String) async throws -> DirectAPIBalanceReading {
        var request = URLRequest(url: provider.endpointURL)
        request.httpMethod = "GET"
        request.setValue("Bearer \(apiKey)", forHTTPHeaderField: "Authorization")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.cachePolicy = .reloadIgnoringLocalCacheData

        let (data, response): (Data, URLResponse)
        do {
            (data, response) = try await session.data(for: request)
        } catch {
            throw DirectAPIBalanceError.unavailable(nil)
        }

        guard let http = response as? HTTPURLResponse else {
            throw DirectAPIBalanceError.invalidResponse
        }
        if http.statusCode == 401 || http.statusCode == 403 {
            throw DirectAPIBalanceError.unauthorized
        }
        guard (200...299).contains(http.statusCode) else {
            throw DirectAPIBalanceError.unavailable(http.statusCode)
        }

        return try APIBalanceResponseParser.parse(provider: provider, data: data, now: Date())
    }

    private func persistReadings() {
        if let data = try? JSONEncoder().encode(allReadingsSorted) {
            defaults.set(data, forKey: Self.readingsKey)
        }
    }

    private func persistDeltas() {
        if let data = try? JSONEncoder().encode(balanceDeltas) {
            defaults.set(data, forKey: Self.dailyDeltasKey)
        }
    }
}
