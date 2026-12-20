import Foundation

/// Statistical period for the local AI War Report card (annual or monthly).
public enum WarReportPeriod: Hashable, Codable, Sendable {
    case year(Int)
    case month(year: Int, month: Int)

    public var defaultTitle: String {
        switch self {
        case .year(let y):
            return "\(y) · AI 使用年报"
        case .month(let y, let m):
            return "\(y) 年 \(m) 月 · AI 战报"
        }
    }

    public var badgeText: String {
        switch self {
        case .year(let y):
            return "\(y) ANNUAL RECAP"
        case .month(let y, let m):
            return String(format: "%04d.%02d MONTHLY RECAP", y, m)
        }
    }

    /// Inclusive start day key ("YYYY-MM-DD") and inclusive end day key ("YYYY-MM-DD").
    public func dayKeyBounds(calendar: Calendar = .current) -> (start: String, end: String, totalDays: Int) {
        switch self {
        case .year(let y):
            let start = String(format: "%04d-01-01", y)
            let end = String(format: "%04d-12-31", y)
            let isLeap = (y % 4 == 0 && y % 100 != 0) || (y % 400 == 0)
            return (start, end, isLeap ? 366 : 365)
        case .month(let y, let rawM):
            let m = min(max(rawM, 1), 12)
            let start = String(format: "%04d-%02d-01", y, m)
            var comps = DateComponents()
            comps.year = y
            comps.month = m
            comps.day = 1
            let daysCount: Int
            if let date = calendar.date(from: comps),
               let range = calendar.range(of: .day, in: .month, for: date) {
                daysCount = range.count
            } else {
                daysCount = 30
            }
            let end = String(format: "%04d-%02d-%02d", y, m, daysCount)
            return (start, end, daysCount)
        }
    }

    public func contains(dayKey: String, calendar: Calendar = .current) -> Bool {
        let bounds = dayKeyBounds(calendar: calendar)
        return dayKey >= bounds.start && dayKey <= bounds.end
    }
}

/// Human-controlled privacy mode for financial figures on the share card.
public enum WarReportAmountMode: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case showAmount
    case shareOnly

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .showAmount: return "显示金额"
        case .shareOnly: return "仅显示占比（隐藏金额）"
        }
    }
}

/// Curated high-contrast accent palettes (>= 4.5:1 text contrast on card surfaces).
public enum WarReportAccentPreset: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case ocean
    case emerald
    case violet
    case amber
    case crimson
    case slate

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .ocean: return "静谧蓝"
        case .emerald: return "翡翠绿"
        case .violet: return "极客紫"
        case .amber: return "暖琥珀"
        case .crimson: return "朱砂红"
        case .slate: return "石青灰"
        }
    }

    public var accentHexLight: String {
        switch self {
        case .ocean: return "#1D4ED8"
        case .emerald: return "#047857"
        case .violet: return "#6D28D9"
        case .amber: return "#B45309"
        case .crimson: return "#BE123C"
        case .slate: return "#334155"
        }
    }

    public var accentHexDark: String {
        switch self {
        case .ocean: return "#60A5FA"
        case .emerald: return "#34D399"
        case .violet: return "#A78BFA"
        case .amber: return "#FBBF24"
        case .crimson: return "#FB7185"
        case .slate: return "#94A3B8"
        }
    }

    public var secondaryHexLight: String {
        switch self {
        case .ocean: return "#0EA5E9"
        case .emerald: return "#14B8A6"
        case .violet: return "#EC4899"
        case .amber: return "#F59E0B"
        case .crimson: return "#F97316"
        case .slate: return "#64748B"
        }
    }

    public var secondaryHexDark: String {
        switch self {
        case .ocean: return "#38BDF8"
        case .emerald: return "#2DD4BF"
        case .violet: return "#F472B6"
        case .amber: return "#FCD34D"
        case .crimson: return "#FB923C"
        case .slate: return "#CBD5E1"
        }
    }
}

public enum WarReportAppearance: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case light
    case dark

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .light: return "浅色"
        case .dark: return "深色"
        }
    }
}

/// Human-controlled options governing privacy, scope, narrative, and visual presentation.
public struct WarReportOptions: Equatable, Sendable {
    public static let maxTitleLength = 24
    public static let maxSignatureLength = 30

