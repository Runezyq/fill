#if os(macOS)
import Observation
import SwiftUI
import FillCore

/// Shared by the overview and budget pages so returning to either page reuses the same summary.
@MainActor @Observable
final class ActivityHeatmapCache {
    struct Input: Equatable, Sendable {
        let calendar: Calendar
        let day: Date
        let observations: [CodexQuotaObservation]
        let usages: [Usage]
    }

    private var entry: (input: Input, summary: QuotaHeatmapSummary)?
    @ObservationIgnored private var pendingInput: Input?
    @ObservationIgnored private var pending: Task<Void, Never>?

    func summary(for input: Input) -> QuotaHeatmapSummary? {
        entry?.input == input ? entry?.summary : nil
    }

    func purge() {
        pending?.cancel()
        pending = nil
        pendingInput = nil
        entry = nil
    }

    func prepare(_ input: Input, now: Date) {
        guard pendingInput != input else { return }
        pending?.cancel()
        pending = nil
        pendingInput = nil
        guard entry?.input != input else { return }

        pendingInput = input
        pending = Task { [weak self] in
            let summary = await Task.detached(priority: .utility) {
                QuotaHeatmapEngine.build(
                    observations: input.observations, usages: input.usages,
                    weeks: 12, now: now, calendar: input.calendar
                )
            }.value
            guard let self, !Task.isCancelled else { return }
            self.entry = (input, summary)
            self.pendingInput = nil
            self.pending = nil
        }
    }
}

/// Twelve weeks of activity and the hourly distribution, drawn in two canvases.
struct ActivityHeatmapCard: View {
    let observations: [CodexQuotaObservation]
    let usages: [Usage]
    let now: Date
    var showHourlyDistribution: Bool = true
    var title: String = "近 12 周消耗热力图"
    var onOpenTrends: (() -> Void)? = nil

    @Environment(\.colorScheme) private var scheme
    @Environment(ActivityHeatmapCache.self) private var cache
    @State private var selectedDay: HeatmapDayCell?
    @State private var hoveredCellIndex: Int?
    @State private var hoveredHourIndex: Int?

    private static let squareSize: CGFloat = 16.5
    private static let squareGap: CGFloat = 4.5
    private static let gridRows: Int = 7
    private static let defaultWeeks: Int = 12

    private static let emptySummary = QuotaHeatmapSummary(
            generatedAt: .distantPast,
            weeks: Self.defaultWeeks,
            cells: [],
            hourlyDistribution: (0..<24).map { PeakHourBucket(hour: $0, activityScore: 0) },
            activeDaysCount: 0,
            currentStreakDays: 0,
            totalCapHits: 0,
            peakHourLabel: nil
        )

