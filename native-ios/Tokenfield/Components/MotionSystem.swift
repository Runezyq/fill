import SwiftUI
#if os(macOS)
import AppKit
import QuartzCore
#endif

/// Spring curves for controls and transitions. Layout changes never animate live data by default.
enum TokenfieldMotion {
    static let cloud = Animation.spring(duration: 0.54, bounce: 0.12)
    static let pageSpring = Animation.spring(duration: 0.36, bounce: 0.08)
    static let selectionSpring = Animation.spring(duration: 0.38, bounce: 0.24)
    static let islandSpring = Animation.spring(response: 0.38, dampingFraction: 0.74)
    static let interactiveSpring = Animation.spring(duration: 0.26, bounce: 0.13)
    static let pressSpring = Animation.spring(duration: 0.23, bounce: 0.22)
    static let meterSpring = Animation.spring(response: 0.68, dampingFraction: 0.82)
    static let panelSpring = Animation.spring(response: 0.34, dampingFraction: 0.78)
    static let snappySpring = Animation.spring(response: 0.26, dampingFraction: 0.74)
    static let gentleFade = Animation.easeOut(duration: 0.16)

    static func page(reduceMotion: Bool) -> Animation? {
        reduceMotion ? gentleFade : pageSpring
    }

    /// Content arrives inside an already positioned host. The rail, window
    /// chrome, hit area and scroll origin remain independent of the transition.
    static func contentSwap(reduceMotion: Bool) -> AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .asymmetric(
            insertion: .opacity.combined(with: .offset(y: 5)).combined(with: .scale(scale: 0.994, anchor: .top)),
            removal: .opacity)
    }

    static func selection(reduceMotion: Bool) -> Animation? {
        reduceMotion ? gentleFade : selectionSpring
    }

    static func interactive(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : interactiveSpring
    }

    static func press(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : pressSpring
    }

    static func meter(reduceMotion: Bool) -> Animation? {
        reduceMotion ? nil : meterSpring
    }

    static func island(reduceMotion: Bool) -> Animation? {
        reduceMotion ? gentleFade : islandSpring
    }

    static func panel(reduceMotion: Bool) -> Animation? {
        reduceMotion ? gentleFade : panelSpring
    }

    static func stagger(index: Int, reduceMotion: Bool) -> Animation? {
        guard !reduceMotion else { return gentleFade }
        let delay = min(Double(max(0, index)) * 0.045, 0.28)
        return Animation.spring(response: 0.44, dampingFraction: 0.80).delay(delay)
    }

    /// Fluid macOS 26/27 Liquid Glass directional transition: gentle spatial glide + micro depth scale.
    static func stageTransition(forward: Bool, reduceMotion: Bool) -> AnyTransition {
        guard !reduceMotion else { return .opacity }
        let enterY: CGFloat = forward ? 14 : -14
        let exitY: CGFloat = forward ? -10 : 10
        return .asymmetric(
            insertion: .opacity
                .combined(with: .offset(y: enterY))
                .combined(with: .scale(scale: 0.985, anchor: .center)),
            removal: .opacity
                .combined(with: .offset(y: exitY))
                .combined(with: .scale(scale: 0.992, anchor: .center))
        )
    }

    /// Horizontal sliding continuity for sub-panes (e.g. 实时进度 ↔ 额度趋势).
    static func paneTransition(forward: Bool, reduceMotion: Bool) -> AnyTransition {
        guard !reduceMotion else { return .opacity }
        let enterX: CGFloat = forward ? 16 : -16
        let exitX: CGFloat = forward ? -12 : 12
        return .asymmetric(
            insertion: .opacity
                .combined(with: .offset(x: enterX))
                .combined(with: .scale(scale: 0.988, anchor: .center)),
            removal: .opacity
                .combined(with: .offset(x: exitX))
        )
    }
}

/// Staggered spring entrance so Bento cards glide smoothly into place on first appearance.
struct ContinuumEntranceModifier: ViewModifier {
    let index: Int
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    func body(content: Content) -> some View {
        content
            .opacity(reduceMotion || appeared ? 1 : 0)
            .offset(y: reduceMotion || appeared ? 0 : 12)
            .scaleEffect(reduceMotion || appeared ? 1 : 0.982, anchor: .center)
            .onAppear {
                guard !appeared else { return }
                if reduceMotion {
                    appeared = true
                } else {
                    withAnimation(TokenfieldMotion.stagger(index: index, reduceMotion: false)) {
                        appeared = true
                    }
                }
            }
    }
}

extension View {
    func continuumEntrance(index: Int = 0) -> some View {
        modifier(ContinuumEntranceModifier(index: index))
    }
}

// MARK: - Full macOS 26/27 Liquid Glass Surface System (System-Regulated)

struct ContinuumGlassModifier<S: InsettableShape>: ViewModifier {
    let shape: S
    var clear: Bool = false
    var interactive: Bool = false
    var tint: Color? = nil
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    private var isOffscreenSnapshot: Bool {
        #if DEBUG && os(macOS)
        return ProcessInfo.processInfo.environment["TOKENFIELD_SNAPSHOT_FILE"] != nil
        #else
        return false
        #endif
    }

    @ViewBuilder
    func body(content: Content) -> some View {
        if isOffscreenSnapshot {
            content
                .background((tint ?? Color.white.opacity(scheme == .dark ? 0.10 : 0.86)), in: shape)
                .overlay(
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(scheme == .dark ? 0.22 : 0.90),
                                Color.primary.opacity(scheme == .dark ? 0.14 : 0.11)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: 0.9
                    )
                    .allowsHitTesting(false)
                )
                .shadow(color: Color.black.opacity(scheme == .dark ? 0.22 : 0.045), radius: 8, y: 3)
        } else if reduceTransparency {
            content
                .background(
                    (tint ?? Color.nativeCardBackground),
                    in: shape
                )
                .overlay(
                    shape.strokeBorder(
                        Color.primary.opacity(contrast == .increased ? 0.34 : 0.16),
                        lineWidth: contrast == .increased ? 1.25 : 0.9
                    )
                    .allowsHitTesting(false)
                )
        } else if #available(macOS 26.0, iOS 26.0, *) {
            content
                .glassEffect(resolvedGlass, in: shape)
                .overlay {
                    if contrast == .increased {
                        shape.strokeBorder(Color.primary.opacity(0.32), lineWidth: 1.2)
                            .allowsHitTesting(false)
                    }
                }
        } else {
            content
                .background(.ultraThinMaterial, in: shape)
                .background {
                    if let tint {
                        shape.fill(tint.opacity(0.16))
                    }
                }
                .overlay(
                    shape.strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(scheme == .dark ? 0.20 : 0.58),
                                Color.primary.opacity(scheme == .dark ? 0.08 : 0.09)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        ),
                        lineWidth: contrast == .increased ? 1.25 : 0.8
                    )
                    .allowsHitTesting(false)
                )
        }
    }

    @available(macOS 26.0, iOS 26.0, *)
    private var resolvedGlass: Glass {
        var base: Glass = clear ? .clear : .regular
        if let tint {
            base = base.tint(tint)
        }
        if interactive {
            base = base.interactive()
        }
        return base
    }
}