    public var period: WarReportPeriod
    public var currency: DisplayCurrency
    public var amountMode: WarReportAmountMode
    public var includedBuiltInSources: Set<GitHubCardSource>
    public var includedThirdPartyIDs: Set<String>
    public var showSelectionScopeFootnote: Bool
    public var customTitle: String?
    public var signature: String?
    public var hiddenTagIDs: Set<String>
    public var accent: WarReportAccentPreset
    public var appearance: WarReportAppearance
    public var theme: ShareCardTheme

    public var themeVariant: GitHubCardTheme { appearance == .dark ? .dark : .light }

    public init(
        period: WarReportPeriod,
        currency: DisplayCurrency = .cny,
        amountMode: WarReportAmountMode = .showAmount,
        includedBuiltInSources: Set<GitHubCardSource> = Set(GitHubCardSource.allCases),
        includedThirdPartyIDs: Set<String> = [],
        showSelectionScopeFootnote: Bool = true,
        customTitle: String? = nil,
        signature: String? = nil,
        hiddenTagIDs: Set<String> = [],
        accent: WarReportAccentPreset = .ocean,
        appearance: WarReportAppearance = .dark,
        theme: ShareCardTheme = .automatic
    ) {
        self.period = period
        self.currency = currency
        self.amountMode = amountMode
        self.includedBuiltInSources = includedBuiltInSources
        self.includedThirdPartyIDs = includedThirdPartyIDs
        self.showSelectionScopeFootnote = showSelectionScopeFootnote
        self.customTitle = customTitle
        self.signature = signature
        self.hiddenTagIDs = hiddenTagIDs
        self.accent = accent
        self.appearance = appearance
        self.theme = theme
    }

    public static func sanitizeText(_ raw: String?, maxLength: Int) -> String? {
        guard let raw else { return nil }
        let singleLine = raw
            .replacingOccurrences(of: "\r\n", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\t", with: " ")
            .filter { ch in
                !ch.unicodeScalars.contains(where: { CharacterSet.controlCharacters.contains($0) })
            }
            .trimmingCharacters(in: .whitespacesAndNewlines)
        guard !singleLine.isEmpty else { return nil }
        return String(singleLine.prefix(max(1, maxLength)))
    }
}

public struct WarReportAgentShare: Equatable, Identifiable, Sendable {
    public let id: String
    public let displayName: String
    public let tokens: Int64
    public let ratio: Double
    public let accentHexLight: String
    public let accentHexDark: String

    public init(
        id: String,
        displayName: String,
        tokens: Int64,
        ratio: Double,
        accentHexLight: String,
        accentHexDark: String
    ) {
        self.id = id
        self.displayName = displayName
        self.tokens = tokens
        self.ratio = ratio
        self.accentHexLight = accentHexLight
        self.accentHexDark = accentHexDark
    }
}

public struct WarReportStreakRange: Equatable, Sendable {
    public let days: Int
    public let startDate: String
    public let endDate: String

    public init(days: Int, startDate: String, endDate: String) {
        self.days = days
        self.startDate = startDate
        self.endDate = endDate
    }
}

public struct WarReportRhythm: Equatable, Sendable {
    public let peakHourRange: String?
    public let peakWeekdayLabel: String?
    public let fiveHourHitCount: Int

    public init(peakHourRange: String?, peakWeekdayLabel: String?, fiveHourHitCount: Int) {
        self.peakHourRange = peakHourRange
        self.peakWeekdayLabel = peakWeekdayLabel
        self.fiveHourHitCount = fiveHourHitCount
    }
}

public struct WarReportFactTag: Equatable, Identifiable, Sendable {
    public let id: String
    public let text: String

    public init(id: String, text: String) {
        self.id = id
        self.text = text
    }
}

public struct WarReportDayPoint: Equatable, Identifiable, Sendable {
    public var id: String { date }
    public let date: String
    public let tokens: Int64

    public init(date: String, tokens: Int64) {
        self.date = date
        self.tokens = tokens
    }
}

public struct WarReportBusiestDay: Equatable, Sendable {
    public let date: String
    public let tokens: Int64

