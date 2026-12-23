#if os(macOS)
import SwiftUI
import FillCore

/// Keep live lens identities while the period, selection and measure change.
struct SourceCloud: View {
    let trend: UsageTrend
    let metric: OverviewMetric
    let change: OverviewChange
    let select: (String?) -> Void
    let showTokens: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @FocusState private var focused: String?
    @State private var nodes = [Node]()
    @State private var history = UsageCloudLayout.History()
    @Binding var pointed: String?

    private struct Node: Identifiable, Equatable {
        let agent: UsageTrend.Source
        let position: UsageCloudLayout.Placement
        var id: String { agent.id }
    }

    private struct LayoutInput: Equatable {
        let size: CGSize
        let sources: [UsageTrend.Source]
        let measure: UsageTrend.Measure
        let pin: String?
        let days: Int
    }

    var body: some View {
        let ranked = trend.rankedSources(for: metric.measure)
        let unpriced = metric.isCost ? trend.sources.filter { $0.estimate.usd == nil } : []
        let pin = trend.selected?.id
        let excluded = pin.flatMap { id in ranked.prefix(8).contains(where: { $0.id == id }) ? nil : id }
        GeometryReader { proxy in
            let available = CGSize(width: proxy.size.width,
                                   height: max(0, proxy.size.height - (unpriced.isEmpty || ranked.isEmpty ? 0 : 32)))
            let layout = LayoutInput(size: available, sources: ranked, measure: metric.measure, pin: excluded, days: change.days)
            ZStack(alignment: .top) {
                // Each source owns its glass. Grouping adjacent lenses lets
                // a press morph the neighboring rim even at fixed positions.
                spheres.frame(width: available.width, height: available.height)
                    .background {
                        if !ranked.isEmpty { WaterReflections() }
                    }
                if ranked.isEmpty {
                    VStack(spacing: 10) {
                        HStack(spacing: 5) {
                            ForEach(unpriced.prefix(5)) { ToolMark(id: $0.id, size: 30) }
                        }
                        Text("这些用量暂时没有可用单价").font(.callout).foregroundStyle(.secondary)
                        Button("查看 Token", action: showTokens)
                            .workspaceAction()
                    }.frame(maxWidth: .infinity, maxHeight: .infinity)
                        .transition(.opacity)
                } else if !unpriced.isEmpty {
                    missingPrices(unpriced)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .bottom)
                        .transition(.opacity)
                }
            }
            .frame(width: proxy.size.width, height: proxy.size.height)
            .onChange(of: layout, initial: true) { old, input in
                let placements = history.layout(input.sources, by: input.measure, days: input.days,
                                                in: input.size, selected: input.pin)
                let next = placements.compactMap { p in
                    input.sources.first { $0.id == p.id }.map { Node(agent: $0, position: p) }
                }
                guard next != nodes else { return }
                // A live window resize follows its container, not a queued spring.
                let resizing = old.sources == input.sources && old.measure == input.measure && old.pin == input.pin
                let spring: Animation? = reduceMotion || resizing ? nil : FillMotion.cloud
                withAnimation(spring) { nodes = next }
            }
            .onChange(of: focused) { before, next in
                if next != nil || pointed == before { pointed = next }
            }
            .onDisappear { pointed = nil }
            .animation(FillMotion.gentleFade, value: unpriced.map(\.id))
        }
    }

    private var spheres: some View {
        ZStack(alignment: .topLeading) {
            Color.clear.allowsHitTesting(false)
            ForEach(nodes) { node in
                lens(node)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.68)))
                    .position(node.position.center)
            }
        }
    }

    private func missingPrices(_ agents: [UsageTrend.Source]) -> some View {
        HStack(spacing: 6) {
            Text("未计价").font(.callout).foregroundStyle(.secondary)
            ForEach(agents.prefix(4)) { item in
                Button { select(item.id) } label: {
                    ToolMark(id: item.id, size: 19)
                        .frame(width: 24, height: 24)
                        .background(trend.selected?.id == item.id ? Color.accentColor.opacity(0.15) : .clear,
                                    in: RoundedRectangle(cornerRadius: 6))
                }
                .buttonStyle(WorkspacePressStyle())
                .accessibilityLabel(item.name + "，未计价")
                .help(item.name + " · " + item.tokens.formatted() + " Token · 无可用估值")
            }
            if agents.count > 4 {
                Menu("+\(agents.count - 4)") {
                    ForEach(agents.dropFirst(4)) { item in Button(item.name) { select(item.id) } }
                }.fixedSize().menuStyle(.borderlessButton)
            }
        }
    }

    private func valueLabel(_ text: String, points: CGFloat) -> some View {
        Text(verbatim: text)
            .font(.system(size: points, weight: .medium, design: .default))
            .monospacedDigit().lineLimit(1).fixedSize()
    }

    private func lens(_ node: Node) -> some View {
        let radius = node.position.radius
        let selected = trend.selected?.id == node.id
        let allowsMotion = !reduceMotion
        let label = metric.label(for: node.agent, short: true)
        let partial = metric.isCost && node.agent.estimate.partial
        let caption = node.agent.name + " · " + metric.label(for: node.agent) + (partial ? " · 部分计价" : "")
        let legend = UsageCloudLayout.Legend(radius: radius)
        let alias = legend.compactName(id: node.id, hasDeepSeekSibling:
            trend.sources.contains { AgentIdentity(source: $0.id) == .deepseek })
        return Button { select(node.id) } label: {
            VStack(spacing: legend.spacing) {
                ToolMark(id: node.id, size: legend.iconSize)
                if legend.showsTitle {
                    ViewThatFits(in: .horizontal) {
                        if alias == nil || legend.diameter >= 148 {
                            Text(verbatim: node.agent.name).fixedSize()
                        }
                        if let alias { Text(verbatim: alias).fixedSize() }
                        Color.clear.frame(width: 0, height: 0)
                    }
                    .font(.system(size: legend.titleSize, weight: .medium))
                    .lineLimit(1)
                    .frame(width: legend.titleWidth)
                    .transition(.opacity)
                }
                if legend.showsValue {
                    MetricSlot(measure: metric.measure, alignment: .center) {
                        ViewThatFits(in: .horizontal) {
                            valueLabel(label, points: legend.valueSize)
                            valueLabel(label, points: max(9, legend.valueSize * 0.86))
                            Color.clear.frame(width: 0, height: 0)
                        }
                        .frame(width: legend.valueWidth)
                        .foregroundStyle(BrandPalette.readingLabel)
                        .contentTransition(reduceMotion ? .identity : .numericText())
                    }
                    .transition(.opacity)
                }
            }
            .frame(width: radius * 2, height: radius * 2)
            .contentShape(Circle())
        }
        .buttonStyle(AgentLensStyle(selected: selected, focused: focused == node.id,
                                    radius: radius))
        .focused($focused, equals: node.id)
        .onHover { inside in
            if inside { pointed = node.id }
            else if pointed == node.id { pointed = nil }
        }
        .accessibilityLabel(Text(verbatim: caption))
        .accessibilityAddTraits(selected ? .isSelected : [])
        .accessibilityIdentifier("overview.source." + node.id)
        .help(Text(verbatim: caption))
        // Also acknowledge a period change when all periods have identical data.
        .keyframeAnimator(initialValue: CGFloat(1), trigger: allowsMotion ? change.days : 0) { view, scale in
            view.scaleEffect(allowsMotion ? scale : 1)
        } keyframes: { _ in
            CubicKeyframe(0.945, duration: 0.115)
            SpringKeyframe(1, duration: 0.44, spring: .bouncy(duration: 0.39, extraBounce: -0.15))
        }
    }
}

