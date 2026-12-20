#if os(macOS)
import Charts
import SwiftUI
import TokenfieldCore

enum CodexQuotaTrendRange: String, CaseIterable, Hashable {
    case today = "今日", week = "近 7 天"

    func start(at now: Date) -> Date {
        let start = Calendar.current.startOfDay(for: now)
        return self == .today ? start : Calendar.current.date(byAdding: .day, value: -6, to: start) ?? start
    }
}

struct CodexQuotaTrendChart: View {
    let observations: [CodexQuotaObservation]
    let revision: Int
    let scopeID: String
    let kind: CodexQuotaWindowKind
    let range: CodexQuotaTrendRange
    let now: Date
    var singleCycle = false

    @State private var projection: Projection?
    @State private var expandedCycle: String?
    @State private var visibleCount = 8

    private struct Scope: Hashable, Sendable {
        let id: String
        let kind: CodexQuotaWindowKind
        let start: Date
    }

    private struct Query: Hashable {
        let revision: Int
        let minute: Int
        let scope: Scope
    }

    private struct Projection: Sendable {
        let scope: Scope
        let cycles: [CodexQuotaTrendSeries]
    }

    private var query: Query {
        .init(revision: revision, minute: Int(now.timeIntervalSince1970 / 60),
              scope: .init(id: scopeID, kind: kind, start: range.start(at: now)))
    }

    var body: some View {
        let query = query
        Group {
            if let projection, projection.scope == query.scope {
                if let latest = projection.cycles.first?.points.last {
                    VStack(alignment: .leading, spacing: 16) {
                        if !singleCycle {
                            latestObservation(latest)
                            Divider()
                        }
                        LazyVStack(alignment: .leading, spacing: 9) {
                            ForEach(projection.cycles.prefix(singleCycle ? 1 : visibleCount)) { cycle in
                                cycleCard(cycle, isLatest: projection.cycles.first?.id == cycle.id)
                            }
                        }
                        if !singleCycle && projection.cycles.count > visibleCount {
                            Button("显示更早的周期") { visibleCount += 8 }
                                .buttonStyle(.link).font(.subheadline)
                        }
                    }
                } else if singleCycle {
                    Text("今日暂无额度周期").font(.subheadline).foregroundStyle(.secondary)
                } else {
                    ContentUnavailableView("这个时段还没有观测", systemImage: "chart.xyaxis.line",
                                           description: Text("开启记录后，Codex 的新上报会显示在这里。"))
                        .frame(minHeight: 140)
                }
            } else {
                ProgressView("正在读取额度周期…").frame(maxWidth: .infinity, minHeight: singleCycle ? 44 : 140)
            }
        }
        .pageTask(id: query) {
            let scope = query.scope
            let points = observations
            let end = now
            let cycles = await Task.detached(priority: .utility) {
                Array(CodexQuotaHistoryPolicy.chartCycles(points, scopeID: scope.id, kind: scope.kind,
                                                           from: scope.start, to: end).reversed())
            }.value
            guard !Task.isCancelled else { return }
            if projection?.scope != scope {
                expandedCycle = nil
                visibleCount = 8
            }
            projection = .init(scope: scope, cycles: cycles)
        }
    }