    public init(date: String, tokens: Int64) {
        self.date = date
        self.tokens = tokens
    }
}

/// Pure computed snapshot ready to be rendered directly by `WarReportCardView`.
public struct WarReportMetrics: Equatable, Sendable {
    public let period: WarReportPeriod
    public let resolvedTitle: String
    public let resolvedSignature: String?
    public let totalTokens: Int64
    public let activeDays: Int
    public let totalDaysInScope: Int
    public let selectedAgentCount: Int
    public let totalAvailableAgentCount: Int
    /// Strictly `nil` when `amountMode == .shareOnly`.
    public let cost: Decimal?
    public let costSourceLabel: String?
    public let formattedCost: String?
    public let exchangeRateNote: String?
    public let agentShares: [WarReportAgentShare]
    public let busiestDay: WarReportBusiestDay?
    public let longestStreak: WarReportStreakRange?
    public let rhythm: WarReportRhythm
    public let chartSeries: [WarReportDayPoint]
    public let coverageEnd: Date
    public let coverageLabel: String
    public let selectionFootnote: String?
    public let allFactTags: [WarReportFactTag]
    public let visibleFactTags: [WarReportFactTag]
}

/// Pure, deterministic calculator for local annual & monthly AI War Reports.
/// Zero AI calls, zero file I/O, exact Decimal currency math.
public enum WarReportCalculator {
    public static func compute(
        records: [GitHubCardDailyRecord],
        availableBuiltIn: [GitHubCardSource] = GitHubCardSource.allCases,
        availableThirdParty: [GitHubCardThirdPartyAgent] = [],
        ledgerActualCostUSD: Decimal? = nil,
        observations: [CodexQuotaObservation] = [],
        usages: [Usage] = [],
        settings: AppSettings = AppSettings(),
        options: WarReportOptions,
        calendar: Calendar = .current,
        now: Date = Date()
    ) -> WarReportMetrics? {
        let bounds = options.period.dayKeyBounds(calendar: calendar)
        let todayKey = dayKey(for: now, calendar: calendar)
        let effectiveEndKey = min(bounds.end, todayKey)

        // Filter records strictly inside the requested period (and <= todayKey to avoid future records).
        let scopedRecords = records
            .filter { $0.date >= bounds.start && $0.date <= effectiveEndKey }
            .sorted { $0.date < $1.date }

        let selectedBuiltIn = availableBuiltIn.filter { options.includedBuiltInSources.contains($0) }
        let selectedThirdParty = availableThirdParty.filter { options.includedThirdPartyIDs.contains($0.id) }
        let selectedThirdPartyIDs = selectedThirdParty.map(\.id)
        let includesAllSources = selectedBuiltIn.count == GitHubCardSource.allCases.count
            && selectedThirdParty.count == availableThirdParty.count
        let selectedCount = selectedBuiltIn.count + selectedThirdParty.count
        let totalAvailableCount = availableBuiltIn.count + availableThirdParty.count

        // Accumulate per-agent and per-day totals strictly over the user's selected agents.
        var builtInTotals: [GitHubCardSource: Int64] = [:]
        var thirdPartyTotals: [String: Int64] = [:]
        var dayTotals: [String: Int64] = [:]
        var estimatedCostUSD = Decimal(0)
        var hasIncompletePricing = false

        for rec in scopedRecords {
            var daySum: Int64 = 0
            for src in selectedBuiltIn {
                let t = max(0, rec.tokens(for: src))
                if t > 0 {
                    builtInTotals[src] = addGitHubCardTokens(builtInTotals[src] ?? 0, t)
                    daySum = addGitHubCardTokens(daySum, t)
                }
            }
            for tp in selectedThirdParty {
                let t = rec.tokens(forThirdParty: tp.id)
                if t > 0 {
                    thirdPartyTotals[tp.id] = addGitHubCardTokens(thirdPartyTotals[tp.id] ?? 0, t)
                    daySum = addGitHubCardTokens(daySum, t)
                }
            }
            if daySum > 0 {
                dayTotals[rec.date] = addGitHubCardTokens(dayTotals[rec.date] ?? 0, daySum)
                if options.amountMode == .showAmount {
                    let estimate = rec.estimate(
                        sources: selectedBuiltIn, thirdPartyIDs: selectedThirdPartyIDs,
                        allowsLegacyTotal: includesAllSources
                    )
                    if let usd = estimate.usd, let amount = Decimal(string: String(format: "%.6f", usd)) {
                        estimatedCostUSD += amount
                    }
                    if let priced = estimate.pricedTokens, priced < daySum { hasIncompletePricing = true }
                }
            }
        }

        let totalTokens = dayTotals.values.reduce(Int64(0), addGitHubCardTokens)
        guard totalTokens > 0 else { return nil }

        // Build normalized agent shares (guaranteed sum == 1.0 over selected agents with tokens > 0).
        struct RawShare {
            let id: String
            let name: String
            let tokens: Int64
            let lightHex: String
            let darkHex: String
        }
        var rawShares: [RawShare] = []
        for src in selectedBuiltIn {
            let t = builtInTotals[src] ?? 0
            if t > 0 {
                rawShares.append(.init(
                    id: src.id,
                    name: src.displayName,
                    tokens: t,
                    lightHex: src.accentHexLight,
                    darkHex: src.accentHexDark
                ))
            }
        }
        for (index, tp) in selectedThirdParty.enumerated() {
            let t = thirdPartyTotals[tp.id] ?? 0
            if t > 0 {
                rawShares.append(.init(
                    id: tp.id,
                    name: GitHubCardSVGRenderer.publicToolName(for: tp.id, index: index, language: .zhHans),
                    tokens: t,
                    lightHex: tp.accentHexLight,
                    darkHex: tp.accentHexDark
                ))
            }
        }
        rawShares.sort { lhs, rhs in
            if lhs.tokens != rhs.tokens { return lhs.tokens > rhs.tokens }
            return lhs.name < rhs.name
        }

        let shareTotal = rawShares.reduce(0.0) { $0 + Double($1.tokens) }
        var agentShares: [WarReportAgentShare] = []
        var runningRatio = 0.0
        for (idx, item) in rawShares.enumerated() {
            let ratio: Double
            if idx == rawShares.count - 1 {
                ratio = max(0.0, 1.0 - runningRatio)
            } else {
                ratio = Double(item.tokens) / shareTotal
                runningRatio += ratio
            }
            agentShares.append(WarReportAgentShare(
                id: item.id,
                displayName: item.name,
                tokens: item.tokens,
                ratio: ratio,
                accentHexLight: item.lightHex,
                accentHexDark: item.darkHex
            ))
        }

        // Busiest day & longest streak (clamped inside period).
        let sortedDays = dayTotals.keys.sorted()
        let activeDays = sortedDays.count
        let busiestDay: WarReportBusiestDay? = sortedDays
            .max { lhs, rhs in
                let lt = dayTotals[lhs] ?? 0
                let rt = dayTotals[rhs] ?? 0
                return lt == rt ? lhs > rhs : lt < rt
            }
            .map { WarReportBusiestDay(date: $0, tokens: dayTotals[$0] ?? 0) }

        let longestStreak = computeLongestStreak(activeDayKeys: sortedDays, calendar: calendar)

        let rhythm = computeRhythm(
            dayTotals: dayTotals,
            codexObservations: selectedBuiltIn.contains(.codex) ? observations : [],
            startDay: bounds.start,
            endDay: effectiveEndKey,
            now: now,
            calendar: calendar
        )

        // Chart series: for year, bucket by month (12 bars); for month, daily bars (up to 31 bars).
        let chartSeries = buildChartSeries(
            dayTotals: dayTotals,
            period: options.period,
            bounds: bounds,
            calendar: calendar
        )

        // Financial figures: strictly nil when `amountMode == .shareOnly`.
        let resolvedCost: Decimal?
        let costSourceLabel: String?
        let formattedCost: String?
        let exchangeRateNote: String?

        switch options.amountMode {
        case .shareOnly:
            resolvedCost = nil
            costSourceLabel = nil
            formattedCost = nil
            exchangeRateNote = nil
        case .showAmount:
            let baseUSD: Decimal?
            let label: String?
            if let actual = ledgerActualCostUSD, actual > 0 {
                baseUSD = actual
                label = "账本实付折算"
            } else if estimatedCostUSD > 0 {
                baseUSD = estimatedCostUSD
                label = hasIncompletePricing ? "部分 API 等值估算" : "API 等值估算"
            } else {
                baseUSD = nil
                label = nil
            }
            if let usd = baseUSD {
                let converted = convertUSDDecimal(usd, to: options.currency, settings: settings)
                resolvedCost = converted.amount
                costSourceLabel = label
                formattedCost = formatDecimalCurrency(converted.amount, currency: converted.currency)
                exchangeRateNote = converted.rateNote
            } else {
                resolvedCost = nil
                costSourceLabel = nil
                formattedCost = nil
                exchangeRateNote = nil
            }
        }

        // Coverage end & ongoing period wording.
        let periodEndDate = parseDayKey(bounds.end, calendar: calendar) ?? now
        let isOngoing = todayKey >= bounds.start && todayKey < bounds.end
        let coverageEnd = isOngoing ? now : periodEndDate
        let coverageLabel: String
        if isOngoing {
            let comps = calendar.dateComponents([.month, .day], from: now)
            coverageLabel = String(format: "截至 %02d-%02d", comps.month ?? 1, comps.day ?? 1)
        } else {
            switch options.period {
            case .year(let y): coverageLabel = "\(y) 全年统计"
            case .month(let y, let m): coverageLabel = String(format: "%04d-%02d 全月", y, m)
            }
        }

        // Honest selection scope footnote when a subset is chosen.
        let selectionFootnote: String?
        if options.showSelectionScopeFootnote && totalAvailableCount > 0 && selectedCount < totalAvailableCount {
            selectionFootnote = "统计范围：已选 \(selectedCount) / \(totalAvailableCount) 个 Agent"
        } else {
            selectionFootnote = nil
        }

        // Rule-generated objective fact tags (zero AI flattery, strictly no currency symbols or spend figures).
        var factTags: [WarReportFactTag] = []
        if let primary = agentShares.first {
            let pct = Int((primary.ratio * 100).rounded())
            factTags.append(.init(id: "primary-agent", text: "主力 \(primary.displayName) \(pct)%"))
        }
        if let streak = longestStreak, streak.days >= 2 {
            factTags.append(.init(id: "longest-streak", text: "最长连续 \(streak.days) 天"))
        }
        if let peakHour = rhythm.peakHourRange {
            factTags.append(.init(id: "peak-hour", text: "高峰时段 \(peakHour)"))
        }
        if let peakDay = busiestDay {
            factTags.append(.init(id: "peak-day", text: "单日最高 \(formatCompactTokens(peakDay.tokens))"))
        }
        if let weekday = rhythm.peakWeekdayLabel {
            factTags.append(.init(id: "peak-weekday", text: "最活跃 \(weekday)"))
        }
        if rhythm.fiveHourHitCount > 0 {
            factTags.append(.init(id: "five-hour-hits", text: "5h 触顶 \(rhythm.fiveHourHitCount) 次"))
        }

        let visibleTags = factTags.filter { !options.hiddenTagIDs.contains($0.id) }
        let resolvedTitle = WarReportOptions.sanitizeText(options.customTitle, maxLength: WarReportOptions.maxTitleLength)
            ?? options.period.defaultTitle
        let resolvedSignature = WarReportOptions.sanitizeText(options.signature, maxLength: WarReportOptions.maxSignatureLength)

        let totalDaysInScope: Int
        if isOngoing, let startDate = parseDayKey(bounds.start, calendar: calendar) {
            let diff = calendar.dateComponents([.day], from: calendar.startOfDay(for: startDate), to: calendar.startOfDay(for: now)).day ?? 0
            totalDaysInScope = max(1, diff + 1)
        } else {
            totalDaysInScope = bounds.totalDays
        }

        return WarReportMetrics(
            period: options.period,
            resolvedTitle: resolvedTitle,
            resolvedSignature: resolvedSignature,
            totalTokens: totalTokens,
            activeDays: activeDays,
            totalDaysInScope: totalDaysInScope,
            selectedAgentCount: selectedCount,
            totalAvailableAgentCount: totalAvailableCount,
            cost: resolvedCost,
            costSourceLabel: costSourceLabel,
            formattedCost: formattedCost,
            exchangeRateNote: exchangeRateNote,
            agentShares: agentShares,
            busiestDay: busiestDay,
            longestStreak: longestStreak,
            rhythm: rhythm,
            chartSeries: chartSeries,
            coverageEnd: coverageEnd,
            coverageLabel: coverageLabel,
            selectionFootnote: selectionFootnote,
            allFactTags: factTags,
            visibleFactTags: visibleTags
        )
    }

