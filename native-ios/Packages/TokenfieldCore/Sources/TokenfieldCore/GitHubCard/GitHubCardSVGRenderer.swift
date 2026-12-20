import CoreText
import Foundation

/// The published SVG is also the source of the in-app preview and PNG export.
public enum GitHubCardSVGRenderer {
    public static let cardWidth = 500
    public static let cardHeight = 312

    private static let fontStack = "Arial, 'PingFang SC', 'Microsoft YaHei', 'Noto Sans CJK SC', sans-serif"

    public static func formatInteger(_ value: Int64) -> String {
        let formatter = NumberFormatter()
        formatter.numberStyle = .decimal
        formatter.usesGroupingSeparator = true
        formatter.groupingSeparator = ","
        formatter.groupingSize = 3
        formatter.locale = Locale(identifier: "en_US_POSIX")
        return formatter.string(from: NSNumber(value: max(0, value))) ?? "\(max(0, value))"
    }

    public static func formatMoney(_ value: Double?, currency: Currency) -> String {
        formatMoney(value, displayCurrency: DisplayCurrency(currency: currency))
    }

    public static func formatMoney(_ value: Double?, displayCurrency: DisplayCurrency) -> String {
        guard let value, value.isFinite else { return "—" }
        return Finance.formatMoney(max(0, value), displayCurrency: displayCurrency, grouped: true)
    }

    private static func escapeXML(_ text: String) -> String {
        text
            .unicodeScalars.filter { !CharacterSet.controlCharacters.contains($0) }
            .map(String.init).joined()
            .replacingOccurrences(of: "&", with: "&amp;")
            .replacingOccurrences(of: "<", with: "&lt;")
            .replacingOccurrences(of: ">", with: "&gt;")
            .replacingOccurrences(of: "\"", with: "&quot;")
            .replacingOccurrences(of: "'", with: "&apos;")
    }

    /// Public labels are derived from recognized tool identities. Local aliases are never embedded.
    public static func publicToolName(for id: String, index: Int, language: GitHubCardLanguage) -> String {
        switch id.lowercased() {
        case "deepseek-harness", "deepseek", "dsh": return "DeepSeek Harness"
        case "qwen-code", "qwen": return "Qwen Code"
        case "minimax-code", "minimax": return "MiniMax Code"
        case "workbuddy", "work-buddy": return "WorkBuddy"
        case "opencode", "open-code": return "OpenCode"
        default: return language == .en ? "Third-party tool \(index + 1)" : "第三方工具 \(index + 1)"
        }
    }

