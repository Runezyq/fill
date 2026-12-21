#if os(macOS)
import Foundation
import FillCore

struct DispatchPolicy: Decodable, Sendable {
    struct Wallet: Decodable, Sendable {
        let used: Double
        let deepseek: Double
        let claude: Double
        let cap: Int
        let month: String?
        let checkedAt: Date?
        let accounts: [String: SharedUsageSummary.Gateway.Account?]?
        let daily: [SharedUsageSummary.Gateway.DailyCharge]?
    }
    struct Quota: Decodable, Sendable {
        let active: Bool
        let remaining: Double?
        let allowed: Bool
        let resetsAt: Date?
        let checkedAt: Date?
    }
    struct Window: Decodable, Sendable {
        let remaining: Double
        let resetsAt: Date?
        let checkedAt: Date

        var summary: SharedUsageSummary.Codex {
            .init(remaining: remaining, resetsAt: resetsAt, observedAt: checkedAt)
        }
    }
    let wallet: Wallet?
    let codex: Quota
    let codexWindows: [String: Window]?

    var sharedSummary: SharedUsageSummary {
        let spend = wallet.flatMap { wallet -> SharedUsageSummary.Gateway? in
            guard let month = wallet.month, let date = wallet.checkedAt else { return nil }
            return .init(month: month, deepSeek: wallet.deepseek, claude: wallet.claude, limit: wallet.cap, observedAt: date,
                         accounts: wallet.accounts?.compactMapValues { $0 }, daily: wallet.daily)
        }
        let quota: SharedUsageSummary.Codex? = if let remaining = codex.remaining, let date = codex.checkedAt {
            .init(remaining: remaining, resetsAt: codex.resetsAt, observedAt: date)
        } else { nil }
        return .init(gateway: spend, codex: codexWindows?["fiveHour"]?.summary ?? quota,
                     codexWeekly: codexWindows?["weekly"]?.summary)
    }
}

/// The separate dispatch app owns task mutations. Fill reads only the two usage reports.
struct DispatchReader: Sendable {
    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        return URLSession(configuration: configuration, delegate: NoRedirect(), delegateQueue: nil)
    }()

    enum Scope {
        case all, codex

        var request: URLRequest {
            let endpoint = self == .codex ? "usage?scope=codex" : "usage"
            let url = URL(string: "http://127.0.0.1:3351/api/\(endpoint)")!
            var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData,
                                     timeoutInterval: self == .codex ? 25 : 16)
            request.setValue("1", forHTTPHeaderField: "X-\(FillStorage.current.name)-Dashboard")
            return request
        }
    }

    func usage() async throws -> DispatchPolicy {
        try await read(.all)
    }

    func codexUsage() async throws -> SharedUsageSummary {
        try await read(.codex).sharedSummary
    }

    private func read(_ scope: Scope) async throws -> DispatchPolicy {
        let (data, response) = try await Self.session.data(for: scope.request)
        return try Self.report(data, response: response)
    }

    static func report(_ data: Data, response: URLResponse) throws -> DispatchPolicy {
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            throw URLError(.badServerResponse)
        }
        return try decoder().decode(DispatchPolicy.self, from: data)
    }

    private static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            if let milliseconds = try? container.decode(Double.self) {
                return Date(timeIntervalSince1970: milliseconds / 1_000)
            }
            let value = try container.decode(String.self)
            let withMilliseconds = ISO8601DateFormatter()
            withMilliseconds.formatOptions.insert(.withFractionalSeconds)
            guard let date = withMilliseconds.date(from: value) ?? ISO8601DateFormatter().date(from: value) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "无法读取时间")
            }
            return date
        }
        return decoder
    }
}
#endif
