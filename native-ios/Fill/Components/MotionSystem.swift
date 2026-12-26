import SwiftUI
#if os(macOS)
import AppKit
import QuartzCore
#endif

/// Spring curves for controls and transitions. Layout changes never animate live data by default.
enum FillMotion {
    static let cloud = Animation.spring(duration: 0.54, bounce: 0.12)
    static let pageSpring = Animation.spring(duration: 0.36, bounce: 0.08)
    static let selectionSpring = Animation.spring(duration: 0.30, bounce: 0.06)
    static let islandSpring = Animation.spring(response: 0.38, dampingFraction: 0.74)
    static let interactiveSpring = Animation.spring(duration: 0.26, bounce: 0.13)
    static let pressSpring = Animation.spring(duration: 0.23, bounce: 0.22)
    static let meterSpring = Animation.spring(response: 0.68, dampingFraction: 0.82)
    static let panelSpring = Animation.spring(response: 0.34, dampingFraction: 0.78)
    static let snappySpring = Animation.spring(response: 0.26, dampingFraction: 0.74)
    static let gentleFade = Animation.easeOut(duration: 0.16)
    static let greetingTrace = Animation.timingCurve(0.22, 1.0, 0.36, 1.0, duration: 0.78)
    static let greetingFill = Animation.easeOut(duration: 0.48)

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

// MARK: - Mac workspace

#if os(macOS)
enum WorkspaceMetrics {
    static let controlHeight: CGFloat = 40
    static let selectorWidth: CGFloat = 272
    static let inset: CGFloat = FillDesignTokens.space5
    static let radius: CGFloat = FillDesignTokens.radiusLG
    static let rowGap: CGFloat = FillDesignTokens.space5

    /// DESIGN.md strict IBM Carbon horizontal safe margin (24pt on Medium/Expanded, 32pt on ultra-wide).
    static func margin(_ available: CGFloat) -> CGFloat {
        available >= 1280 ? FillDesignTokens.space7 : FillDesignTokens.space6
    }

    static func width(_ available: CGFloat) -> CGFloat {
        max(1, available - 2 * margin(available))
    }

    static func gutter(_ width: CGFloat) -> CGFloat {
        FillDesignTokens.space5
    }
}

/// 12-column responsive Bento grid matching Yado's full-viewport density.
struct BentoGrid {
    let width: CGFloat
    var gutter: CGFloat { WorkspaceMetrics.gutter(width) }
    var col: CGFloat { max(1, (width - 11 * gutter) / 12) }

    func span(_ n: Int) -> CGFloat {
        guard n > 0 else { return 0 }
        return CGFloat(n) * col + CGFloat(n - 1) * gutter
    }

    static func clamp(_ value: CGFloat, min minVal: CGFloat, max maxVal: CGFloat) -> CGFloat {
        Swift.min(maxVal, Swift.max(minVal, value))
    }
}

/// DESIGN.md unified instrument metrics (strict Carbon 16pt split gap & 16/12pt radius scale).
enum InstrumentMetrics {
    static let splitGap: CGFloat = FillDesignTokens.space5
    static let stageRadius: CGFloat = FillDesignTokens.radiusLG
    static let insetRadius: CGFloat = FillDesignTokens.radiusMD
    static let sheetMaxWidth: CGFloat = 768

    static func splitWidths(total: CGFloat, inspectorFraction: CGFloat = 0.38, minInspector: CGFloat = 296, maxInspector: CGFloat = 448) -> (stage: CGFloat, inspector: CGFloat) {
        let usable = max(1, total - splitGap)
        let idealInspector = usable * inspectorFraction
        let clampedInspector = BentoGrid.clamp(idealInspector, min: min(minInspector, usable * 0.44), max: min(maxInspector, usable * 0.44))
        let stage = max(1, usable - clampedInspector)
        return (stage, clampedInspector)
    }
}

/// Recessed flat stone surface (--surface-muted: #F3F0E8 light / #232320 dark) with crisp 1px hairline.
struct InspectorSurface: View {
    var radius: CGFloat = InstrumentMetrics.stageRadius
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var opaque