extension View {
    func continuumGlass<S: InsettableShape>(
        in shape: S,
        clear: Bool = false,
        interactive: Bool = false,
        tint: Color? = nil
    ) -> some View {
        modifier(ContinuumGlassModifier(shape: shape, clear: clear, interactive: interactive, tint: tint))
    }
}

struct ContinuumGlassCluster<Content: View>: View {
    var spacing: CGFloat = 8
    @ViewBuilder var content: () -> Content

    var body: some View {
        if #available(macOS 26.0, iOS 26.0, *) {
            GlassEffectContainer(spacing: spacing) {
                HStack(spacing: spacing) { content() }
            }
        } else {
            HStack(spacing: spacing) { content() }
        }
    }
}

// MARK: - Unified Page Spine (One Continuous Track Across Every Screen)

struct ContinuumPageShell<Trailing: View, Content: View>: View {
    let eyebrow: String
    let title: String
    var subtitle: String? = nil
    var maximumWidth: CGFloat = 1120
    @ViewBuilder var trailing: () -> Trailing
    @ViewBuilder var content: (CGFloat) -> Content

    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast

    init(
        eyebrow: String = "",
        title: String,
        subtitle: String? = nil,
        maximumWidth: CGFloat = 1120,
        @ViewBuilder trailing: @escaping () -> Trailing = { EmptyView() },
        @ViewBuilder content: @escaping (CGFloat) -> Content
    ) {
        self.eyebrow = eyebrow
        self.title = title
        self.subtitle = subtitle
        self.maximumWidth = maximumWidth
        self.trailing = trailing
        self.content = content
    }

    var body: some View {
        GeometryReader { geometry in
            #if os(macOS)
            let margin: CGFloat = 28
            #else
            let margin: CGFloat = NativeLayoutMetrics.pageInset
            #endif
            let width = max(0, min(maximumWidth, geometry.size.width - margin * 2))
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    header
                    content(width)
                }
                .frame(maxWidth: maximumWidth, alignment: .leading)
                .padding(.horizontal, margin)
                .padding(.top, 16)
                .padding(.bottom, 36)
                .frame(maxWidth: .infinity, alignment: .top)
            }
            .nativeScrollDismissesKeyboard()
        }
        .background {
            #if os(macOS)
            Color.clear
            #else
            ContinuumCanvasBackdrop()
            #endif
        }
    }

    private var header: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 16) {
                headerCopy
                Spacer(minLength: 16)
                ContinuumGlassCluster(spacing: 8) {
                    trailing()
                }
            }
            VStack(alignment: .leading, spacing: 12) {
                headerCopy
                ContinuumGlassCluster(spacing: 8) {
                    trailing()
                }
            }
        }
    }

    private var headerCopy: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(LocalizedStringKey(title))
                .font(.system(size: 25, weight: .semibold, design: .default))
                .tracking(-0.6)
                .foregroundStyle(.primary)
            if let subtitle {
                Text(AppLocalization.localize(subtitle))
                    .font(.callout)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

// MARK: - Metrics and status

struct CraftMetricItem: Identifiable {
    let id: String
    let label: String
    let value: String
    var detail: String? = nil
    var tone: Color = .primary

    init(_ label: String, value: String, detail: String? = nil, tone: Color = .primary) {
        self.id = label
        self.label = label
        self.value = value
        self.detail = detail
        self.tone = tone
    }
}

/// Hairline-separated horizontal metric strip with strict tabular figures and zero nested card-in-card clutter.
struct CraftMetricStrip: View {
    let items: [CraftMetricItem]
    @Environment(\.colorSchemeContrast) private var contrast

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                if index > 0 {
                    Rectangle()
                        .fill(BrandPalette.hairline(increasedContrast: contrast == .increased))
                        .frame(width: 1)
                        .padding(.vertical, 2)
                        .padding(.horizontal, 14)
                }
                VStack(alignment: .leading, spacing: 4) {
                    Text(AppLocalization.localize(item.label))
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                    Text(AppLocalization.localize(item.value))
                        .font(.system(size: 18, weight: .semibold, design: .default))
                        .monospacedDigit()
                        .foregroundStyle(item.tone)
                        .lineLimit(1)
                        .minimumScaleFactor(0.75)
                    if let detail = item.detail, !detail.isEmpty {
                        Text(AppLocalization.localize(detail))
                            .font(.caption2)
                            .monospacedDigit()
                            .foregroundStyle(.tertiary)
                            .lineLimit(1)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
    }
}

/// Quiet inline status indicator (6pt dot + 12pt medium label) replacing loud tinted capsules.
/// Supports subtle GPU-accelerated pulse for live telemetry states (honoring Reduce Motion).
struct CraftStatusDotLabel: View {
    let text: String
    let color: Color
    var pulsing: Bool = false

    var body: some View {
        HStack(spacing: 6) {
            ContinuumPulseDot(color: color, active: pulsing, dotSize: 6)
            Text(LocalizedStringKey(text))
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
        }
    }
}

/// Structured skeletal shimmer bar aligned with DESIGN.md loading state rules (honors Reduce Motion).
struct CraftSkeletonBar: View {
    var height: CGFloat = 12
    var cornerRadius: CGFloat = 6
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shimmer = false

    var body: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(Color.primary.opacity(shimmer ? 0.14 : 0.07))
            .frame(height: height)
            .onAppear {
                guard !reduceMotion else { return }
                withAnimation(.easeInOut(duration: 1.4).repeatForever(autoreverses: true)) {
                    shimmer = true
                }
            }
            .accessibilityHidden(true)
    }
}

/// Translucent macOS 26/27 window canvas with subtle ambient refraction layers so Liquid Glass cards
/// catch crisp specular rims instead of sitting on a flat macOS 15 grey backdrop.
struct ContinuumCanvasBackdrop: View {
    var usesMaterial = true
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        Group {
            #if os(macOS)
            if usesMaterial && !reduceTransparency {
                Rectangle().fill(.regularMaterial)
            } else {
                Color(white: scheme == .dark ? 0.105 : 0.994)
            }
            #else
            Color.nativePageBackground
            #endif
        }
        .ignoresSafeArea()
    }
}

