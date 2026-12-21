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

    static func escapeXML(_ text: String) -> String {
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
        let page = Sheet(summary, theme, options, adaptive)
        let en = page.english
        let rows = page.rows
        let header = en ? "Total tokens" : "Token 总量"
        let period = options.includesAllHistory ? (en ? "All history" : "全部历史") : page.period
        let scope = options.includesAllHistory ? summary.scopeStartDate : summary.dailySeries.first?.date
        let range = page.dateRange(from: scope)
        let today = formatInteger(summary.todayTokens)
        let amount = formatInteger(summary.cumulativeTokens)
        let title = en ? "Fill · AI Token Usage" : "盏 · Fill · AI Token 总量"
        let todayLabel = en ? "Today" : "今日 Token"
        let hasRecords = summary.cumulativeTokens > 0
        var contents = page.heading(header, range: "\(period)  ·  \(range)")
        contents += page.lead(hasRecords ? amount : "–", title: todayLabel, value: hasRecords ? today : "–")
        if hasRecords, !rows.isEmpty {
            contents += page.breakdown()
        } else {
            contents += page.emptyMessage
        }
        let metric: String
        let value: String
        let note: String
        let detail: String
        if options.showAPIValue {
            metric = en ? "Est. API value" : "API 等值估算"
            value = hasRecords ? formatMoney(summary.equivalentAPIValue, displayCurrency: summary.resolvedDisplayCurrency) : "–"
            if !hasRecords {
                note = page.localDates
            } else if summary.equivalentAPIValue == nil {
                note = en ? "Pricing unavailable" : "暂无可用单价"
            } else if summary.hasIncompletePricing, let ratio = summary.pricingCoverage, ratio.isFinite {
                let coverage = page.percent(ratio, roundDown: true)
                note = en ? "\(coverage) of tokens priced" : "已计价 \(coverage) 的 Token"
            } else if summary.hasIncompletePricing || summary.pricingCoverage == nil {
                note = en ? "Pricing coverage unknown" : "计价覆盖不详"
            } else {
                note = en ? "Actual bills may differ" : "实际账单可能不同"
            }
            detail = en ? "API-equivalent estimate" : "API 等值估算"
        } else {
            metric = en ? "Active streak" : "连续活跃"
            value = hasRecords ? (en ? "\(summary.currentStreakDays)d" : "\(summary.currentStreakDays) 天") : "–"
            note = en ? "Includes cached tokens" : "含缓存 Token"
            detail = en ? "Token totals include cache" : "Token 汇总含缓存"
        }
        contents += page.footer(metric, value, note)
        let tools = rows.map { "\($0.name) \(formatInteger($0.tokens))" }.joined(separator: " · ")
        let description = [period, range, hasRecords ? "\(header) \(amount)" : (en ? "No usage recorded" : "暂无用量记录"),
                           hasRecords ? "\(todayLabel) \(today)" : "", tools,
                           "\(metric) \(value)", detail, note, page.caveat].filter { !$0.isEmpty }.joined(separator: ". ")
        return page.image(title, description, contents)
    }

    public static func renderDailyCard(
        summary: GitHubCardSummary,
        theme: GitHubCardTheme,
        options: GitHubCardRenderOptions = GitHubCardRenderOptions(),
        adaptive: Bool = false
    ) -> String {
        let page = Sheet(summary, theme, options, adaptive)
        let en = page.english
        let days = summary.windowDays
        let peak = summary.peakDayTokens > 0 ? formatInteger(summary.peakDayTokens) : "–"
        let hasDays = summary.activeDaysInWindow > 0
        let active = Int64(max(1, min(summary.activeDaysInWindow, days)))
        let mean = summary.windowTotalTokens / active + (summary.windowTotalTokens % active * 2 >= active ? 1 : 0)
        let average = hasDays ? formatInteger(mean) : "–"
        let title = en ? "Last \(days) Days Token Usage" : "近 \(days) 天每日 Token 消耗"
        let metric = en ? "Peak day" : "单日峰值"
        let averageLabel = en ? "Active-day avg." : "活跃日均 Token"
        let activeLabel = en ? "Active days" : "活跃天数"
        let activeValue = "\(summary.activeDaysInWindow) / \(days)"
        let range = page.dateRange(from: summary.dailySeries.first?.date)
        let date = summary.peakDayDate.map { page.compactDate($0) } ?? "–"
        var contents = page.heading(en ? "Daily tokens" : "每日 Token", range: "\(page.period)  ·  \(range)")
        contents += page.lead(peak, title: activeLabel, value: activeValue,
                              annotation: hasDays ? (en ? "Peak · \(date)" : "\(date) 峰值") : nil)
        if hasDays {
            switch options.dailyChartStyle {
            case .bars: contents += page.bars()
            case .heatmap: contents += page.calendar()
            }
        } else {
            contents += page.emptyMessage
        }
        let showScale = hasDays && options.dailyChartStyle == .heatmap && page.caveat.isEmpty
        contents += page.footer(averageLabel, average, showScale ? "" : page.localDates)
        if showScale { contents += page.legend() }
        let description = [range, "\(metric) \(summary.peakDayDate ?? "") · \(peak)",
                           "\(activeLabel) \(activeValue)", "\(averageLabel) \(average)", page.caveat]
            .filter { !$0.isEmpty }.joined(separator: ". ")
        return page.image("Fill · " + title, description, contents)
    }

    struct Row {
        let name: String
        let tokens: Int64
        let color: String
    }

    /// One page geometry for both files, including the optional rows below the fifth tool.
    struct Sheet {
        let summary: GitHubCardSummary
        let palette: ShareCardPalette
        let english: Bool
        let rows: [Row]
        let height: Int
        let festive: Bool

        init(_ data: GitHubCardSummary, _ theme: GitHubCardTheme, _ options: GitHubCardRenderOptions, _ adaptive: Bool) {
            let design = options.selectedTheme
            let palette = adaptive ? design.profilePalette(for: theme, accent: options.accentTheme)
                : design.palette(for: theme, accent: options.accentTheme)
            let dark = (adaptive ? theme : design.appearance(for: theme)) == .dark
            // Codex and Antigravity are frequently adjacent. Keep their marks distinct
            // even when the card is reduced to the width of a GitHub profile column.
            let builtIn = data.perSourceTotals.map { entry -> Row in
                let swatch = switch entry.source {
                case .codex: dark ? "#86B4FF" : "#3166BE"
                case .geminiCLI: dark ? "#F1C75D" : "#B37B21"
                case .antigravity: dark ? "#5DCEB5" : "#108571"
                default: dark ? entry.source.accentHexDark : entry.source.accentHexLight
                }
                return Row(name: entry.source.displayName, tokens: entry.tokens, color: swatch)
            }
            let thirdParty = data.customSourceTotals.enumerated().map { index, entry in
                let name = publicToolName(for: entry.id, index: data.selectedThirdPartyIDs.firstIndex(of: entry.id) ?? index,
                                          language: options.language)
                let color = validatedHex(dark ? entry.accentHexDark : entry.accentHexLight) ?? palette.accent
                return Row(name: name, tokens: entry.tokens, color: color)
            }
            self.festive = design == .christmas
            self.english = options.language == .en
            self.summary = data
            self.palette = palette
            self.rows = data.cumulativeTokens == 0 ? [] : (builtIn + thirdParty).sorted {
                if $0.tokens != $1.tokens { return $0.tokens > $1.tokens }
                return $0.name < $1.name
            }
            height = cardHeight + max(0, rows.count - 5) * 22
        }

        var rule: Int { height - 57 }
        var period: String { english ? "Last \(summary.windowDays) days" : "近 \(summary.windowDays) 天" }
        var localDates: String { english ? "Local dates" : "按本地日期" }
        var caveat: String {
            summary.hasPartialCodexUsage ? (english ? "Partial Codex logs" : "Codex 日志不全") : ""
        }
        var emptyMessage: String {
            label(english ? "No usage recorded" : "暂无用量记录", x: 250, y: (rule + 115) / 2,
                  color: palette.muted, size: 15, anchor: "middle")
        }

        func compactDate(_ day: String) -> String {
            guard day.count == 10 else { return day }
            return day.suffix(5).replacingOccurrences(of: "-", with: "/")
        }

        func dateRange(from start: String?) -> String {
            let end = summary.referenceDate
            guard let start, start != end else { return end }
            let last = start.prefix(4) == end.prefix(4) ? String(end.suffix(5)) : end
            return "\(start) – \(last)"
        }

        func percent(_ ratio: Double, roundDown: Bool = false) -> String {
            guard ratio.isFinite, ratio > 0 else { return "0%" }
            if ratio < 0.01 { return "<1%" }
            if ratio < 1, ratio > 0.99 { return ">99%" }
            return "\(Int((min(ratio, 1) * 100).rounded(roundDown ? .down : .toNearestOrAwayFromZero)))%"
        }

        func heading(_ metric: String, range: String) -> String {
            let p = palette
            // The same vessel as the website and menu bar. Never imply a live quota on a static usage card.
            var mark = """
            <g transform="translate(23 18) scale(.215)" fill="\(p.accent)">
              <path d="M39 18 A11 11 0 0 0 61 18 Q61 12 50 2 Q39 12 39 18Z M4 37 C3 28 15 27 16 36 C19 54 32 65 50 65 C68 65 81 54 84 36 C85 27 97 28 96 37 C93 62 74 77 50 77 C26 77 7 62 4 37Z M30 84 H70 V95 H30Z M26 42 Q38 39 50 42 Q62 45 74 42 C71 51 62 58 50 58 C38 58 29 51 26 42Z"/>
            </g>
            """
            mark += label("Fill", x: 51, y: 34, color: p.ink, size: 17, weight: 700)
            if festive {
                mark += """
                <path d="M87 21v14 M81 24.5l12 7 M81 31.5l12 -7 M85 23l2 1.5 2 -1.5 M85 33l2 -1.5 2 1.5" stroke="\(p.accent)" stroke-linecap="round" stroke-width="1.4" fill="none"/>
                """
            } else {
                mark += "<path d=\"M86 21v15\" stroke=\"\(p.border)\"/>"
            }
            mark += label(metric, x: 99, y: 34, color: p.ink, size: 15, maxWidth: 127, weight: 600)
            mark += label(range, x: 476, y: 33, color: p.muted, size: 12.5, maxWidth: 245, anchor: "end")
            return mark
        }

        func lead(_ number: String, title: String, value: String, annotation: String? = nil) -> String {
            let p = palette
            let maxWidth = annotation == nil ? 285.0 : 240.0
            let size = fittedSize(number, size: 36, width: maxWidth, weight: 700)
            var result = label(number, x: 23, y: 84, color: p.ink, size: size, weight: 700)
            if let annotation {
                let x = 24 + Int(ceil(measuredWidth(number, size: size, weight: 700))) + 10
                result += label(annotation, x: x, y: 82, color: p.muted, size: 13, maxWidth: Double(365 - x))
            }
            result += label(title, x: 476, y: 60, color: p.muted, size: 12, maxWidth: 140, anchor: "end")
            result += label(value, x: 476, y: 84, color: p.ink, size: 20,
                            maxWidth: annotation == nil ? 156 : 106, weight: 600, anchor: "end")
            return result
        }

        func breakdown() -> String {
            let p = palette
            let total = max(1, rows.reduce(0.0) { $0 + Double($1.tokens) })
            let active = rows.filter { $0.tokens > 0 }
            if rows.count == 1, let row = rows.first { return singleSource(row) }
            var cursor = 24.0
            var result = ""
            for (i, row) in active.enumerated() {
                let slot = min(max(0, 476 - cursor), Double(row.tokens) / total * 452)
                let inset = min(1, slot * 0.07)
                let start = cursor + (i == 0 ? 0 : inset)
                let span = cursor + slot - start - (i == active.count - 1 ? 0 : inset)
                result += "<rect x=\"\(decimal(start))\" y=\"105\" width=\"\(decimal(max(0, span)))\" height=\"12\" rx=\"\(decimal(min(3, max(0, span) / 2)))\" fill=\"\(row.color)\"/>"
                cursor += slot
            }
            let pitch = min(40.0, Double(rule - 130) / Double(max(1, rows.count)))
            let origin = (Double(rule + 117) - pitch * Double(rows.count - 1)) / 2
            for (index, row) in rows.enumerated() {
                let y = Int((origin + pitch * Double(index)).rounded())
                let ratio = active.count > 1 && row.tokens > 0 && Double(row.tokens) >= total
                    ? ">99%" : percent(Double(row.tokens) / total)
                result += "<circle cx=\"29\" cy=\"\(y)\" r=\"4.5\" fill=\"\(row.color)\"/>"
                result += label(row.name, x: 44, y: y+5, color: p.ink, size: 14, maxWidth: 185, weight: 600)
                result += label(formatInteger(row.tokens), x: 409, y: y+5, color: p.ink, size: 14,
                                maxWidth: 168, weight: 600, anchor: "end")
                result += label(ratio, x: 476, y: y+5, color: p.muted, size: 13.5, maxWidth: 59, anchor: "end")
            }
            return result
        }

        func footer(_ name: String, _ value: String, _ explanation: String) -> String {
            let p = palette
            let y = rule + 33
            var result = "<path d=\"M24 \(rule).5h452\" stroke=\"\(p.border)\"/>"
            let start = 24 + Int(measuredWidth(name, size: 13, weight: 600).rounded(.up)) + 12
            result += label(name, x: 24, y: y, color: p.muted, size: 13, maxWidth: Double(start - 31))
            result += label(value, x: start, y: y, color: p.ink, size: 16,
                            maxWidth: Double(291-start), weight: 700)
            let noteY = caveat.isEmpty ? y : y-9
            result += label(explanation, x: 476, y: noteY, color: p.muted, size: 12, maxWidth: 174, anchor: "end")
            result += label(caveat, x: 476, y: y+9, color: p.ink, size: 12, maxWidth: 174, anchor: "end")
            return result
        }

        func image(_ title: String, _ description: String, _ contents: String) -> String {
            let p = palette
            return """
            <svg xmlns="http://www.w3.org/2000/svg" width="\(cardWidth)" height="\(height)" viewBox="0 0 \(cardWidth) \(height)" role="img" aria-label="\(escapeXML(title))" lang="\(english ? "en" : "zh-Hans")">
            <title>\(escapeXML(title))</title>
            <desc>\(escapeXML(description))</desc>
            <rect x="0.5" y="0.5" width="499" height="\(height-1)" rx="15" fill="\(p.background)" stroke="\(p.border)"/>
            <g font-family="\(fontStack)" style="font-variant-numeric:tabular-nums">\(contents)</g>
            </svg>
            """
        }
    }

    private static func measuredWidth(_ text: String, size: Double, weight: Int) -> Double {
        let font = CTFontCreateWithName((weight >= 600 ? "Arial-BoldMT" : "ArialMT") as CFString, size, nil)
        let attributes: [NSAttributedString.Key: Any] = [NSAttributedString.Key(kCTFontAttributeName as String): font]
        let line = CTLineCreateWithAttributedString(NSAttributedString(string: text, attributes: attributes))
        return CTLineGetTypographicBounds(line, nil, nil, nil)
    }

    private static func fittedSize(_ text: String, size: Double, width: Double, weight: Int) -> Double {
        let measured = measuredWidth(text, size: size, weight: weight)
        return measured > width ? size * width / measured : size
    }


    static func label(
        _ text: String, x: Int, y: Int, color: String, size: Double, maxWidth: Double? = nil,
        weight: Int = 400, anchor: String = "start"
    ) -> String {
        guard !text.isEmpty else { return "" }
        let fontSize = maxWidth.map { fittedSize(text, size: size, width: $0, weight: weight) } ?? size
        return "<text x=\"\(x)\" y=\"\(y)\" text-anchor=\"\(anchor)\" fill=\"\(color)\" font-size=\"\(decimal(fontSize))\" font-weight=\"\(weight)\">\(escapeXML(text))</text>"
    }

    private static func validatedHex(_ value: String) -> String? {
        value.range(of: #"^#[0-9A-Fa-f]{6}$"#, options: .regularExpression) == nil ? nil : value
    }

    static func decimal(_ value: Double) -> String {
        String(format: "%.2f", locale: .init(identifier: "en_US_POSIX"), value)
    }

}
