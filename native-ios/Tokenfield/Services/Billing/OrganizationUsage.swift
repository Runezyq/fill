import Foundation
import Security

enum OrganizationProvider: String, CaseIterable, Identifiable, Sendable {
    case openAI, anthropic
    var id: String { rawValue }
    var title: String { self == .openAI ? "OpenAI API" : "Anthropic API" }
    var console: URL {
        switch self {
        case .openAI: URL(string: "https://platform.openai.com/settings/organization/admin-keys")!
        case .anthropic: URL(string: "https://platform.claude.com/settings/admin-keys")!
        }
    }

    func validates(_ key: String) -> Bool {
        let prefix = self == .openAI ? "sk-admin-" : "sk-ant-admin"
        return key.hasPrefix(prefix) && key.utf8.count <= 512 && key.range(of: #"^[a-zA-Z0-9_-]+$"#, options: .regularExpression) != nil
    }
}

enum OrganizationUsageIssue: LocalizedError {
    case invalidKey, unauthorized, unavailable, invalidResponse, keychain

    var errorDescription: String? {
        switch self {
        case .invalidKey: "请输入该提供方的组织管理密钥。"
        case .unauthorized: "密钥无权读取组织账单，请检查角色和密钥权限。"
        case .unavailable: "账单接口暂不可用，请稍后重试。"
        case .invalidResponse: "账单返回不完整，未显示新的金额。"
        case .keychain: "系统钥匙串暂不可访问。"
        }
    }
}

struct OrganizationUsage: Sendable {
    let costs: [String: Decimal]
    let checkedAt: Date
    let through: Date?
    let startsAt: Date
}

enum OrganizationUsageKeychain {
    private static func query(for provider: OrganizationProvider) -> [String: Any] {
        var query: [String: Any] = [kSecClass as String: kSecClassGenericPassword,
                                    kSecAttrService as String: (Bundle.main.bundleIdentifier ?? "app.fill.quota") + ".organization-usage",
                                    kSecAttrAccount as String: provider.rawValue,
                                    kSecAttrSynchronizable as String: false]
        #if os(iOS)
        query[kSecUseDataProtectionKeychain as String] = true
        #endif
        return query
    }

    static func load(_ provider: OrganizationProvider) throws -> String? {
        let request = query(for: provider).merging([kSecReturnData as String: true]) { _, new in new }
        var result: CFTypeRef?
        let status = SecItemCopyMatching(request as CFDictionary, &result)
        if status == errSecItemNotFound { return nil }
        guard status == errSecSuccess, let data = result as? Data, let key = String(data: data, encoding: .utf8) else {
            throw OrganizationUsageIssue.keychain
        }
        return key
    }

    static func save(_ key: String, for provider: OrganizationProvider) throws {
        let request = query(for: provider)
        var attributes: [String: Any] = [kSecValueData as String: Data(key.utf8)]
        var status = SecItemUpdate(request as CFDictionary, attributes as CFDictionary)
        if status == errSecItemNotFound {
            #if os(iOS)
            attributes[kSecAttrAccessible as String] = kSecAttrAccessibleWhenUnlockedThisDeviceOnly
            #endif
            status = SecItemAdd(request.merging(attributes) { _, new in new } as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw OrganizationUsageIssue.keychain }
    }

    static func remove(_ provider: OrganizationProvider) throws {
        let status = SecItemDelete(query(for: provider) as CFDictionary)
        guard status == errSecSuccess || status == errSecItemNotFound else { throw OrganizationUsageIssue.keychain }
    }
}

struct OrganizationUsageClient: Sendable {
    private final class RejectRedirects: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
    }

    private struct Page: Decodable {
        struct Cost: Decodable {
            let currency: String
            let value: Decimal
            let inCents: Bool
            enum CodingKeys: String, CodingKey { case currency, value, amount }
            init(from decoder: Decoder) throws {
                let box = try decoder.container(keyedBy: CodingKeys.self)
                currency = try box.decode(String.self, forKey: .currency).uppercased()
                if box.contains(.amount) {
                    let text = try box.decode(String.self, forKey: .amount)
                    guard let number = Decimal(string: text, locale: Locale(identifier: "en_US_POSIX")),
                          text.range(of: #"^-?[0-9]+(?:\.[0-9]+)?$"#, options: .regularExpression) != nil else {
                        throw OrganizationUsageIssue.invalidResponse
                    }
                    value = number; inCents = true
                } else {
                    value = try box.decode(Decimal.self, forKey: .value); inCents = false
                }
            }
        }
        struct Item: Decodable {
            struct OpenAIResult: Decodable { let amount: Cost }
            let results: [OpenAIResult]?
            let cost: Cost?
        }
        let data: [Item]
        let has_more: Bool
        let next_page: String?
        let data_refreshed_at: String?
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.urlCredentialStorage = nil
        configuration.timeoutIntervalForRequest = 10
        configuration.timeoutIntervalForResource = 15
        return URLSession(configuration: configuration, delegate: RejectRedirects(), delegateQueue: nil)
    }()

