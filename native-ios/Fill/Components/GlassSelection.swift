import SwiftUI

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
        return ProcessInfo.processInfo.environment["FILL_SNAPSHOT_FILE"] != nil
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

#if os(macOS)
/// One surface for sidebar rows and segmented controls. Keep the foreground
/// outside the glass so moving the lens never refracts a second copy of text.
struct SelectionLens: View {
    var lift: CGFloat = 0
    var radius: CGFloat = 100
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var opaque

    var body: some View {
        let dark = scheme == .dark
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        let strong = opaque || contrast == .increased
        let progress = min(max(lift, 0), 1)
        ZStack {
            if strong {
                shape.fill(dark ? Color(white: 0.29) : Color.white)
                shape.strokeBorder(.primary.opacity(contrast == .increased ? 0.65 : 0.25), lineWidth: 1.25)
            } else {
                Color.clear.continuumGlass(in: shape, interactive: true)
                shape.fill(LinearGradient(colors: [
                    .white.opacity((dark ? 0.15 : 0.78) * (1 - progress * 0.72)),
                    .white.opacity((dark ? 0.055 : 0.48) * (1 - progress * 0.86)),
                    .white.opacity((dark ? 0.10 : 0.71) * (1 - progress * 0.45))
                ], startPoint: .top, endPoint: .bottom))
                shape.strokeBorder(LinearGradient(colors: [
                    .white.opacity(dark ? 0.48 : 0.98), .white.opacity(0.06),
                    .white.opacity((dark ? 0.29 : 0.78) + progress * 0.20)
                ], startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.15 + progress * 0.8)
                shape.strokeBorder(.primary.opacity(progress * 0.14), lineWidth: 0.5).padding(1.6)
            }
        }
        .shadow(color: .black.opacity(strong ? 0 : dark ? 0.28 : 0.13),
                radius: 3.5 + progress * 2.5, y: 1.5 + progress * 1.5)
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

private struct EqualChoiceLayout: Layout {
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let sizes = subviews.map { $0.sizeThatFits(.unspecified) }
        let ideal = (sizes.map(\.width).max() ?? 0).rounded(.up) * CGFloat(subviews.count)
        let width = proposal.width.flatMap { $0.isFinite ? max(0, $0) : nil } ?? ideal
        return CGSize(width: width, height: sizes.map(\.height).max() ?? 0)
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        let width = bounds.width / CGFloat(max(1, subviews.count))
        for (index, view) in subviews.enumerated() {
            view.place(at: CGPoint(x: bounds.minX + CGFloat(index) * width, y: bounds.midY),
                       anchor: .leading, proposal: .init(width: width, height: bounds.height))
        }
    }
}

/// Pointer positions are local to the track, excluding its inset. A cancelled
/// drag clears the preview without writing anything to the bound preference.
enum GlassTrack {
    static func position(x: CGFloat, width: CGFloat, count: Int, rtl: Bool) -> CGFloat {
        guard count > 1, width.isFinite, width > 0, x.isFinite else { return 0 }
        let unit = x / width
        return min(CGFloat(count - 1), max(0, (rtl ? 1 - unit : unit) * CGFloat(count) - 0.5))
    }
}

private struct MovingLens: View, Animatable {
    var index: CGFloat
    var lift: CGFloat
    let count: Int
    let rtl: Bool

    var animatableData: AnimatablePair<CGFloat, CGFloat> {
        get { .init(index, lift) }
        set { index = newValue.first; lift = newValue.second }
    }

    var body: some View {
        GeometryReader { proxy in
            let width = proxy.size.width / CGFloat(max(1, count))
            let x = width * (index + 0.5)
            let amount = min(max(lift, 0), 1)
            SelectionLens(lift: amount)
                .frame(width: width, height: proxy.size.height)
                .scaleEffect(x: 1 + 0.035 * amount, y: 1 + 0.045 * amount)
                .position(x: rtl ? proxy.size.width - x : x, y: proxy.size.height / 2)
        }
        .allowsHitTesting(false)
    }
}

struct GlassSelectionRail<Item: Identifiable, Content: View>: View {
    let items: [Item]
    @Binding var selection: Item.ID
    let compact: Bool
    let title: (Item) -> Text
    @ViewBuilder let content: (Item) -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var enabled
    @Environment(\.layoutDirection) private var direction
    @GestureState private var drag: DragGesture.Value?
    @State private var width: CGFloat = 0
    @FocusState private var focused: Item.ID?

    private var selectionIndex: Int? { items.firstIndex { $0.id == selection } }
    private var selected: Int { selectionIndex ?? 0 }
    private var rtl: Bool { direction == .rightToLeft }

    private func position(_ value: DragGesture.Value) -> CGFloat? {
        guard enabled, width > 0, abs(value.translation.width) > max(3, abs(value.translation.height)) else {
            return nil
        }
        return GlassTrack.position(x: value.location.x, width: width, count: items.count, rtl: rtl)
    }

    private func choose(_ index: Int, movingFocus: Bool = false) {
        guard enabled, items.indices.contains(index) else { return }
        let value = items[index].id
        if movingFocus { focused = value }
        guard selection != value else { return }
        selection = value
    }

    private func option(_ item: Item, index: Int, highlighted: Bool) -> some View {
        Button {
            choose(index)
        } label: {
            content(item)
                .font((compact ? Font.callout : .body).weight(.medium))
                .lineLimit(1).minimumScaleFactor(0.81)
                .foregroundStyle(Color.primary.opacity(highlighted || contrast == .increased ? 1 : 0.76))
                .padding(.horizontal, compact ? 5 : 8)
                .frame(maxWidth: .infinity, minHeight: compact ? 27 : 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focused($focused, equals: item.id)
        .accessibilityLabel(title(item))
        .accessibilityAddTraits(selection == item.id ? .isSelected : [])
        .onKeyPress(.leftArrow) { choose(selected + (rtl ? 1 : -1), movingFocus: true); return .handled }
        .onKeyPress(.rightArrow) { choose(selected + (rtl ? -1 : 1), movingFocus: true); return .handled }
    }

    var body: some View {
        let cursor = drag.flatMap(position)
        let index = cursor ?? CGFloat(selected)
        let raised = drag != nil && !reduceMotion && !opaque && contrast != .increased && enabled
        // A custom duration may be between presets. Never highlight a false default.
        let hasSelection = cursor != nil || selectionIndex != nil
        let active = hasSelection ? Int(index.rounded()) : -1
        EqualChoiceLayout {
            ForEach(Array(items.enumerated()), id: \.element.id) { offset, item in
                option(item, index: offset, highlighted: active == offset)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .background {
            if hasSelection && !items.isEmpty {
                MovingLens(index: index, lift: raised ? 1 : 0, count: items.count, rtl: rtl)
                    .animation(reduceMotion ? nil : (cursor == nil ? .spring(duration: 0.38, bounce: 0.21)
                                                                   : .interactiveSpring()), value: index)
                    .animation(reduceMotion ? nil : .spring(duration: 0.26, bounce: 0.15), value: raised)
            }
        }
        .contentShape(Capsule())
        .simultaneousGesture(
            DragGesture(minimumDistance: 0)
                .updating($drag) { value, state, _ in state = value }
                .onEnded { value in
                    if let target = position(value) { choose(Int(target.rounded())) }
                }
        )
        .padding(3)
        .background {
            Capsule().fill(Color.nativeCardBackground)
                .overlay { Capsule().fill(Color.primary.opacity(opaque ? 0.14 : scheme == .dark ? 0.105 : 0.069)) }
                .overlay {
                    Capsule().strokeBorder(
                        LinearGradient(colors: [.primary.opacity(contrast == .increased ? 0.36 : 0.105),
                                                .primary.opacity(0.018), .white.opacity(scheme == .dark ? 0.09 : 0.69)],
                                       startPoint: .top, endPoint: .bottom), lineWidth: 1)
                }
        }
        .opacity(enabled ? 1 : 0.56)
        .accessibilityElement(children: .contain)
        .accessibilityValue(selectionIndex.map { title(items[$0]) } ?? Text(verbatim: ""))
        .accessibilityAdjustableAction { action in
            switch action {
            case .increment: choose(selectionIndex == nil ? 0 : selected + 1)
            case .decrement: choose(selectionIndex == nil ? items.count - 1 : selected - 1)
            default: break
            }
        }
    }
}
#endif
