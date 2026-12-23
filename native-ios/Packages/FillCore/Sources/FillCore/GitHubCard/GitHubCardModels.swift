import Foundation

func addGitHubCardTokens(_ left: Int64, _ right: Int64) -> Int64 {
    let (sum, overflow) = max(0, left).addingReportingOverflow(max(0, right))
    return overflow ? Int64.max : sum
}

public enum GitHubCardSource: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case claudeCode = "claude_code"
    case codex = "codex"
    case geminiCLI = "gemini_cli"
    case cursor = "cursor"
    case antigravity = "antigravity"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .claudeCode: return "Claude Code"
        case .codex: return "Codex"
        case .geminiCLI: return "Gemini CLI"
        case .cursor: return "Cursor"
        case .antigravity: return "Antigravity"
        }
    }

    public var accentHexLight: String {
        switch self {
        case .claudeCode: return "#D97757"
        case .codex: return "#10A37F"
        case .geminiCLI: return "#2468BA"
        case .cursor: return "#6E56CF"
        case .antigravity: return "#087F6B"
        }
    }

    public var accentHexDark: String {
        switch self {
        case .claudeCode: return "#E89275"
        case .codex: return "#3CD1A9"
        case .geminiCLI: return "#5B9BF0"
        case .cursor: return "#9C87F5"
        case .antigravity: return "#62DFC2"
        }
    }

    public init?(devTaskSource: DevTaskSource) {
        switch devTaskSource {
        case .claudeCode: self = .claudeCode
        case .codex: self = .codex
        case .geminiCLI: self = .geminiCLI
        case .cursor: self = .cursor
        case .antigravity: self = .antigravity
        case .thirdParty: return nil
        }
    }
}

/// Descriptor for a dynamically connected third-party Agent (e.g. DeepSeek Harness, Qwen Code)
/// so it renders alongside the 5 built-in Agents in GitHub Profile Cards.
public struct GitHubCardThirdPartyAgent: Codable, Equatable, Hashable, Sendable, Identifiable {
    public let id: String
    public let displayName: String

    public init(id: String, displayName: String? = nil) {
        self.id = id
        let trimmed = displayName?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        self.displayName = trimmed.isEmpty ? Self.fallbackDisplayName(for: id) : trimmed
    }

    public var accentHexLight: String { Self.palette(for: id).light }
    public var accentHexDark: String { Self.palette(for: id).dark }

    private static func fallbackDisplayName(for id: String) -> String {
        if let identity = AgentIdentity(source: id) { return identity.displayName }
        return id.split(separator: "-")
            .map { part in
                let s = String(part)
                if s.lowercased() == "deepseek" { return "DeepSeek" }
                if s.lowercased() == "cli" { return "CLI" }
                if s.lowercased() == "ai" { return "AI" }
                return s.prefix(1).uppercased() + s.dropFirst()
            }
            .joined(separator: " ")
    }

    private static func palette(for id: String) -> (light: String, dark: String) {
        let lower = id.lowercased()
        if lower.contains("deepseek") { return ("#4D6BFE", "#7C93FF") }
        if lower.contains("qwen") { return ("#635BFF", "#938CFF") }
        if lower.contains("minimax") { return ("#E11D48", "#FB7185") }
        if lower.contains("workbuddy") { return ("#0D9488", "#2DD4BF") }
        let swatches: [(String, String)] = [
            ("#2563EB", "#60A5FA"),
            ("#0F766E", "#2DD4BF"),
            ("#B45309", "#F59E0B"),
            ("#7C3AED", "#A78BFA"),
            ("#BE185D", "#F472B6"),
            ("#047857", "#34D399")
        ]
        var hash: UInt64 = 14_695_981_039_346_656_037
        for byte in lower.utf8 {
            hash ^= UInt64(byte)
            hash &*= 1_099_511_628_211
        }
        return swatches[Int(hash % UInt64(swatches.count))]
    }
}

public struct GitHubCardCustomSourceTotal: Equatable, Sendable, Identifiable {
    public let id: String
    public let displayName: String
    public let tokens: Int64
    public let accentHexLight: String
    public let accentHexDark: String

    public init(
        id: String,
        displayName: String,
        tokens: Int64,
        accentHexLight: String,
        accentHexDark: String
    ) {
        self.id = id
        self.displayName = displayName
        self.tokens = max(0, tokens)
        self.accentHexLight = accentHexLight
        self.accentHexDark = accentHexDark
    }
}