    var body: some View {
        let calendar = Calendar.current
        let input = ActivityHeatmapCache.Input(
            calendar: calendar, day: calendar.startOfDay(for: now),
            observations: observations, usages: usages
        )
        let current = cache.summary(for: input) ?? Self.emptySummary
        let hoveredCell: HeatmapDayCell? = {
            guard let idx = hoveredCellIndex, idx >= 0, idx < current.cells.count else { return nil }
            return current.cells[idx]
        }()
        let hoveredHour: PeakHourBucket? = {
            guard let idx = hoveredHourIndex, idx >= 0, idx < current.hourlyDistribution.count else { return nil }
            return current.hourlyDistribution[idx]
        }()

        ContinuumCard(padding: 20, cornerRadius: 20, interactive: false) {
            // Header + Hover Readout + Legend (fixed height prevents vertical bounce during fast hover)
            HStack(alignment: .center, spacing: 10) {
                HStack(spacing: 7) {
                    Image(systemName: "square.grid.3x3.fill")
                        .font(.subheadline.weight(.semibold))
                        .foregroundStyle(BrandPalette.accent)
                    Text(LocalizedStringKey(title))
                        .font(.headline)
                        .foregroundStyle(.primary)
                        .lineLimit(1)
                        .accessibilityAddTraits(.isHeader)
                }
                .fixedSize(horizontal: true, vertical: false)

                Group {
                    if let cell = hoveredCell {
                        Text("\(cell.id) · 指数 \(Int(cell.score.rounded()))\(cell.capHits > 0 ? " · 触顶 \(cell.capHits) 次" : "")")
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .minimumScaleFactor(0.85)
                            .foregroundStyle(BrandPalette.accent)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 3)
                            .background(BrandPalette.accent.opacity(0.12), in: Capsule())
                            .transition(.opacity)
                    }
                }
                .frame(height: 22, alignment: .leading)
                .clipped()

                Spacer(minLength: 8)

                HStack(spacing: 4) {
                    Text("低").font(.caption2).foregroundStyle(.secondary)
                    ForEach(0..<5, id: \.self) { level in
                        RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                            .fill(cellColor(level))
                            .frame(width: 10, height: 10)
                    }
                    Text("高").font(.caption2).foregroundStyle(.secondary)
                }
                .fixedSize(horizontal: true, vertical: false)

                if let onOpenTrends {
                    Button(action: onOpenTrends) {
                        HStack(spacing: 3) {
                            Text("用量趋势")
                            Image(systemName: "chevron.right")
                                .font(.caption2.weight(.bold))
                        }
                        .font(.subheadline.weight(.medium))
                        .foregroundStyle(BrandPalette.accent)
                        .lineLimit(1)
                    }
                    .buttonStyle(.plain)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.leading, 4)
                }
            }
            .frame(height: 24)

            // Compact 4-Metric Strip
            CraftMetricStrip(items: [
                CraftMetricItem(
                    "近 12 周活跃",
                    value: "\(current.activeDaysCount) 天",
                    detail: "连续活跃 \(current.currentStreakDays) 天",
                    tone: BrandPalette.accent
                ),
                CraftMetricItem(
                    "窗口触顶",
                    value: "\(current.totalCapHits) 次",
                    detail: "剩余 ≤5% 或撞墙",
                    tone: current.totalCapHits > 0 ? BrandPalette.warning : .primary
                ),
                CraftMetricItem(
                    "主力高峰时段",
                    value: current.peakHourLabel ?? "待统计",
                    detail: "按小时自动归集",
                    tone: .primary
                ),
                CraftMetricItem(
                    "统计周期",
                    value: "12 周",
                    detail: "每日按本地时区归集",
                    tone: .secondary
                )
            ])