/// An unscaled reflection behind the lenses. It never represents a percentage or intercepts a click.
private struct WaterReflections: View {
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        if !opaque && contrast != .increased {
            let dark = scheme == .dark
            let water = BrandPalette.mist
            Canvas { context, size in
                let w = size.width, h = size.height
                let center = CGPoint(x: w * 0.53, y: h * 0.57)
                let radius = max(w * 0.54, h * 0.72)
                context.fill(Path(CGRect(origin: .zero, size: size)), with: .radialGradient(
                    Gradient(colors: [water.opacity(dark ? 0.46 : 0.61), water.opacity(0)]),
                    center: center, startRadius: 0, endRadius: radius))
                for i in 0..<4 {
                    let delta = CGFloat(i) * 0.08
                    let bounds = CGRect(x: w * (0.15 - delta), y: h * (0.60 - delta * 0.44),
                                        width: w * (0.70 + 2 * delta), height: h * (0.24 + delta * 0.72))
                    let ring = Path(ellipseIn: bounds)
                    context.stroke(ring, with: .linearGradient(Gradient(colors: [
                        .clear, .white.opacity(dark ? 0.15 : 0.8),
                        BrandPalette.tide.opacity(0.15), .white.opacity(dark ? 0.12 : 0.75), .clear
                    ]), startPoint: .init(x: 0, y: h * 0.53), endPoint: .init(x: w, y: h * 0.7)),
                    lineWidth: i == 1 ? 1.2 : 0.75)
                }
            }
            .mask {
                LinearGradient(stops: [.init(color: .clear, location: 0),
                                       .init(color: .black, location: 0.13),
                                       .init(color: .black, location: 0.87),
                                       .init(color: .clear, location: 1)],
                               startPoint: .leading, endPoint: .trailing)
                    .mask {
                        LinearGradient(stops: [.init(color: .clear, location: 0),
                                               .init(color: .black, location: 0.16),
                                               .init(color: .black, location: 0.84),
                                               .init(color: .clear, location: 1)],
                                       startPoint: .top, endPoint: .bottom)
                    }
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        }
    }
}

