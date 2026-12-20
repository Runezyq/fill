#if os(macOS)
import AppKit
import SwiftUI
import TokenfieldCore
import UniformTypeIdentifiers

/// Pure WYSIWYG 540×675 pt vertical War Report card.
/// Rendered at `@2x` via `ImageRenderer` to produce an exact 1080×1350 PNG.
/// Intentionally avoids `Material` / `.glassEffect` so live preview and exported PNG are pixel-identical.
struct WarReportCardView: View {
    let metrics: WarReportMetrics
    let options: WarReportOptions
    let appIcon: NSImage?

    static let logicalWidth: CGFloat = 540
    static let logicalHeight: CGFloat = 675

    private var isDark: Bool { options.theme.appearance(for: options.themeVariant) == .dark }
    private var palette: ShareCardPalette { options.theme.palette(for: options.themeVariant) }
    private var accentColor: Color {
        Color(hex: options.theme == .automatic
              ? (isDark ? options.accent.accentHexDark : options.accent.accentHexLight) : palette.accent)
    }

    private var secondaryAccentColor: Color {
        Color(hex: options.theme == .automatic
              ? (isDark ? options.accent.secondaryHexDark : options.accent.secondaryHexLight) : palette.secondaryAccent)
    }

    private var primaryInk: Color { Color(hex: palette.ink) }
    private var secondaryInk: Color { Color(hex: palette.muted) }
    private var tertiaryInk: Color { secondaryInk }
    private var surfaceFill: Color { Color(hex: palette.surface).opacity(0.85) }
    private var surfaceStroke: Color { Color(hex: palette.border) }

    var body: some View {
        ZStack {
            canvasBackground

            VStack(alignment: .leading, spacing: 12) {
                headerSection
                heroMetricsSection
                agentShareSection
                rhythmMetricsSection
                trendStripSection
                if !metrics.visibleFactTags.isEmpty {
                    factTagsSection
                }
                Spacer(minLength: 4)
                footerSection
            }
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

    // MARK: - Header

    private var headerSection: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .center) {
                Text(metrics.period.badgeText)
                    .font(.system(size: 11, weight: .bold, design: .monospaced))
                    .tracking(1.1)
                    .foregroundStyle(accentColor)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(accentColor.opacity(isDark ? 0.16 : 0.11), in: Capsule())

                Spacer()

                Text(metrics.coverageLabel)
                    .font(.system(size: 11, weight: .medium, design: .monospaced))
                    .foregroundStyle(secondaryInk)
            }

            Text(metrics.resolvedTitle)
                .font(.system(size: 27, weight: .bold, design: .rounded))
                .foregroundStyle(primaryInk)
                .lineLimit(1)
                .minimumScaleFactor(0.56)

            if let sig = metrics.resolvedSignature {
                Text(sig)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(secondaryInk)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
        }
    }

    // MARK: - Hero 2-Up KPI Cards