public enum GitHubCardAccentTheme: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case ocean
    case emerald
    case violet
    case amber

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .ocean: return "静谧蓝"
        case .emerald: return "翡翠绿"
        case .violet: return "极客紫"
        case .amber: return "暖琥珀"
        }
    }

    public var accentHexLight: String {
        switch self {
        case .ocean: return "#2468BA"
        case .emerald: return "#1A7F37"
        case .violet: return "#6E56CF"
        case .amber: return "#C2670A"
        }
    }

    public var accentHexDark: String {
        switch self {
        case .ocean: return "#5B9BF0"
        case .emerald: return "#3FB950"
        case .violet: return "#9C87F5"
        case .amber: return "#F59E0B"
        }
    }

    public func heatmapPalette(for theme: GitHubCardTheme) -> [String] {
        switch (self, theme) {
        case (.ocean, .light):
            return ["#EBEDF0", "#C6DCF7", "#8AB8EE", "#4E8EE0", "#2468BA"]
        case (.ocean, .dark):
            return ["#1E2430", "#1C3659", "#24528A", "#3875C4", "#5B9BF0"]
        case (.emerald, .light):
            return ["#EBEDF0", "#9BE9A8", "#40C463", "#30A14E", "#216E39"]
        case (.emerald, .dark):
            return ["#1E2430", "#0E4429", "#006D32", "#26A641", "#39D353"]
        case (.violet, .light):
            return ["#EBEDF0", "#DDD6FE", "#B7A6FB", "#8B6FF0", "#6E56CF"]
        case (.violet, .dark):
            return ["#1E2430", "#2E235C", "#4A3692", "#7257D4", "#9C87F5"]
        case (.amber, .light):
            return ["#EBEDF0", "#FDE68A", "#FBBF24", "#D97706", "#B45309"]
        case (.amber, .dark):
            return ["#1E2430", "#4A2E0B", "#7C460E", "#B86610", "#F59E0B"]
        }
    }
}

public enum GitHubCardDailyChartStyle: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case bars
    case heatmap

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .bars: return "柱状图"
        case .heatmap: return "热力格子"
        }
    }
}

public enum GitHubCardLanguage: String, Codable, CaseIterable, Hashable, Sendable, Identifiable {
    case zhHans = "zh-Hans"
    case en = "en"

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .zhHans: return "简体中文"
        case .en: return "English"
        }
    }
}

/// Automatic follows the light/dark variant. Named designs always use their own appearance.
public enum ShareCardTheme: String, Codable, CaseIterable, Identifiable, Sendable {
    case automatic, christmas, light, dark, blue, pink

    public var id: String { rawValue }

    public var displayName: String {
        switch self {
        case .automatic: return "自动"
        case .christmas: return "圣诞"
        case .light: return "浅色"
        case .dark: return "深色"
        case .blue: return "蓝色"
        case .pink: return "粉色"
        }
    }

    public var symbol: String {
        switch self {
        case .automatic: return "circle.lefthalf.filled"
        case .christmas: return "snowflake"
        case .light: return "sun.max"
        case .dark: return "moon.stars"
        case .blue: return "water.waves"
        case .pink: return "circle.hexagongrid"
        }
    }

    public func reportPalette(for variant: GitHubCardTheme) -> ShareCardPalette {
        switch self {
        case .dark, .christmas:
            return .init("#121212","#121212","#1C1C1C","#363636","#F2F2F2","#ADADAD","#EAEAEA","#ABABAB",
                         ["#252525","#474747","#777777","#BBBBBB","#EEEEEE"])
        case .light, .pink:
            return .init("#F5F2EB","#F5F2EB","#EDE9DF","#D6D0C4","#1E1C18","#645F54","#36332B","#797366",
                         ["#E4E0D7","#C0BAAE","#928C80","#625C53","#26231E"])
        case .blue:
            return .init("#0D1B2A","#0D1B2A","#142639","#2F485F","#E2ECF7","#9DB6CF","#D4E6FA","#88A3BD",
                         ["#1E354F","#385675","#6286AA","#A7C4E2","#E2ECF7"])
        case .automatic:
            return palette(for: variant, accent: .ocean)
        }
    }

    public func appearance(for variant: GitHubCardTheme) -> GitHubCardTheme {
        switch self {
        case .automatic: return variant
        case .christmas, .dark: return .dark
        case .light, .blue, .pink: return .light
        }
    }

    /// A GitHub profile always ships a pair. Keep the visual identity of each
    /// design while giving visitors a matching, readable light and dark variant.
    /// Standalone reports and single-image exports keep their original palettes.
    public func profilePalette(for variant: GitHubCardTheme, accent: GitHubCardAccentTheme = .ocean) -> ShareCardPalette {
        switch (self, variant) {
        case (.christmas, .light):
            return .init("#FFFEF6", "#EFEEDD", "#F3F1E4", "#CBD7C8", "#10362B", "#4D6355",
                         "#166148", "#B53E42", ["#D8E1D5", "#B6CDB8", "#77A589", "#438765", "#146447"])
        case (.light, .dark):
            return .init("#131D1A", "#202A23", "#27332C", "#414F46", "#F5F3E8", "#C4CFC5",
                         "#A6DCBE", "#E0B27E", ["#35463C", "#426854", "#5A8F72", "#7DB496", "#A6DCBE"])
        case (.dark, .light):
            return .init("#FBFCFF", "#E7EFF9", "#EDF1FB", "#CFD8EB", "#172340", "#4B5873",
                         "#146576", "#6F5ECB", ["#DAE3F2", "#BCCFDF", "#8AB5C9", "#5490A3", "#165F75"])
        case (.blue, .dark):
            return .init("#0A1830", "#122F4D", "#163352", "#2E5075", "#ECF6FF", "#B5CFE8",
                         "#88CDFF", "#5FD5E9", ["#233D60", "#215486", "#2E74B0", "#539FDF", "#92D2FF"])
        case (.pink, .dark):
            return .init("#28141F", "#422238", "#48263C", "#6E3D57", "#FFF3F7", "#EAC4D5",
                         "#FFACCA", "#E49ADC", ["#553049", "#804562", "#A56180", "#D587A9", "#FFB4D1"])
        default:
            return palette(for: variant, accent: accent)
        }
    }