// MARK: - Unified Liquid Glass Surface Card (System-Regulated)

struct ContinuumCard<Content: View>: View {
    var padding: CGFloat = 20
    var cornerRadius: CGFloat = 22
    var interactive: Bool = false
    @ViewBuilder var content: Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: min(20, cornerRadius), style: .continuous)
        let fill: Color = {
            if reduceTransparency {
                return Color.nativeCardBackground
            }
            #if os(macOS)
            return Color(white: scheme == .dark ? 0.137 : 0.982)
            #else
            return Color.nativeCardBackground
            #endif
        }()

        VStack(alignment: .leading, spacing: 16) {
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(padding)
        .background { shape.fill(fill) }
        .overlay {
            shape.strokeBorder(
                Color.primary.opacity(contrast == .increased ? 0.24 : (scheme == .dark ? 0.12 : 0.085)),
                lineWidth: contrast == .increased ? 1.2 : 0.85
            )
            .allowsHitTesting(false)
        }
        .overlay {
            if interactive {
                shape
                    .strokeBorder(
                        BrandPalette.accent.opacity(isHovered ? (scheme == .dark ? 0.34 : 0.24) : 0),
                        lineWidth: 1.0
                    )
                    .allowsHitTesting(false)
            }
        }

        .animation(TokenfieldMotion.interactive(reduceMotion: reduceMotion), value: isHovered)
        #if os(macOS)
        .onHover { hovering in
            if interactive { isHovered = hovering }
        }
        #endif
    }
}

/// No-op lightweight scroll band (avoids per-pixel scrollTransition relayout on large Liquid Glass cards).
struct ContinuumScrollBand: ViewModifier {
    func body(content: Content) -> some View {
        content
    }
}

extension View {
    func continuumScrollBand() -> some View {
        modifier(ContinuumScrollBand())
    }
}

// MARK: - Native glass controls

/// The row measures every label, once per layout. Pressing, toggling or
/// dragging a segment never changes a sibling's measured width or origin.
private struct EqualChoiceLayout: Layout {
    let fill: Bool
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let natural = subviews.map { $0.sizeThatFits(.unspecified) }
        let ideal = (natural.map(\.width).max() ?? 0).rounded(.up) * CGFloat(subviews.count)
        let proposed = proposal.width.flatMap { $0.isFinite ? max(0, $0) : nil }
        return CGSize(width: fill ? proposed ?? ideal : ideal, height: natural.map(\.height).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let w = bounds.width / CGFloat(max(1, subviews.count))
        for (index, view) in subviews.enumerated() {
            let point = CGPoint(x: bounds.minX + w * CGFloat(index), y: bounds.midY)
            view.place(at: point, anchor: .leading, proposal: .init(width: w, height: bounds.height))
        }
    }
}

/// One moving glass surface behind fixed, independently focusable buttons.
/// The key light and edge shadow follow the lens, never the label.
struct SelectionLens: View {
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var opaque
    var pressed = false
    var openness: Double = 0
    var radius: CGFloat = 100
    var body: some View {
        let dark = scheme == .dark
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        Color.clear
            .continuumGlass(in: shape, interactive: true,
                            tint: opaque ? Color.nativeCardBackground : Color.white.opacity(dark ? 0.12 : 0.36))
            .overlay {
                if !opaque && contrast != .increased {
                    shape.fill(LinearGradient(colors: [
                        Color.white.opacity((dark ? 0.11 : 0.93) * (1 - openness * 0.79)),
                        Color.white.opacity((dark ? 0.035 : 0.76) * (1 - openness * 0.9)),
                        Color.white.opacity((dark ? 0.08 : 0.87) * (1 - openness * 0.62))
                    ], startPoint: .top, endPoint: .bottom))
                    shape.strokeBorder(LinearGradient(
                        colors: [.white.opacity(dark ? 0.44 : 0.98), .white.opacity(0.05),
                                 .white.opacity(pressed ? 0.98 : (dark ? 0.28 : 0.78))],
                        startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.15 + openness * 0.8)
                    shape.strokeBorder(.primary.opacity(openness * 0.14), lineWidth: 0.5).padding(1.6)
                    // The thumb catches a short edge reflection only while lifted.
                    shape.strokeBorder(LinearGradient(
                        stops: [
                            .init(color: .clear, location: 0.08),
                            .init(color: .white.opacity(0.98), location: 0.32),
                            .init(color: .clear, location: 0.53),
                            .init(color: .white.opacity(0.69), location: 0.82),
                            .init(color: .clear, location: 0.99)
                        ], startPoint: .topLeading, endPoint: .bottomTrailing),
                        lineWidth: 2.5)
                        .opacity(openness)
                }
            }
            .shadow(color: .black.opacity(opaque ? 0 : dark ? 0.24 : 0.12), radius: pressed ? 6 : 3.5, y: pressed ? 3 : 1.5)
            .accessibilityHidden(true)
            .allowsHitTesting(false)
    }
}

/// A single, continuous lens. The same interpolated rect clips the normal
/// and magnified labels, keeping the hit regions and accessibility tree fixed.
/// The animation runs only while a value is changing. No polling or snapshots.
private struct RailOptics: AnimatableModifier {
    var index: CGFloat
    var open: CGFloat
    let count: Int
    let rightToLeft: Bool
    let allowRefraction: Bool

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(index, open) }
        set { index = newValue.first; open = newValue.second }
    }

    func body(content: Content) -> some View {
        let p = allowRefraction ? min(max(open, 0), 1) : 0
        let fraction = (index + 0.5) / CGFloat(max(1, count))
        let center = rightToLeft ? 1 - fraction : fraction
        let anchor = UnitPoint(x: center, y: 0.5)
        return content
            .mask {
                if p > 0.001 {
                    Rectangle()
                        .overlay { cutout(center: center, amount: p).blendMode(.destinationOut) }
                        .compositingGroup()
                } else { Rectangle() }
            }
            .overlay {
                if p > 0.001 {
                    content
                        .scaleEffect(1 + 0.115 * p, anchor: anchor)
                        .mask { cutout(center: center, amount: p) }
                        .accessibilityHidden(true)
                        .allowsHitTesting(false)
                }
            }
            .background {
                GeometryReader { proxy in
                    SelectionLens(pressed: p > 0.1, openness: Double(p))
                        .frame(width: proxy.size.width / CGFloat(count), height: proxy.size.height)
                        .scaleEffect(x: 1 + 0.035 * p, y: 1 + 0.14 * p)
                        .position(x: proxy.size.width * center, y: proxy.size.height * 0.5)
                }
                .accessibilityHidden(true)
                .allowsHitTesting(false)
            }
    }

    private func cutout(center: CGFloat, amount: CGFloat) -> some View {
        GeometryReader { proxy in
            Capsule()
                .frame(width: proxy.size.width / CGFloat(count), height: proxy.size.height)
                .scaleEffect(x: 1 + 0.035 * amount, y: 1 + 0.14 * amount)
                .position(x: proxy.size.width * center, y: proxy.size.height * 0.5)
        }
    }
}

