import Foundation

public enum CodexQuotaWindowKind: String, Codable, CaseIterable, Hashable, Sendable {
    case primary, secondary
}

public struct CodexQuotaObservation: Codable, Equatable, Identifiable, Sendable {
    public let scopeID: String
    public let kind: CodexQuotaWindowKind
    public let reportedAt: Date
    public let remainingPercent: Double
    public let durationMinutes: Int
    public let resetsAt: Date
    public var id: String { "\(scopeID)|\(kind.rawValue)|\(reportedAt.timeIntervalSinceReferenceDate)" }

    public init(scopeID: String, kind: CodexQuotaWindowKind, reportedAt: Date, remainingPercent: Double,
                durationMinutes: Int, resetsAt: Date) {
        self.scopeID = scopeID; self.kind = kind; self.reportedAt = reportedAt
        self.remainingPercent = remainingPercent; self.durationMinutes = durationMinutes; self.resetsAt = resetsAt
    }
    public var isStructurallyValid: Bool {
        !scopeID.isEmpty && scopeID.utf8.count <= 128 && remainingPercent.isFinite &&
        (0...100).contains(remainingPercent) && (1...525_600).contains(durationMinutes) &&
        reportedAt.timeIntervalSince1970.isFinite && resetsAt.timeIntervalSince1970.isFinite && resetsAt > reportedAt
    }
}

public struct CodexQuotaHistoryScope: Codable, Equatable, Identifiable, Sendable {
    public let id: String
    public let sourceID: String
    public let createdAt: Date
    public let reportAfter: Date?
    public init(id: String, sourceID: String, createdAt: Date, reportAfter: Date? = nil) {
        self.id = id; self.sourceID = sourceID; self.createdAt = createdAt; self.reportAfter = reportAfter
    }
}

public struct CodexQuotaTrendSeries: Equatable, Identifiable, Sendable {
    public let id: String
    public let points: [CodexQuotaObservation]
}

public enum CodexQuotaHistoryPolicy {
    public static let retentionDays = 30
    public static let maximumPoints = 20_000
    public static let maximumChartGap: TimeInterval = 300
    private static let resetClockTolerance: TimeInterval = 30

    public static func observations(quota: CodexQuotaSnapshot?, scopeID: String, reportAfter: Date?, now: Date) -> [CodexQuotaObservation] {
        guard let quota, quota.limitID == nil || quota.limitID == "codex",
              !quota.isStale(at: now), quota.reportedAt <= now,
              reportAfter.map({ quota.reportedAt > $0 }) ?? true else { return [] }
        return [(CodexQuotaWindowKind.primary, quota.primary), (.secondary, quota.secondary)].compactMap { kind, window in
            guard let window, window.usedPercent.isFinite, (0...100).contains(window.usedPercent),
                  let reset = window.resetsAt, reset > now else { return nil }
            let point = CodexQuotaObservation(scopeID: scopeID, kind: kind, reportedAt: quota.reportedAt,
                remainingPercent: 100 - window.usedPercent, durationMinutes: window.durationMinutes, resetsAt: reset)
            return point.isStructurallyValid ? point : nil
        }
    }

    public static func retaining(_ points: [CodexQuotaObservation], now: Date) -> [CodexQuotaObservation] {
        let cutoff = now.addingTimeInterval(-Double(retentionDays) * 86400)
        var seen = Set<String>()
        let valid = points.filter { $0.isStructurallyValid && $0.reportedAt >= cutoff && $0.reportedAt <= now && seen.insert($0.id).inserted }
            .sorted { $0.reportedAt == $1.reportedAt ? $0.id < $1.id : $0.reportedAt < $1.reportedAt }
        return Array(valid.suffix(maximumPoints))
    }

