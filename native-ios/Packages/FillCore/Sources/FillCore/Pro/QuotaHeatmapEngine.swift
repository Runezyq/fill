import Foundation

public struct HeatmapDayCell: Identifiable, Equatable, Sendable {
    public var id: String
    public var date: Date
    /// Normalized intensity level in 0...4 (GitHub-style 5-level heatmap).
    public var level: Int
    public var score: Double
    public var capHits: Int

    public init(id: String, date: Date, level: Int, score: Double, capHits: Int) {
        self.id = id
        self.date = date
        self.level = level
        self.score = score
        self.capHits = capHits
    }
}

public struct PeakHourBucket: Identifiable, Equatable, Sendable {
    public var id: Int { hour }
    public var hour: Int
    public var activityScore: Double

    public init(hour: Int, activityScore: Double) {
        self.hour = hour
        self.activityScore = activityScore
    }
}

public struct QuotaHeatmapSummary: Equatable, Sendable {
    public var generatedAt: Date
    public var weeks: Int
    public var cells: [HeatmapDayCell]
    public var hourlyDistribution: [PeakHourBucket]
    public var activeDaysCount: Int
    public var currentStreakDays: Int
    public var totalCapHits: Int
    public var peakHourLabel: String?

    public init(
        generatedAt: Date,
        weeks: Int,
        cells: [HeatmapDayCell],
        hourlyDistribution: [PeakHourBucket],
        activeDaysCount: Int,
        currentStreakDays: Int,
        totalCapHits: Int,
        peakHourLabel: String?
    ) {
        self.generatedAt = generatedAt
        self.weeks = weeks
        self.cells = cells
        self.hourlyDistribution = hourlyDistribution
        self.activeDaysCount = activeDaysCount
        self.currentStreakDays = currentStreakDays
        self.totalCapHits = totalCapHits
        self.peakHourLabel = peakHourLabel
    }
}

/// Fill 2.8 — Long-term Quota Consumption Heatmap & Peak-Hour Analysis Engine.
/// Combines Codex quota observations (exact drops & cap hits) with ledger Usage records (multi-month history).
public enum QuotaHeatmapEngine {
    public static func build(
        observations: [CodexQuotaObservation],
        usages: [Usage] = [],
        weeks: Int = 12,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> QuotaHeatmapSummary {
        let cal = DateCodec.gregorianCalendar(calendar)
        let clampedWeeks = min(max(weeks, 4), 52)
        let totalDays = clampedWeeks * 7
        let todayStart = cal.startOfDay(for: now)
        guard let windowStart = cal.date(byAdding: .day, value: -(totalDays - 1), to: todayStart) else {
            return QuotaHeatmapSummary(
                generatedAt: now,
                weeks: clampedWeeks,
                cells: [],
                hourlyDistribution: (0..<24).map { PeakHourBucket(hour: $0, activityScore: 0) },
                activeDaysCount: 0,
                currentStreakDays: 0,
                totalCapHits: 0,
                peakHourLabel: nil
            )
        }

        var scoreByDay: [Date: Double] = [:]
        var capHitsByDay: [Date: Int] = [:]
        var hourScores = Array(repeating: 0.0, count: 24)
        var seenCapResetBuckets = Set<String>()

        // 1. Derive consumption deltas and cap-hits from primary (5h) quota observations
        let primaryObs = observations
            .filter { $0.kind == .primary && $0.isStructurallyValid && $0.reportedAt >= windowStart && $0.reportedAt <= now }
            .sorted { $0.reportedAt < $1.reportedAt }

        var previous: CodexQuotaObservation?
        for obs in primaryObs {
            let day = cal.startOfDay(for: obs.reportedAt)
            let hour = cal.component(.hour, from: obs.reportedAt)
            if let prev = previous, abs(obs.resetsAt.timeIntervalSince(prev.resetsAt)) <= 120 {
                let drop = max(0, prev.remainingPercent - obs.remainingPercent)
                if drop > 0 {
                    scoreByDay[day, default: 0] += drop
                    hourScores[hour] += drop
                }
            } else {
                // First observation in a cycle: count initial used portion conservatively
                let used = max(0, 100 - obs.remainingPercent)
                if used > 0 {
                    scoreByDay[day, default: 0] += min(used, 25)
                    hourScores[hour] += min(used, 25)
                }
            }

            if obs.remainingPercent <= 5 {
                let bucket = "\(Int(obs.resetsAt.timeIntervalSince1970 / 300))"
                if seenCapResetBuckets.insert(bucket).inserted {
                    capHitsByDay[day, default: 0] += 1
                }
            }
            previous = obs
        }

        // 2. Merge multi-month ledger Usage entries so long-term heatmap stays rich beyond 30-day quota retention
        for entry in usages {
            guard let date = DateCodec.date(entry.day) else { continue }
            let day = cal.startOfDay(for: date)
            guard day >= windowStart && day <= todayStart else { continue }
            let weight: Double = switch entry.intensity {
            case .chat: 3
            case .write: 5
            case .code: 8
            case .agent: 12
            }
            scoreByDay[day, default: 0] += Double(max(0, entry.count)) * weight
            if entry.hitLimit == true {
                capHitsByDay[day, default: 0] += 1
            }
        }

        let maxScore = max(scoreByDay.values.max() ?? 0, 1)
        let dayFmt = DateFormatter()
        dayFmt.calendar = cal
        dayFmt.dateFormat = "yyyy-MM-dd"

        var cells: [HeatmapDayCell] = []
        cells.reserveCapacity(totalDays)
        for offset in 0..<totalDays {
            guard let day = cal.date(byAdding: .day, value: offset, to: windowStart) else { continue }
            let score = scoreByDay[day] ?? 0
            let hits = capHitsByDay[day] ?? 0
            let level: Int
            if score <= 0.01 && hits == 0 {
                level = 0
            } else {
                let ratio = score / maxScore
                if ratio >= 0.75 || hits > 0 { level = 4 }
                else if ratio >= 0.45 { level = 3 }
                else if ratio >= 0.20 { level = 2 }
                else { level = 1 }
            }
            cells.append(HeatmapDayCell(id: dayFmt.string(from: day), date: day, level: level, score: score, capHits: hits))
        }

        let activeDays = cells.filter { $0.level > 0 }.count
        var streak = 0
        for cell in cells.reversed() {
            if cell.level > 0 { streak += 1 }
            else if streak > 0 { break }
            else {
                // Allow today to still be 0 if yesterday was active
                if cal.isDate(cell.date, inSameDayAs: todayStart) { continue }
                break
            }
        }

        let totalHits = capHitsByDay.values.reduce(0, +)
        let buckets = (0..<24).map { PeakHourBucket(hour: $0, activityScore: hourScores[$0]) }
        let peakBucket = buckets.max { $0.activityScore < $1.activityScore }
        let peakLabel: String? = (peakBucket?.activityScore ?? 0) > 0
            ? peakBucket.map { String(format: "%02d:00–%02d:00", $0.hour, ($0.hour + 1) % 24) }
            : nil

        return QuotaHeatmapSummary(
            generatedAt: now,
            weeks: clampedWeeks,
            cells: cells,
            hourlyDistribution: buckets,
            activeDaysCount: activeDays,
            currentStreakDays: streak,
            totalCapHits: totalHits,
            peakHourLabel: peakLabel
        )
    }
}