struct CohesiveSegmentedBar<Option: Hashable>: View {
    struct Item: Identifiable {
        let value: Option
        let title: String
        let symbol: String?
        let agent: String?
        let preview: Image?
        var id: Option { value }

        init(_ value: Option, title: String, symbol: String? = nil) {
            self.init(value, title, symbol: symbol)
        }

        init(_ value: Option, _ title: String, symbol: String? = nil, agent: String? = nil, preview: Image? = nil) {
            self.value = value
            self.title = title
            self.symbol = symbol
            self.agent = agent
            self.preview = preview
        }
    }

    let items: [Item]
    @Binding var selection: Option
    var expandsHorizontally = false
    var label: LocalizedStringKey = "选择"
    var compact = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var enabled
    @Environment(\.layoutDirection) private var direction
    @Environment(\.dynamicTypeSize) private var typeSize
    @State private var finger: CGFloat?
    @State private var lift: CGFloat = 0
    @GestureState private var touching = false
    @State private var release: Task<Void, Never>?
    @State private var width: CGFloat = 0
    private var selectedIndex: Int { items.firstIndex { $0.value == selection } ?? 0 }
    private var height: CGFloat {
        #if os(macOS)
        compact ? 27 : 32
        #else
        42
        #endif
    }

    var body: some View {
        if (2...5).contains(items.count) && !typeSize.isAccessibilitySize {
            if expandsHorizontally {
                rail
            } else {
                ViewThatFits(in: .horizontal) { rail; menuPicker }
            }
        } else {
            menuPicker
        }
    }

    private func position(_ x: CGFloat) -> CGFloat {
        let count = CGFloat(items.count)
        let f = x / max(width, 1)
        let index = (direction == .rightToLeft ? 1 - f : f) * count - 0.5
        return min(max(0, index), max(0, count - 1))
    }

    private func choose(_ index: Int) {
        guard enabled, items.indices.contains(index), selection != items[index].value else { return }
        withAnimation(TokenfieldMotion.page(reduceMotion: reduceMotion)) {
            selection = items[index].value
        }
    }

    private var rail: some View {
        let highlighted = finger.map { Int($0.rounded()) } ?? selectedIndex
        let travel = finger ?? CGFloat(selectedIndex)
        let refract = !reduceMotion && !reduceTransparency && contrast != .increased
        return EqualChoiceLayout(fill: expandsHorizontally) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, item in
                Button { choose(index) } label: {
                    HStack(spacing: 6) {
                        if let preview = item.preview {
                            preview.resizable().interpolation(.high).scaledToFit()
                                .frame(width: 18, height: 18).accessibilityHidden(true)
                        } else if let agent = item.agent {
                            ToolMark(id: agent, size: 21)
                        } else if let symbol = item.symbol {
                            Image(systemName: symbol).font(.callout)
                        }
                        Text(LocalizedStringKey(item.title))
                            .lineLimit(1).minimumScaleFactor(0.81)
                    }
                    .font(.system(size: compact ? 12 : 13, weight: .medium))
                    .foregroundStyle(highlighted == index ? Color.primary : Color.primary.opacity(contrast == .increased ? 0.92 : 0.72))
                    .padding(.horizontal, compact ? 5 : 8)
                    .frame(maxWidth: .infinity, minHeight: height)
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(Text(LocalizedStringKey(item.title)))
                .accessibilityAddTraits(selection == item.value ? .isSelected : [])
                .onKeyPress(.leftArrow) { choose(selectedIndex + (direction == .rightToLeft ? 1 : -1)); return .handled }
                .onKeyPress(.rightArrow) { choose(selectedIndex + (direction == .rightToLeft ? -1 : 1)); return .handled }
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .modifier(RailOptics(index: travel, open: lift, count: items.count, rightToLeft: direction == .rightToLeft,
                             allowRefraction: refract))
        // Underdamped for a destination change, almost critically damped
        // while held. omega=14, zeta=.75 and omega=40, zeta≈1 respectively.
        .animation(reduceMotion ? nil : (finger == nil
            ? .interpolatingSpring(stiffness: 196, damping: 21)
            : .interpolatingSpring(stiffness: 1600, damping: 79.92)), value: travel)
        .animation(reduceMotion ? nil : .spring(duration: 0.26, bounce: 0.19), value: lift)
        .contentShape(Capsule())
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .updating($touching) { _, down, _ in down = true }
                .onChanged { v in
                    guard enabled else { return }
                    if lift == 0 { raiseLens() }
                    if abs(v.translation.width) > 3 && abs(v.translation.width) > abs(v.translation.height) {
                        finger = position(v.location.x)
                    }
                }
                .onEnded { v in
                    if finger != nil { choose(Int(position(v.location.x).rounded())) }
                    finger = nil
                    settle()
                }
        )
        .onChange(of: touching) { _, isDown in
            if !isDown { finger = nil; settle() } else { raiseLens() }
        }
        .onChange(of: selection) { _, _ in
            if !touching { raiseLens(); settle() }
        }
        .onDisappear { release?.cancel(); release = nil; finger = nil; lift = 0 }
        .padding(3)
        .background {
            Capsule().fill(Color.primary.opacity(reduceTransparency ? 0.14 : scheme == .dark ? 0.105 : 0.069))
                .overlay {
                    Capsule().strokeBorder(
                        LinearGradient(colors: [.primary.opacity(contrast == .increased ? 0.36 : 0.105),
                                                .primary.opacity(0.018), .white.opacity(scheme == .dark ? 0.09 : 0.69)],
                                       startPoint: .top, endPoint: .bottom),
                        lineWidth: 1)
                }
        }
        .opacity(enabled ? 1 : 0.56)
        .accessibilityElement(children: .contain)
        .accessibilityLabel(Text(label))
        .accessibilityValue(Text(LocalizedStringKey(items[selectedIndex].title)))
        .accessibilityAdjustableAction { dir in
            switch dir {
            case .increment: choose(selectedIndex + 1)
            case .decrement: choose(selectedIndex - 1)
            default: break
            }
        }
    }