    public static func appending(_ additions: [CodexQuotaObservation], to points: [CodexQuotaObservation], now: Date) -> [CodexQuotaObservation] {
        var result = retaining(points, now: now)
        var latest: [String: CodexQuotaObservation] = [:]
        for point in result { latest[point.scopeID + "|" + point.kind.rawValue] = point }
        for point in additions.sorted(by: { $0.reportedAt < $1.reportedAt }) where point.isStructurallyValid && point.reportedAt <= now {
            let key = point.scopeID + "|" + point.kind.rawValue
            if let previous = latest[key] {
                guard point.reportedAt > previous.reportedAt else { continue }
                if point.remainingPercent == previous.remainingPercent && point.resetsAt == previous.resetsAt &&
                    point.durationMinutes == previous.durationMinutes && point.reportedAt.timeIntervalSince(previous.reportedAt) < 300 { continue }
            }
            result.append(point); latest[key] = point
        }
        return retaining(result, now: now)
    }

    public static func chartCycles(_ points: [CodexQuotaObservation], scopeID: String, kind: CodexQuotaWindowKind,
                                   from: Date, to: Date) -> [CodexQuotaTrendSeries] {
        var seen = Set<String>()
        let visible = points.filter { $0.isStructurallyValid && $0.scopeID == scopeID && $0.kind == kind && $0.reportedAt >= from && $0.reportedAt <= to }
            .filter { seen.insert($0.id).inserted }
            .sorted { $0.reportedAt < $1.reportedAt }
        guard let first = visible.first else { return [] }
        var cycles: [CodexQuotaTrendSeries] = []
        var start = first
        var previous = first
        var current = [first]
        for point in visible.dropFirst() {
            // Keep small clock corrections within the same cycle. Compare to the first
            // deadline so a series of corrections cannot hide a replacement window.
            if point.durationMinutes != start.durationMinutes ||
                abs(point.resetsAt.timeIntervalSince(start.resetsAt)) > resetClockTolerance ||
                point.reportedAt >= previous.resetsAt {
                cycles.append(.init(id: start.id, points: current))
                start = point
                current = []
            }
            current.append(point)
            previous = point
        }
        cycles.append(.init(id: start.id, points: current))
        return cycles
    }

    /// Assign segment identity before sampling so bucket extrema never bridge a gap or reset.
    public static func chartSeries(_ points: [CodexQuotaObservation], scopeID: String, kind: CodexQuotaWindowKind,
                                   from: Date, to: Date, bucketCount: Int = 240) -> [CodexQuotaTrendSeries] {
        let span = to.timeIntervalSince(from)
        guard span.isFinite, span > 0 else { return [] }
        let count = max(1, min(2000, bucketCount))
        let cycles = chartCycles(points, scopeID: scopeID, kind: kind, from: from, to: to)
        guard let first = cycles.first?.points.first, let last = cycles.last?.points.last else { return [] }
        var segmentForPoint: [String: String] = [:]
        var buckets: [Int: (low: CodexQuotaObservation, high: CodexQuotaObservation)] = [:]
        for cycle in cycles {
            var segment = cycle.id
            var previous: Date?
            for point in cycle.points {
                if let previous, point.reportedAt.timeIntervalSince(previous) > maximumChartGap { segment = point.id }
                segmentForPoint[point.id] = segment
                previous = point.reportedAt
                let index = min(count - 1, max(0, Int(point.reportedAt.timeIntervalSince(from) / span * Double(count))))
                if let old = buckets[index] {
                    buckets[index] = (point.remainingPercent < old.low.remainingPercent ? point : old.low,
                                      point.remainingPercent > old.high.remainingPercent ? point : old.high)
                } else { buckets[index] = (point, point) }
            }
        }
        var chosen = [first, last]
        for pair in buckets.values { chosen += [pair.low, pair.high] }
        var seen = Set<String>()
        chosen = chosen.filter { seen.insert($0.id).inserted }.sorted { $0.reportedAt < $1.reportedAt }
        var groups: [CodexQuotaTrendSeries] = []
        var group: [CodexQuotaObservation] = []
        var groupID = first.id
        for point in chosen {
            let key = segmentForPoint[point.id] ?? point.id
            if key != groupID {
                groups.append(.init(id: groupID, points: group))
                groupID = key
                group = []
            }
            group.append(point)
        }
        groups.append(.init(id: groupID, points: group))
        return groups
    }
}