    public static func renderStatsCard(
        summary: GitHubCardSummary,
        theme: GitHubCardTheme,
        options: GitHubCardRenderOptions = GitHubCardRenderOptions(),
        adaptive: Bool = false
    ) -> String {
        let design = options.selectedTheme
        let p = adaptive
            ? design.profilePalette(for: theme, accent: options.accentTheme)
            : design.palette(for: theme, accent: options.accentTheme)
        let isDark = (adaptive ? theme : design.appearance(for: theme)) == .dark
        let isEN = options.language == .en
        let builtInRows = summary.perSourceTotals.map { item in
            (name: item.source.displayName, tokens: item.tokens,
             color: isDark ? item.source.accentHexDark : item.source.accentHexLight)
        }
        let bridgeRows = summary.customSourceTotals.enumerated().map { index, item in
            (name: publicToolName(for: item.id, index: summary.selectedThirdPartyIDs.firstIndex(of: item.id) ?? index, language: options.language),
             tokens: item.tokens, color: isDark ? item.accentHexDark : item.accentHexLight)
        }
        let rows = (builtInRows + bridgeRows).sorted {
            $0.tokens == $1.tokens ? $0.name < $1.name : $0.tokens > $1.tokens
        }
        let extraHeight = max(rows.count - 5, 0) * 22
        let height = cardHeight + extraHeight
        let title = isEN ? "Fill · AI Token Usage" : "盏 · Fill · AI Token 总量"
        let recentStart = summary.dailySeries.first?.date ?? summary.referenceDate
        let scopeStart = options.includesAllHistory ? summary.scopeStartDate : recentStart
        let dates = scopeStart.map { "\($0) – \(summary.referenceDate)" }
            ?? (isEN ? "Through \(summary.referenceDate)" : "截至 \(summary.referenceDate)")
        let scopeLabel = options.includesAllHistory
            ? (isEN ? "All history" : "全部历史")
            : (isEN ? "Last \(summary.windowDays) days" : "近 \(summary.windowDays) 天")
        let thirdLabel = options.showAPIValue
            ? (isEN ? "Est. API value" : "API 等值估算")
            : (isEN ? "Active streak" : "连续活跃")
        let thirdValue = options.showAPIValue
            ? formatMoney(summary.equivalentAPIValue, displayCurrency: summary.resolvedDisplayCurrency)
            : (isEN ? "\(summary.currentStreakDays)d" : "\(summary.currentStreakDays) 天")

        var contents = header(title, subtitle: "\(scopeLabel)  ·  \(dates)", palette: p)
        contents += metricsPanel([
            (isEN ? "Total tokens" : "总 Token", formatInteger(summary.cumulativeTokens), ""),
            (isEN ? "Today" : "今日 Token", formatInteger(summary.todayTokens), ""),
            (thirdLabel, thirdValue, "")
        ], palette: p)
        contents += label(isEN ? "BY TOOL" : "各工具用量", x: 24, y: 161, color: p.muted, size: 11, weight: 700)
        contents += label(
            isEN ? "\(rows.count) tools" : "\(rows.count) 项",
            x: 476, y: 161, color: p.muted, size: 11, anchor: "end"
        )

        if rows.isEmpty {
            contents += label(isEN ? "No token records in this period" : "所选范围内暂无 Token 记录",
                              x: 250, y: 252, color: p.muted, size: 12, anchor: "middle")
        }
        let topTokens = Double(max(rows.first?.tokens ?? 0, 1))
        let totalTokens = Double(max(summary.cumulativeTokens, 1))
        for (index, row) in rows.enumerated() {
            let y = 182 + index * 22
            let barWidth = row.tokens == 0 ? 0 : max(3, Double(row.tokens) / topTokens * 128)
            let percent = String(format: "%.0f%%", locale: .init(identifier: "en_US_POSIX"),
                                 Double(row.tokens) / totalTokens * 100)
            let dot = validatedHex(row.color) ?? p.accent
            contents += """
              <circle cx="28" cy="\(y - 4)" r="3.5" fill="\(dot)"/>
              <rect x="164" y="\(y - 9)" width="128" height="7" rx="3.5" fill="\(p.heatmap[0])"/>
              <rect x="164" y="\(y - 9)" width="\(decimal(barWidth))" height="7" rx="3.5" fill="\(dot)"/>
            """
            contents += label(row.name, x: 40, y: y, color: p.ink, size: 12, maxWidth: 117, weight: 600)
            contents += label(formatInteger(row.tokens), x: 434, y: y, color: p.ink, size: 12,
                              maxWidth: 133, weight: 700, anchor: "end")
            contents += label(percent, x: 476, y: y, color: p.muted, size: 11, anchor: "end")
        }

        let footer: String
        if options.showAPIValue {
            if summary.hasIncompletePricing, let coverage = summary.pricingCoverage {
                let percent = Int((coverage * 100).rounded(.down))
                footer = isEN ? "Partial API estimate · \(percent)% of tokens priced" : "部分 API 估值 · 可计价 Token 占 \(percent)%"
            } else if summary.hasIncompletePricing {
                footer = isEN ? "API estimate · Some historical pricing is unavailable" : "API 估值 · 部分历史缺少分项金额"
            } else {
                footer = isEN ? "API-equivalent estimate · Actual bills may differ" : "按用量估算 API 等值 · 与实际账单有别"
            }
        } else {
            footer = isEN ? "Token totals include cache · Local dates" : "Token 汇总含缓存 · 按本地日期划分"
        }
        let caveat = summary.hasPartialCodexUsage ? (isEN ? " · Codex logs partial" : " · Codex 日志覆盖不全") : ""
        contents += label(footer + caveat, x: 24, y: 296 + extraHeight, color: p.muted, size: 10, maxWidth: 452)
        return image(title: title, height: height, design: design, palette: p, contents: contents)
    }