    private func raiseLens() {
        guard !reduceMotion else { return }
        release?.cancel()
        lift = 1
    }

    private func settle() {
        release?.cancel()
        guard lift != 0 else { return }
        release = Task { @MainActor in
            do { try await Task.sleep(for: .milliseconds(230)) } catch { return }
            guard !Task.isCancelled, !touching else { return }
            lift = 0
        }
    }

    private var menuPicker: some View {
        Picker("选择", selection: $selection) {
            ForEach(items) { item in
                if let symbol = item.symbol {
                    Label(LocalizedStringKey(item.title), systemImage: symbol).tag(item.value)
                } else {
                    Text(LocalizedStringKey(item.title)).tag(item.value)
                }
            }
        }
        .labelsHidden()
        .pickerStyle(.menu)
    }
}

/// Feedback for custom rows and small icon actions. Native glass and bordered
/// buttons keep their system press animation. Scale only the rendered label.
struct WorkspacePressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(enabled ? (configuration.isPressed ? 0.68 : 1) : 0.48)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.984 : 1)
            .animation(reduceMotion ? TokenfieldMotion.gentleFade : TokenfieldMotion.pressSpring,
                       value: configuration.isPressed)
    }
}

/// Keep a control's footprint constant when its title, icon or state changes.
struct ContinuumGlassButtonStyle: PrimitiveButtonStyle {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    var prominent: Bool = false

    @ViewBuilder
    func makeBody(configuration: Configuration) -> some View {
        let button = Button(configuration)
            .buttonBorderShape(.capsule)
            .font(.body.weight(.medium))
            .lineLimit(1)
            .controlSize(.large)
        if #available(macOS 26.0, iOS 26.0, *), !reduceTransparency, contrast != .increased {
            if prominent {
                button.buttonStyle(.glassProminent).tint(BrandPalette.accent)
            } else {
                button.buttonStyle(.glass)
            }
        } else if prominent {
            button.buttonStyle(.borderedProminent).tint(BrandPalette.accent)
        } else {
            button.buttonStyle(.bordered)
        }
    }
}

extension View {
    /// Animate a change of content, without moving its persistent controls.
    func switchingPane<Selection: Equatable>(_ selection: Selection) -> some View {
        modifier(PaneChange(selection: selection))
    }
}

private struct PaneChange<Selection: Equatable>: ViewModifier {
    let selection: Selection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .contentTransition(.opacity)
            .transition(TokenfieldMotion.contentSwap(reduceMotion: reduceMotion))
            .animation(TokenfieldMotion.page(reduceMotion: reduceMotion), value: selection)
    }
}

#if os(macOS)
/// Only the content changes identity. A rapid reversal never queues a
/// delayed destination or leaves a transparent page accepting clicks.
struct WorkspaceDestination<Value: Hashable, Content: View>: View {
    let selection: Value
    @ViewBuilder let content: (Value) -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(_ selection: Value, @ViewBuilder content: @escaping (Value) -> Content) {
        self.selection = selection
        self.content = content
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            content(selection)
                .id(selection)
                .transition(TokenfieldMotion.contentSwap(reduceMotion: reduceMotion))
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .animation(TokenfieldMotion.page(reduceMotion: reduceMotion), value: selection)
    }
}

/// A stable, non-scrolling control row so that content height, scroll bars
/// and changing trailing actions cannot re-center the main selector.
struct WorkspacePane<Header: View, Content: View>: View {
    var maxWidth: CGFloat = 1100
    @ViewBuilder var header: () -> Header
    @ViewBuilder var content: (CGFloat) -> Content