    var body: some View {
        let dark = scheme == .dark
        let strong = contrast == .increased || opaque
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let fill: Color = strong ? Color.nativeCardBackground.opacity(0.85) : BrandPalette.brandTileFill
        let border: Color = {
            if strong { return Color.primary.opacity(0.28) }
            return dark ? Color.white.opacity(0.10) : Color.black.opacity(0.085)
        }()
        shape.fill(fill)
            .overlay {
                shape.strokeBorder(border, lineWidth: strong ? 1.2 : 1.0)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// Crisp white inset card placed inside an `InspectorSurface`.
struct InspectorInsetCard<Content: View>: View {
    var padding: CGFloat = 14
    @ViewBuilder var content: () -> Content

    var body: some View {
        content()
            .padding(padding)
            .frame(maxWidth: .infinity, alignment: .topLeading)
            .background { ReadingSurface(radius: InstrumentMetrics.insetRadius, emphasized: false) }
    }
}

/// Distributes available vertical space evenly across rows when there are few items,
/// preventing dead bottom voids inside Bento cards.
struct FlexRowsLayout: Layout {
    var minRow: CGFloat = 40
    var maxRow: CGFloat = 64
    var spacing: CGFloat = 0

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let count = subviews.count
        guard count > 0 else { return CGSize(width: proposal.width ?? 0, height: 0) }
        let totalSpacing = spacing * CGFloat(max(0, count - 1))
        let minTotal = CGFloat(count) * minRow + totalSpacing
        let maxTotal = CGFloat(count) * maxRow + totalSpacing
        let width = proposal.width ?? 0
        guard let proposedHeight = proposal.height, proposedHeight.isFinite else {
            return CGSize(width: width, height: minTotal)
        }
        let height = max(minTotal, min(proposedHeight, maxTotal))
        return CGSize(width: width, height: height)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let count = subviews.count
        guard count > 0 else { return }
        let totalSpacing = spacing * CGFloat(max(0, count - 1))
        let usable = max(0, bounds.height - totalSpacing)
        let rowHeight = min(maxRow, max(minRow, usable / CGFloat(count)))
        for (index, subview) in subviews.enumerated() {
            let y = bounds.minY + CGFloat(index) * (rowHeight + spacing)
            subview.place(
                at: CGPoint(x: bounds.minX, y: y),
                proposal: ProposedViewSize(width: bounds.width, height: rowHeight)
            )
        }
    }
}

/// Fits rows evenly with zero scroll when all items fit within available height;
/// switches to a local `.basedOnSize` ScrollView only when items genuinely overflow.
struct AdaptiveListBox<Content: View>: View {
    var minRow: CGFloat = 40
    var maxRow: CGFloat = 64
    var spacing: CGFloat = 0
    @ViewBuilder var content: () -> Content

    var body: some View {
        ViewThatFits(in: .vertical) {
            FlexRowsLayout(minRow: minRow, maxRow: maxRow, spacing: spacing) {
                content()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)

            ScrollView {
                LazyVStack(alignment: .leading, spacing: spacing) {
                    content()
                }
                .frame(maxWidth: .infinity, alignment: .topLeading)
            }
            .scrollBounceBehavior(.basedOnSize)
            .scrollIndicators(.hidden)
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        }
    }
}

struct ContinuumPageShell<Trailing: View, Content: View>: View {
    let title: String
    var subtitle: String? = nil
    @ViewBuilder var trailing: () -> Trailing
    @ViewBuilder var content: (CGFloat) -> Content

    var body: some View {
        WorkspacePane {
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 12) {
                    heading
                    Spacer(minLength: 0)
                    actions.fixedSize(horizontal: true, vertical: false)
                }
                VStack(alignment: .leading, spacing: 8) {
                    heading
                    actions
                }
            }
        } content: { width in
            VStack(alignment: .leading, spacing: WorkspaceMetrics.rowGap) {
                if let subtitle {
                    Text(AppLocalization.localize(subtitle))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
                content(width)
            }
        }
    }

    private var heading: some View {
        Text(LocalizedStringKey(title))
            .font(.title2.weight(.semibold))
            .foregroundStyle(BrandPalette.ink)
            .fixedSize()
    }

    private var actions: some View {
        HStack(spacing: 8) { trailing() }
    }
}
#endif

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

/// Keep the reading surface still. Only navigation and controls sample the material below them.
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
                BrandPalette.paper
            }
            #else
            Color.nativePageBackground
            #endif
        }
        .ignoresSafeArea()
    }
}