    public static func renderDailyCard(
        summary: GitHubCardSummary,
        theme: GitHubCardTheme,
        options: GitHubCardRenderOptions = GitHubCardRenderOptions(),
        adaptive: Bool = false
    ) -> String {
        let design = options.selectedTheme
        let p = adaptive
            ? design.profilePalette(for: theme, accent: options.accentTheme)
            : design.palette(for: theme, accent: options.accentTheme)
        let isEN = options.language == .en
        let totalDays = summary.windowDays
        let first = summary.dailySeries.first?.date ?? "—"
        let last = summary.dailySeries.last?.date ?? summary.referenceDate
        let title = isEN ? "Last \(totalDays) Days Token Usage" : "近 \(totalDays) 天每日 Token 消耗"
        let peakValue = summary.peakDayTokens > 0 ? formatInteger(summary.peakDayTokens) : "—"
        let activeDayCount = Int64(max(summary.activeDaysInWindow, 1))
        let roundedAverage = summary.windowTotalTokens / activeDayCount
            + (summary.windowTotalTokens % activeDayCount * 2 >= activeDayCount ? 1 : 0)
        let activeAverage = summary.activeDaysInWindow > 0 ? formatInteger(roundedAverage) : "—"

        var contents = header(title, subtitle: "\(first) – \(last)", palette: p)
        contents += metricsPanel([
            (isEN ? "Peak day" : "最高日", peakValue, summary.peakDayDate ?? ""),
            (isEN ? "Active-day avg." : "活跃日均 Token", activeAverage, ""),
            (isEN ? "Active days" : "有用量记录", "\(summary.activeDaysInWindow) / \(totalDays)", "")
        ], palette: p)

        for (level, fill) in p.heatmap.enumerated() {
            contents += "<rect x=\"\(420 + level * 12)\" y=\"53\" width=\"8\" height=\"8\" rx=\"2\" fill=\"\(fill)\"/>"
        }
        switch options.dailyChartStyle {
        case .bars: contents += renderDailyBarsChart(summary: summary, palette: p)
        case .heatmap: contents += renderDailyHeatmapGrid(summary: summary, palette: p)
        }
        contents += label(first, x: 24, y: 275, color: p.muted, size: 10)
        contents += label(last, x: 476, y: 275, color: p.muted, size: 10, anchor: "end")
        let footer = isEN ? "Local dates · Average includes days with recorded usage" : "按本地日期划分 · 日均值按有用量记录的天数计算"
        let caveat = summary.hasPartialCodexUsage ? (isEN ? " · Codex logs partial" : " · Codex 日志覆盖不全") : ""
        contents += label(footer + caveat, x: 24, y: 296, color: p.muted, size: 10, maxWidth: 452)
        return image(title: "Fill · \(title)", height: cardHeight, design: design, palette: p, contents: contents)
    }

    private static func header(_ title: String, subtitle: String, palette p: ShareCardPalette) -> String {
        """
        <rect x="24" y="23" width="16" height="16" rx="4" fill="\(p.accent)"/>
        <path d="M28 33v-2m4 2v-6m4 6v-4" fill="none" stroke="\(p.background)" stroke-width="1.4" stroke-linecap="round"/>
        """ + label(title, x: 48, y: 37, color: p.ink, size: 17, maxWidth: 400, weight: 700)
            + label(subtitle, x: 24, y: 61, color: p.muted, size: 11, maxWidth: 384)
    }