    var body: some View {
        GeometryReader { proxy in
            let margin: CGFloat = proxy.size.width < 650 ? 18 : 28
            let width = max(1, min(proxy.size.width, maxWidth) - 2 * margin)
            VStack(spacing: 0) {
                header()
                    .frame(width: width, height: 44, alignment: .leading)
                    .padding(.top, 8).padding(.bottom, 12)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .zIndex(1)
                ScrollView {
                    content(width)
                        .frame(width: width, alignment: .topLeading)
                        .padding(.top, 6).padding(.bottom, 38)
                        .frame(maxWidth: .infinity, alignment: .top)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
        }
    }
}
#endif

// MARK: - Precision Circular Ring Gauge & Live Pulse Motifs

struct ContinuumRingGauge: View {
    let progress: Double?
    let tint: Color
    var track: Color = Color.primary.opacity(0.10)
    var size: CGFloat = 52
    var lineWidth: CGFloat = 5
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var clampedProgress: Double {
        guard let progress, progress.isFinite else { return 0 }
        return min(max(progress, 0), 1)
    }

    var body: some View {
        ZStack {
            Circle()
                .stroke(track, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
            if progress != nil {
                Circle()
                    .trim(from: 0, to: clampedProgress)
                    .stroke(tint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(-90))
                    .animation(TokenfieldMotion.meter(reduceMotion: reduceMotion), value: clampedProgress)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

/// Asymmetric dual-window ring inspired by the official Codex desktop gauge:
/// shorter top arc (~104 deg, centered at 12 o'clock) for the 5h window,
/// longer bottom arc (~196 deg, centered at 6 o'clock) for the 7d window — deliberately not 5:5.
/// Both arcs fill left-to-right so remaining progress reads consistently across Codex and Antigravity.
struct SplitQuotaArcRing: View {
    let topProgress: Double?
    let bottomProgress: Double?
    let topTint: Color
    let bottomTint: Color
    var track: Color = Color.primary.opacity(0.11)
    var size: CGFloat = 46
    var lineWidth: CGFloat = 4.5
    let centerBrand: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var appeared = false

    // 104 deg top (5h) + 30 deg gap + 196 deg bottom (7d) + 30 deg gap = 360 deg.
    private static let topSpan: Double = 104.0 / 360.0
    private static let bottomSpan: Double = 196.0 / 360.0
    private static let topStartDegrees: Double = -142.0
    private static let bottomMirrorStartDegrees: Double = -8.0

    private func clamped(_ value: Double?) -> Double? {
        guard let value, value.isFinite else { return nil }
        return min(max(value, 0), 1)
    }

    var body: some View {
        let top = clamped(topProgress)
        let bottom = clamped(bottomProgress)
        let topDisplay = (appeared || reduceMotion) ? top : (top != nil ? 0 : nil)
        let bottomDisplay = (appeared || reduceMotion) ? bottom : (bottom != nil ? 0 : nil)

        return ZStack {
            // Top 5h track (left-to-right across 12 o'clock)
            Circle()
                .trim(from: 0, to: Self.topSpan)
                .stroke(track, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(Self.topStartDegrees))

            if let topDisplay, topDisplay > 0 {
                Circle()
                    .trim(from: 0, to: Self.topSpan * max(topDisplay, 0.02))
                    .stroke(topTint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(Self.topStartDegrees))
                    .animation(TokenfieldMotion.meter(reduceMotion: reduceMotion), value: topDisplay)
            }

            // Bottom 7d track (left-to-right across 6 o'clock via horizontal mirror)
            Circle()
                .trim(from: 0, to: Self.bottomSpan)
                .stroke(track, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                .rotationEffect(.degrees(Self.bottomMirrorStartDegrees))
                .scaleEffect(x: -1, y: 1)

            if let bottomDisplay, bottomDisplay > 0 {
                Circle()
                    .trim(from: 0, to: Self.bottomSpan * max(bottomDisplay, 0.02))
                    .stroke(bottomTint, style: StrokeStyle(lineWidth: lineWidth, lineCap: .round))
                    .rotationEffect(.degrees(Self.bottomMirrorStartDegrees))
                    .scaleEffect(x: -1, y: 1)
                    .animation(TokenfieldMotion.meter(reduceMotion: reduceMotion), value: bottomDisplay)
            }

            ToolMark(id: centerBrand, size: size * 0.48)
        }
        .frame(width: size, height: size)
        .onAppear {
            guard !appeared else { return }
            if reduceMotion {
                appeared = true
            } else {
                withAnimation(TokenfieldMotion.meterSpring.delay(0.06)) {
                    appeared = true
                }
            }
        }
        .accessibilityHidden(true)
    }
}

/// Zero-CPU WindowServer CoreAnimation pulse indicator on macOS.
/// Animates directly inside CoreAnimation/WindowServer (`CABasicAnimation` on standalone `CALayer`),
/// producing 0 SwiftUI `UpdateCycle` wakeups and 0 AppKit `NSDisplayCycleFlush` relayouts.
struct ContinuumPulseDot: View {
    let color: Color
    let active: Bool
    var dotSize: CGFloat = 7
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        #if os(macOS)
        CALayerPulseDotRepresentable(
            color: NSColor(color),
            active: active && !reduceMotion,
            dotSize: dotSize
        )
        .frame(width: dotSize * 2.2, height: dotSize * 2.2)
        .accessibilityHidden(true)
        #else
        ZStack {
            if active {
                Circle()
                    .fill(color.opacity(0.22))
                    .frame(width: dotSize * 2.0, height: dotSize * 2.0)
            }
            Circle()
                .fill(color)
                .frame(width: dotSize, height: dotSize)
        }
        .frame(width: dotSize * 2.2, height: dotSize * 2.2)
        .accessibilityHidden(true)
        #endif
    }
}

/// Meaningful live execution stage pipeline replacing decorative bouncing bars.
/// Shows real workflow phase (`分析 › 读写 › 执行 › 审批/输出`), step count, and zero-CPU native elapsed timer.
struct LiveExecutionStageStrip: View {
    enum Stage: Int, CaseIterable {
        case analyze = 0
        case edit = 1
        case execute = 2
        case review = 3

        var title: String {
            switch self {
            case .analyze: return "分析"
            case .edit: return "读写"
            case .execute: return "执行"
            case .review: return "输出"
            }
        }

        var symbol: String {
            switch self {
            case .analyze: return "sparkles"
            case .edit: return "doc.text"
            case .execute: return "terminal"
            case .review: return "checkmark.circle"
            }
        }
    }

    let currentStage: Stage
    let needsAttention: Bool
    var stepCount: Int = 0
    var startedAt: Date? = nil
    var workspace: String? = nil
    var compact: Bool = false

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let tone: Color = needsAttention ? BrandPalette.warning : BrandPalette.accent

        HStack(spacing: compact ? 6 : 7) {
            if compact {
                let label = (currentStage == .review && needsAttention) ? "待审批" : currentStage.title
                let icon = (currentStage == .review && needsAttention) ? "exclamationmark.triangle.fill" : currentStage.symbol
                HStack(spacing: 4) {
                    Image(systemName: icon)
                        .font(.system(size: 10, weight: .semibold))
                    Text(LocalizedStringKey(label))
                        .font(.caption.weight(.semibold))
                        .fixedSize(horizontal: true, vertical: false)
                }
                .foregroundStyle(needsAttention ? Color.white : tone)
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(
                    needsAttention ? BrandPalette.warning : tone.opacity(scheme == .dark ? 0.20 : 0.13),
                    in: Capsule(style: .continuous)
                )
            } else {
                HStack(spacing: 4) {
                    ForEach(Stage.allCases, id: \.rawValue) { stage in
                        let isCurrent = stage == currentStage
                        let isPassed = stage.rawValue < currentStage.rawValue
                        let label = (stage == .review && needsAttention) ? "待审批" : stage.title
                        let icon = (stage == .review && needsAttention) ? "exclamationmark.triangle.fill" : stage.symbol

                        if stage.rawValue > 0 {
                            Image(systemName: "chevron.right")
                                .font(.system(size: 8, weight: .semibold))
                                .foregroundStyle(.quaternary)
                        }

                        HStack(spacing: 3.5) {
                            Image(systemName: icon)
                                .font(.system(size: 10, weight: .semibold))
                            Text(LocalizedStringKey(label))
                                .font(.caption2.weight(isCurrent ? .semibold : .medium))
                                .fixedSize(horizontal: true, vertical: false)
                        }
                        .foregroundStyle(isCurrent ? (needsAttention ? Color.white : tone) : (isPassed ? Color.secondary : Color.secondary.opacity(0.52)))
                        .padding(.horizontal, isCurrent ? 7.5 : 3.5)
                        .padding(.vertical, isCurrent ? 3 : 2)
                        .background {
                            if isCurrent {
                                Capsule(style: .continuous)
                                    .fill(needsAttention ? BrandPalette.warning : tone.opacity(scheme == .dark ? 0.20 : 0.13))
                            }
                        }
                    }
                }
                .padding(.horizontal, 6)
                .padding(.vertical, 3)
                .background(Color.primary.opacity(scheme == .dark ? 0.06 : 0.04), in: Capsule(style: .continuous))
                .fixedSize(horizontal: true, vertical: false)
            }

            if stepCount > 0 {
                Text("\(stepCount) 步")
                    .font(.caption2.weight(.semibold).monospacedDigit())
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3.5)
                    .background(Color.primary.opacity(0.055), in: Capsule(style: .continuous))
            }

            if let startedAt = validLiveTimerStartDate(startedAt) {
                HStack(spacing: 3.5) {
                    Image(systemName: "clock")
                        .font(.system(size: 9.5, weight: .semibold))
                    Text(startedAt, style: .timer)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .font(.caption2.weight(.semibold).monospacedDigit())
                .foregroundStyle(.secondary)
                .padding(.horizontal, 7)
                .padding(.vertical, 3.5)
                .background(Color.primary.opacity(0.055), in: Capsule(style: .continuous))
                .fixedSize(horizontal: true, vertical: false)
            }

            if !compact, let workspace, !workspace.isEmpty {
                let cleanWorkspace: String = {
                    let trimmed = workspace.trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimmed.contains("/") {
                        let base = URL(fileURLWithPath: trimmed).lastPathComponent
                        return base.isEmpty ? trimmed : base
                    }
                    return trimmed
                }()
                Text(cleanWorkspace)
                    .font(.caption2.weight(.medium))
                    .foregroundStyle(.secondary)
                    .lineLimit(1)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 3.5)
                    .background(Color.primary.opacity(0.055), in: Capsule(style: .continuous))
            }
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

/// Compact meaningful live stage pill for agent cards & sidebar dock (zero decorative bouncing bars).
struct LiveStageCompactBadge: View {
    let label: String
    let symbol: String
    let tone: Color
    var startedAt: Date? = nil
    var stepCount: Int = 0

    var body: some View {
        HStack(spacing: 4) {
            Image(systemName: symbol)
                .font(.system(size: 9.5, weight: .semibold))
            Text(LocalizedStringKey(label))
                .font(.caption2.weight(.semibold))
                .lineLimit(1)
            if stepCount > 0 {
                Text("· \(stepCount) 步")
                    .font(.caption2.monospacedDigit())
                    .opacity(0.85)
            } else if let startedAt = validLiveTimerStartDate(startedAt) {
                Text("·")
                    .font(.caption2)
                    .opacity(0.7)
                Text(startedAt, style: .timer)
                    .font(.caption2.monospacedDigit())
                    .opacity(0.9)
            }
        }
        .foregroundStyle(tone)
        .padding(.horizontal, 7.5)
        .padding(.vertical, 3)
        .background(tone.opacity(0.12), in: Capsule(style: .continuous))
    }
}

/// Guards live `.timer` displays against sentinel dates such as Go's `0001-01-01T00:00:00Z` or Unix epoch `0`.
func validLiveTimerStartDate(_ date: Date?, now: Date = Date()) -> Date? {
    guard let date else { return nil }
    let ts = date.timeIntervalSince1970
    guard ts.isFinite, ts >= 946_684_800 else { return nil } // >= 2000-01-01
    let elapsed = now.timeIntervalSince(date)
    guard elapsed >= -60, elapsed <= 7 * 86_400 else { return nil }
    return date
}

/// Zero-CPU WindowServer CoreAnimation 3-bar equalizer wave on macOS (retained only for legacy references).
/// Animates `transform.scale.y` purely on WindowServer GPU with 0% main-thread CPU overhead.
struct ContinuumWaveBars: View {
    let color: Color
    let active: Bool
    var barHeight: CGFloat = 12
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        #if os(macOS)
        CALayerWaveBarsRepresentable(
            color: NSColor(color.opacity(active ? 0.94 : 0.42)),
            active: active && !reduceMotion,
            barHeight: barHeight
        )
        .frame(width: 12, height: barHeight)
        .accessibilityHidden(true)
        #else
        Image(systemName: "waveform")
            .font(.system(size: barHeight, weight: .semibold))
            .foregroundStyle(color.opacity(active ? 0.94 : 0.42))
            .frame(height: barHeight)
            .accessibilityHidden(true)
        #endif
    }
}

#if os(macOS)
private struct CALayerPulseDotRepresentable: NSViewRepresentable {
    let color: NSColor
    let active: Bool
    let dotSize: CGFloat

    func makeNSView(context: Context) -> PulseDotHostView {
        let view = PulseDotHostView()
        view.configure(color: color, active: active, dotSize: dotSize)
        return view
    }

    func updateNSView(_ nsView: PulseDotHostView, context: Context) {
        nsView.configure(color: color, active: active, dotSize: dotSize)
    }

    final class PulseDotHostView: NSView {
        private let haloLayer = CALayer()
        private let coreLayer = CALayer()
        private var currentActive: Bool?
        private var currentDotSize: CGFloat = 0
        private var currentCGColor: CGColor?

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            layer?.masksToBounds = false
            layer?.addSublayer(haloLayer)
            layer?.addSublayer(coreLayer)
        }

        required init?(coder: NSCoder) { nil }

        override var intrinsicContentSize: NSSize {
            let side = currentDotSize * 2.2
            return NSSize(width: side, height: side)
        }

        override func layout() {
            super.layout()
            layoutCircles()
        }

        override func viewDidChangeEffectiveAppearance() {
            super.viewDidChangeEffectiveAppearance()
            if let cg = currentCGColor {
                coreLayer.backgroundColor = cg
                haloLayer.backgroundColor = cg
            }
        }

        private func layoutCircles() {
            let center = CGPoint(x: bounds.midX, y: bounds.midY)
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            let d = max(4, currentDotSize)
            coreLayer.bounds = CGRect(x: 0, y: 0, width: d, height: d)
            coreLayer.position = center
            coreLayer.cornerRadius = d / 2

            haloLayer.bounds = CGRect(x: 0, y: 0, width: d, height: d)
            haloLayer.position = center
            haloLayer.cornerRadius = d / 2
            CATransaction.commit()
        }

        func configure(color: NSColor, active: Bool, dotSize: CGFloat) {
            let cg = color.cgColor
            let needsLayout = abs(dotSize - currentDotSize) > 0.1
            currentDotSize = dotSize
            currentCGColor = cg

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            coreLayer.backgroundColor = cg
            haloLayer.backgroundColor = cg
            haloLayer.isHidden = !active
            CATransaction.commit()

            if needsLayout {
                layoutCircles()
                invalidateIntrinsicContentSize()
            }

            guard currentActive != active else { return }
            currentActive = active
            haloLayer.removeAnimation(forKey: "tokenfield.pulse")
            if active {
                let scale = CABasicAnimation(keyPath: "transform.scale")
                scale.fromValue = 1.0
                scale.toValue = 2.15

                let fade = CABasicAnimation(keyPath: "opacity")
                fade.fromValue = 0.42
                fade.toValue = 0.0

                let group = CAAnimationGroup()
                group.animations = [scale, fade]
                group.duration = 1.65
                group.repeatCount = .infinity
                group.timingFunction = CAMediaTimingFunction(name: .easeOut)
                group.isRemovedOnCompletion = false
                haloLayer.add(group, forKey: "tokenfield.pulse")
            } else {
                haloLayer.opacity = 0
            }
        }
    }
}

private struct CALayerWaveBarsRepresentable: NSViewRepresentable {
    let color: NSColor
    let active: Bool
    let barHeight: CGFloat

    func makeNSView(context: Context) -> WaveBarsHostView {
        let view = WaveBarsHostView()
        view.configure(color: color, active: active, barHeight: barHeight)
        return view
    }

    func updateNSView(_ nsView: WaveBarsHostView, context: Context) {
        nsView.configure(color: color, active: active, barHeight: barHeight)
    }

    final class WaveBarsHostView: NSView {
        private let bars: [CALayer] = [CALayer(), CALayer(), CALayer()]
        private var currentActive: Bool?
        private var currentBarHeight: CGFloat = 0

        override init(frame frameRect: NSRect) {
            super.init(frame: frameRect)
            wantsLayer = true
            layer?.masksToBounds = false
            for bar in bars {
                bar.anchorPoint = CGPoint(x: 0.5, y: 0.0)
                layer?.addSublayer(bar)
            }
        }

        required init?(coder: NSCoder) { nil }

        override func layout() {
            super.layout()
            layoutBars()
        }

        private func layoutBars() {
            let h = max(8, currentBarHeight)
            let barW: CGFloat = 2.2
            let gap: CGFloat = 2.2
            let totalW = barW * 3 + gap * 2
            let startX = (bounds.width - totalW) / 2
            let baseY = (bounds.height - h) / 2
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for (idx, bar) in bars.enumerated() {
                bar.bounds = CGRect(x: 0, y: 0, width: barW, height: h)
                bar.position = CGPoint(x: startX + CGFloat(idx) * (barW + gap) + barW / 2, y: baseY)
                bar.cornerRadius = barW / 2
            }
            CATransaction.commit()
        }

        func configure(color: NSColor, active: Bool, barHeight: CGFloat) {
            let cg = color.cgColor
            let needsLayout = abs(barHeight - currentBarHeight) > 0.1
            currentBarHeight = barHeight

            CATransaction.begin()
            CATransaction.setDisableActions(true)
            for bar in bars {
                bar.backgroundColor = cg
            }
            CATransaction.commit()

            if needsLayout {
                layoutBars()
            }

            guard currentActive != active else { return }
            currentActive = active

            let restScales: [CGFloat] = [0.42, 0.72, 0.52]
            let phases: [Double] = [0.0, 0.22, 0.44]
            for (idx, bar) in bars.enumerated() {
                bar.removeAnimation(forKey: "tokenfield.wave")
                if active {
                    let anim = CABasicAnimation(keyPath: "transform.scale.y")
                    anim.fromValue = 0.28
                    anim.toValue = idx == 1 ? 1.0 : 0.84
                    anim.duration = 0.58 + Double(idx) * 0.08
                    anim.autoreverses = true
                    anim.repeatCount = .infinity
                    anim.timeOffset = phases[idx]
                    anim.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                    anim.isRemovedOnCompletion = false
                    bar.add(anim, forKey: "tokenfield.wave")
                } else {
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    bar.transform = CATransform3DMakeScale(1, restScales[idx], 1)
                    CATransaction.commit()
                }
            }
        }
    }
}
#endif

struct CohesiveInteractiveSurface: ViewModifier {
    var cornerRadius: CGFloat = 16
    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func body(content: Content) -> some View {
        content
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(
                        LinearGradient(
                            colors: [
                                Color.white.opacity(isHovered ? 0.45 : 0),
                                BrandPalette.accent.opacity(isHovered ? 0.24 : 0)
                            ],
                            startPoint: .topLeading,
                            endPoint: .bottomTrailing
                        ),
                        lineWidth: 1
                    )
                    .allowsHitTesting(false)
            }
            .offset(y: isHovered && !reduceMotion ? -1.5 : 0)
            .scaleEffect(isHovered && !reduceMotion ? 1.008 : 1)
            .animation(TokenfieldMotion.interactive(reduceMotion: reduceMotion), value: isHovered)
            #if os(macOS)
            .onHover { isHovered = $0 }
            #endif
    }
}

extension View {
    func cohesiveInteractive(cornerRadius: CGFloat = 14) -> some View {
        modifier(CohesiveInteractiveSurface(cornerRadius: cornerRadius))
    }
}