    // MARK: - Formatting & Decimal Currency Conversion

    public static func formatCompactTokens(_ value: Int64) -> String {
        let absVal = Double(max(0, value))
        if absVal >= 1_000_000_000 {
            return String(format: "%.2fB", absVal / 1_000_000_000)
        }
        if absVal >= 1_000_000 {
            return String(format: "%.1fM", absVal / 1_000_000)
        }
        if absVal >= 1_000 {
            return String(format: "%.1fK", absVal / 1_000)
        }
        return "\(max(0, value))"
    }

    private static func convertUSDDecimal(
        _ usd: Decimal,
        to target: DisplayCurrency,
        settings: AppSettings
    ) -> (amount: Decimal, currency: DisplayCurrency, rateNote: String?) {
        let code = target.code
        if code == "USD" {
            return (roundDecimal(usd, scale: 2), target, nil)
        }
        guard let rateDouble = Finance.ratePerUSD(for: code, settings: settings),
              rateDouble.isFinite, rateDouble > 0,
              let rate = Decimal(string: String(format: "%.6f", rateDouble)) else {
            return (roundDecimal(usd, scale: 2), .usd, "汇率缺失，回退 USD")
        }
        let scale = target.zeroFractionDigits ? 0 : 2
        let converted = roundDecimal(usd * rate, scale: scale)
        let rateFormatted = String(format: target.zeroFractionDigits ? "%.2f" : "%.2f", rateDouble)
        return (converted, target, "按 1 USD ≈ \(target.resolvedSymbol)\(rateFormatted)")
    }