    private var heroMetricsSection: some View {
        HStack(spacing: 12) {
            // Left: Total Tokens
            glassPanel(padding: 15) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("累计 Token 消耗")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(secondaryInk)
                    Text(WarReportCalculator.formatCompactTokens(metrics.totalTokens))
                        .font(.system(size: 32, weight: .bold, design: .rounded))
                        .monospacedDigit()
                        .foregroundStyle(primaryInk)
                        .lineLimit(1)
                        .minimumScaleFactor(0.7)
                    Text(exactIntegerString(metrics.totalTokens))
                        .font(.system(size: 11, weight: .medium, design: .monospaced))
                        .foregroundStyle(tertiaryInk)
                        .lineLimit(1)
                        .minimumScaleFactor(0.68)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }

            // Right: Spend (when showAmount) OR Active Scope (when shareOnly)
            glassPanel(padding: 15) {
                VStack(alignment: .leading, spacing: 4) {
                    if options.amountMode == .showAmount, let formattedCost = metrics.formattedCost {
                        Text(metrics.costSourceLabel ?? "周期花费")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(secondaryInk)
                        Text(formattedCost)
                            .font(.system(size: 30, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(accentColor)
                            .lineLimit(1)
                            .minimumScaleFactor(0.40)
                        Text(metrics.exchangeRateNote ?? "原币种直接统计")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(tertiaryInk)
                            .lineLimit(1)
                            .minimumScaleFactor(0.70)
                    } else {
                        Text("活跃覆盖")
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(secondaryInk)
                        HStack(alignment: .firstTextBaseline, spacing: 4) {
                            Text("\(metrics.activeDays)")
                                .font(.system(size: 32, weight: .bold, design: .rounded))
                                .monospacedDigit()
                                .foregroundStyle(accentColor)
                            Text("/ \(metrics.totalDaysInScope) 天")
                                .font(.system(size: 13, weight: .semibold))
                                .monospacedDigit()
                                .foregroundStyle(secondaryInk)
                        }
                        Text("\(metrics.agentShares.count) 个活跃 Agent 参与统计")
                            .font(.system(size: 11, weight: .medium))
                            .foregroundStyle(tertiaryInk)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    // MARK: - Donut Ring + Agent Shares

    private var agentShareSection: some View {
        glassPanel(padding: 16) {
            HStack(spacing: 18) {
                ZStack {
                    Canvas { ctx, size in
                        let rect = CGRect(origin: .zero, size: size).insetBy(dx: 10, dy: 10)
                        let center = CGPoint(x: size.width / 2, y: size.height / 2)
                        let radius = min(rect.width, rect.height) / 2
                        let lineWidth: CGFloat = 14

                        // Track ring
                        var track = Path()
                        track.addArc(center: center, radius: radius, startAngle: .degrees(0), endAngle: .degrees(360), clockwise: false)
                        ctx.stroke(track, with: .color(primaryInk.opacity(isDark ? 0.09 : 0.07)), lineWidth: lineWidth)

                        var startDeg = -90.0
                        let gapDeg = legendShares.count > 1 ? 3.2 : 0.0
                        for share in legendShares {
                            let span = share.ratio * 360.0
                            let sweep = span - min(gapDeg, span * 0.22)
                            var seg = Path()
                            seg.addArc(
                                center: center,
                                radius: radius,
                                startAngle: .degrees(startDeg),
                                endAngle: .degrees(startDeg + sweep),
                                clockwise: false
                            )
                            let color = Color(hex: isDark ? share.accentHexDark : share.accentHexLight)
                            ctx.stroke(seg, with: .color(color), lineWidth: lineWidth)
                            startDeg += share.ratio * 360.0
                        }
                    }
                    .frame(width: 116, height: 116)

                    VStack(spacing: 1) {
                        Text("\(metrics.agentShares.count)")
                            .font(.system(size: 22, weight: .bold, design: .rounded))
                            .monospacedDigit()
                            .foregroundStyle(primaryInk)
                        Text("Agents")
                            .font(.system(size: 10, weight: .semibold, design: .monospaced))
                            .foregroundStyle(tertiaryInk)
                    }
                }

                VStack(alignment: .leading, spacing: 8) {
                    Text("各 Agent 占比")
                        .font(.system(size: 11, weight: .semibold))
                        .foregroundStyle(secondaryInk)

                    ForEach(legendShares) { share in
                        let dotColor = Color(hex: isDark ? share.accentHexDark : share.accentHexLight)
                        let pctText = String(format: "%.0f%%", share.ratio * 100)
                        HStack(spacing: 7) {
                            Circle()
                                .fill(dotColor)
                                .frame(width: 8, height: 8)
                            Text(share.displayName)
                                .font(.system(size: 12.5, weight: .semibold))
                                .foregroundStyle(primaryInk)
                                .lineLimit(1)
                                .minimumScaleFactor(0.72)
                            Spacer(minLength: 6)
                            Text(WarReportCalculator.formatCompactTokens(share.tokens))
                                .font(.system(size: 11.5, weight: .medium, design: .monospaced))
                                .foregroundStyle(secondaryInk)
                            Text(pctText)
                                .font(.system(size: 12, weight: .bold, design: .monospaced))
                                .foregroundStyle(primaryInk)
                                .frame(width: 38, alignment: .trailing)
                        }
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }

    private var legendShares: [WarReportAgentShare] {
        guard metrics.agentShares.count > 5 else { return metrics.agentShares }
        let other = metrics.agentShares.dropFirst(4)
        return Array(metrics.agentShares.prefix(4)) + [
            WarReportAgentShare(id: "others", displayName: "其他 \(other.count) 项",
                                tokens: other.reduce(0) { $0 + $1.tokens }, ratio: other.reduce(0) { $0 + $1.ratio },
                                accentHexLight: palette.muted, accentHexDark: palette.muted)
        ]
    }

    // MARK: - 3-Up Rhythm & Peak Metrics

    private var rhythmMetricsSection: some View {
        HStack(spacing: 10) {
            miniMetricTile(
                label: "最忙一天",
                value: metrics.busiestDay.map { shortDay($0.date) } ?? "—",
                subvalue: metrics.busiestDay.map { WarReportCalculator.formatCompactTokens($0.tokens) + " Token" } ?? "暂无记录"
            )
            miniMetricTile(
                label: "最长连续活跃",
                value: metrics.longestStreak.map { "\($0.days) 天" } ?? "\(metrics.activeDays) 天",
                subvalue: "周期内活跃 \(metrics.activeDays) 天"
            )
            miniMetricTile(
                label: "专注节律",
                value: metrics.rhythm.peakHourRange ?? (metrics.rhythm.peakWeekdayLabel ?? "平稳"),
                subvalue: rhythmSubvalue
            )
        }
    }

    private var rhythmSubvalue: String {
        var parts: [String] = []
        if metrics.rhythm.peakHourRange != nil, let wd = metrics.rhythm.peakWeekdayLabel {
            parts.append("高峰 \(wd)")
        }
        if metrics.rhythm.fiveHourHitCount > 0 {
            parts.append("5h 触顶 \(metrics.rhythm.fiveHourHitCount) 次")
        }
        if parts.isEmpty {
            return metrics.rhythm.peakWeekdayLabel != nil ? "周期内最高活跃日" : "多窗口平稳使用"
        }
        return parts.joined(separator: " · ")
    }

    private func miniMetricTile(label: String, value: String, subvalue: String) -> some View {
        glassPanel(padding: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(label)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(secondaryInk)
                Text(value)
                    .font(.system(size: 16, weight: .bold, design: .rounded))
                    .monospacedDigit()
                    .foregroundStyle(primaryInk)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                Text(subvalue)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(tertiaryInk)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    // MARK: - Compact Trend Strip

    private var trendStripSection: some View {
        let maxTokens = max(1, metrics.chartSeries.map(\.tokens).max() ?? 1)
        let caption: String
        switch metrics.period {
        case .year(let y): caption = "\(y) 年 1–12 月 Token 节奏"
        case .month(let y, let m): caption = String(format: "%04d-%02d 每日 Token 节奏", y, m)
        }

        return glassPanel(padding: 12) {
            VStack(alignment: .leading, spacing: 8) {
                HStack {
                    Text(caption)
                        .font(.system(size: 10.5, weight: .semibold))
                        .foregroundStyle(secondaryInk)
                    Spacer()
                    if let first = metrics.chartSeries.first?.date, let last = metrics.chartSeries.last?.date {
                        Text("\(shortChartAxis(first)) → \(shortChartAxis(last))")
                            .font(.system(size: 10, weight: .medium, design: .monospaced))
                            .foregroundStyle(tertiaryInk)
                    }
                }

                HStack(alignment: .bottom, spacing: metrics.chartSeries.count > 16 ? 3 : 7) {
                    ForEach(metrics.chartSeries) { point in
                        let ratio = Double(point.tokens) / Double(maxTokens)
                        let height = point.tokens > 0 ? max(5.0, ratio * 38.0) : 3.0
                        RoundedRectangle(cornerRadius: 3, style: .continuous)
                            .fill(
                                point.tokens > 0
                                    ? AnyShapeStyle(
                                        LinearGradient(
                                            colors: [accentColor, secondaryAccentColor],
                                            startPoint: .top,
                                            endPoint: .bottom
                                        )
                                    )
                                    : AnyShapeStyle(primaryInk.opacity(isDark ? 0.10 : 0.08))
                            )
                            .frame(maxWidth: .infinity)
                            .frame(height: height)
                    }
                }
                .frame(height: 40, alignment: .bottom)
            }
        }
    }

    // MARK: - Objective Fact Tags

    private var factTagsSection: some View {
        HStack(spacing: 6) {
            ForEach(metrics.visibleFactTags.prefix(4)) { tag in
                Text(tag.text)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(primaryInk.opacity(0.88))
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background(surfaceFill, in: Capsule())
                    .overlay(Capsule().strokeBorder(surfaceStroke, lineWidth: 0.6))
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
            }
            Spacer(minLength: 0)
        }
    }

    // MARK: - Subtle Brand Footer (Zero Forbidden Watermarks)

    private var footerSection: some View {
        HStack(alignment: .center, spacing: 8) {
            if let appIcon {
                Image(nsImage: appIcon)
                    .resizable()
                    .interpolation(.high)
                    .frame(width: 18, height: 18)
                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
            }
            Text("盏 · Fill")
                .font(.system(size: 10.5, weight: .medium, design: .monospaced))
                .foregroundStyle(tertiaryInk)
                .lineLimit(1)

            Spacer(minLength: 8)

            if let scope = metrics.selectionFootnote {
                Text(scope)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(tertiaryInk)
                    .lineLimit(1)
            }
        }
    }

    // MARK: - Helpers

    private func glassPanel<Content: View>(padding: CGFloat, @ViewBuilder content: () -> Content) -> some View {
        content()
            .padding(padding)
            .background(surfaceFill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(surfaceStroke, lineWidth: 0.75)
            )
    }

    private func exactIntegerString(_ value: Int64) -> String {
        let f = NumberFormatter()
        f.numberStyle = .decimal
        f.locale = Locale(identifier: "en_US_POSIX")
        f.usesGroupingSeparator = true
        f.groupingSeparator = ","
        f.groupingSize = 3
        return (f.string(from: NSNumber(value: value)) ?? "\(value)") + " tokens"
    }

    private func shortDay(_ date: String) -> String {
        let parts = date.split(separator: "-")
        if parts.count == 3 {
            return "\(parts[1])-\(parts[2])"
        }
        return date
    }

    private func shortChartAxis(_ date: String) -> String {
        let parts = date.split(separator: "-")
        if parts.count == 2 {
            return "\(parts[1])月"
        }
        if parts.count == 3 {
            return "\(parts[1])/\(parts[2])"
        }
        return date
    }
}

/// Renders `WarReportCardView` into exact 1080×1350 (@2x) PNG data without extra metadata.
@MainActor
enum WarReportPNGExporter {
    static func renderPNGData(
        metrics: WarReportMetrics,
        options: WarReportOptions,
        appIcon: NSImage? = nil
    ) -> Data? {
        let resolvedIcon = appIcon ?? NSApp?.applicationIconImage
        let card = WarReportCardView(metrics: metrics, options: options, appIcon: resolvedIcon)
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