    public func palette(for variant: GitHubCardTheme, accent: GitHubCardAccentTheme = .ocean) -> ShareCardPalette {
        switch self {
        case .automatic:
            // The original default is serialized as "ocean". A saved custom
            // accent still renders as selected. New/default cards use ink.
            if accent == .ocean {
                if variant == .light {
                    return .init("#FFFFFF", "#F8F8F8", "#F3F3F3", "#E0E0E0", "#161616", "#585858",
                                 "#484848", "#888888", ["#EDEDED", "#C8C8C8", "#939393", "#575757", "#161616"])
                }
                return .init("#0E1015", "#1B1B1B", "#242424", "#3D3D3D", "#FAFAFA", "#C2C2C2",
                             "#BDBDBD", "#858585", ["#262626", "#4D4D4D", "#808080", "#B9B9B9", "#FAFAFA"])
            }
            if variant == .light {
                return .init("#FFFFFF", "#F7FAFC", "#F1F5F9", "#DCE4ED", "#141D2E", "#47576A",
                             accent.accentHexLight, "#15675F", accent.heatmapPalette(for: .light))
            }
            return .init("#0E1015", "#161C28", "#192230", "#29364A", "#F3F6FC", "#BBC8DA",
                         accent.accentHexDark, "#77DBC7", accent.heatmapPalette(for: .dark))
        case .christmas:
            return .init("#0B2D27", "#173F34", "#16453A", "#416C5E", "#FFF5DC", "#D6DFCF",
                         "#F5CF84", "#D9575B", ["#285248", "#596F60", "#B36D62", "#E69C80", "#F5CF84"])
        case .light:
            return .init("#FFFEF9", "#F1EDDF", "#F1EFE6", "#DCD6C2", "#27312A", "#4E5B52",
                         "#306452", "#BC8A54", ["#E6E7DB", "#C8DAC4", "#96BC9B", "#5D9477", "#306452"])
        case .dark:
            return .init("#101421", "#171D2E", "#1D2538", "#344059", "#F0F3FF", "#B8C3DA",
                         "#9FDDE3", "#998AF4", ["#293349", "#354D68", "#476D8C", "#69A7B5", "#9FDDE3"])
        case .blue:
            return .init("#EAF4FE", "#D0E7FE", "#DCECFB", "#ADCDEF", "#102F55", "#375980",
                         "#0A54B1", "#39A7CF", ["#D0E4FC", "#ADD4FE", "#75B5F5", "#358BE3", "#1263BD"])
        case .pink:
            return .init("#FFF2F5", "#F9DAE7", "#FBE3EC", "#E9BDCF", "#491D38", "#79506A",
                         "#A12657", "#C575A9", ["#F5D8E6", "#F1BBD1", "#E58BB1", "#CD5E93", "#A12657"])
        }
    }
}

public struct ShareCardPalette: Sendable {
    public let background: String
    public let backgroundEnd: String
    public let surface: String
    public let border: String
    public let ink: String
    public let muted: String
    public let accent: String
    public let secondaryAccent: String
    public let heatmap: [String]

    fileprivate init(
        _ background: String, _ backgroundEnd: String, _ surface: String, _ border: String,
        _ ink: String, _ muted: String, _ accent: String, _ secondaryAccent: String, _ heatmap: [String]
    ) {
        self.background = background
        self.backgroundEnd = backgroundEnd
        self.surface = surface
        self.border = border
        self.ink = ink
        self.muted = muted
        self.accent = accent
        self.secondaryAccent = secondaryAccent
        self.heatmap = heatmap
    }
}

public enum GitHubCardPublishScope: String, Codable, CaseIterable, Identifiable, Sendable {
    case images
    case imagesAndJSONL

    public var id: String { rawValue }
    public var includesJSONL: Bool { self == .imagesAndJSONL }
}

/// Currency override choice for the GitHub Profile Card's "Equivalent API Value" metric.
public enum GitHubCardCurrencyChoice: Codable, Equatable, Hashable, Sendable {
    case followApp
    case fixed(DisplayCurrency)

    public func resolved(for settings: AppSettings) -> DisplayCurrency {
        switch self {
        case .followApp: return settings.effectiveDisplayCurrency
        case .fixed(let currency): return currency
        }
    }
}

/// The same presentation scope is used for the cards and the optional public JSONL.
public struct GitHubCardRenderOptions: Codable, Equatable, Sendable {
    public static let minWindowDays = 7
    public static let maxWindowDays = 180
    public static let defaultWindowDays = 60
    public static let presetWindowDays: [Int] = [7, 14, 30, 60, 90]