    private static func metricsPanel(_ metrics: [(String, String, String)], palette p: ShareCardPalette) -> String {
        var contents = """
        <rect x="24.5" y="75.5" width="451" height="68" rx="10" fill="\(p.surface)" stroke="\(p.border)"/>
        <path d="M175.5 88v43M325.5 88v43" fill="none" stroke="\(p.border)"/>
        """
        for (index, metric) in metrics.enumerated() {
            let x = 37 + index * 150
            let (name, value, detail) = metric
            contents += label(name, x: x, y: 94, color: p.muted, size: 11, maxWidth: 130, weight: 600)
            contents += label(value, x: x, y: detail.isEmpty ? 123 : 117, color: index == 0 ? p.accent : p.ink,
                              size: index == 0 ? 22 : 18, maxWidth: 128, weight: 700)
            contents += label(detail, x: x, y: 133, color: p.muted, size: 9.5, maxWidth: 128)
        }
        return contents
    }

    private static func image(
        title: String, height: Int, design: ShareCardTheme, palette p: ShareCardPalette, contents: String
    ) -> String {
        """
        <svg xmlns="http://www.w3.org/2000/svg" width="\(cardWidth)" height="\(height)" viewBox="0 0 \(cardWidth) \(height)" role="img" aria-label="\(escapeXML(title))">
          <title>\(escapeXML(title))</title>
          <defs>
            <linearGradient id="paper" x1="0%" y1="0%" x2="100%" y2="100%">
              <stop offset="0%" stop-color="\(p.background)"/>
              <stop offset="100%" stop-color="\(p.backgroundEnd)"/>
            </linearGradient>
            <clipPath id="frame"><rect x="0.5" y="0.5" width="499" height="\(height - 1)" rx="15"/></clipPath>
          </defs>
          <rect x="0.5" y="0.5" width="499" height="\(height - 1)" rx="15" fill="url(#paper)" stroke="\(p.border)"/>
          <g clip-path="url(#frame)" fill="none" aria-hidden="true">\(ornament(for: design, palette: p))</g>
          <g font-family="\(fontStack)" style="font-variant-numeric: tabular-nums;">\(contents)</g>
        </svg>
        """
    }

    private static func ornament(for design: ShareCardTheme, palette p: ShareCardPalette) -> String {
        switch design {
        case .automatic:
            return ""
        case .christmas:
            return """
            <path d="M294 -4 Q386 58 497 28M314 -9 Q396 38 509 14" stroke="\(p.secondaryAccent)" stroke-opacity=".58"/>
            <path d="M447 15v26m-13-13h26m-22-9 18 18m0-18-18 18M475 6v16m-8-8h16m-14-6 12 12m0-12-12 12"
                  stroke="\(p.accent)" stroke-linecap="round" stroke-opacity=".85"/>
            <circle cx="407" cy="17" r="2" fill="\(p.accent)"/>
            <circle cx="488" cy="48" r="2" fill="\(p.accent)"/>
            """
        case .light:
            return """
            <path d="M368 12h111m-82 8h82m-57 8h57" stroke="\(p.secondaryAccent)" stroke-opacity=".46"/>
            <path d="M489 16v48m-477 86v126" stroke="\(p.secondaryAccent)" stroke-opacity=".46"/>
            """
        case .dark:
            return """
            <path d="M401 9v62m20-62v62m20-62v62m20-62v62m20-62v62M387 17h101m-101 18h101m-101 18h101"
                  stroke="\(p.accent)" stroke-opacity=".17"/>
            <path d="M457 14h20v19" stroke="\(p.accent)" stroke-opacity=".62"/>
            """
        case .blue:
            return """
            <path d="M317 13c60 58 122 7 202 30M318 1c70 53 130 4 201 30M350 -5c64 38 128 -3 169 19"
                  stroke="\(p.accent)" stroke-opacity=".24" stroke-width="1.5"/>
            <circle cx="467" cy="23" r="3" fill="\(p.secondaryAccent)" fill-opacity=".75"/>
            """
        case .pink:
            return """
            <ellipse cx="448" cy="-2" rx="86" ry="31" transform="rotate(-20 448 -2)" stroke="\(p.accent)" stroke-opacity=".24"/>
            <ellipse cx="448" cy="-2" rx="108" ry="44" transform="rotate(-20 448 -2)" stroke="\(p.accent)" stroke-opacity=".26"/>
            <ellipse cx="448" cy="-2" rx="138" ry="60" transform="rotate(-20 448 -2)" stroke="\(p.secondaryAccent)" stroke-opacity=".35"/>
            """
        }
    }