// MARK: - Reading surfaces

/// One outline per group. Apply the shadow to the backing only, never to the labels or charts.
struct ReadingSurface: View {
    var radius: CGFloat
    var emphasized = false
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        let dark = scheme == .dark
        let strong = contrast == .increased || opaque
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        #if os(macOS)
        let fill: Color = strong ? Color.nativeCardBackground : BrandPalette.sheet
        let border: Color = {
            if strong { return Color.primary.opacity(0.32) }
            if dark { return Color.white.opacity(emphasized ? 0.11 : 0.09) }
            return Color.black.opacity(emphasized ? 0.095 : 0.08)
        }()
        shape.fill(fill)
            .overlay {
                shape.strokeBorder(border, lineWidth: strong ? 1.2 : 1.0)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        #else
        shape.fill(strong ? Color.nativeCardBackground : BrandPalette.sheet)
            .shadow(color: .black.opacity(strong ? 0 : dark ? 0.12 : 0.035),
                    radius: emphasized ? 9 : 4, y: emphasized ? 4 : 1.5)
            .overlay {
                if emphasized && !strong {
                    shape.fill(LinearGradient(colors: [BrandPalette.mist.opacity(0.02), BrandPalette.mist.opacity(dark ? 0.30 : 0.22)],
                                              startPoint: .leading, endPoint: .trailing))
                }
                shape.strokeBorder(BrandPalette.ink.opacity(strong ? 0.39 : dark ? 0.105 : 0.075),
                                   lineWidth: strong ? 1.2 : 0.75)
            }
            .allowsHitTesting(false)
            .accessibilityHidden(true)
        #endif
    }
}


struct ContinuumCard<Content: View>: View {
    var padding: CGFloat = 20
    var cornerRadius: CGFloat = 22
    var interactive: Bool = false
    var emphasized = false
    @ViewBuilder var content: Content

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var isHovered = false

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
        VStack(alignment: .leading, spacing: 16) {
            content
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(padding)
        .background { ReadingSurface(radius: cornerRadius, emphasized: emphasized) }
        .overlay {
            if interactive {
                shape
                    .strokeBorder(
                        Color.primary.opacity(isHovered ? 0.16 : 0),
                        lineWidth: 1.0
                    )
                    .allowsHitTesting(false)
            }
        }

        .animation(FillMotion.interactive(reduceMotion: reduceMotion), value: isHovered)
        #if os(macOS)
        .onHover { hovering in
            if interactive { isHovered = hovering }
        }
        #endif
    }
}

// MARK: - Native glass controls

/// Keep the native picker on iPhone and as the compact menu fallback on Mac.
struct CohesiveSegmentedBar<Option: Hashable>: View {
    struct Item: Identifiable {
        let value: Option
        let title: String
        let symbol: String?
        var id: Option { value }

        init(_ value: Option, title: String, symbol: String? = nil) {
            self.init(value, title, symbol: symbol)
        }

        init(_ value: Option, _ title: String, symbol: String? = nil) {
            self.value = value
            self.title = title
            self.symbol = symbol
        }
    }

