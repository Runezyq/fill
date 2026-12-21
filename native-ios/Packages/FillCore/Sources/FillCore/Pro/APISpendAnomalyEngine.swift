import Foundation

/// Persisted daily API spend inferred from consecutive direct-balance drops (ignoring top-ups).
public struct APISpendBalanceDeltaRecord: Identifiable, Codable, Equatable, Sendable {
    public var id: String { "\(dayKey)|\(providerName)" }
    public var dayKey: String
    public var providerName: String
    public var spentCNY: Double

    public init(dayKey: String, providerName: String, spentCNY: Double) {
        self.dayKey = dayKey
        self.providerName = providerName
        self.spentCNY = max(0, spentCNY)
    }
}

public struct APIDailySpendPoint: Identifiable, Equatable, Sendable {
    public var id: String { dayKey }
    public let dayKey: String
    public let date: Date
    public let totalCNY: Double
    public let byProviderCNY: [String: Double]
    public let isToday: Bool

    public init(
        dayKey: String,
        date: Date,
        totalCNY: Double,
        byProviderCNY: [String: Double],
        isToday: Bool
    ) {
        self.dayKey = dayKey
        self.date = date
        self.totalCNY = totalCNY
        self.byProviderCNY = byProviderCNY
        self.isToday = isToday
    }
}

public struct APISpendSpikeAlert: Equatable, Sendable {
    public let dayKey: String
    public let todaySpendCNY: Double
    public let baselineDailyAvgCNY: Double
    public let multiplier: Double?
    public let topProvider: String?
    public let topProviderSpendCNY: Double
    public let title: String
    public let body: String

    public init(
        dayKey: String,
        todaySpendCNY: Double,
        baselineDailyAvgCNY: Double,
        multiplier: Double?,
        topProvider: String?,
        topProviderSpendCNY: Double,
        title: String,
        body: String
    ) {
        self.dayKey = dayKey
        self.todaySpendCNY = todaySpendCNY
        self.baselineDailyAvgCNY = baselineDailyAvgCNY
        self.multiplier = multiplier
        self.topProvider = topProvider
        self.topProviderSpendCNY = topProviderSpendCNY
        self.title = title
        self.body = body
    }
}

public struct APISpendTrendReport: Equatable, Sendable {
    public let days: [APIDailySpendPoint]
    public let todaySpendCNY: Double
    public let sevenDayBaselineAvgCNY: Double
    public let windowTotalCNY: Double
    public let peakDay: APIDailySpendPoint?
    public let spikeAlert: APISpendSpikeAlert?

    public init(
        days: [APIDailySpendPoint],
        todaySpendCNY: Double,
        sevenDayBaselineAvgCNY: Double,
        windowTotalCNY: Double,
        peakDay: APIDailySpendPoint?,
        spikeAlert: APISpendSpikeAlert?
    ) {
        self.days = days
        self.todaySpendCNY = todaySpendCNY
        self.sevenDayBaselineAvgCNY = sevenDayBaselineAvgCNY
        self.windowTotalCNY = windowTotalCNY
        self.peakDay = peakDay
        self.spikeAlert = spikeAlert
    }
}

/// Pure engine for 3.2: Daily API Spend Trend & Abnormal Spend Spike Sentinel.
public enum APISpendAnomalyEngine {
    public static func dayKey(for date: Date, calendar: Calendar = .current) -> String {
        let comps = calendar.dateComponents([.year, .month, .day], from: date)
        let y = comps.year ?? 2026
        let m = comps.month ?? 1
        let d = comps.day ?? 1
        return String(format: "%04d-%02d-%02d", y, m, d)
    }

