import CryptoKit
import Foundation

/// A usage threshold is a boundary, not a poll. Do not send provider names,
/// file paths, account identifiers or secrets to the system notification log.
public struct UsageNotification: Equatable, Sendable, Identifiable {
    public let id: String
    public let title: String
    public let body: String
    public static let prefix = "tokenfield-usage-limit."

    public init(_ notice: SharedUsageNotice) {
        self.id = Self.prefix + SHA256.hash(data: Data(notice.id.utf8)).map { String(format: "%02x", $0) }.joined()
        let isAPI = notice.id.hasPrefix("api/")
        self.title = isAPI ? "Codex · 今日 API 花费" : "Antigravity · 共享周额度"
        self.body = isAPI ? "\(notice.shortText) · 已达到今天设置的提醒金额。"
                          : "\(notice.shortText) · 已达到周用量提醒线，留意共享额度。"
    }
}

/// Keep the latest live selection and persist only successful deliveries.
/// An updated amount replaces a pending amount without duplicating its alert.
public struct UsageNotificationOutbox: Sendable {
    public private(set) var accepted: [String]
    private var pending: [UsageNotification] = []
    private var inFlight: String?

    public init(accepted: [String] = []) {
        self.accepted = Array(accepted.filter { $0.hasPrefix(UsageNotification.prefix) }.suffix(128))
    }

    public var hasWork: Bool { !pending.isEmpty && inFlight == nil }

    public mutating func replace(with notices: [SharedUsageNotice]) {
        var seen = Set(accepted)
        pending = notices.map(UsageNotification.init).filter { seen.insert($0.id).inserted }
    }

    public mutating func begin(authorized: Bool, awake: Bool) -> UsageNotification? {
        guard authorized, awake, hasWork, let first = pending.first else { return nil }
        inFlight = first.id
        return first
    }

    public mutating func finish(_ request: UsageNotification, accepted success: Bool) {
        guard request.id == inFlight else { return }
        inFlight = nil
        guard success else { return }
        accepted = Array((accepted + [request.id]).suffix(128))
        pending.removeAll { $0.id == request.id }
    }
}
