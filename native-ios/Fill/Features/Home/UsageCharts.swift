#if os(macOS)
import SwiftUI
import FillCore

struct UsageCurve: View {
    let trend: UsageTrend
    let measure: UsageTrend.Measure
    let change: OverviewChange
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var hovered: String?
    let show: (UsageTrend.Day) -> Void

    var body: some View {
        VStack(spacing: 4) {
            let color = BrandPalette.studioSky
            Canvas { context, size in
                let step = size.width / CGFloat(max(1, trend.days.count))
                let total = measure == .tokens ? Double(trend.total) : (trend.estimate.usd ?? 0)
                guard total.isFinite, total > 0 else { return }
                let base = size.height - 3
                for fraction in [0.25, 0.5, 0.75] {
                    var line = Path()
                    line.move(to: .init(x: 0, y: base * fraction))
                    line.addLine(to: .init(x: size.width, y: base * fraction))
                    context.stroke(line, with: .color(BrandPalette.ink.opacity(0.055)),
                                   style: .init(lineWidth: 0.6, dash: [2, 4]))
                }
                let wash = GraphicsContext.Shading.linearGradient(
                    Gradient(colors: [color.opacity(0.18), color.opacity(0.0)]),
                    startPoint: .zero, endPoint: .init(x: 0, y: base))
                var marker: CGPoint?
                var highlight: CGFloat?
                var value: CGFloat = 0
                var end = CGPoint(x: 0, y: size.height - 4)
                for (i, day) in trend.days.enumerated() {
                    value += CGFloat(day.value(for: measure) ?? 0)
                    let y = (size.height - 8) * (1 - min(1, value / CGFloat(total))) + 4
                    let x = step * (CGFloat(i) + 0.5)
                    var segment = Path()
                    let left = end.x
                    segment.move(to: end)
                    segment.addLine(to: CGPoint(x: x, y: end.y))
                    segment.addLine(to: CGPoint(x: x, y: y))
                    end = CGPoint(x: (CGFloat(i)+1) * step, y: y)
                    segment.addLine(to: end)
                    let recorded = day.value(for: measure) != nil
                    let complete = recorded && !(measure == .tokens ? day.partial : day.estimate.partial)
                    if recorded {
                        var area = segment
                        area.addLine(to: CGPoint(x: end.x, y: base))
                        area.addLine(to: CGPoint(x: left, y: base))
                        area.closeSubpath()
                        context.fill(area, with: wash)
                    }
                    context.stroke(segment, with: .color(recorded ? color : .secondary.opacity(0.55)),
                        style: StrokeStyle(lineWidth: recorded ? 1.75 : 1.1, lineCap: .round,
                                           lineJoin: .round, dash: complete ? [] : recorded ? [5, 3] : [1, 3]))
                    if day.id == hovered { highlight = x }
                    if day.value(for: measure) != nil && (day.id == hovered || (hovered == nil && i == trend.days.count - 1)) {
                        marker = .init(x: x, y: y)
                    }
                }
                if let x = highlight {
                    var guide = Path()
                    guide.move(to: CGPoint(x: x, y: 0))
                    guide.addLine(to: CGPoint(x: x, y: size.height))
                    context.stroke(guide, with: .color(color.opacity(0.45)), style: .init(lineWidth: 1, dash: [2, 2]))
                }
                // Paint the focus after all segments, so a later day never overlaps the dot.
                if let point = marker {
                    let dot = Path(ellipseIn: CGRect(x: point.x - 3.6, y: point.y - 3.6, width: 7.2, height: 7.2))
                    context.stroke(dot, with: .color(BrandPalette.paper), lineWidth: 3.5)
                    context.fill(dot, with: .color(color))
                }
            }
            .id(change)
            .transition(.opacity)
            .frame(height: 68).contentShape(Rectangle())
            .animation(FillMotion.page(reduceMotion: reduceMotion), value: change)
            .overlay {
                if measure == .apiValue && trend.estimate.usd == nil {
                    Divider().padding(.vertical, 3)
                }
            }
            .overlay {
                GeometryReader { g in
                    Color.clear.contentShape(Rectangle())
                        .onContinuousHover { phase in
                            if case .active(let p) = phase { hovered = day(at: p.x, size: g.size)?.id }
                            else { hovered = nil }
                        }
                        .onTapGesture { p in if let item = day(at: p.x, size: g.size) { show(item) } }
                }
            }
            .accessibilityLabel(measure == .tokens ? "累计 Token 用量" : "累计 API 等值")
            .accessibilityHint("下方时间线可查看每天的详细记录")
            HStack {
                if let first = trend.days.first { Text(first.date, format: .dateTime.month().day()) }
                Spacer()
                Text("今天")
            }.font(.callout).foregroundStyle(BrandPalette.readingLabel)
        }
    }