    private func latestObservation(_ point: CodexQuotaObservation) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Text("最近上报剩余").font(.subheadline).foregroundStyle(.secondary)
            Text(quotaPercent(point.remainingPercent))
                .font(.system(.largeTitle, design: .default, weight: .semibold)).monospacedDigit()
                .accessibilityIdentifier("codex.trends.latest-percent")
            Text(point.reportedAt.formatted(date: .abbreviated, time: .shortened))
                .font(.caption).foregroundStyle(.secondary)
        }.accessibilityElement(children: .combine)
    }

    @ViewBuilder private func cycleCard(_ cycle: CodexQuotaTrendSeries, isLatest: Bool) -> some View {
        if let first = cycle.points.first, let last = cycle.points.last {
            let expanded = expandedCycle == cycle.id
            let time = first.id == last.id ? quotaTime(first.reportedAt, includeDay: range == .week) :
                "\(quotaTime(first.reportedAt, includeDay: range == .week))–\(quotaTime(last.reportedAt, includeDay: !Calendar.current.isDate(first.reportedAt, inSameDayAs: last.reportedAt)))"
            VStack(alignment: .leading, spacing: 12) {
                Button {
                    expandedCycle = expanded ? nil : cycle.id
                } label: {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack(alignment: .firstTextBaseline, spacing: 8) {
                            Image(systemName: expanded ? "chevron.down" : "chevron.right")
                                .font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                                .frame(width: 12)
                            ViewThatFits(in: .horizontal) {
                                HStack(alignment: .firstTextBaseline, spacing: 14) {
                                    Text(time).fixedSize()
                                    Spacer(minLength: 12)
                                    cycleChange(first: first, last: last).fixedSize()
                                }
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(time)
                                    cycleChange(first: first, last: last)
                                }
                            }
                        }
                        QuotaRemainderBar(start: first.remainingPercent, end: last.remainingPercent)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(first.id == last.id ? "\(time)，剩余 \(quotaPercent(last.remainingPercent))"
                                    : "\(time)，起始 \(quotaPercent(first.remainingPercent))，最后 \(quotaPercent(last.remainingPercent))")
                .accessibilityValue(expanded ? "已展开" : "已收起")
                .accessibilityHint(expanded ? "收起周期详情" : "查看周期详情")
                .accessibilityIdentifier("codex.trends.cycle.\(cycle.id)")
                if expanded {
                    Divider()
                    QuotaCycleDetail(cycle: cycle, first: first, last: last,
                                     resetPending: isLatest && last.resetsAt > now)
                        .id(cycle.id)
                }
            }
            .padding(13)
            .background(expanded ? BrandPalette.accent.opacity(0.08) : Color.primary.opacity(0.035),
                        in: RoundedRectangle(cornerRadius: 10))
        }
    }

    private func cycleChange(first: CodexQuotaObservation, last: CodexQuotaObservation) -> some View {
        HStack(spacing: 6) {
            if first.id != last.id {
                Text(quotaPercent(first.remainingPercent)).foregroundStyle(.secondary)
                Image(systemName: "arrow.right").font(.caption).foregroundStyle(.secondary)
            }
            Text(quotaPercent(last.remainingPercent)).fontWeight(.semibold)
        }.monospacedDigit()
    }
}

private struct QuotaRemainderBar: View {
    let start: Double
    let end: Double

    var body: some View {
        GeometryReader { geometry in
            let width = max(0, geometry.size.width - 8)
            let startX = 4 + width * start / 100
            let endX = 4 + width * end / 100
            ZStack(alignment: .topLeading) {
                Capsule().fill(Color.primary.opacity(0.10))
                    .frame(height: 5).offset(y: 3.5)
                Capsule().fill(BrandPalette.accent.opacity(0.48))
                    .frame(width: endX, height: 5).offset(y: 3.5)
                Capsule().fill(.secondary)
                    .frame(width: 1.5, height: 12).offset(x: startX - 0.75)
                Circle().fill(BrandPalette.accent)
                    .frame(width: 7, height: 7).offset(x: endX - 3.5, y: 2.5)
            }
        }.frame(height: 12).accessibilityHidden(true)
    }
}

private struct QuotaCycleDetail: View {
    let cycle: CodexQuotaTrendSeries
    let first: CodexQuotaObservation
    let last: CodexQuotaObservation
    let resetPending: Bool

    @State private var selected: CodexQuotaObservation?
    @State private var plot = Plot()

    private struct Plot: Sendable {
        var series: [CodexQuotaTrendSeries] = []
        var gaps: [ClosedRange<Date>] = []
    }