    private static func roundDecimal(_ value: Decimal, scale: Int) -> Decimal {
        var input = value
        var output = Decimal()
        NSDecimalRound(&output, &input, scale, .plain)
        return output
    }

    private static func formatDecimalCurrency(_ value: Decimal, currency: DisplayCurrency) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.usesGroupingSeparator = true
        formatter.minimumFractionDigits = currency.zeroFractionDigits ? 0 : 2
        formatter.maximumFractionDigits = currency.zeroFractionDigits ? 0 : 2
        let numStr = formatter.string(from: value as NSDecimalNumber) ?? "\(value)"
        return "\(currency.resolvedSymbol)\(numStr)"
    }

    // MARK: - Calendar & Streak Helpers

    static func dayKey(for date: Date, calendar: Calendar) -> String {
        let c = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", c.year ?? 2026, c.month ?? 1, c.day ?? 1)
    }

    static func parseDayKey(_ key: String, calendar: Calendar) -> Date? {
        let parts = key.split(separator: "-")
        guard parts.count == 3,
              let y = Int(parts[0]), let m = Int(parts[1]), let d = Int(parts[2]) else { return nil }
        var comps = DateComponents()
        comps.year = y
        comps.month = m
        comps.day = d
        comps.hour = 12 // Noon avoids DST midnight shifts
        return calendar.date(from: comps)
    }

