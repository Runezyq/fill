#if os(macOS)
import AppKit
import SwiftUI
import FillCore
import UniformTypeIdentifiers

/// Pure WYSIWYG 540×675 pt vertical War Report card.
/// Rendered at `@2x` via `ImageRenderer` to produce an exact 1080×1350 PNG.
/// Intentionally avoids `Material` / `.glassEffect` so live preview and exported PNG are pixel-identical.
struct WarReportCardView: View {
    let metrics: WarReportMetrics
    let options: WarReportOptions

    static let logicalWidth: CGFloat = 540
    static let logicalHeight: CGFloat = 675

    private var palette: ShareCardPalette { options.theme.palette(for: options.themeVariant) }
    private var accentColor: Color { Color(hex: palette.accent) }
    private var secondaryAccentColor: Color { Color(hex: palette.secondaryAccent) }

    private var primaryInk: Color { Color(hex: palette.ink) }
    private var secondaryInk: Color { Color(hex: palette.muted) }
    private var surfaceStroke: Color { Color(hex: palette.border) }

    var body: some View {
        ZStack {
            canvasBackground

            VStack(alignment: .leading, spacing: 0) {
                headerSection
                rule.padding(.vertical, 15)
                totals
                Spacer(minLength: 14)
                trendSection
                Spacer(minLength: 14)
                agentShareSection
                Spacer(minLength: 14)
                rule.padding(.bottom, 16)
                rhythmSection
                if hasFooter {
                    Spacer(minLength: 14)
                    footerSection
                }
            }
            .font(.system(size: 12, weight: .medium))
            .lineLimit(1)
            .foregroundStyle(primaryInk)
            .padding(.horizontal, 28)
            .padding(.top, 28)
            .padding(.bottom, 22)
        }
        .frame(width: Self.logicalWidth, height: Self.logicalHeight)
        .clipped()
    }

    // MARK: - Theme artwork

