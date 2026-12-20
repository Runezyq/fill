#if os(macOS)
import SwiftUI
import TokenfieldCore

struct UsageCurve: View {
    let trend: UsageTrend
    let measure: UsageTrend.Measure
    let change: OverviewChange
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Binding var hovered: String?
    let show: (UsageTrend.Day) -> Void

    var body: some View {
        VStack(spacing: 4) {
            let color = Color.primary.opacity(0.84)
            Canvas { context, size in
                let step = size.width / CGFloat(max(1, trend.days.count))
                let total = measure == .tokens ? Double(trend.total) : (trend.estimate.usd ?? 0)
                guard total > 0 else { return }
                var value: CGFloat = 0
                var end = CGPoint(x: 0, y: size.height - 4)
                for (i, day) in trend.days.enumerated() {
                    value += CGFloat(day.value(for: measure) ?? 0)
                    let y = (size.height - 8) * (1 - min(1, value / CGFloat(total))) + 4
                    let x = step * (CGFloat(i) + 0.5)
                    var segment = Path()
                    segment.move(to: end)
                    segment.addLine(to: CGPoint(x: x, y: end.y))
                    segment.addLine(to: CGPoint(x: x, y: y))
                    end = CGPoint(x: (CGFloat(i)+1) * step, y: y)
                    segment.addLine(to: end)
                    let present = measure == .tokens ? (day.tokens != nil && !day.partial)
                        : day.estimate.usd != nil && !day.estimate.partial
                    context.stroke(segment, with: .color(present ? color : .secondary.opacity(0.55)),
                        style: StrokeStyle(lineWidth: present ? 1.5 : 1.0, lineCap: .round, lineJoin: .round, dash: present ? [] : [2,3]))
                    if day.id == hovered {
                        var guide = Path()
                        guide.move(to: CGPoint(x: x, y: 0))
                        guide.addLine(to: CGPoint(x: x, y: size.height))
                        context.stroke(guide, with: .color(color.opacity(0.45)), style: StrokeStyle(lineWidth: 1, dash: [2, 2]))
                        context.fill(Path(ellipseIn: CGRect(x: x-6, y:y-6, width:12, height:12)), with: .color(Color.nativeCardBackground))
                    }
                    if day.value(for: measure) != nil && (day.id == hovered || (hovered == nil && i == trend.days.count - 1)) {
                        context.fill(Path(ellipseIn: CGRect(x: x-3.2, y:y-3.2, width:6.4, height:6.4)), with: .color(color))
                    }
                }
            }
            .id(change)
            .transition(.opacity)
            .frame(height: 68).contentShape(Rectangle())
            .animation(TokenfieldMotion.page(reduceMotion: reduceMotion), value: change)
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

    var body: some View {
        let maximum = trend.days.compactMap { $0.value(for: metric.measure) }.max() ?? 1
        let change = OverviewChange(measure: metric.measure, days: trend.days.count, agent: trend.selected?.id)
        let current = trend.days.first { $0.id == hovered }
        ContinuumCard(padding: 18, cornerRadius: 18) {
            HStack {
                Text(metric.isCost ? (trend.pricedDays == 0 ? "每日记录" : "每日 API 等值") : "每日用量").contentTransition(.opacity).font(.system(size: 16, weight: .semibold)).foregroundStyle(.primary)
                Spacer()
                if let current {
                    Text(verbatim: current.id + "  ·  " + metric.label(for: current)).contentTransition(.opacity).lineLimit(1).minimumScaleFactor(0.7)
                } else {
                    Text(metric.isCost && trend.pricedDays == 0 ? "空心圆表示有用量、未计价" : "按日查看明细")
                }
                Button("今天") { if let last = trend.days.last { show(last) } }
                    .controlSize(.small).accessibilityIdentifier("overview.today")
            }.font(.callout).foregroundStyle(.secondary)
            let span = max(26, floor((width - 38) / CGFloat(max(trend.days.count,1))))
            ScrollViewReader { reader in
                ScrollView(.horizontal) {
                    HStack(alignment: .bottom,spacing: 0) {
                        ForEach(Array(trend.days.enumerated()), id: \.element.id) { index, day in
                            let highlighted = hovered == day.id || focusedDay == day.id
                            let stride = max(1,Int(48 / span + 0.99))
                            let label = index == trend.days.count - 1 || (index % stride == 0 && index < trend.days.count - stride)
                            Button { show(day) } label: {
                                VStack(spacing: 3) {
                                    Spacer(minLength: 0)
                                    if let id = metric.isCost ? day.costLeader : day.leader {
                                        ToolMark(id:id, size: min(span - 4, 26)).id(id).transition(.opacity)
                                    }
                                    let ratio = CGFloat((day.value(for: metric.measure) ?? 0) / maximum)
                                    Canvas { context, size in
                                        let count = max(0, Int((size.height / 5).rounded()))
                                        let tint = highlighted ? BrandPalette.accent : Color.primary.opacity(0.48)
                                        for tick in 0..<count {
                                            let rect = CGRect(x: 0, y: size.height - CGFloat(tick + 1) * 5, width: size.width, height: 3.5)
                                            context.fill(Path(roundedRect: rect, cornerRadius: 0.8), with: .color(tint))
                                        }
                                    }.frame(width: min(11, span / 3), height: max(0, max(ratio > 0 ? 1 : 0, (ratio * 9).rounded()) * 5))
                                    let unpriced = metric.isCost && (day.tokens ?? 0) > 0 && day.estimate.usd == nil
                                    let ink = highlighted || index == trend.days.count-1 ? BrandPalette.accent : Color.secondary
                                    ZStack {
                                        if unpriced {
                                            Circle().strokeBorder(ink, lineWidth: 1.3).frame(width: 8, height: 8)
                                        } else {
                                            Circle().fill(ink.opacity(highlighted || index == trend.days.count-1 ? 1 : 0.42))
                                                .frame(width: 5, height: 5)
                                        }
                                    }.frame(width: 9, height: 9)
                                    Text(label ? String(Calendar.current.component(.day, from: day.date)) : " ")
                                        .font(.system(size: 11).monospacedDigit()).foregroundStyle(BrandPalette.readingLabel).frame(height: 16)
                                }
                                .frame(width: span, height: 109)
                                .background(BrandPalette.accent.opacity(highlighted ? 0.085 : 0), in: RoundedRectangle(cornerRadius: 7))
                                .contentShape(Rectangle())
                            }
                            .id(day.id).buttonStyle(WorkspacePressStyle())
                            .transition(.opacity)
                            .animation(TokenfieldMotion.interactive(reduceMotion: reduceMotion), value: highlighted)
                            .focused($focusedDay, equals: day.id)
                            .accessibilityLabel(day.id + " · " + metric.label(for: day))
                            .onHover { inside in hovered = inside ? day.id : (hovered == day.id ? nil : hovered) }
                        }
                    }
                    .background(alignment: .bottom) { Divider().padding(.bottom, 23) }
                }
                .defaultScrollAnchor(.trailing)
                .onChange(of: focusedDay) { _, value in
                    hovered = value
                    if let value { reader.scrollTo(value) }
                }
                .onChange(of: trend.days.count) { _, _ in
                    focusedDay = nil
                    if let last = trend.days.last {
                        withAnimation(TokenfieldMotion.page(reduceMotion: reduceMotion)) { reader.scrollTo(last.id, anchor: .trailing) }
                    }
                }
                .animation(TokenfieldMotion.page(reduceMotion: reduceMotion), value: change)
            }
        }
    }
}
#endif