    /// Infers API spend when a provider's direct balance drops between two consecutive readings.
    /// Balance increases (top-ups) are ignored. Keeps up to 45 rolling days of records.
    @discardableResult
    public static func recordBalanceDelta(
        previous: DirectAPIBalanceReading?,
        current: DirectAPIBalanceReading,
        settings: AppSettings,
        records: inout [APISpendBalanceDeltaRecord],
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> Double {
        guard let previous, previous.provider == current.provider else { return 0 }
        let prevCNY = previous.balanceInCNY(settings: settings)
        let currCNY = current.balanceInCNY(settings: settings)
        let delta = prevCNY - currCNY
        // Each reading becomes the next baseline, so discarding sub-cent drops loses
        // them permanently. Keep full precision here and round only for display.
        guard delta.isFinite, delta > 0 else { return 0 }

        let key = dayKey(for: now, calendar: calendar)
        let providerName = current.provider.title
        if let idx = records.firstIndex(where: { $0.dayKey == key && $0.providerName == providerName }) {
            records[idx].spentCNY += delta
        } else {
            records.append(APISpendBalanceDeltaRecord(dayKey: key, providerName: providerName, spentCNY: delta))
        }

        if let cutoffDate = calendar.date(byAdding: .day, value: -45, to: calendar.startOfDay(for: now)) {
            let cutoffKey = dayKey(for: cutoffDate, calendar: calendar)
            records.removeAll { $0.dayKey < cutoffKey }
        }
        return delta
    }

    public static func analyze(
        manualEntries: [APIBudgetManualEntry],
        balanceDeltas: [APISpendBalanceDeltaRecord] = [],
        monthlyLimitCNY: Double,
        windowDays: Int = 14,
        spikeMultiplier: Double = 2.0,
        minAbsoluteCNY: Double = 20,
        now: Date = Date(),
        calendar: Calendar = .current
    ) -> APISpendTrendReport {
        let clampedWindow = min(max(windowDays, 7), 30)
        let todayStart = calendar.startOfDay(for: now)
        let todayKey = dayKey(for: todayStart, calendar: calendar)

        var buckets: [String: [String: Double]] = [:]

        for entry in manualEntries where entry.amountCNY.isFinite && entry.amountCNY > 0 {
            let key = dayKey(for: entry.recordedAt, calendar: calendar)
            let name = entry.providerName.trimmingCharacters(in: .whitespacesAndNewlines)
            let label = name.isEmpty ? "其他 API" : name
            buckets[key, default: [:]][label, default: 0] += entry.amountCNY
        }

        for delta in balanceDeltas where delta.spentCNY.isFinite && delta.spentCNY > 0 {
            let name = delta.providerName.trimmingCharacters(in: .whitespacesAndNewlines)
            let label = name.isEmpty ? "直连 API" : name
            buckets[delta.dayKey, default: [:]][label, default: 0] += delta.spentCNY
        }

        var points: [APIDailySpendPoint] = []
        points.reserveCapacity(clampedWindow)
        for offset in stride(from: -(clampedWindow - 1), through: 0, by: 1) {
            let date = calendar.date(byAdding: .day, value: offset, to: todayStart) ?? todayStart
            let key = dayKey(for: date, calendar: calendar)
            let map = buckets[key] ?? [:]
            let total = map.values.reduce(0, +)
            points.append(APIDailySpendPoint(
                dayKey: key,
                date: date,
                totalCNY: total,
                byProviderCNY: map,
                isToday: key == todayKey
            ))
        }

        let todayPoint = points.last
        let todaySpend = todayPoint?.totalCNY ?? 0
        let priorSeven = points.dropLast().suffix(7)
        let priorSevenSum = priorSeven.reduce(0.0) { $0 + $1.totalCNY }
        let activePriorDays = priorSeven.filter { $0.totalCNY > 0 }.count
        let baselineAvg = activePriorDays > 0 ? (priorSevenSum / Double(max(activePriorDays, 3))) : 0

        let windowTotal = points.reduce(0.0) { $0 + $1.totalCNY }
        let peakDay = points.filter { $0.totalCNY > 0 }.max(by: { $0.totalCNY < $1.totalCNY })

        let safeLimit = max(monthlyLimitCNY.isFinite ? monthlyLimitCNY : 300, 1)
        let topProviderPair = todayPoint?.byProviderCNY.max(by: { $0.value < $1.value })
        let culpritText = topProviderPair.map { "主因：\($0.key)（¥\(String(format: "%.1f", $0.value))）" } ?? "请检查本机 Agent 或自动化脚本调用"

        var spikeAlert: APISpendSpikeAlert?
        if todaySpend >= minAbsoluteCNY {
            if baselineAvg > 0, (todaySpend / baselineAvg) >= spikeMultiplier {
                let mult = todaySpend / baselineAvg
                spikeAlert = APISpendSpikeAlert(
                    dayKey: todayKey,
                    todaySpendCNY: todaySpend,
                    baselineDailyAvgCNY: baselineAvg,
                    multiplier: mult,
                    topProvider: topProviderPair?.key,
                    topProviderSpendCNY: topProviderPair?.value ?? 0,
                    title: "API 单日消费异常飙升（\(String(format: "%.1f", mult))×）",
                    body: "今日 API 消费已达 ¥\(String(format: "%.1f", todaySpend))，为近 7 日均值（¥\(String(format: "%.1f", baselineAvg))）的 \(String(format: "%.1f", mult)) 倍；\(culpritText)。"
                )
            } else if baselineAvg == 0, todaySpend >= max(minAbsoluteCNY * 2.5, safeLimit * 0.35) {
                spikeAlert = APISpendSpikeAlert(
                    dayKey: todayKey,
                    todaySpendCNY: todaySpend,
                    baselineDailyAvgCNY: 0,
                    multiplier: nil,
                    topProvider: topProviderPair?.key,
                    topProviderSpendCNY: topProviderPair?.value ?? 0,
                    title: "API 单日消费过高预警",
                    body: "今日 API 消费已达 ¥\(String(format: "%.1f", todaySpend))，单日已占本月预算红线的 \(Int((todaySpend / safeLimit * 100).rounded()))%；\(culpritText)。"
                )
            }
        }

        return APISpendTrendReport(
            days: points,
            todaySpendCNY: todaySpend,
            sevenDayBaselineAvgCNY: baselineAvg,
            windowTotalCNY: windowTotal,
            peakDay: peakDay,
            spikeAlert: spikeAlert
        )
    }
}
