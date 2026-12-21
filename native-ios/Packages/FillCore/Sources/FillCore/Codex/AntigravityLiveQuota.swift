import Foundation

/// Keeps each model pool's short and weekly limits together, including the bridge-only case.
public struct AntigravityLiveQuota: Equatable, Sendable {
    public struct Pool: Identifiable, Equatable, Sendable {
        public let id: String
        public let readings: QuotaUsabilityResolver.Readings

        public var title: String {
            switch id {
            case "gemini": "Gemini"
            case "3p": "Claude / GPT"
            case "claude": "Claude"
            case "gpt": "GPT"
            default: id
            }
        }
    }

    public let pools: [Pool]
    public let activePoolID: String?

    public init(account: AntigravityAccountQuotaSnapshot?, bridge: AntigravityQuotaBridgeSnapshot?, now: Date, observedSince: Date? = nil) {
        self.init(report: AntigravityQuotaReport(account: account, bridge: bridge, now: now),
                  now: now, observedSince: observedSince)
    }

    public init(report: AntigravityQuotaReport, now: Date, observedSince: Date? = nil) {
        let checked = report.at(now, since: observedSince)
        let resolved = checked.pools.compactMap { row -> Pool? in
            guard !row.readings.isEmpty else { return nil }
            return Pool(id: row.id, readings: row.readings)
        }
        pools = resolved
        if let active = checked.activeFamily, resolved.contains(where: { $0.id == active.rawValue }) {
            activePoolID = active.rawValue
        } else {
            // A missing family is not evidence that the other family owns the session.
            activePoolID = nil
        }
    }

    public static func poolID(for model: String?) -> String? {
        AntigravityQuotaReport.Family.model(model)?.rawValue
    }
}