    let items: [Item]
    @Binding var selection: Option
    var expandsHorizontally = false
    var label: LocalizedStringKey = "选择"
    var compact = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.dynamicTypeSize) private var typeSize

    private var choice: Binding<Option> {
        Binding(get: { selection }, set: { value in
            guard selection != value else { return }
            withAnimation(FillMotion.selection(reduceMotion: reduceMotion)) {
                selection = value
            }
        })
    }

    var body: some View {
        if (2...5).contains(items.count), !typeSize.isAccessibilitySize {
            if expandsHorizontally {
                segments
            } else {
                ViewThatFits(in: .horizontal) {
                    segments.fixedSize(horizontal: true, vertical: false)
                    menu
                }
            }
        } else {
            menu
        }
    }

    private var choices: some View {
        Picker(selection: choice) {
            ForEach(items) { item in
                if let icon = item.symbol {
                    Label(LocalizedStringKey(item.title), systemImage: icon).tag(item.value)
                } else {
                    Text(LocalizedStringKey(item.title)).tag(item.value)
                }
            }
        } label: {
            Text(label)
        }
        .labelsHidden()
        .accessibilityLabel(label)
    }

    private var segments: some View {
        #if os(macOS)
        // Pass raw selection binding directly so GlassSelectionRail drives the exact same
        // bouncy Liquid Glass slide & drag-lift spring as the top navigation rail.
        GlassSelectionRail(items: items, selection: $selection, compact: compact,
                           title: { Text(LocalizedStringKey($0.title)) }) { item in
            HStack(spacing: 6) {
                if let symbol = item.symbol {
                    Image(systemName: symbol).font(.callout).accessibilityHidden(true)
                }
                Text(LocalizedStringKey(item.title))
            }
        }
        .accessibilityLabel(label)
        #else
        choices.pickerStyle(.segmented)
            .controlSize(compact ? .regular : .large)
            .frame(maxWidth: expandsHorizontally ? .infinity : nil)
            .fixedSize(horizontal: false, vertical: true)
        #endif
    }

    private var menu: some View {
        choices.pickerStyle(.menu)
    }
}

struct WorkspacePressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .opacity(enabled ? (configuration.isPressed ? 0.68 : 1) : 0.48)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.984 : 1)
            .animation(reduceMotion ? FillMotion.gentleFade : FillMotion.pressSpring,
                       value: configuration.isPressed)
    }
}

/// Keep a control's footprint constant when its title, icon or state changes.
struct ContinuumGlassButtonStyle: PrimitiveButtonStyle {
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme
    var prominent: Bool = false
    var size: ControlSize? = .large
    @Environment(\.controlSize) private var inheritedSize

    @ViewBuilder
    func makeBody(configuration: Configuration) -> some View {
        #if os(macOS)
        let resolvedSize = size ?? inheritedSize
        let isSmall = resolvedSize == .small || resolvedSize == .mini
        let hPad: CGFloat = isSmall ? FillDesignTokens.space4 : FillDesignTokens.space5
        let height: CGFloat = isSmall ? 28 : 32
        let font: Font = isSmall ? .callout.weight(prominent ? .semibold : .medium)
                                 : .subheadline.weight(prominent ? .semibold : .medium)
        let isDestructive = configuration.role == .destructive
        let fg: Color = {
            if isDestructive { return prominent ? Color.white : BrandPalette.critical }
            if prominent { return BrandPalette.pillActiveInk }
            return BrandPalette.ink
        }()
        let bg: Color = {
            if isDestructive {
                return prominent ? BrandPalette.critical : BrandPalette.critical.opacity(scheme == .dark ? 0.16 : 0.10)
            }
            if prominent { return BrandPalette.pillActiveFill }
            return BrandPalette.sheet
        }()
        let border: Color = {
            if isDestructive { return prominent ? .clear : BrandPalette.critical.opacity(0.32) }
            if prominent { return .clear }
            if contrast == .increased { return Color.primary.opacity(0.34) }
            return scheme == .dark ? Color.white.opacity(0.16) : Color.black.opacity(0.14)
        }()

        Button(action: configuration.trigger) {
            configuration.label
                .font(font)
                .lineLimit(1)
                .foregroundStyle(fg)
                .padding(.horizontal, hPad)
                .frame(minHeight: height)
                .background(bg, in: Capsule(style: .continuous))
                .overlay {
                    if border != .clear {
                        Capsule(style: .continuous)
                            .strokeBorder(border, lineWidth: contrast == .increased ? 1.2 : 0.85)
                    }
                }
                .contentShape(Capsule(style: .continuous))
        }
        .buttonStyle(WorkspacePressStyle())
        #else
        let button = Button(configuration)
            .buttonBorderShape(.capsule)
            .font(.body.weight(.medium))
            .lineLimit(1)
            .controlSize(size ?? inheritedSize)
        if #available(iOS 26, *), !reduceTransparency, contrast != .increased {
            if prominent { button.buttonStyle(.glassProminent).tint(BrandPalette.control) }
            else { button.buttonStyle(.glass).tint(nil as Color?) }
        } else if prominent {
            button.buttonStyle(.borderedProminent).tint(BrandPalette.control)
        } else {
            button.buttonStyle(.bordered).tint(nil as Color?)
        }
        #endif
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
            .transition(FillMotion.contentSwap(reduceMotion: reduceMotion))
            .animation(FillMotion.page(reduceMotion: reduceMotion), value: selection)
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
                .transition(FillMotion.contentSwap(reduceMotion: reduceMotion))
        }
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .animation(FillMotion.page(reduceMotion: reduceMotion), value: selection)
    }
}