    private func day(at x: CGFloat, size: CGSize) -> UsageTrend.Day? {
        let i = Int(x / max(1,size.width) * CGFloat(trend.days.count))
        return trend.days.indices.contains(i) ? trend.days[i] : nil
    }
}

struct UsageTimeline: View {
    let trend: UsageTrend
    let metric: OverviewMetric
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let width: CGFloat
    @Binding var hovered: String?
    let show: (UsageTrend.Day) -> Void

    @FocusState private var focusedDay: String?
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        let peak = trend.days.compactMap { day in
            day.value(for: metric.measure).flatMap { $0 > 0 && $0.isFinite ? (day.id, $0) : nil }
        }.max { $0.1 < $1.1 }
        let maximum = peak?.1 ?? 1
        let change = OverviewChange(measure: metric.measure, days: trend.days.count, agent: trend.selected?.id)
        let current = trend.days.first { $0.id == (hovered ?? focusedDay) }
        let marked = current?.id ?? peak?.0
        VStack(alignment: .leading, spacing: 14) {
            Rectangle()
                .fill(BrandPalette.hairline(increasedContrast: contrast == .increased))
                .frame(height: 1)
            HStack {
                Text(metric.isCost ? (trend.pricedDays == 0 ? "每日记录" : "每日 API 等值") : "每日用量").contentTransition(.opacity).font(ReadingType.section).foregroundStyle(BrandPalette.ink)
                Spacer()
                if let current {
                    if let source = metric.isCost ? current.costLeader : current.leader {
                        ToolMark(id: source, size: 16).accessibilityHidden(true)
                    }
                    Text(verbatim: current.id + "  ·  " + metric.label(for: current))
                        .monospacedDigit().contentTransition(.opacity).lineLimit(1).minimumScaleFactor(0.7)
                } else {
                    Text(metric.isCost && trend.pricedDays == 0 ? "空心圆表示有用量、未计价" : "按日查看明细")
                }
                Button("今天") { if let last = trend.days.last { show(last) } }
                    .buttonStyle(ContinuumGlassButtonStyle(size: .small)).accessibilityIdentifier("overview.today")
            }.font(.callout).foregroundStyle(.secondary)
            // Reserve the same date column for all 90 days at desktop widths. Smaller
            // panes can scroll, with the most recent day anchored to the trailing edge.
            let span = max(9, width / CGFloat(max(trend.days.count, 1)))
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    HStack(alignment: .bottom, spacing: 0) {
                        ForEach(Array(trend.days.enumerated()), id: \.element.id) { index, day in
                            let highlighted = current?.id == day.id
                            let stride = max(1, Int(ceil((trend.days.count > 31 ? 60 : 38) / span)))
                            let label = index == trend.days.count - 1 || (index % stride == 0 && index < trend.days.count - stride)
                            let leader = metric.isCost ? day.costLeader : day.leader
                            Button { show(day) } label: {
                                column(day, span: span, showDate: label, maximum: maximum, marked: marked == day.id,
                                       highlighted: highlighted)
                            }
                            .id(day.id).buttonStyle(WorkspacePressStyle())
                            .transition(.opacity)
                            .animation(FillMotion.interactive(reduceMotion: reduceMotion), value: highlighted)
                            .focused($focusedDay, equals: day.id)
                            .accessibilityLabel(Text(verbatim: day.id + " · " + metric.label(for: day)))
                            .help(Text(verbatim: day.id + " · " + metric.label(for: day) + leaderName(leader)))
                            .onHover { inside in hovered = inside ? day.id : (hovered == day.id ? nil : hovered) }
                        }
                    }
                    .background(alignment: .bottom) {
                        Rectangle()
                            .fill(BrandPalette.hairline(increasedContrast: contrast == .increased))
                            .frame(height: 1)
                            .padding(.bottom, 21)
                    }
                }
                .defaultScrollAnchor(.trailing)
                .onChange(of: focusedDay) { _, value in
                    hovered = value
                    if let value { reader.scrollTo(value) }
                }
                .onChange(of: trend.days.count) { _, _ in
                    focusedDay = nil
                    if let last = trend.days.last {
                        withAnimation(FillMotion.page(reduceMotion: reduceMotion)) { reader.scrollTo(last.id, anchor: .trailing) }
                    }
                }
                .animation(FillMotion.page(reduceMotion: reduceMotion), value: change)
            }
        }
        .padding(.top, 18)
    }

    private func leaderName(_ id: String?) -> String {
        guard let id, let source = trend.sources.first(where: { $0.id == id }) else { return "" }
        return " · " + source.name
    }

    private func column(_ day: UsageTrend.Day, span: CGFloat, showDate: Bool, maximum: Double,
                        marked: Bool, highlighted: Bool) -> some View {
        let value = day.value(for: metric.measure)
        let ratio = min(1, max(0, (value ?? 0) / maximum))
        let partial = metric.isCost ? day.estimate.partial : day.partial
        let unpriced = metric.isCost && (day.tokens ?? 0) > 0 && value == nil
        let isToday = day.id == trend.days.last?.id
        let active = highlighted || isToday || marked || contrast == .increased
        let fill = active ? BrandPalette.meterFill : BrandPalette.meterSoft
        let compact = span < 22
        let radius = min(4, span * 0.28)
        let bar = UnevenRoundedRectangle(topLeadingRadius: radius, topTrailingRadius: radius)
        return VStack(spacing: 0) {
            Spacer(minLength: 0)
            if ratio > 0 {
                bar.fill(fill)
                    .overlay {
                        if partial { bar.strokeBorder(BrandPalette.meterFill, style: StrokeStyle(lineWidth: 1, dash: [2, 2])) }
                    }
                    .frame(width: min(28, span * (compact ? 0.64 : 0.56)), height: max(2, CGFloat(ratio) * 68))
            } else if unpriced {
                Circle().strokeBorder(BrandPalette.meterFill, lineWidth: 1.4).frame(width: min(8, span - 2), height: min(8, span - 2)).padding(.bottom, 4)
            } else if value != nil {
                Capsule().fill(BrandPalette.meterSoft).frame(width: 9, height: 2)
            }
            Color.clear.frame(height: 22)
                .overlay {
                    if showDate {
                        let length: CGFloat = trend.days.count > 31 ? 42 : 18
                        Text(trend.days.count > 31
                             ? day.date.formatted(.dateTime.month(.defaultDigits).day())
                             : String(Calendar.current.component(.day, from: day.date)))
                            .font(.caption.monospacedDigit().weight(marked || isToday ? .semibold : .regular))
                            .foregroundStyle(marked || isToday ? BrandPalette.ink : BrandPalette.readingLabel)
                            .fixedSize()
                            .offset(x: edgeOffset(for: day, width: length, span: span))
                    }
                }
        }
        .frame(width: span, height: 98)
        .background(Color.primary.opacity(highlighted ? 0.045 : 0), in: RoundedRectangle(cornerRadius: 7, style: .continuous))
        .contentShape(Rectangle())
    }

    private func edgeOffset(for day: UsageTrend.Day, width: CGFloat, span: CGFloat) -> CGFloat {
        let shift = max(0, (width - span) / 2)
        if day.id == trend.days.first?.id { return shift }
        if day.id == trend.days.last?.id { return -shift }
        return 0
    }
}
#endif