    private var canvasBackground: some View {
        ZStack {
            LinearGradient(
                colors: [Color(hex: palette.background), Color(hex: palette.backgroundEnd)],
                startPoint: .topLeading, endPoint: .bottomTrailing
            )
            themeArtwork
                .frame(width: 210, height: 92)
                .opacity(0.42)
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topTrailing)
                .accessibilityHidden(true)
        }
    }

    private var themeArtwork: some View {
        Canvas { context, _ in
            var lines = Path()
            switch options.theme {
            case .automatic:
                return
            case .christmas:
                for offset in [0.0, 16.0] {
                    lines.move(to: CGPoint(x: -8, y: 1 + offset))
                    lines.addQuadCurve(to: CGPoint(x: 232, y: 21 + offset), control: CGPoint(x: 132, y: 65 + offset))
                }
                context.stroke(lines, with: .color(secondaryAccentColor.opacity(0.60)), lineWidth: 1)
                for (index, spark) in [CGPoint(x: 141, y: 23), CGPoint(x: 178, y: 49), CGPoint(x: 202, y: 18)].enumerated() {
                    let size: Double = index == 1 ? 10 : 6
                    var rays = Path()
                    for angle in [0.0, Double.pi / 4, Double.pi / 2, Double.pi * 3 / 4] {
                        let dx = size * cos(angle)
                        let dy = size * sin(angle)
                        rays.move(to: CGPoint(x: spark.x - dx, y: spark.y - dy))
                        rays.addLine(to: CGPoint(x: spark.x + dx, y: spark.y + dy))
                    }
                    context.stroke(rays, with: .color(accentColor.opacity(0.85)), lineWidth: 1)
                }
            case .light:
                for index in 0..<3 {
                    let x = 76.0 + Double(index * 25)
                    let y = 10.0 + Double(index * 9)
                    lines.move(to: CGPoint(x: x, y: y))
                    lines.addLine(to: CGPoint(x: 199, y: y))
                }
                context.stroke(lines, with: .color(secondaryAccentColor.opacity(0.56)), lineWidth: 1)
            case .dark:
                for index in 0..<7 {
                    let x = 72.0 + Double(index * 18)
                    lines.move(to: CGPoint(x: x, y: 3))
                    lines.addLine(to: CGPoint(x: x, y: 76))
                }
                for index in 0..<5 {
                    let y = 8.0 + Double(index * 16)
                    lines.move(to: CGPoint(x: 65, y: y))
                    lines.addLine(to: CGPoint(x: 197, y: y))
                }
                context.stroke(lines, with: .color(accentColor.opacity(0.24)), lineWidth: 1)
            case .blue:
                for index in 0..<3 {
                    let y = Double(index * 13)
                    lines.move(to: CGPoint(x: 8, y: y - 8))
                    lines.addCurve(to: CGPoint(x: 223, y: y + 26),
                                   control1: CGPoint(x: 75, y: y + 72), control2: CGPoint(x: 157, y: y - 26))
                }
                context.stroke(lines, with: .color(accentColor.opacity(0.32)), lineWidth: 1.5)
            case .pink:
                for index in 0..<3 {
                    let spread = Double(index * 13)
                    lines.addEllipse(in: CGRect(x: 61 - spread, y: -39 - spread, width: 175 + spread * 2, height: 70 + spread * 2))
                }
                context.stroke(lines, with: .color(accentColor.opacity(0.29)), lineWidth: 1)
            }
        }
    }

    private var english: Bool { options.language == .en }

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 7) {
                // The static product mark in the masthead carries no live quota.
                Canvas { context, size in
                    let unit = size.width / 100
                    context.scaleBy(x: unit, y: unit)
                    context.fill(FillDrawing.vessel, with: .color(primaryInk))
                    context.clip(to: FillDrawing.interior)
                    context.fill(FillDrawing.water(50), with: .color(primaryInk))
                }
                .frame(width: 22, height: 22)
                .accessibilityHidden(true)
                Text(verbatim: "Fill").font(.system(size: 17, weight: .semibold))
                Spacer()
                Text(verbatim: metrics.coverageLabel)
                    .font(.system(size: 12, weight: .medium).monospacedDigit())
                    .foregroundStyle(secondaryInk)
            }
            Text(verbatim: metrics.resolvedTitle)
                .font(.system(size: 25, weight: .semibold))
                .minimumScaleFactor(0.62)
        }
    }

    private var rule: some View {
        Rectangle().fill(surfaceStroke).frame(height: 1).accessibilityHidden(true)
    }

    private var totals: some View {
        HStack(alignment: .lastTextBaseline, spacing: 16) {
            VStack(alignment: .leading, spacing: 5) {
                Text(english ? "Total tokens" : "累计 Token").foregroundStyle(secondaryInk)
                Text(verbatim: metrics.totalTokens.formatted(.number.locale(Locale(identifier: "en_US"))))
                    .font(.system(size: 46, weight: .bold, design: .rounded))
                    .minimumScaleFactor(0.42)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if options.amountMode == .showAmount {
                VStack(alignment: .trailing, spacing: 5) {
                    Text(verbatim: metrics.costSourceLabel ?? (english ? "API estimate" : "API 等值估算"))
                        .foregroundStyle(secondaryInk)
                    Text(verbatim: metrics.formattedCost ?? (english ? "Unpriced" : "未计价"))
                        .font(.system(size: 25, weight: .semibold, design: .rounded))
                        .minimumScaleFactor(0.6)
                }
                .frame(width: 164, alignment: .trailing)
            } else {
                VStack(alignment: .trailing, spacing: 5) {
                    Text(english ? "Active days" : "活跃天数").foregroundStyle(secondaryInk)
                    Text(verbatim: "\(metrics.activeDays) / \(metrics.totalDaysInScope)")
                        .font(.system(size: 23, weight: .semibold, design: .rounded))
                }
            }
        }
        .monospacedDigit()
    }

    private var trendSection: some View {
        let peak = max(1, metrics.chartSeries.map(\.tokens).max() ?? 1)
        let annual = metrics.chartSeries.count == 12
        let end = metrics.chartSeries.count
        return VStack(spacing: 9) {
            HStack {
                Text(annual ? (english ? "Monthly tokens" : "每月用量") : (english ? "Daily tokens" : "每日用量"))
                Spacer(minLength: 4)
                Text(verbatim: (english ? "Peak  " : "最高  ") + WarReportCalculator.formatCompactTokens(peak))
                    .monospacedDigit()
            }
            .foregroundStyle(secondaryInk)
            HStack(alignment: .bottom, spacing: annual ? 7 : 3) {
                ForEach(Array(metrics.chartSeries.enumerated()), id: \.element.id) { index, point in
                    let amount = CGFloat(point.tokens) / CGFloat(peak)
                    let tick = annual || index == 0 || index == end - 1
                        || ((index + 1).isMultiple(of: 5) && index + 3 < end)
                    VStack(spacing: 6) {
                        Spacer(minLength: 0)
                        UnevenRoundedRectangle(topLeadingRadius: annual ? 5 : 3, topTrailingRadius: annual ? 5 : 3)
                            .fill(point.tokens == 0 ? surfaceStroke : point.tokens == peak ? primaryInk : accentColor.opacity(0.72))
                            .frame(height: point.tokens == 0 ? 1 : max(2, amount * 74))
                        Color.clear.frame(height: 14)
                            .overlay {
                                if tick {
                                    Text(verbatim: String(index + 1))
                                        .font(.system(size: 11).monospacedDigit())
                                        .foregroundStyle(secondaryInk).fixedSize()
                                }
                            }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
            .frame(height: 94)
        }
    }

    private var agentShareSection: some View {
        let shares = legendShares
        return VStack(alignment: .leading, spacing: 8) {
            HStack {
                Text(english ? "Usage by agent" : "各 Agent 用量")
                Spacer()
                Text(verbatim: english ? "\(metrics.agentShares.count) active" : "\(metrics.agentShares.count) 个工具")
            }
            .foregroundStyle(secondaryInk)
            ForEach(shares) { share in
                HStack(spacing: 12) {
                    Text(verbatim: share.displayName)
                        .font(.system(size: 14, weight: .medium))
                        .minimumScaleFactor(0.68)
                        .frame(width: 132, alignment: .leading)
                    GeometryReader { proxy in
                        Capsule().fill(primaryInk.opacity(0.10))
                            .overlay(alignment: .leading) {
                                Capsule().fill(accentColor)
                                    .frame(width: proxy.size.width * max(0, min(1, share.ratio)))
                            }
                    }.frame(height: 6)
                    Text(verbatim: WarReportCalculator.formatCompactTokens(share.tokens))
                        .foregroundStyle(secondaryInk).minimumScaleFactor(0.76).frame(width: 74, alignment: .trailing)
                    Text(verbatim: share.percentage(among: shares.count))
                        .fontWeight(.semibold).frame(width: 51, alignment: .trailing)
                }
                .monospacedDigit().font(.system(size: 13))
                .frame(height: 17)
            }
        }
    }

    private var legendShares: [WarReportAgentShare] {
        guard metrics.agentShares.count > 5 else { return metrics.agentShares }
        let other = metrics.agentShares.dropFirst(4)
        return Array(metrics.agentShares.prefix(4)) + [
            WarReportAgentShare(id: "others", displayName: english ? "Other (\(other.count))" : "其他 \(other.count) 项",
                                tokens: other.reduce(0) { $0 + min(Int64.max - $0, $1.tokens) },
                                ratio: other.reduce(0) { $0 + $1.ratio })
        ]
    }

    private var rhythmSection: some View {
        let streak = metrics.longestStreak?.days ?? metrics.activeDays
        let busiest = metrics.busiestDay
        return HStack(spacing: 14) {
            metric(english ? "Busiest day" : "最忙一天",
                   value: busiest.map { String($0.date.suffix(5)) } ?? "—",
                   caption: busiest.map { WarReportCalculator.formatCompactTokens($0.tokens) + " tokens" } ?? "—")
            metric(english ? "Longest streak" : "最长连续活跃",
                   value: english ? "\(streak) " + (streak == 1 ? "day" : "days") : "\(streak) 天",
                   caption: streakCaption)
            let rhythm = metrics.rhythm
            let hour = rhythm.peakHourRange
            metric(hour == nil ? (english ? "Top weekday" : "最活跃日") : (english ? "Peak hours" : "高峰时段"),
                   value: hour ?? rhythm.peakWeekdayLabel ?? "—",
                   caption: rhythmCaption)
        }
    }

    private var streakCaption: String {
        if options.amountMode == .showAmount {
            return english ? "Active \(metrics.activeDays) / \(metrics.totalDaysInScope)" : "活跃 \(metrics.activeDays) / \(metrics.totalDaysInScope) 天"
        }
        guard let streak = metrics.longestStreak else { return "—" }
        if streak.startDate == streak.endDate { return String(streak.startDate.suffix(5)) }
        return "\(streak.startDate.suffix(5)) – \(streak.endDate.suffix(5))"
    }

    private var rhythmCaption: String {
        let rhythm = metrics.rhythm
        if rhythm.fiveHourHitCount > 0 {
            return english ? "5h limit reached × \(rhythm.fiveHourHitCount)" : "5 小时用尽 \(rhythm.fiveHourHitCount) 次"
        }
        if rhythm.peakHourRange != nil, let weekday = rhythm.peakWeekdayLabel {
            return english ? "Busiest on \(weekday)" : "最活跃日 \(weekday)"
        }
        return english ? "By token volume" : "按总用量统计"
    }

    private func metric(_ title: String, value: String, caption: String) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(verbatim: title).foregroundStyle(secondaryInk)
            Text(verbatim: value)
                .font(.system(size: 19, weight: .semibold, design: .rounded))
            Text(verbatim: caption)
                .font(.system(size: 11)).foregroundStyle(secondaryInk)
        }
        .monospacedDigit().minimumScaleFactor(0.72)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var hasFooter: Bool {
        !metrics.visibleFactTags.isEmpty || metrics.resolvedSignature != nil || metrics.selectionFootnote != nil
            || (options.amountMode == .showAmount && metrics.exchangeRateNote != nil)
    }

    private var footerSection: some View {
        VStack(alignment: .leading, spacing: 8) {
            if !metrics.visibleFactTags.isEmpty {
                Text(verbatim: metrics.visibleFactTags.prefix(4).map(\.text).joined(separator: "   ·   "))
                    .font(.system(size: 12, weight: .medium)).minimumScaleFactor(0.72)
            }
            if metrics.resolvedSignature != nil || metrics.selectionFootnote != nil ||
                (options.amountMode == .showAmount && metrics.exchangeRateNote != nil) {
                HStack(spacing: 12) {
                    if let signature = metrics.resolvedSignature {
                        Text(verbatim: signature).layoutPriority(1)
                    }
                    Spacer(minLength: 0)
                    if let scope = metrics.selectionFootnote {
                        Text(verbatim: scope).layoutPriority(2)
                    }
                    if options.amountMode == .showAmount, let note = metrics.exchangeRateNote {
                        Text(verbatim: note).layoutPriority(2)
                    }
                }
                .font(.system(size: 11)).minimumScaleFactor(0.68)
                .foregroundStyle(secondaryInk)
            }
        }
    }


}

/// Renders `WarReportCardView` into exact 1080×1350 (@2x) PNG data without extra metadata.
@MainActor
enum WarReportPNGExporter {
    static func renderPNGData(
        metrics: WarReportMetrics,
        options: WarReportOptions
    ) -> Data? {
        let card = WarReportCardView(metrics: metrics, options: options)
        let renderer = ImageRenderer(content: card)
        renderer.proposedSize = ProposedViewSize(
            width: WarReportCardView.logicalWidth,
            height: WarReportCardView.logicalHeight
        )
        renderer.scale = 2.0
        guard let cgImage = renderer.cgImage else { return nil }
        let rep = NSBitmapImageRep(cgImage: cgImage)
        rep.size = NSSize(width: WarReportCardView.logicalWidth, height: WarReportCardView.logicalHeight)
        return rep.representation(using: .png, properties: [:])
    }

    static func suggestedFilename(for period: WarReportPeriod) -> String {
        switch period {
        case .year(let y):
            return "Fill-WarReport-\(y).png"
        case .month(let y, let m):
            return String(format: "Fill-WarReport-%04d-%02d.png", y, m)
        }
    }

    @discardableResult
    static func copyToPasteboard(metrics: WarReportMetrics, options: WarReportOptions) -> Bool {
        guard let data = renderPNGData(metrics: metrics, options: options),
              let image = NSImage(data: data) else { return false }
        let pb = NSPasteboard.general
        pb.clearContents()
        pb.setData(data, forType: .png)
        pb.writeObjects([image])
        return true
    }

    static func saveWithPanel(metrics: WarReportMetrics, options: WarReportOptions) -> URL? {
        guard let data = renderPNGData(metrics: metrics, options: options) else { return nil }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.png]
        panel.nameFieldStringValue = suggestedFilename(for: metrics.period)
        panel.canCreateDirectories = true
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        do {
            try data.write(to: url, options: .atomic)
            return url
        } catch {
            return nil
        }
    }
}

private extension Color {
    init(hex: String) {
        let cleaned = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        var int: UInt64 = 0
        Scanner(string: cleaned).scanHexInt64(&int)
        let r = Double((int >> 16) & 0xFF) / 255.0
        let g = Double((int >> 8) & 0xFF) / 255.0
        let b = Double(int & 0xFF) / 255.0
        self.init(red: r, green: g, blue: b)
    }
}
#endif