    public var visibleSources: [GitHubCardSource]
    public var availableThirdPartyAgents: [GitHubCardThirdPartyAgent]
    public var hiddenThirdPartySourceIDs: [String]
    public var hideZeroSources: Bool
    public var windowDays: Int
    public var showAPIValue: Bool
    public var accentTheme: GitHubCardAccentTheme
    public var dailyChartStyle: GitHubCardDailyChartStyle
    public var language: GitHubCardLanguage
    public var currencyOverride: DisplayCurrency?
    public var theme: ShareCardTheme?
    public var allHistory: Bool?

    public init(
        visibleSources: [GitHubCardSource] = GitHubCardSource.allCases,
        availableThirdPartyAgents: [GitHubCardThirdPartyAgent] = [],
        hiddenThirdPartySourceIDs: [String] = [],
        hideZeroSources: Bool = false,
        windowDays: Int = GitHubCardRenderOptions.defaultWindowDays,
        showAPIValue: Bool = true,
        accentTheme: GitHubCardAccentTheme = .ocean,
        dailyChartStyle: GitHubCardDailyChartStyle = .bars,
        language: GitHubCardLanguage = .zhHans,
        currencyOverride: DisplayCurrency? = nil,
        theme: ShareCardTheme? = nil,
        allHistory: Bool? = nil
    ) {
        self.visibleSources = visibleSources
        self.availableThirdPartyAgents = availableThirdPartyAgents
        self.hiddenThirdPartySourceIDs = hiddenThirdPartySourceIDs
        self.hideZeroSources = hideZeroSources
        self.windowDays = Self.clampWindowDays(windowDays)
        self.showAPIValue = showAPIValue
        self.accentTheme = accentTheme
        self.dailyChartStyle = dailyChartStyle
        self.language = language
        self.currencyOverride = currencyOverride
        self.theme = theme
        self.allHistory = allHistory
    }

    /// The previous preview can remain on screen for style changes only.
    /// Any new field defaults to blocking reuse until explicitly reviewed.
    public func canCrossfade(from previous: Self) -> Bool {
        var styled = previous
        styled.theme = theme
        styled.accentTheme = accentTheme
        styled.dailyChartStyle = dailyChartStyle
        styled.language = language
        return styled == self
    }

    public var selectedTheme: ShareCardTheme { theme ?? .automatic }
    public var includesAllHistory: Bool { allHistory ?? true }

    public static func clampWindowDays(_ days: Int) -> Int {
        min(max(days, minWindowDays), maxWindowDays)
    }

    /// An empty selection is preserved when the only selected third-party tool is offline.
    public var effectiveVisibleSources: [GitHubCardSource] {
        let selected = Set(visibleSources)
        let ordered = GitHubCardSource.allCases.filter { selected.contains($0) }
        return ordered
    }

    /// Connected third-party agents that have not been explicitly hidden in GitHub Card settings.
    public var effectiveThirdPartyAgents: [GitHubCardThirdPartyAgent] {
        let hidden = Set(hiddenThirdPartySourceIDs)
        var seen: Set<String> = []
        return availableThirdPartyAgents.filter { agent in
            !hidden.contains(agent.id) && seen.insert(agent.id).inserted
        }
    }

    public var clampedWindowDays: Int {
        Self.clampWindowDays(windowDays)
    }
}

public struct GitHubCardSourceEstimate: Codable, Equatable, Sendable {
    public let usd: Double
    public let pricedTokens: Int64

    public init(usd: Double, pricedTokens: Int64) {
        self.usd = usd.isFinite && usd > 0 ? usd : 0
        self.pricedTokens = max(0, pricedTokens)
    }
}

/// One local-timezone calendar day of privacy-safe aggregate token usage.
/// Contains strictly numeric totals — never prompts, file paths, project names, or titles.
public struct GitHubCardDailyRecord: Equatable, Sendable {
    public var date: String
    public var claudeCode: Int64
    public var codex: Int64
    public var geminiCLI: Int64
    public var cursor: Int64
    public var antigravity: Int64
    public var thirdParty: [String: Int64]
    public var estimatedCostUSD: Double?
    /// Built-in keys use `GitHubCardSource.rawValue`. Bridge keys have a `bridge:` prefix.
    public var sourceEstimates: [String: GitHubCardSourceEstimate]
    public var hasPartialCodexUsage: Bool

    public var total: Int64 {
        let thirdPartySum = thirdParty.values.reduce(Int64(0), addGitHubCardTokens)
        return addGitHubCardTokens(total(for: GitHubCardSource.allCases), thirdPartySum)
    }

    public init(
        date: String,
        claudeCode: Int64 = 0,
        codex: Int64 = 0,
        geminiCLI: Int64 = 0,
        cursor: Int64 = 0,
        antigravity: Int64 = 0,
        thirdParty: [String: Int64] = [:],
        estimatedCostUSD: Double? = nil,
        sourceEstimates: [String: GitHubCardSourceEstimate] = [:],
        hasPartialCodexUsage: Bool = false
    ) {
        self.date = date
        self.claudeCode = max(0, claudeCode)
        self.codex = max(0, codex)
        self.geminiCLI = max(0, geminiCLI)
        self.cursor = max(0, cursor)
        self.antigravity = max(0, antigravity)
        var cleanedThirdParty: [String: Int64] = [:]
        for (id, value) in thirdParty where value > 0 {
            let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
            if !trimmed.isEmpty {
                cleanedThirdParty[trimmed] = value
            }
        }
        self.thirdParty = cleanedThirdParty
        self.sourceEstimates = sourceEstimates
        self.hasPartialCodexUsage = hasPartialCodexUsage
        if let cost = estimatedCostUSD, cost.isFinite, cost > 0 {
            self.estimatedCostUSD = (cost * 10_000).rounded() / 10_000
        } else {
            self.estimatedCostUSD = nil
        }
    }