    private let load: @Sendable (URLRequest) async throws -> (Data, Int)
    init(load: @escaping @Sendable (URLRequest) async throws -> (Data, Int)) { self.load = load }
    init() {
        self.init { request in
            let (data, response) = try await Self.session.data(for: request)
            return (data, (response as? HTTPURLResponse)?.statusCode ?? 0)
        }
    }

    func fetch(_ provider: OrganizationProvider, key: String, now: Date = Date()) async throws -> OrganizationUsage {
        guard provider.validates(key) else { throw OrganizationUsageIssue.invalidKey }
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        guard let start = calendar.dateInterval(of: .month, for: now)?.start, now > start else { throw OrganizationUsageIssue.unavailable }
        let iso = ISO8601DateFormatter()
        let withFraction = ISO8601DateFormatter()
        withFraction.formatOptions.insert(.withFractionalSeconds)
        var sums: [String: Decimal] = [:]
        var seen = Set<String>()
        var observedThrough: Date?
        var pageKey: String?
        for _ in 0..<16 {
            let url = provider == .openAI ? "https://api.openai.com/v1/organization/costs" : "https://api.anthropic.com/v1/organizations/analytics/cost"
            var components = URLComponents(string: url)!
            var query = provider == .openAI ? [
                URLQueryItem(name: "start_time", value: String(Int(start.timeIntervalSince1970))),
                URLQueryItem(name: "end_time", value: String(Int(now.timeIntervalSince1970))),
                URLQueryItem(name: "limit", value: "31"),
            ] : [
                URLQueryItem(name: "starting_at", value: iso.string(from: start)),
                URLQueryItem(name: "ending_at", value: iso.string(from: now)),
            ]
            if let pageKey { query.append(URLQueryItem(name: "page", value: pageKey)) }
            components.queryItems = query
            var request = URLRequest(url: components.url!, cachePolicy: .reloadIgnoringLocalCacheData)
            if provider == .openAI { request.setValue("Bearer " + key, forHTTPHeaderField: "Authorization") }
            else {
                request.setValue(key, forHTTPHeaderField: "x-api-key")
                request.setValue("2026-10-21", forHTTPHeaderField: "anthropic-version")
                request.setValue("analytics-usage-cost-2026-08-24", forHTTPHeaderField: "anthropic-beta")
            }
            let (data, status) = try await load(request)
            if status == 401 || status == 403 { throw OrganizationUsageIssue.unauthorized }
            guard status == 200 else { throw OrganizationUsageIssue.unavailable }
            guard data.count <= 2_000_000, let page = try? JSONDecoder().decode(Page.self, from: data) else {
                throw OrganizationUsageIssue.invalidResponse
            }
            if let raw = page.data_refreshed_at {
                guard let stamp = iso.date(from: raw) ?? withFraction.date(from: raw) else { throw OrganizationUsageIssue.invalidResponse }
                observedThrough = observedThrough.map { min($0, stamp) } ?? stamp
            }
            for item in page.data {
                let costs: [Page.Cost]
                switch provider {
                case .openAI:
                    guard let results = item.results else { throw OrganizationUsageIssue.invalidResponse }
                    costs = results.map(\.amount)
                case .anthropic:
                    guard let cost = item.cost else { throw OrganizationUsageIssue.invalidResponse }
                    costs = [cost]
                }
                for cost in costs {
                    guard cost.currency.range(of: #"^[A-Z]{3}$"#, options: .regularExpression) != nil,
                          cost.inCents == (provider == .anthropic), !cost.value.isNaN else { throw OrganizationUsageIssue.invalidResponse }
                    sums[cost.currency, default: 0] += cost.inCents ? cost.value / 100 : cost.value
                }
            }
            if !page.has_more { return .init(costs: sums, checkedAt: now, through: observedThrough, startsAt: start) }
            guard let cursor = page.next_page, !cursor.isEmpty, cursor.utf8.count <= 2048, seen.insert(cursor).inserted else {
                throw OrganizationUsageIssue.invalidResponse
            }
            pageKey = cursor
        }
        throw OrganizationUsageIssue.invalidResponse
    }
}
