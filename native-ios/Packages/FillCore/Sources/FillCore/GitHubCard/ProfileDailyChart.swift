import Foundation

extension GitHubCardSVGRenderer.Sheet {
    private typealias SVG = GitHubCardSVGRenderer

    private func mark(_ day: GitHubCardDailyPoint, x: Double, y: Double, width: Double, height: Double,
                      radius: Double, fill: String) -> String {
        let date = SVG.escapeXML(day.date)
        let number = SVG.formatInteger(day.totalTokens)
        let tip = "\(date) · \(number) \(english ? "tokens" : "Token")"
        return """
        <rect data-day="\(date)" x="\(SVG.decimal(x))" y="\(SVG.decimal(y))" width="\(SVG.decimal(width))" height="\(SVG.decimal(height))" rx="\(SVG.decimal(radius))" fill="\(fill)"><title>\(tip)</title></rect>
        """
    }

    /// With one selected tool, a second 100% label adds little. Show its running
    /// total over the same public dates as the daily card. Never interpolate missing days.
    func singleSource(_ row: GitHubCardSVGRenderer.Row) -> String {
        let p = palette
        let dates = summary.dailySeries
        let peak = Double(max(1, summary.windowTotalTokens))
        let bottom = rule - 19
        var chart = "<circle cx=\"29\" cy=\"126\" r=\"4.5\" fill=\"\(p.accent)\"/>"
        chart += SVG.label(row.name, x: 44, y: 131, color: p.ink, size: 15, maxWidth: 228, weight: 600)
        guard !dates.isEmpty, summary.windowTotalTokens > 0 else {
            let note = english ? "No records for the last \(summary.windowDays) days" : "\(period)暂无用量记录"
            return chart + SVG.label(note, x: 250, y: (rule + 144) / 2, color: p.muted, size: 14, anchor: "middle")
        }
        let label = english ? "\(period) · cumulative" : "\(period)累计"
        chart += SVG.label(label, x: 476, y: 131, color: p.muted, size: 12, maxWidth: 185, anchor: "end")
        let step = 446.0 / Double(dates.count)
        var path = "M24 \(bottom)"
        var accumulated: Int64 = 0
        for (i, day) in dates.enumerated() {
            accumulated = addGitHubCardTokens(accumulated, day.totalTokens)
            let x = 24.0 + (Double(i) + 0.5) * step
            let y = Double(bottom) - Double(bottom - 153) * Double(accumulated) / peak
            path += "H\(SVG.decimal(x))V\(SVG.decimal(y))"
        }
        path += "H470"
        chart += """
        <path d="\(path)V\(bottom)H24Z" fill="\(p.accent)" fill-opacity=".09"/>
        <path d="\(path)" stroke="\(p.accent)" stroke-width="2.5" stroke-linejoin="round" fill="none"/>
        <circle cx="470" cy="153" r="4" fill="\(p.accent)"/>
        """
        return chart
    }

    func legend() -> String {
        let p = palette
        let y = rule + 33
        var result = SVG.label(english ? "Less" : "少", x: 364, y: y, color: p.muted, size: 12, anchor: "end")
        for (i, fill) in p.heatmap.enumerated() {
            result += "<rect x=\"\(372+i*14)\" y=\"\(y-10)\" width=\"11\" height=\"11\" rx=\"2\" fill=\"\(fill)\"/>"
        }
        result += SVG.label(english ? "More" : "多", x: 476, y: y, color: p.muted, size: 12, anchor: "end")
        return result
    }

    /// Positions are dates, not samples: days with no records leave a gap.
    func bars() -> String {
        let p = palette
        let points = summary.dailySeries
        let count = points.count
        guard count > 0 else { return "" }
        let spacing = 452 / Double(count)
        let gap = min(7, max(0.6, spacing * 0.24))
        let width = min(44, spacing - gap)
        let bottom = Double(rule - 38)
        let plot = bottom - 115
        let peak = Double(max(1, summary.peakDayTokens))
        let midpoint = SVG.decimal(bottom - plot / 2)
        var output = """
        <path d="M24 \(Int(bottom)).5h452" stroke="\(p.border)"/>
        <path d="M24 \(midpoint)h452" stroke="\(p.border)" stroke-dasharray="3 4"/>
        """
        let peakIndex = points.lastIndex { $0.date == summary.peakDayDate }
        for (i, point) in points.enumerated() {
            let x = 24 + Double(i) * spacing + (spacing - width) / 2
            let h = min(plot, Double(point.totalTokens) / peak * plot)
            let highlighted = i == peakIndex
            let fill = highlighted ? p.ink : p.heatmap[3]
            output += mark(point, x: x, y: bottom - h, width: width, height: h,
                           radius: min(3.5, width / 3, h / 2), fill: fill)
            if highlighted {
                output += "<circle cx=\"\(SVG.decimal(x + width / 2))\" cy=\"\(Int(bottom - plot) - 7)\" r=\"2.75\" fill=\"\(p.ink)\"/>"
            }
        }
        for i in [0, count / 2, count - 1] {
            let first = i == 0
            let last = i == count - 1
            let x = first ? 24 : last ? 476 : Int(24 + (Double(i) + 0.5) * spacing)
            output += SVG.label(compactDate(points[i].date), x: x, y: rule-16, color: p.muted, size: 12,
                                anchor: first ? "start" : last ? "end" : "middle")
        }
        return output
    }