    public static func estimateKey(forThirdParty id: String) -> String { "bridge:\(id)" }

    /// Older ledgers only carry a daily total. It is safe to disclose only for the complete scope.
    public func estimate(
        sources: [GitHubCardSource],
        thirdPartyIDs: [String],
        allowsLegacyTotal: Bool
    ) -> (usd: Double?, pricedTokens: Int64?) {
        let keys = sources.map(\.rawValue) + thirdPartyIDs.map(Self.estimateKey)
        let estimates = keys.compactMap { sourceEstimates[$0] }
        let knownUSD = estimates.reduce(0) { $0 + $1.usd }
        let priced = estimates.reduce(Int64(0)) { addGitHubCardTokens($0, $1.pricedTokens) }
        if allowsLegacyTotal, thirdParty.isEmpty, let legacy = estimatedCostUSD, legacy > 0, legacy >= knownUSD,
           sourceEstimates.isEmpty || legacy - knownUSD > 0.00011 {
            return (legacy, nil)
        }
        return (knownUSD > 0 ? knownUSD : nil, priced)
    }

    public func tokens(for source: GitHubCardSource) -> Int64 {
        switch source {
        case .claudeCode: return claudeCode
        case .codex: return codex
        case .geminiCLI: return geminiCLI
        case .cursor: return cursor
        case .antigravity: return antigravity
        }
    }

    public func tokens(forThirdParty id: String) -> Int64 {
        max(0, thirdParty[id] ?? 0)
    }

    public func total(for sources: [GitHubCardSource]) -> Int64 {
        sources.reduce(Int64(0)) { addGitHubCardTokens($0, tokens(for: $1)) }
    }

    public func total(for sources: [GitHubCardSource], thirdPartyIDs: [String]) -> Int64 {
        let builtIn = total(for: sources)
        let custom = thirdPartyIDs.reduce(Int64(0)) { addGitHubCardTokens($0, tokens(forThirdParty: $1)) }
        return addGitHubCardTokens(builtIn, custom)
    }

    public mutating func setTokens(_ value: Int64, for source: GitHubCardSource) {
        let clamped = max(0, value)
        switch source {
        case .claudeCode: claudeCode = clamped
        case .codex: codex = clamped
        case .geminiCLI: geminiCLI = clamped
        case .cursor: cursor = clamped
        case .antigravity: antigravity = clamped
        }
    }

    public mutating func setTokens(_ value: Int64, forThirdParty id: String) {
        let trimmed = id.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let clamped = max(0, value)
        if clamped > 0 {
            thirdParty[trimmed] = clamped
        } else {
            thirdParty.removeValue(forKey: trimmed)
        }
    }

    public mutating func addTokens(_ delta: Int64, for source: GitHubCardSource) {
        guard delta > 0 else { return }
        setTokens(addGitHubCardTokens(tokens(for: source), delta), for: source)
    }

    public mutating func addTokens(_ delta: Int64, forThirdParty id: String) {
        guard delta > 0 else { return }
        setTokens(addGitHubCardTokens(tokens(forThirdParty: id), delta), forThirdParty: id)
    }

    public mutating func addEstimatedCostUSD(_ delta: Double) {
        guard delta.isFinite, delta > 0 else { return }
        let next = (estimatedCostUSD ?? 0) + delta
        estimatedCostUSD = (next * 10_000).rounded() / 10_000
    }
}

public struct GitHubCardConfig: Codable, Equatable, Sendable {
    public static let defaultRepository = ""
    public static let defaultDeviceName = "Mac mini"

    public var enabled: Bool
    public var repository: String
    public var deviceName: String
    public var autoPublishDaily: Bool
    public var autoPublishIntervalMinutes: Int
    public var lastPublishedDay: String?
    public var lastPublishedAt: Date?

    public static let minAutoPublishIntervalMinutes = 15
    public static let maxAutoPublishIntervalMinutes = 7 * 24 * 60
    public static let defaultAutoPublishIntervalMinutes = 24 * 60
    public static let presetAutoPublishIntervals: [Int] = [30, 60, 180, 360, 720, 1440]

    public static func clampAutoPublishInterval(_ minutes: Int) -> Int {
        min(max(minutes, minAutoPublishIntervalMinutes), maxAutoPublishIntervalMinutes)
    }

    public static func formatAutoPublishInterval(_ minutes: Int) -> String {
        let clamped = clampAutoPublishInterval(minutes)
        if clamped < 60 {
            return "每 \(clamped) 分钟"
        }
        if clamped % (24 * 60) == 0 {
            let days = clamped / (24 * 60)
            return days == 1 ? "每天一次（24 小时）" : "每 \(days) 天"
        }
        if clamped % 60 == 0 {
            return "每 \(clamped / 60) 小时"
        }
        return "每 \(clamped / 60) 小时 \(clamped % 60) 分钟"
    }