/// The optics are local to the button. Hovering never recalculates the
/// arrangement, moves a hit target or starts a display timer.
private struct AgentLensStyle: ButtonStyle {
    let selected: Bool
    let focused: Bool
    let radius: CGFloat

    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme
    @State private var hovered = false

    @ViewBuilder
    private func lens<Content: View>(for label: Content) -> some View {
        if reduceTransparency {
            label.background(Color.nativeCardBackground, in: Circle())
        } else if #available(macOS 26, *) {
            label.background {
                Color.clear.glassEffect(.clear, in: Circle())
                    .allowsHitTesting(false)
            }
        } else {
            label.background(.regularMaterial, in: Circle())
        }
    }

    func makeBody(configuration: Configuration) -> some View {
        let pressed = configuration.isPressed
        let active = hovered || focused
        let outline = contrast == .increased || reduceTransparency
        let dark = scheme == .dark
        let border = outline ? Color.primary.opacity(0.54) : Color.primary.opacity(dark ? 0.18 : 0.09)
        let edge = min(3.8, max(1.5, radius * 0.04))
        // Tint and checkmark sit on the stable surface, outside the glass sampler.
        // The previous overlay was hidden behind the native compositor in a live window.
        let face = configuration.label
            // The system glass can infer a light material over a dark canvas.
            .foregroundStyle(dark ? Color.white.opacity(0.95) : Color.primary)
            .background {
                if !outline {
                    // Keep the optical rim translucent. The centre stays opaque so the
                    // scene and other lenses never cut through agent names and values.
                    Circle().fill(RadialGradient(stops: [
                        .init(color: BrandPalette.sheet, location: 0.54),
                        .init(color: BrandPalette.sheet.opacity(0.8), location: 0.72),
                        .init(color: .clear, location: 1)
                    ], center: .center, startRadius: 0, endRadius: radius))
                    Circle().fill(LinearGradient(
                        colors: [.white.opacity(dark ? 0.10 : 0.77),
                                 BrandPalette.sheet.opacity(dark ? 0.57 : 0.62),
                                 BrandPalette.mist.opacity(dark ? 0.26 : 0.44)],
                        startPoint: .topLeading, endPoint: .bottomTrailing))
                    Circle().fill(RadialGradient(stops: [
                        .init(color: .clear, location: 0.63),
                        .init(color: BrandPalette.tide.opacity(dark ? 0.09 : 0.06), location: 0.85),
                        .init(color: .white.opacity(dark ? 0.13 : 0.7), location: 1)
                    ], center: .center, startRadius: 0, endRadius: radius))
                    Circle().inset(by: max(3, radius * 0.065)).trim(from: 0.58, to: 0.78)
                        .stroke(.white.opacity(dark ? 0.27 : 0.95),
                                style: StrokeStyle(lineWidth: max(1.2, edge * 0.67), lineCap: .round))
                }
            }
            .overlay {
                ZStack {
                    if !outline {
                        Circle().strokeBorder(
                            LinearGradient(colors: [
                                .white.opacity(dark ? 0.46 : 1),
                                .white.opacity(dark ? 0.09 : 0.4),
                                .black.opacity(dark ? 0.16 : 0.04),
                                .white.opacity(dark ? 0.30 : 1)
                            ], startPoint: active ? .top : .topLeading, endPoint: .bottomTrailing),
                            lineWidth: edge
                        )
                    }
                    Circle().strokeBorder(
                        selected ? Color.accentColor : (active ? Color.accentColor.opacity(0.65) : border),
                        lineWidth: selected || outline ? 2 : (active ? 1.3 : 0.65)
                    )
                    if selected {
                        let badge = min(19, max(12, radius * 0.32))
                        let offset = min(radius * 0.56, (radius - badge * 0.7 - 2) * 0.7)
                        Image(systemName: "checkmark.circle.fill")
                            .symbolRenderingMode(.palette)
                            .foregroundStyle(.white, Color.accentColor)
                            .font(.system(size: badge, weight: .semibold))
                            .offset(x: offset, y: -offset)
                            .transition(reduceMotion ? .opacity : .scale.combined(with: .opacity))
                    }
                }
                .accessibilityHidden(true)
                .allowsHitTesting(false)
            }
        return lens(for: face)
            .background(Circle().fill(Color.accentColor.opacity(selected ? 0.09 : 0)))
            .background {
                if !outline {
                    Circle().fill((dark ? Color.white : Color.black).opacity(dark ? 0.048 : 0.016))
                        .shadow(color: BrandPalette.tide.opacity(dark ? 0.12 : 0.16), radius: radius * 0.10, y: radius * 0.07)
                }
            }
            .scaleEffect(!reduceMotion && pressed ? 0.965 : 1)
            .animation(FillMotion.selection(reduceMotion: reduceMotion), value: selected)
            .animation(FillMotion.interactive(reduceMotion: reduceMotion), value: active)
            .animation(FillMotion.press(reduceMotion: reduceMotion), value: pressed)
            .contentShape(Circle())
            .onHover { hovered = $0 }
    }
}
#endif