/// A stable, non-scrolling control row so that content height, scroll bars
/// and changing trailing actions cannot re-center the main selector.
struct WorkspacePane<Header: View, Content: View>: View {
    @ViewBuilder var header: () -> Header
    @ViewBuilder var content: (CGFloat) -> Content

    var body: some View {
        GeometryReader { proxy in
            let width = WorkspaceMetrics.width(proxy.size.width)
            VStack(spacing: 0) {
                header()
                    .frame(width: width, alignment: .leading)
                    .frame(minHeight: WorkspaceMetrics.controlHeight, alignment: .leading)
                    .padding(.top, 18).padding(.bottom, 12)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .zIndex(1)
                ScrollView {
                    content(width)
                        .frame(width: width, alignment: .topLeading)
                        .padding(.top, 8).padding(.bottom, 44)
                        .frame(maxWidth: .infinity, alignment: .top)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
        }
        .background(Color.clear)
    }
}
/// Single-screen, non-scrolling workspace container aligned to Apple HIG Deference & Carbon spacing.
struct FixedWorkspacePane<Header: View, Content: View>: View {
    var headerHeight: CGFloat = WorkspaceMetrics.controlHeight
    @ViewBuilder var header: () -> Header
    @ViewBuilder var content: (CGFloat, CGFloat) -> Content

    var body: some View {
        GeometryReader { proxy in
            let margin = WorkspaceMetrics.margin(proxy.size.width)
            let width = WorkspaceMetrics.width(proxy.size.width)
            let topPad: CGFloat = 6
            let headerGap: CGFloat = 12
            let bodyHeight = max(200, proxy.size.height - topPad - headerHeight - headerGap - margin)
            VStack(spacing: 0) {
                header()
                    .frame(width: width, height: headerHeight, alignment: .leading)
                    .padding(.top, topPad)
                    .padding(.bottom, headerGap)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .zIndex(1)
                content(width, bodyHeight)
                    .frame(width: width, height: bodyHeight, alignment: .topLeading)
                    .padding(.bottom, margin)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
            }
            .frame(width: proxy.size.width, height: proxy.size.height, alignment: .top)
        }
        .background(Color.clear)
    }
}

/// Compact 34pt inline action bar without repeating the active top-bar tab name.
struct WorkspaceActionStrip<Leading: View, Trailing: View>: View {
    @ViewBuilder var leading: () -> Leading
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            leading()
                .frame(minWidth: 0, alignment: .leading)
            Spacer(minLength: 8)
            HStack(spacing: 8) { trailing() }
                .fixedSize(horizontal: true, vertical: false)
        }
        .frame(maxWidth: .infinity, minHeight: 34, maxHeight: 34, alignment: .leading)
    }
}
#endif

// MARK: - Monochrome Capsule Quota Meter & Precision Circular Ring Gauge