    public var clampedAutoPublishIntervalMinutes: Int {
        Self.clampAutoPublishInterval(autoPublishIntervalMinutes)
    }

    public var autoPublishIntervalSeconds: TimeInterval {
        TimeInterval(clampedAutoPublishIntervalMinutes * 60)
    }

    // v3.4+ Customization Options (backwards-compatible Codable)
    public var visibleSources: [GitHubCardSource]
    public var hiddenThirdPartySourceIDs: [String]
    public var hideZeroSources: Bool
    public var windowDays: Int
    public var showAPIValue: Bool
    public var accentTheme: GitHubCardAccentTheme
    public var dailyChartStyle: GitHubCardDailyChartStyle
    public var cardLanguage: GitHubCardLanguage
    public var cardCurrencyChoice: GitHubCardCurrencyChoice
    public var theme: ShareCardTheme
    public var allHistory: Bool
    public var publishScope: GitHubCardPublishScope

    public init(
        enabled: Bool = false,
        repository: String = GitHubCardConfig.defaultRepository,
        deviceName: String = GitHubCardConfig.defaultDeviceName,
        autoPublishDaily: Bool = false,
        autoPublishIntervalMinutes: Int = GitHubCardConfig.defaultAutoPublishIntervalMinutes,
        lastPublishedDay: String? = nil,
        lastPublishedAt: Date? = nil,
        visibleSources: [GitHubCardSource] = GitHubCardSource.allCases,
        hiddenThirdPartySourceIDs: [String] = [],
        hideZeroSources: Bool = false,
        windowDays: Int = GitHubCardRenderOptions.defaultWindowDays,
        showAPIValue: Bool = false,
        accentTheme: GitHubCardAccentTheme = .ocean,
        dailyChartStyle: GitHubCardDailyChartStyle = .bars,
        cardLanguage: GitHubCardLanguage = .zhHans,
        cardCurrencyChoice: GitHubCardCurrencyChoice = .followApp,
        theme: ShareCardTheme = .automatic,
        allHistory: Bool = true,
        publishScope: GitHubCardPublishScope = .images
    ) {
        self.enabled = enabled
        self.repository = repository
        self.deviceName = deviceName
        self.autoPublishDaily = autoPublishDaily
        self.autoPublishIntervalMinutes = Self.clampAutoPublishInterval(autoPublishIntervalMinutes)
        self.lastPublishedDay = lastPublishedDay
        self.lastPublishedAt = lastPublishedAt
        self.visibleSources = visibleSources
        self.hiddenThirdPartySourceIDs = hiddenThirdPartySourceIDs
        self.hideZeroSources = hideZeroSources
        self.windowDays = GitHubCardRenderOptions.clampWindowDays(windowDays)
        self.showAPIValue = showAPIValue
        self.accentTheme = accentTheme
        self.dailyChartStyle = dailyChartStyle
        self.cardLanguage = cardLanguage
        self.cardCurrencyChoice = cardCurrencyChoice
        self.theme = theme
        self.allHistory = allHistory
        self.publishScope = publishScope
    }