    private var observation: CodexQuotaObservation { selected ?? last }
    private var crossesDays: Bool { !Calendar.current.isDate(first.reportedAt, inSameDayAs: last.reportedAt) }

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if first.id != last.id, !plot.series.isEmpty { chart }
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) { sampleSummary; Spacer(minLength: 8); resetSummary }
                    .fixedSize(horizontal: true, vertical: false)
                VStack(alignment: .leading, spacing: 4) { sampleSummary; resetSummary }
            }.font(.caption).foregroundStyle(.secondary)
            if first.id != last.id {
                Text("最低 \(quotaPercent(cycle.points.map(\.remainingPercent).min() ?? last.remainingPercent)) · \(cycle.points.count) 次上报")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if !plot.gaps.isEmpty {
                Text("灰色区间暂无上报").font(.caption).foregroundStyle(.secondary)
            }
        }
        .task(id: last.id) {
            let points = cycle.points
            let start = first
            let end = last.reportedAt
            guard start.reportedAt < end else { return }
            let updated = await Task.detached(priority: .utility) {
                let series = CodexQuotaHistoryPolicy.chartSeries(points, scopeID: start.scopeID, kind: start.kind,
                                                               from: start.reportedAt, to: end, bucketCount: 140)
                let gaps = zip(points, points.dropFirst()).compactMap { previous, next in
                    next.reportedAt.timeIntervalSince(previous.reportedAt) > CodexQuotaHistoryPolicy.maximumChartGap
                        ? previous.reportedAt...next.reportedAt : nil
                }
                return Plot(series: series, gaps: gaps)
            }.value
            if !Task.isCancelled { plot = updated }
        }
    }

    private var sampleSummary: some View {
        Text("\(selected == nil ? "最后上报" : "所选上报") \(quotaTime(observation.reportedAt, includeDay: crossesDays, includeSeconds: true)) · 剩余 \(quotaPercent(observation.remainingPercent))")
            .accessibilityIdentifier("codex.trends.selected-percent")
    }

    private var resetSummary: some View {
        Text("\(resetPending ? "预计重置" : "原定重置") \(last.resetsAt.formatted(date: .abbreviated, time: .shortened))")
    }

    private var chart: some View {
        let pad = max(0.5, last.reportedAt.timeIntervalSince(first.reportedAt) * 0.025)
        return Chart {
            ForEach(plot.gaps, id: \.lowerBound) { gap in
                RectangleMark(xStart: .value("上次上报", gap.lowerBound), xEnd: .value("下次上报", gap.upperBound),
                              yStart: .value("下限", 0.0), yEnd: .value("上限", 100.0))
                    .foregroundStyle(Color.primary.opacity(0.06))
                    .accessibilityLabel("暂无上报")
            }
            ForEach(plot.series) { series in
                ForEach(series.points) { point in
                    if series.points.count > 1 {
                        LineMark(x: .value("上报", point.reportedAt), y: .value("剩余", point.remainingPercent),
                                 series: .value("上报区间", series.id))
                            .foregroundStyle(BrandPalette.accent)
                            .lineStyle(StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round))
                            .interpolationMethod(.linear)
                    } else {
                        pointMark(point, size: 18)
                    }
                }
            }
            if let selected {
                RuleMark(x: .value("所选", selected.reportedAt))
                    .foregroundStyle(BrandPalette.accent.opacity(0.3))
            }
            pointMark(observation, size: 45)
        }
        .chartLegend(.hidden)
        .chartYScale(domain: 0...100)
        .chartXScale(domain: first.reportedAt.addingTimeInterval(-pad)...last.reportedAt.addingTimeInterval(pad))
        .chartYAxis {
            AxisMarks(position: .leading, values: [0.0, 50.0, 100.0]) { value in
                AxisGridLine().foregroundStyle(Color.primary.opacity(0.08))
                AxisValueLabel {
                    if let percent = value.as(Double.self) { Text(quotaPercent(percent)) }
                }
            }
        }
        .chartXAxis {
            AxisMarks(values: .automatic(desiredCount: 5)) { value in
                AxisGridLine().foregroundStyle(Color.primary.opacity(0.07))
                AxisValueLabel {
                    if let date = value.as(Date.self) {
                        Text(quotaTime(date, includeDay: crossesDays,
                                       includeSeconds: last.reportedAt.timeIntervalSince(first.reportedAt) < 180))
                    }
                }
            }
        }
        .chartOverlay { proxy in
            GeometryReader { geometry in
                Color.clear.contentShape(Rectangle())
                    .gesture(SpatialTapGesture().onEnded { tap in
                        guard let anchor = proxy.plotFrame else { return }
                        let frame = geometry[anchor]
                        guard frame.contains(tap.location),
                              let time = proxy.value(atX: tap.location.x - frame.minX, as: Date.self) else { return }
                        let nearest = cycle.points.min { abs($0.reportedAt.timeIntervalSince(time)) < abs($1.reportedAt.timeIntervalSince(time)) }
                        if let nearest, abs(nearest.reportedAt.timeIntervalSince(time)) <= CodexQuotaHistoryPolicy.maximumChartGap / 2 {
                            selected = nearest
                        } else {
                            selected = nil
                        }
                    })
            }.accessibilityHidden(true)
        }
        .frame(height: 165)
        .accessibilityLabel("该周期的剩余额度走势")
    }

    private func pointMark(_ point: CodexQuotaObservation, size: CGFloat) -> some ChartContent {
        PointMark(x: .value("上报", point.reportedAt), y: .value("剩余", point.remainingPercent))
            .symbolSize(size).foregroundStyle(BrandPalette.accent)
            .accessibilityLabel(quotaTime(point.reportedAt, includeDay: crossesDays, includeSeconds: true))
            .accessibilityValue(quotaPercent(point.remainingPercent))
    }
}

private func quotaPercent(_ value: Double) -> String {
    "\(value.formatted(.number.precision(.fractionLength(0...1))))%"
}

private func quotaTime(_ date: Date, includeDay: Bool = false, includeSeconds: Bool = false) -> String {
    let time = date.formatted(date: .omitted, time: includeSeconds ? .standard : .shortened)
    return includeDay ? "\(date.formatted(.dateTime.month().day())) \(time)" : time
}
#endif