/// Quiet monochrome capsule rail for remaining quota percentages.
/// Abundant (>=40%) uses calm ink; tight (15-40%) ochre; critical (<15%) cinnabar; nil uses dashed standby border.
struct CapsuleQuotaMeter: View {
    let remaining: Double?
    var height: CGFloat = 6
    var warningThreshold: Double = 20

    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var clamped: Double? {
        guard let remaining, remaining.isFinite else { return nil }
        return min(max(remaining, 0), 100)
    }

    var body: some View {
        let highContrast = contrast == .increased
        let fill = BrandPalette.quotaColor(for: clamped)

        GeometryReader { proxy in
            let fraction = CGFloat((clamped ?? 0) / 100.0)
            let rawWidth = proxy.size.width * fraction
            let fillWidth = clamped == nil ? 0 : (fraction > 0 ? min(proxy.size.width, max(height, rawWidth)) : 0)
            ZStack(alignment: .leading) {
                if clamped == nil {
                    Capsule(style: .continuous)
                        .strokeBorder(
                            Color.secondary.opacity(highContrast ? 0.45 : 0.28),
                            style: StrokeStyle(lineWidth: 1, dash: [3, 3])
                        )
                } else {
                    Capsule(style: .continuous)
                        .fill(BrandPalette.meterTrack(increasedContrast: highContrast))
                }
                if clamped != nil && fillWidth > 0 {
                    Capsule(style: .continuous)
                        .fill(fill)
                        .frame(width: fillWidth)
                }
            }
            .animation(FillMotion.meter(reduceMotion: reduceMotion), value: clamped)
        }
        .frame(height: height)
        .accessibilityHidden(true)
    }
}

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
                    .animation(FillMotion.meter(reduceMotion: reduceMotion), value: clampedProgress)
            }
        }
        .frame(width: size, height: size)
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
        let tone: Color = needsAttention ? BrandPalette.warning : BrandPalette.ink

        HStack(spacing: compact ? 8 : 9) {
            if compact {
                let label = (currentStage == .review && needsAttention) ? "待审批" : currentStage.title
                let icon = (currentStage == .review && needsAttention) ? "exclamationmark.triangle.fill" : currentStage.symbol
                HStack(spacing: 4) {
                    Image(systemName: icon)
                        .font(.system(size: 10, weight: .semibold))
                    Text(LocalizedStringKey(label))
                        .font(.caption.weight(.medium))
                        .fixedSize(horizontal: true, vertical: false)
                }
                .foregroundStyle(needsAttention ? BrandPalette.warning : .secondary)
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
                        .foregroundStyle(isCurrent ? tone : (isPassed ? Color.secondary : Color.secondary.opacity(0.52)))
                        .padding(.horizontal, isCurrent ? 7.5 : 3.5)
                        .padding(.vertical, isCurrent ? 3 : 2)
                        .background {
                            if isCurrent {
                                Capsule(style: .continuous)
                                    .fill(needsAttention
                                          ? BrandPalette.warning.opacity(scheme == .dark ? 0.14 : 0.11)
                                          : Color.primary.opacity(scheme == .dark ? 0.08 : 0.06))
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
                    .font(.caption.monospacedDigit())
                    .fixedSize(horizontal: true, vertical: false)
                    .foregroundStyle(.secondary)
            }

            if let startedAt = validLiveTimerStartDate(startedAt) {
                HStack(spacing: 3.5) {
                    Image(systemName: "clock")
                        .font(.system(size: 9.5, weight: .medium))
                    Text(startedAt, style: .timer)
                        .fixedSize(horizontal: true, vertical: false)
                }
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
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
            haloLayer.removeAnimation(forKey: "fill.pulse")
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
                haloLayer.add(group, forKey: "fill.pulse")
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
                bar.removeAnimation(forKey: "fill.wave")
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
                    bar.add(anim, forKey: "fill.wave")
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
            .animation(FillMotion.interactive(reduceMotion: reduceMotion), value: isHovered)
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