    enum CodingKeys: String, CodingKey {
        case enabled, repository, deviceName, autoPublishDaily, autoPublishIntervalMinutes, lastPublishedDay, lastPublishedAt
        case visibleSources, hiddenThirdPartySourceIDs, hideZeroSources, windowDays, showAPIValue, accentTheme, dailyChartStyle, cardLanguage, cardCurrencyChoice
        case theme, allHistory, publishScope
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        self.enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled) ?? false
        self.repository = try c.decodeIfPresent(String.self, forKey: .repository) ?? Self.defaultRepository
        self.deviceName = try c.decodeIfPresent(String.self, forKey: .deviceName) ?? Self.defaultDeviceName
        self.autoPublishDaily = try c.decodeIfPresent(Bool.self, forKey: .autoPublishDaily) ?? false
        let rawInterval = try c.decodeIfPresent(Int.self, forKey: .autoPublishIntervalMinutes)
            ?? Self.defaultAutoPublishIntervalMinutes
        self.autoPublishIntervalMinutes = Self.clampAutoPublishInterval(rawInterval)
        self.lastPublishedDay = try c.decodeIfPresent(String.self, forKey: .lastPublishedDay)
        self.lastPublishedAt = try c.decodeIfPresent(Date.self, forKey: .lastPublishedAt)
        let decodedSources = try c.decodeIfPresent([GitHubCardSource].self, forKey: .visibleSources) ?? GitHubCardSource.allCases
        self.visibleSources = decodedSources
        self.hiddenThirdPartySourceIDs = try c.decodeIfPresent([String].self, forKey: .hiddenThirdPartySourceIDs) ?? []
        self.hideZeroSources = try c.decodeIfPresent(Bool.self, forKey: .hideZeroSources) ?? false
        let rawDays = try c.decodeIfPresent(Int.self, forKey: .windowDays) ?? GitHubCardRenderOptions.defaultWindowDays
        self.windowDays = GitHubCardRenderOptions.clampWindowDays(rawDays)
        self.showAPIValue = try c.decodeIfPresent(Bool.self, forKey: .showAPIValue) ?? true
        self.accentTheme = try c.decodeIfPresent(GitHubCardAccentTheme.self, forKey: .accentTheme) ?? .ocean
        self.dailyChartStyle = try c.decodeIfPresent(GitHubCardDailyChartStyle.self, forKey: .dailyChartStyle) ?? .bars
        self.cardLanguage = try c.decodeIfPresent(GitHubCardLanguage.self, forKey: .cardLanguage) ?? .zhHans
        self.cardCurrencyChoice = try c.decodeIfPresent(GitHubCardCurrencyChoice.self, forKey: .cardCurrencyChoice) ?? .followApp
        self.theme = try c.decodeIfPresent(ShareCardTheme.self, forKey: .theme) ?? .automatic
        self.allHistory = try c.decodeIfPresent(Bool.self, forKey: .allHistory) ?? true
        self.publishScope = try c.decodeIfPresent(GitHubCardPublishScope.self, forKey: .publishScope) ?? .images
    }

    public var renderOptions: GitHubCardRenderOptions {
        renderOptions(availableThirdPartyAgents: [])
    }

    public func renderOptions(
        availableThirdPartyAgents: [GitHubCardThirdPartyAgent],
        settings: AppSettings? = nil
    ) -> GitHubCardRenderOptions {
        let overrideCurrency: DisplayCurrency?
        switch cardCurrencyChoice {
        case .followApp:
            overrideCurrency = settings?.effectiveDisplayCurrency
        case .fixed(let currency):
            overrideCurrency = currency
        }
        return GitHubCardRenderOptions(
            visibleSources: visibleSources,
            availableThirdPartyAgents: availableThirdPartyAgents,
            hiddenThirdPartySourceIDs: hiddenThirdPartySourceIDs,
            hideZeroSources: hideZeroSources,
            windowDays: windowDays,
            showAPIValue: showAPIValue,
            accentTheme: accentTheme,
            dailyChartStyle: dailyChartStyle,
            language: cardLanguage,
            currencyOverride: overrideCurrency,
            theme: theme,
            allHistory: allHistory
        )
    }

    public func isSourceVisible(_ source: GitHubCardSource) -> Bool {
        visibleSources.contains(source)
    }

    public func isThirdPartySourceVisible(_ id: String) -> Bool {
        !hiddenThirdPartySourceIDs.contains(id)
    }

    public mutating func setSource(
        _ source: GitHubCardSource,
        visible: Bool,
        availableThirdPartyIDs: [String] = []
    ) {
        var current = Set(visibleSources)
        let visibleThirdPartyCount = availableThirdPartyIDs.filter { !hiddenThirdPartySourceIDs.contains($0) }.count
        if visible {
            current.insert(source)
        } else if current.count + visibleThirdPartyCount > 1 {
            // Keep at least one agent selected so cards never render empty
            current.remove(source)
        }
        visibleSources = GitHubCardSource.allCases.filter { current.contains($0) }
    }

    public mutating func setThirdPartySource(
        _ id: String,
        visible: Bool,
        availableThirdPartyIDs: [String]
    ) {
        var hidden = Set(hiddenThirdPartySourceIDs)
        let visibleThirdPartyCount = availableThirdPartyIDs.filter { !hidden.contains($0) }.count
        if visible {
            hidden.remove(id)
        } else if visibleSources.count + visibleThirdPartyCount > 1 {
            hidden.insert(id)
        }
        hiddenThirdPartySourceIDs = hidden.sorted()
    }

    /// Validates `owner/repo` format (alphanumeric, `.`, `_`, `-`).
    public var sanitizedRepository: String? {
        let trimmed = repository
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard !trimmed.split(separator: "/").contains(where: { $0 == "." || $0 == ".." }),
              trimmed.range(of: #"^[A-Za-z0-9._-]+/[A-Za-z0-9._-]+$"#, options: .regularExpression) != nil else {
            return nil
        }
        return trimmed
    }

    /// Safe filename stem for `fill/data/<device>.jsonl` without traversal or path separators.
    public var sanitizedDeviceFilename: String {
        let trimmed = deviceName.trimmingCharacters(in: .whitespacesAndNewlines)
        let allowed = CharacterSet.alphanumerics.union(CharacterSet(charactersIn: "-_"))
        var out = ""
        var previousDash = false
        for scalar in trimmed.unicodeScalars {
            if allowed.contains(scalar) {
                out.unicodeScalars.append(scalar)
                previousDash = false
            } else if !previousDash && !out.isEmpty {
                out.append("-")
                previousDash = true
            }
        }
        let cleaned = out.trimmingCharacters(in: CharacterSet(charactersIn: "-_"))
        if cleaned.isEmpty { return "Mac-mini" }
        return String(cleaned.prefix(48))
    }

    public var ledgerRelativePath: String {
        "fill/data/\(sanitizedDeviceFilename).jsonl"
    }
}

