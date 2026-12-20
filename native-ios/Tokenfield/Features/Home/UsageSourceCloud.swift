#if os(macOS)
import SwiftUI
import TokenfieldCore

/// Keep live lens identities while the period, selection and measure change.
struct SourceCloud: View {
    let trend: UsageTrend
    let metric: OverviewMetric
    let change: OverviewChange
    let select: (String?) -> Void
    let showTokens: () -> Void
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var lenses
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
                Group {
                    if #available(macOS 26, *), !reduceTransparency {
                        GlassEffectContainer(spacing: 1) { spheres }
                    } else {
                        spheres
                    }
                }.frame(width: available.width, height: available.height)
                if ranked.isEmpty {
                    VStack(spacing: 10) {
                        HStack(spacing: 5) {
                            ForEach(unpriced.prefix(5)) { ToolMark(id: $0.id, size: 30) }
                        }
                        Text("这些用量暂时没有可用单价").font(.callout).foregroundStyle(.secondary)
                        Button("查看 Token", action: showTokens)
                            .buttonStyle(.bordered)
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
                let spring: Animation? = reduceMotion || resizing ? nil : TokenfieldMotion.cloud
                withAnimation(spring) { nodes = next }
            }
            .onChange(of: focused) { before, next in
                if next != nil || pointed == before { pointed = next }
            }
            .onDisappear { pointed = nil }
            .animation(TokenfieldMotion.gentleFade, value: unpriced.map(\.id))
        }
    }

    private var spheres: some View {
        ZStack(alignment: .topLeading) {
            Color.clear.allowsHitTesting(false)
            ForEach(nodes) { node in
                lens(node)
                    .transition(reduceMotion ? .opacity : .opacity.combined(with: .scale(scale: 0.68)))
                    .position(node.position.center)
                    .zIndex(node.id == trend.selected?.id ? 2 : 1)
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

    private func lens(_ node: Node) -> some View {
        let radius = node.position.radius
        let selected = trend.selected?.id == node.id
        let allowsMotion = !reduceMotion
        let label = metric.label(for: node.agent, short: true)
        let partial = metric.isCost && node.agent.estimate.partial
        let caption = node.agent.name + " · " + metric.label(for: node.agent) + (partial ? " · 部分计价" : "")
        return Button { select(node.id) } label: {
            VStack(spacing: radius > 48 ? 5 : 3) {
                ToolMark(id: node.id, size: min(radius * (radius > 23 ? 0.79 : 1.05), 64))
                if radius > 52 {
                    Text(verbatim: node.agent.name)
                        .font(.system(size: 13, weight: .medium))
                        .lineLimit(1).minimumScaleFactor(0.73)
                        .transition(.opacity)
                }
                if radius > 23 {
                    MetricSlot(measure: metric.measure, alignment: .center) {
                        Text(verbatim: label)
                            .font(.system(size: radius > 48 ? 14 : 11, weight: .semibold, design: .rounded))
                            .monospacedDigit().foregroundStyle(BrandPalette.readingLabel)
                            .lineLimit(1).minimumScaleFactor(0.7)
                            .contentTransition(reduceMotion ? .identity : .numericText())
                    }
                    .transition(.opacity)
                }
            }
            .frame(maxWidth: radius * 1.66)
            .frame(width: radius * 2, height: radius * 2)
            .contentShape(Circle())
        }
        .buttonStyle(AgentLensStyle(selected: selected, focused: focused == node.id,
                                    radius: radius, identity: node.id, namespace: lenses))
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

/// The optics are local to the button. Hovering never recalculates the
/// arrangement, moves a hit target or starts a display timer.
private struct AgentLensStyle: ButtonStyle {
    let selected: Bool
    let focused: Bool
    let radius: CGFloat
    let identity: String
    let namespace: Namespace.ID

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
            label
                .glassEffect(.clear.tint(selected ? Color.accentColor.opacity(0.12) : nil).interactive(!reduceMotion), in: Circle())
                .glassEffectID(identity, in: namespace)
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
        let edge = min(3.2, max(1.5, radius * 0.04))
        // Compose the rim and the selected state before the system groups the lenses.
        // The previous overlay was hidden behind the native compositor in a live window.
        let face = configuration.label
            // The system glass can infer a light material over a dark canvas.
            .foregroundStyle(dark ? Color.white.opacity(0.95) : Color.primary)
            .background {
                if !outline {
                    Circle().fill(RadialGradient(
                        stops: [
                            .init(color: .clear, location: 0.68),
                            .init(color: .black.opacity(dark ? 0.16 : 0.044), location: 0.89),
                            .init(color: .white.opacity(dark ? 0.12 : 0.55), location: 1)
                        ], center: .center, startRadius: 0, endRadius: radius))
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
            .background {
                if !outline {
                    Circle().fill((dark ? Color.white : Color.black).opacity(dark ? 0.048 : 0.016))
                        .shadow(color: .black.opacity(dark ? 0.28 : 0.11), radius: radius * 0.09, y: radius * 0.05)
                }
            }
            .scaleEffect(reduceMotion ? 1 : (pressed ? 0.965 : (active ? 1.016 : 1)))
            .animation(TokenfieldMotion.selection(reduceMotion: reduceMotion), value: selected)
            .animation(TokenfieldMotion.interactive(reduceMotion: reduceMotion), value: active)
            .animation(TokenfieldMotion.press(reduceMotion: reduceMotion), value: pressed)
            .contentShape(Circle())
            .onHover { hovered = $0 }
    }
}
#endif