            // Main Visual Area: Strict 1:1 Square 12-Week Grid (+ side-by-side 24h Distribution on wide windows)
            if showHourlyDistribution {
                ViewThatFits(in: .horizontal) {
                    HStack(alignment: .bottom, spacing: 20) {
                        squareHeatmapBlock(current: current)

                        Rectangle()
                            .fill(BrandPalette.hairline(increasedContrast: false))
                            .frame(width: 1)
                            .frame(height: gridHeight)

                        hourlyDistributionBlock(current: current, hoveredHour: hoveredHour, chartHeight: gridHeight - 42)
                            .frame(minWidth: 270, maxWidth: .infinity, alignment: .leading)
                    }

                    VStack(alignment: .leading, spacing: 14) {
                        squareHeatmapBlock(current: current)

                        Rectangle()
                            .fill(BrandPalette.hairline(increasedContrast: false))
                            .frame(height: 1)

                        hourlyDistributionBlock(current: current, hoveredHour: hoveredHour, chartHeight: 58)
                    }
                }
            } else {
                squareHeatmapBlock(current: current)
            }
        }
        .animation(FillMotion.gentleFade, value: hoveredCellIndex)
        .animation(FillMotion.gentleFade, value: hoveredHourIndex)
        .workspaceSheet(item: $selectedDay) { day in
            HeatmapDayDetail(cell: day)
        }
        .onActiveChange(of: input, initial: true) { _, newInput in
            if let newInput { cache.prepare(newInput, now: now) }
        }
    }

    private var gridHeight: CGFloat {
        CGFloat(Self.gridRows) * Self.squareSize + CGFloat(Self.gridRows - 1) * Self.squareGap
    }

    private func squareHeatmapBlock(current: QuotaHeatmapSummary) -> some View {
        let weeksCount = max(Self.defaultWeeks, (current.cells.count + 6) / 7)
        let cell = Self.squareSize
        let gap = Self.squareGap
        let totalW = CGFloat(weeksCount) * cell + CGFloat(weeksCount - 1) * gap
        let totalH = gridHeight

        return HStack(alignment: .top, spacing: 8) {
            VStack(alignment: .trailing, spacing: gap) {
                ForEach(0..<Self.gridRows, id: \.self) { row in
                    let weekday = current.cells.indices.contains(row) ? Calendar.current.component(.weekday, from: current.cells[row].date) : 0
                    let label = row.isMultiple(of: 2) && weekday > 0 ? Calendar.current.veryShortWeekdaySymbols[weekday - 1] : ""
                    Text(label)
                        .font(.caption2)
                        .foregroundStyle(.tertiary)
                        .frame(height: cell, alignment: .center)
                }
            }
            .frame(width: 14, height: totalH)

            Canvas { ctx, _ in
                if current.cells.isEmpty {
                    for idx in 0..<(weeksCount * Self.gridRows) {
                        let col = idx / Self.gridRows
                        let row = idx % Self.gridRows
                        let rect = CGRect(
                            x: CGFloat(col) * (cell + gap),
                            y: CGFloat(row) * (cell + gap),
                            width: cell,
                            height: cell
                        )
                        ctx.fill(Path(roundedRect: rect, cornerRadius: 4, style: .continuous), with: .color(cellColor(0)))
                    }
                } else {
                    for (idx, item) in current.cells.enumerated() {
                        let col = idx / Self.gridRows
                        let row = idx % Self.gridRows
                        let rect = CGRect(
                            x: CGFloat(col) * (cell + gap),
                            y: CGFloat(row) * (cell + gap),
                            width: cell,
                            height: cell
                        )
                        let path = Path(roundedRect: rect, cornerRadius: 4, style: .continuous)
                        ctx.fill(path, with: .color(cellColor(item.level)))
                        if hoveredCellIndex == idx {
                            ctx.stroke(
                                path,
                                with: .color(scheme == .dark ? .white.opacity(0.92) : BrandPalette.accent),
                                lineWidth: 1.5
                            )
                        } else if item.capHits > 0 {
                            ctx.stroke(path, with: .color(BrandPalette.warning.opacity(0.85)), lineWidth: 1)
                        }
                    }
                }
            }
            .frame(width: totalW, height: totalH)
            .contentShape(Rectangle())
            .help("点选一天，查看各工具的 Token 和 API 估值")
            .onTapGesture { point in
                let col = Int(point.x / (cell + gap))
                let row = Int(point.y / (cell + gap))
                let index = col * Self.gridRows + row
                guard row >= 0, row < Self.gridRows, col >= 0, col < weeksCount,
                      current.cells.indices.contains(index) else { return }
                selectedDay = current.cells[index]
            }
            .accessibilityRepresentation {
                ForEach(current.cells) { day in
                    Button(day.id) { selectedDay = day }
                }
            }
            .onContinuousHover { phase in
                switch phase {
                case .active(let pt):
                    guard pt.x >= 0, pt.x <= totalW, pt.y >= 0, pt.y <= totalH else {
                        if hoveredCellIndex != nil { hoveredCellIndex = nil }
                        return
                    }
                    let stride = cell + gap
                    let col = min(max(Int(pt.x / stride), 0), weeksCount - 1)
                    let row = min(max(Int(pt.y / stride), 0), Self.gridRows - 1)
                    let idx = col * Self.gridRows + row
                    if idx < current.cells.count {
                        if hoveredCellIndex != idx { hoveredCellIndex = idx }
                    } else if hoveredCellIndex != nil {
                        hoveredCellIndex = nil
                    }
                case .ended:
                    if hoveredCellIndex != nil { hoveredCellIndex = nil }
                }
            }
        }
        .fixedSize()
    }

    private func hourlyDistributionBlock(
        current: QuotaHeatmapSummary,
        hoveredHour: PeakHourBucket?,
        chartHeight: CGFloat
    ) -> some View {
        let chartH = max(48, chartHeight)
        return VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 8) {
                Text("24 小时高峰时段分布")
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                Spacer(minLength: 6)
                Group {
                    if let h = hoveredHour {
                        Text(String(format: "%02d:00–%02d:00 · 活跃指数 %d", h.hour, (h.hour + 1) % 24, Int(h.activityScore.rounded())))
                            .font(.caption.weight(.semibold))
                            .monospacedDigit()
                            .lineLimit(1)
                            .truncationMode(.tail)
                            .minimumScaleFactor(0.85)
                            .foregroundStyle(BrandPalette.accent)
                    }
                }
                .frame(height: 18, alignment: .trailing)
                .clipped()
            }
            .frame(height: 20)

            GeometryReader { geo in
                let buckets = current.hourlyDistribution
                let count = max(1, buckets.count)
                let maxScore = max(buckets.map(\.activityScore).max() ?? 0, 1)
                let gap: CGFloat = 4
                let barW = max(4, (geo.size.width - gap * CGFloat(count - 1)) / CGFloat(count))

                VStack(spacing: 4) {
                    Canvas { ctx, _ in
                        for (idx, bucket) in buckets.enumerated() {
                            let ratio = bucket.activityScore > 0 ? max(0.10, bucket.activityScore / maxScore) : 0.06
                            let h = max(3, chartH * ratio)
                            let rect = CGRect(
                                x: CGFloat(idx) * (barW + gap),
                                y: chartH - h,
                                width: barW,
                                height: h
                            )
                            let path = Path(roundedRect: rect, cornerRadius: 3.5, style: .continuous)
                            ctx.fill(path, with: .color(barColor(bucket: bucket, maxScore: maxScore, isHovered: hoveredHourIndex == idx)))
                        }
                    }
                    .frame(height: chartH)
                    .onContinuousHover { phase in
                        switch phase {
                        case .active(let pt):
                            guard pt.x >= 0, pt.x <= geo.size.width, pt.y >= 0, pt.y <= chartH else {
                                if hoveredHourIndex != nil { hoveredHourIndex = nil }
                                return
                            }
                            let idx = min(max(Int(pt.x / (barW + gap)), 0), buckets.count - 1)
                            if hoveredHourIndex != idx { hoveredHourIndex = idx }
                        case .ended:
                            if hoveredHourIndex != nil { hoveredHourIndex = nil }
                        }
                    }

                    HStack(spacing: 0) {
                        ForEach([0, 3, 6, 9, 12, 15, 18, 21], id: \.self) { hour in
                            Text("\(hour)")
                                .font(.caption2)
                                .monospacedDigit()
                                .foregroundStyle(.secondary)
                                .frame(maxWidth: .infinity, alignment: .leading)
                        }
                    }
                }
            }
            .frame(height: chartH + 18)
        }
    }

    private func cellColor(_ level: Int) -> Color {
        switch level {
        case 0: return Color.primary.opacity(scheme == .dark ? 0.08 : 0.055)
        case 1: return BrandPalette.accent.opacity(0.24)
        case 2: return BrandPalette.accent.opacity(0.48)
        case 3: return BrandPalette.accent.opacity(0.74)
        default: return BrandPalette.accent
        }
    }

    private func barColor(bucket: PeakHourBucket, maxScore: Double, isHovered: Bool) -> Color {
        guard bucket.activityScore > 0 else {
            return Color.primary.opacity(scheme == .dark ? 0.09 : 0.06)
        }
        if isHovered { return BrandPalette.accent }
        return bucket.activityScore >= maxScore * 0.75
            ? BrandPalette.accent
            : BrandPalette.accent.opacity(0.56)
    }
}
#endif