public struct GitHubCardSourceTotal: Equatable, Sendable, Identifiable {
    public var id: GitHubCardSource { source }
    public var source: GitHubCardSource
    public var tokens: Int64

    public init(source: GitHubCardSource, tokens: Int64) {
        self.source = source
        self.tokens = max(0, tokens)
    }
}

public struct GitHubCardDailyPoint: Equatable, Sendable, Identifiable {
    public var id: String { date }
    public var date: String
    public var totalTokens: Int64
    /// Normalized 5-level intensity (0...4), aligned with `QuotaHeatmapEngine`.
    public var level: Int

    public init(date: String, totalTokens: Int64, level: Int) {
        self.date = date
        self.totalTokens = max(0, totalTokens)
        self.level = min(max(level, 0), 4)
    }
}

public struct GitHubCardSummary: Equatable, Sendable {
    public var referenceDate: String
    public var cumulativeTokens: Int64
    public var todayTokens: Int64
    public var equivalentAPIValue: Double?
    public var displayCurrency: Currency
    public var resolvedDisplayCurrency: DisplayCurrency
    public var perSourceTotals: [GitHubCardSourceTotal]
    public var customSourceTotals: [GitHubCardCustomSourceTotal]
    public var dailySeries: [GitHubCardDailyPoint]
    public var peakDayDate: String?
    public var peakDayTokens: Int64
    public var sevenDayAverageTokens: Int64
    public var activeDaysIn60: Int
    public var windowDays: Int
    public var windowTotalTokens: Int64
    public var currentStreakDays: Int
    public var longestStreakDays: Int
    public var scopeStartDate: String?
    public var selectedThirdPartyIDs: [String]
    public var pricingCoverage: Double?
    public var hasIncompletePricing: Bool
    public var hasPartialCodexUsage: Bool

    public var activeDaysInWindow: Int { activeDaysIn60 }

    public init(
        referenceDate: String,
        cumulativeTokens: Int64,
        todayTokens: Int64,
        equivalentAPIValue: Double?,
        displayCurrency: Currency,
        resolvedDisplayCurrency: DisplayCurrency? = nil,
        perSourceTotals: [GitHubCardSourceTotal],
        customSourceTotals: [GitHubCardCustomSourceTotal] = [],
        dailySeries: [GitHubCardDailyPoint],
        peakDayDate: String?,
        peakDayTokens: Int64,
        sevenDayAverageTokens: Int64,
        activeDaysIn60: Int,
        windowDays: Int = GitHubCardRenderOptions.defaultWindowDays,
        windowTotalTokens: Int64 = 0,
        currentStreakDays: Int = 0,
        longestStreakDays: Int = 0,
        scopeStartDate: String? = nil,
        selectedThirdPartyIDs: [String] = [],
        pricingCoverage: Double? = nil,
        hasIncompletePricing: Bool = false,
        hasPartialCodexUsage: Bool = false
    ) {
        self.referenceDate = referenceDate
        self.cumulativeTokens = max(0, cumulativeTokens)
        self.todayTokens = max(0, todayTokens)
        self.equivalentAPIValue = equivalentAPIValue
        self.displayCurrency = displayCurrency
        self.resolvedDisplayCurrency = resolvedDisplayCurrency ?? DisplayCurrency(currency: displayCurrency)
        self.perSourceTotals = perSourceTotals
        self.customSourceTotals = customSourceTotals
        self.dailySeries = dailySeries
        self.peakDayDate = peakDayDate
        self.peakDayTokens = max(0, peakDayTokens)
        self.sevenDayAverageTokens = max(0, sevenDayAverageTokens)
        self.activeDaysIn60 = max(0, activeDaysIn60)
        self.windowDays = GitHubCardRenderOptions.clampWindowDays(windowDays)
        self.windowTotalTokens = max(0, windowTotalTokens)
        self.currentStreakDays = max(0, currentStreakDays)
        self.longestStreakDays = max(0, longestStreakDays)
        self.scopeStartDate = scopeStartDate
        self.selectedThirdPartyIDs = selectedThirdPartyIDs
        self.pricingCoverage = pricingCoverage
        self.hasIncompletePricing = hasIncompletePricing
        self.hasPartialCodexUsage = hasPartialCodexUsage
    }
}

public enum GitHubCardTheme: String, CaseIterable, Sendable {
    case light
    case dark
}

public struct GitHubCardRenderBundle: Equatable, Sendable {
    public var summary: GitHubCardSummary
    public var statsLightSVG: String
    public var statsDarkSVG: String
    public var dailyLightSVG: String
    public var dailyDarkSVG: String
    public var deviceJSONL: String
    public var publicJSONL: String?

    public init(
        summary: GitHubCardSummary,
        statsLightSVG: String,
        statsDarkSVG: String,
        dailyLightSVG: String,
        dailyDarkSVG: String,
        deviceJSONL: String,
        publicJSONL: String? = nil
    ) {
        self.summary = summary
        self.statsLightSVG = statsLightSVG
        self.statsDarkSVG = statsDarkSVG
        self.dailyLightSVG = dailyLightSVG
        self.dailyDarkSVG = dailyDarkSVG
        self.deviceJSONL = deviceJSONL
        self.publicJSONL = publicJSONL
    }
}