    private static func computeLongestStreak(activeDayKeys: [String], calendar: Calendar) -> WarReportStreakRange? {
        guard !activeDayKeys.isEmpty else { return nil }
        var bestLen = 1
        var bestStart = activeDayKeys[0]
        var bestEnd = activeDayKeys[0]

        var curLen = 1
        var curStart = activeDayKeys[0]
        var prevDate = parseDayKey(activeDayKeys[0], calendar: calendar)

        for idx in 1..<activeDayKeys.count {
            let key = activeDayKeys[idx]
            let nextDate = parseDayKey(key, calendar: calendar)
            let isConsecutive: Bool
            if let prev = prevDate, let next = nextDate,
               let expected = calendar.date(byAdding: .day, value: 1, to: prev) {
                isConsecutive = calendar.isDate(expected, inSameDayAs: next)
            } else {
                isConsecutive = false
            }

            if isConsecutive {
                curLen += 1
            } else {
                curLen = 1
                curStart = key
            }
            if curLen > bestLen || (curLen == bestLen && key > bestEnd) {
                bestLen = curLen
                bestStart = curStart
                bestEnd = key
            }
            prevDate = nextDate
        }
        return WarReportStreakRange(days: bestLen, startDate: bestStart, endDate: bestEnd)
    }

    private static func computeRhythm(
        dayTotals: [String: Int64],
        codexObservations: [CodexQuotaObservation],
        startDay: String,
        endDay: String,
        now: Date,
        calendar: Calendar
    ) -> WarReportRhythm {
        var hourBuckets = Array(repeating: 0, count: 24)
        var hitWindows: Set<Double> = []

        for obs in codexObservations where obs.isStructurallyValid && obs.reportedAt <= now {
            let dk = dayKey(for: obs.reportedAt, calendar: calendar)
            guard dk >= startDay, dk <= endDay else { continue }
            let h = calendar.component(.hour, from: obs.reportedAt)
            if (0..<24).contains(h) {
                hourBuckets[h] += 1
            }
            if obs.kind == .primary, obs.durationMinutes == 300, obs.remainingPercent == 0 {
                hitWindows.insert((obs.resetsAt.timeIntervalSince1970 / 60).rounded(.down))
            }
        }

        // Find peak 2-hour contiguous block for clean readability (e.g. 21:00–23:00)
        var peakHourRange: String?
        if hourBuckets.contains(where: { $0 > 0 }) {
            var bestStart = 0
            var bestSum = -1
            for start in 0..<24 {
                let sum = hourBuckets[start] + hourBuckets[(start + 1) % 24]
                if sum > bestSum {
                    bestSum = sum
                    bestStart = start
                }
            }
            let endHour = (bestStart + 2) % 24
            peakHourRange = String(format: "%02d:00–%02d:00", bestStart, endHour)
        }

        // Peak weekday by total tokens across the period
        var weekdayTotals: [Int: Int64] = [:]
        for (dk, tokens) in dayTotals {
            guard let date = parseDayKey(dk, calendar: calendar) else { continue }
            let wd = calendar.component(.weekday, from: date)
            weekdayTotals[wd] = addGitHubCardTokens(weekdayTotals[wd] ?? 0, tokens)
        }
        let weekdayNames = [1: "周日", 2: "周一", 3: "周二", 4: "周三", 5: "周四", 6: "周五", 7: "周六"]
        let peakWeekdayLabel = weekdayTotals
            .max { lhs, rhs in lhs.value == rhs.value ? lhs.key > rhs.key : lhs.value < rhs.value }
            .flatMap { weekdayNames[$0.key] }

        return WarReportRhythm(
            peakHourRange: peakHourRange,
            peakWeekdayLabel: peakWeekdayLabel,
            fiveHourHitCount: hitWindows.count
        )
    }

    private static func buildChartSeries(
        dayTotals: [String: Int64],
        period: WarReportPeriod,
        bounds: (start: String, end: String, totalDays: Int),
        calendar: Calendar
    ) -> [WarReportDayPoint] {
        switch period {
        case .year(let y):
            var monthly = Array(repeating: Int64(0), count: 12)
            for (dk, tokens) in dayTotals {
                let parts = dk.split(separator: "-")
                if parts.count == 3, let m = Int(parts[1]), (1...12).contains(m) {
                    monthly[m - 1] = addGitHubCardTokens(monthly[m - 1], tokens)
                }
            }
            return (1...12).map { m in
                WarReportDayPoint(date: String(format: "%04d-%02d", y, m), tokens: monthly[m - 1])
            }
        case .month(let y, let rawM):
            let m = min(max(rawM, 1), 12)
            return (1...bounds.totalDays).map { d in
                let dk = String(format: "%04d-%02d-%02d", y, m, d)
                return WarReportDayPoint(date: dk, tokens: dayTotals[dk] ?? 0)
            }
        }
    }
}