    /// Short ranges read like a month. Longer ranges start each column on Monday.
    func calendar() -> String {
        let points = summary.dailySeries
        guard let start = points.first?.date else { return "" }
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(secondsFromGMT: 0)!
        let date = start.split(separator: "-").compactMap { Int($0) }
        guard date.count == 3, let first = cal.date(from: .init(year: date[0], month: date[1], day: date[2])) else { return "" }
        let weekday = (cal.component(.weekday, from: first) + 5) % 7
        // A complete one- or two-week strip starts on the first visible day.
        let shift = points.count <= 21 && points.count.isMultiple(of: 7) ? weekday : 0
        let offset = weekday - shift
        let weeks = (offset + points.count + 6) / 7
        let short = points.count <= 35
        let cols = short ? 7 : weeks
        let rows = short ? weeks : 7
        let left = short ? 24.0 : 60.0
        let gap = cols >= 20 || rows > 5 ? 3.0 : 4.0
        let column = (476 - left + gap) / Double(cols)
        let top = short ? 121.0 : 104.0
        let available = Double(rule - 14) - top
        let line = min(50, (available + gap) / Double(rows))
        let origin = top + (available - Double(rows) * line + gap) / 2
        let p = palette
        var output = ""
        let labels = english ? ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"] : ["一","二","三","四","五","六","日"]
        for i in labels.indices where short || i.isMultiple(of: 2) {
            let name = labels[(i + shift) % 7]
            let x = short ? Int(left + (Double(i) + 0.5) * column - gap / 2) : 24
            let y = short ? Int(origin) - 9 : Int(origin + (Double(i) + 0.5) * line - gap / 2) + 4
            output += SVG.label(name, x: x, y: y, color: p.muted, size: 11.5, anchor: short ? "middle" : "start")
        }
        for (i, point) in points.enumerated() {
            let week = (i + offset) / 7
            let day = (i + offset) % 7
            let x = left + Double(short ? day : week) * column
            let y = origin + Double(short ? week : day) * line
            let width = column - gap
            let height = line - gap
            let level = min(max(point.level, 0), 4)
            let fill = p.heatmap[level]
            let radius = min(5, width / 4, height / 4)
            output += mark(point, x: x, y: y, width: width, height: height, radius: radius, fill: fill)
            let peak = point.date == summary.peakDayDate
            if peak {
                output += "<rect x=\"\(SVG.decimal(x - 0.75))\" y=\"\(SVG.decimal(y - 0.75))\" width=\"\(SVG.decimal(width + 1.5))\" height=\"\(SVG.decimal(height + 1.5))\" rx=\"\(SVG.decimal(radius + 0.75))\" fill=\"none\" stroke=\"\(p.ink)\" stroke-width=\"1.5\"/>"
            }
            if short {
                let text = Int(point.date.suffix(2)).map(String.init) ?? ""
                let foreground = Self.foreground(for: fill)
                output += SVG.label(text, x: Int((x + width / 2).rounded()), y: Int((y + height / 2).rounded()) + 4,
                                    color: foreground, size: min(14, height * 0.73), weight: peak ? 700 : 400, anchor: "middle")
            }
        }
        return output
    }

    /// Choose the higher contrast foreground for a numbered cell, across all user palettes.
    private static func foreground(for color: String) -> String {
        let rgb = Int(color.dropFirst(), radix: 16) ?? 0
        func channel(_ shift: Int) -> Double {
            let u = Double((rgb >> shift) & 0xff) / 255.0
            return u <= 0.04045 ? u / 12.92 : pow((u + 0.055) / 1.055, 2.4)
        }
        let luminance = 0.2126 * channel(16) + 0.7152 * channel(8) + 0.0722 * channel(0)
        return luminance < 0.179 ? "#FFFFFF" : "#000000"
    }
}