    private static func label(
        _ text: String, x: Int, y: Int, color: String, size: Double, maxWidth: Double? = nil,
        weight: Int = 500, anchor: String = "start"
    ) -> String {
        guard !text.isEmpty else { return "" }
        var fontSize = size
        if let maxWidth {
            let font = CTFontCreateWithName((weight >= 600 ? "Arial-BoldMT" : "ArialMT") as CFString, size, nil)
            let attributes: [NSAttributedString.Key: Any] = [NSAttributedString.Key(kCTFontAttributeName as String): font]
            let string = NSAttributedString(string: text, attributes: attributes)
            let width = CTLineGetTypographicBounds(CTLineCreateWithAttributedString(string), nil, nil, nil)
            if width > maxWidth {
                fontSize = size * maxWidth / width
            }
        }
        return "<text x=\"\(x)\" y=\"\(y)\" text-anchor=\"\(anchor)\" fill=\"\(color)\" font-size=\"\(decimal(fontSize))\" font-weight=\"\(weight)\">\(escapeXML(text))</text>"
    }

    private static func validatedHex(_ value: String) -> String? {
        value.range(of: #"^#[0-9A-Fa-f]{6}$"#, options: .regularExpression) == nil ? nil : value
    }

    private static func decimal(_ value: Double) -> String {
        String(format: "%.2f", locale: .init(identifier: "en_US_POSIX"), value)
    }

    private static func renderDailyBarsChart(summary: GitHubCardSummary, palette p: ShareCardPalette) -> String {
        let chartLeft = 24.0
        let chartWidth = 452.0
        let chartBottom = 256.0
        let chartMaxHeight = 104.0
        let count = max(summary.dailySeries.count, 1)
        let step = chartWidth / Double(count)
        let gap: Double
        if count <= 14 {
            gap = 6.0
        } else if count <= 35 {
            gap = 3.0
        } else if count <= 75 {
            gap = 2.0
        } else {
            gap = 0.8
        }
        let maxBarCap: Double = count <= 14 ? 26.0 : (count <= 30 ? 14.0 : 8.0)
        let barWidth = min(maxBarCap, max(1.6, step - gap))
        let rxStr = count <= 14 ? "4" : (count <= 75 ? "2" : "1")
        let maxTokens = Double(max(summary.peakDayTokens, 1))

        var out = "    <line x1=\"24\" y1=\"257\" x2=\"476\" y2=\"257\" stroke=\"\(p.border)\" stroke-width=\"1\"/>\n"
        for (idx, point) in summary.dailySeries.enumerated() {
            let x = chartLeft + Double(idx) * step + (step - barWidth) / 2.0
            let h: Double
            if point.totalTokens <= 0 {
                h = 5.0
            } else {
                h = max(8.0, (Double(point.totalTokens) / maxTokens) * chartMaxHeight)
            }
            let y = chartBottom - h
            let fill = p.heatmap[min(max(point.level, 0), 4)]
            let xStr = String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), x)
            let yStr = String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), y)
            let wStr = String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), barWidth)
            let hStr = String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), h)
            let dayEsc = escapeXML(point.date)
            let tokEsc = formatInteger(point.totalTokens)
            out += "      <rect data-day=\"\(dayEsc)\" x=\"\(xStr)\" y=\"\(yStr)\" width=\"\(wStr)\" height=\"\(hStr)\" rx=\"\(rxStr)\" fill=\"\(fill)\"><title>\(dayEsc): \(tokEsc) tokens</title></rect>\n"
        }
        return out
    }

    private static func renderDailyHeatmapGrid(summary: GitHubCardSummary, palette p: ShareCardPalette) -> String {
        let points = summary.dailySeries
        let count = max(points.count, 1)
        let boxLeft = 24.0
        let boxWidth = 452.0
        let boxTop = 148.0
        let boxHeight = 104.0

        // Choose visually balanced row count for any day range (7...180)
        let rows: Int
        if count <= 10 {
            rows = 1
        } else if count <= 21 {
            rows = 2
        } else if count <= 35 {
            rows = 3
        } else if count <= 70 {
            rows = 5
        } else {
            rows = 7
        }
        let cols = Int(ceil(Double(count) / Double(rows)))
        let gap: Double = cols > 20 ? 3.0 : (cols > 12 ? 4.0 : 6.0)
        let cellByWidth = (boxWidth - gap * Double(max(cols - 1, 0))) / Double(max(cols, 1))
        let cellByHeight = (boxHeight - gap * Double(max(rows - 1, 0))) / Double(max(rows, 1))
        let cellSize = max(5.0, min(cellByWidth, cellByHeight, 34.0))
        let gridWidth = Double(cols) * cellSize + Double(max(cols - 1, 0)) * gap
        let gridHeight = Double(rows) * cellSize + Double(max(rows - 1, 0)) * gap
        let originX = boxLeft + (boxWidth - gridWidth) / 2.0
        let originY = boxTop + (boxHeight - gridHeight) / 2.0
        let rx = min(5.0, max(1.8, cellSize * 0.24))
        let rxStr = String(format: "%.1f", locale: Locale(identifier: "en_US_POSIX"), rx)
        let sizeStr = String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), cellSize)

        var out = "    <line x1=\"24\" y1=\"257\" x2=\"476\" y2=\"257\" stroke=\"\(p.border)\" stroke-width=\"1\"/>\n"
        for (idx, point) in points.enumerated() {
            let col = idx / rows
            let row = idx % rows
            let x = originX + Double(col) * (cellSize + gap)
            let y = originY + Double(row) * (cellSize + gap)
            let fill = p.heatmap[min(max(point.level, 0), 4)]
            let xStr = String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), x)
            let yStr = String(format: "%.2f", locale: Locale(identifier: "en_US_POSIX"), y)
            let dayEsc = escapeXML(point.date)
            let tokEsc = formatInteger(point.totalTokens)
            out += "      <rect data-day=\"\(dayEsc)\" x=\"\(xStr)\" y=\"\(yStr)\" width=\"\(sizeStr)\" height=\"\(sizeStr)\" rx=\"\(rxStr)\" fill=\"\(fill)\"><title>\(dayEsc): \(tokEsc) tokens</title></rect>\n"
        }
        return out
    }
}

public enum GitHubCardReadmeSnippet {
    /// Generates ready-to-paste GitHub profile README Markdown supporting light/dark mode
    /// with side-by-side full-width 2-column layout.
    public static func markdown(repository: String = GitHubCardConfig.defaultRepository) -> String {
        let trimmed = repository.trimmingCharacters(in: .whitespacesAndNewlines)
        let comment = trimmed.isEmpty ? "" : "<!-- Fill GitHub Cards · \(trimmed) -->\n"
        return """
        \(comment)<p align="center">
          <picture>
            <source media="(prefers-color-scheme: dark)" srcset="tokenfield/stats-dark.svg" />
            <source media="(prefers-color-scheme: light)" srcset="tokenfield/stats.svg" />
            <img alt="Fill AI Token Stats" src="tokenfield/stats.svg" width="49%" />
          </picture>
          <picture>
            <source media="(prefers-color-scheme: dark)" srcset="tokenfield/daily-dark.svg" />
            <source media="(prefers-color-scheme: light)" srcset="tokenfield/daily.svg" />
            <img alt="Fill Daily Token Usage" src="tokenfield/daily.svg" width="49%" />
          </picture>
        </p>
        """
    }
}
