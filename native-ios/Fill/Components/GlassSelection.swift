import SwiftUI
#if os(macOS)
import AppKit
#endif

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
                shape.fill(dark ? Color.white.opacity(0.125 + progress * 0.04) : Color.white.opacity(0.96))
                shape.strokeBorder(
                    dark ? Color.white.opacity(0.18 + progress * 0.08) : Color.black.opacity(0.08 + progress * 0.04),
                    lineWidth: 0.85
                )
            }
        }
        .shadow(color: .black.opacity(strong ? 0 : (dark ? 0.14 : 0.045)),
                radius: 2 + progress * 1.5, y: 1 + progress * 0.5)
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

/// Pointer positions are local to the track, excluding its inset.
/// Strictly clamped inside [0, count - 1] so the glass lens never protrudes past track bounds.
enum GlassTrack {
    static func position(x: CGFloat, width: CGFloat, count: Int, rtl: Bool) -> CGFloat {
        guard count > 1, width.isFinite, width > 0, x.isFinite else { return 0 }
        let unit = min(1, max(0, x / width))
        let raw = (rtl ? 1 - unit : unit) * CGFloat(count) - 0.5
        return min(CGFloat(count - 1), max(0, raw))
    }

    static func clampedIndex(_ value: CGFloat, count: Int) -> Int {
        guard count > 0 else { return 0 }
        return min(count - 1, max(0, Int(value.rounded())))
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
            let slotWidth = proxy.size.width / CGFloat(max(1, count))
            let clamped = min(CGFloat(max(0, count - 1)), max(0, index))
            let x = slotWidth * (clamped + 0.5)
            let amount = min(max(lift, 0), 1)
            SelectionLens(lift: amount)
                .frame(width: slotWidth, height: proxy.size.height)
                .scaleEffect(x: 1 + 0.014 * amount, y: 1 + 0.03 * amount)
                .position(x: rtl ? proxy.size.width - x : x, y: proxy.size.height / 2)
        }
        .clipShape(Capsule())
        .allowsHitTesting(false)
    }
}

struct GlassSelectionRail<Item: Identifiable, Content: View>: View {
    let items: [Item]
    @Binding var selection: Item.ID
    let compact: Bool
    var horizontalPadding: CGFloat? = nil
    var accessibilityID: ((Item) -> String?)? = nil
    var helpText: ((Item) -> String?)? = nil
    let title: (Item) -> Text
    @ViewBuilder let content: (Item) -> Content
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme
    @Environment(\.isEnabled) private var enabled
    @Environment(\.layoutDirection) private var direction
    @Environment(\.controlActiveState) private var activeState
    @State private var width: CGFloat = 0
    @State private var dragIndex: CGFloat? = nil
    @State private var isDragging = false
    @State private var dragCancelled = false
    @State private var suppressTapUntil: Date = .distantPast
    @State private var highlightedIndex: Int? = nil
    @FocusState private var focused: Item.ID?

    private var selectionIndex: Int? { items.firstIndex { $0.id == selection } }
    private var selected: Int { selectionIndex ?? 0 }
    private var rtl: Bool { direction == .rightToLeft }

    private func choose(_ index: Int, movingFocus: Bool = false, fromButton: Bool = false) {
        if fromButton && Date() < suppressTapUntil { return }
        guard enabled, items.indices.contains(index) else { return }
        let value = items[index].id
        if movingFocus { focused = value }
        guard selection != value else { return }
        selection = value
    }

    private func cancelDrag() {
        guard isDragging || dragIndex != nil else { return }
        dragCancelled = true
        withAnimation(reduceMotion ? nil : .spring(duration: 0.38, bounce: 0.21)) {
            dragIndex = nil
            isDragging = false
            highlightedIndex = nil
        }
    }

    private func updateHighlight(for continuous: CGFloat) {
        let current = highlightedIndex ?? selected
        let candidate = GlassTrack.clampedIndex(continuous, count: items.count)
        guard candidate != current else { return }
        // 0.1 segment hysteresis prevents label flicker right on a divider boundary.
        let boundary = (CGFloat(current) + CGFloat(candidate)) * 0.5
        if candidate > current, continuous >= boundary + 0.10 {
            highlightedIndex = candidate
        } else if candidate < current, continuous <= boundary - 0.10 {
            highlightedIndex = candidate
        }
    }

    private func option(_ item: Item, index: Int, highlighted: Bool) -> some View {
        let defaultCompactPadding: CGFloat = items.count >= 5 ? 6 : 12
        let base = Button {
            choose(index, fromButton: true)
        } label: {
            content(item)
                .font((compact ? Font.system(size: 13, weight: .medium, design: .default) : .body.weight(.medium)))
                .lineLimit(1).minimumScaleFactor(0.84)
                .foregroundStyle(Color.primary.opacity(highlighted || contrast == .increased ? 1 : 0.72))
                .padding(.horizontal, horizontalPadding ?? (compact ? defaultCompactPadding : 14))
                .frame(maxWidth: .infinity, minHeight: compact ? 28 : 32)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .focused($focused, equals: item.id)
        .accessibilityLabel(title(item))
        .accessibilityAddTraits(selection == item.id ? .isSelected : [])
        .onKeyPress(.leftArrow) { choose(selected + (rtl ? 1 : -1), movingFocus: true); return .handled }
        .onKeyPress(.rightArrow) { choose(selected + (rtl ? -1 : 1), movingFocus: true); return .handled }
        .onKeyPress(.escape) {
            if isDragging { cancelDrag(); return .handled }
            return .ignored
        }
        return base
            .accessibilityIdentifier(accessibilityID?(item) ?? "")
            .help(helpText?(item) ?? "")
    }

    var body: some View {
        let activeIndex = dragIndex ?? CGFloat(selected)
        let hasSelection = selectionIndex != nil || dragIndex != nil
        let activeHighlight = isDragging ? (highlightedIndex ?? GlassTrack.clampedIndex(activeIndex, count: items.count)) : (selectionIndex ?? -1)
        let lensLift: CGFloat = (isDragging && !reduceMotion) ? 1 : 0
        EqualChoiceLayout {
            ForEach(Array(items.enumerated()), id: \.element.id) { offset, item in
                option(item, index: offset, highlighted: activeHighlight == offset)
            }
        }
        .onChange(of: activeState) { _, state in
            if state == .inactive { cancelDrag() }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .background {
            if hasSelection && !items.isEmpty {
                MovingLens(index: activeIndex, lift: lensLift, count: items.count, rtl: rtl)
                    .animation(reduceMotion ? nil : (isDragging ? .interactiveSpring(response: 0.14, dampingFraction: 0.88) : .spring(duration: 0.38, bounce: 0.21)), value: activeIndex)
                    .animation(reduceMotion ? nil : .easeOut(duration: 0.12), value: lensLift)
            }
        }
        .contentShape(Capsule())
        .padding(3)
        .background {
            Capsule()
                .fill(scheme == .dark ? Color.white.opacity(opaque ? 0.12 : 0.055) : Color.black.opacity(opaque ? 0.08 : 0.045))
                .overlay {
                    Capsule().strokeBorder(
                        BrandPalette.hairline(increasedContrast: contrast == .increased),
                        lineWidth: contrast == .increased ? 1.1 : 0.85
                    )
                }
        }
        .overlay {
            RailPointerTrackOverlay(
                enabled: enabled,
                count: items.count,
                rtl: rtl,
                trackInset: 3,
                onDragStart: {
                    isDragging = true
                    highlightedIndex = selected
                    suppressTapUntil = Date().addingTimeInterval(0.25)
                },
                onDragMove: { pos in
                    dragIndex = pos
                    updateHighlight(for: pos)
                },
                onDragCancel: {
                    cancelDrag()
                },
                onCommit: { target in
                    suppressTapUntil = Date().addingTimeInterval(0.15)
                    withAnimation(reduceMotion ? nil : .spring(duration: 0.38, bounce: 0.21)) {
                        dragIndex = nil
                        isDragging = false
                        highlightedIndex = nil
                    }
                    choose(target)
                }
            )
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

/// Native AppKit mouse tracker placed over `GlassSelectionRail`.
/// Returning `mouseDownCanMoveWindow == false` guarantees macOS `NSThemeFrame`
/// NEVER drags the window when dragging the titlebar tab rail, while empty
/// titlebar space outside the pill remains normally draggable.
private struct RailPointerTrackOverlay: NSViewRepresentable {
    let enabled: Bool
    let count: Int
    let rtl: Bool
    var trackInset: CGFloat = 0
    let onDragStart: () -> Void
    let onDragMove: (CGFloat) -> Void
    let onDragCancel: () -> Void
    let onCommit: (Int) -> Void

    func makeNSView(context: Context) -> TrackView {
        let view = TrackView()
        sync(view)
        return view
    }

    func updateNSView(_ nsView: TrackView, context: Context) {
        sync(nsView)
    }

    private func sync(_ view: TrackView) {
        view.isTrackingEnabled = enabled
        view.segmentCount = count
        view.isRTL = rtl
        view.trackInset = trackInset
        view.onDragStart = onDragStart
        view.onDragMove = onDragMove
        view.onDragCancel = onDragCancel
        view.onCommit = onCommit
    }

    final class TrackView: NSView {
        var isTrackingEnabled = true
        var segmentCount = 0
        var isRTL = false
        var trackInset: CGFloat = 0
        var onDragStart: (() -> Void)?
        var onDragMove: ((CGFloat) -> Void)?
        var onDragCancel: (() -> Void)?
        var onCommit: ((Int) -> Void)?

        private var downPoint: NSPoint?
        private var dragging = false
        private var cancelled = false
        private var monitoringSession = false
        private var savedWindowMovable: Bool?
        private weak var lockedWindow: NSWindow?
        private var eventMonitor: Any?

        override var mouseDownCanMoveWindow: Bool { false }
        override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
        override func isAccessibilityElement() -> Bool { false }

        override func viewWillMove(toWindow newWindow: NSWindow?) {
            if newWindow == nil { removeMonitor() }
            super.viewWillMove(toWindow: newWindow)
        }

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            removeMonitor()
            guard window != nil else { return }
            eventMonitor = NSEvent.addLocalMonitorForEvents(
                matching: [.leftMouseDown, .leftMouseDragged, .leftMouseUp]
            ) { [weak self] event in
                guard let self else { return event }
                return self.intercept(event)
            }
        }

        deinit { removeMonitor() }

        private func lockWindowMovement(_ win: NSWindow) {
            if lockedWindow == nil {
                savedWindowMovable = win.isMovable
                lockedWindow = win
                win.isMovable = false
            }
        }

        private func unlockWindowMovement() {
            if let win = lockedWindow, let prev = savedWindowMovable {
                win.isMovable = prev
            }
            lockedWindow = nil
            savedWindowMovable = nil
        }

        private func removeMonitor() {
            if let monitor = eventMonitor {
                NSEvent.removeMonitor(monitor)
                eventMonitor = nil
            }
            monitoringSession = false
            unlockWindowMovement()
        }

        private func isVisiblyInteractive() -> Bool {
            guard isTrackingEnabled, segmentCount > 0, bounds.width > 1, bounds.height > 1 else { return false }
            var current: NSView? = self
            while let view = current {
                if view.isHidden || view.alphaValue < 0.05 || view.bounds.width < 1 || view.bounds.height < 1 {
                    return false
                }
                current = view.superview
            }
            return true
        }

        /// Consumes mouse events hitting this rail BEFORE `NSTitlebarView` / `NSThemeFrame`
        /// can initiate a macOS titlebar window drag, while leaving empty titlebar space untouched.
        private func intercept(_ event: NSEvent) -> NSEvent? {
            guard let win = window, event.window === win else { return event }
            let local = convert(event.locationInWindow, from: nil)
            switch event.type {
            case .leftMouseDown:
                guard win.attachedSheet == nil, isVisiblyInteractive(),
                      bounds.contains(local), visibleRect.contains(local) else { return event }
                monitoringSession = true
                lockWindowMovement(win)
                handleDown(at: local)
                return nil
            case .leftMouseDragged:
                guard monitoringSession else { return event }
                handleDrag(at: local)
                return nil
            case .leftMouseUp:
                guard monitoringSession else { return event }
                monitoringSession = false
                unlockWindowMovement()
                handleUp(at: local)
                return nil
            default:
                return event
            }
        }

        override func mouseDown(with event: NSEvent) {
            guard !monitoringSession, isTrackingEnabled, segmentCount > 0, bounds.width > 0 else { return }
            if let win = window { lockWindowMovement(win) }
            handleDown(at: convert(event.locationInWindow, from: nil))
        }

        override func mouseDragged(with event: NSEvent) {
            guard !monitoringSession, isTrackingEnabled, segmentCount > 1, bounds.width > 0 else { return }
            handleDrag(at: convert(event.locationInWindow, from: nil))
        }

        override func mouseUp(with event: NSEvent) {
            guard !monitoringSession, isTrackingEnabled, segmentCount > 0, bounds.width > 0 else { return }
            unlockWindowMovement()
            handleUp(at: convert(event.locationInWindow, from: nil))
        }

        private func trackPosition(for x: CGFloat) -> CGFloat {
            let innerWidth = max(1, bounds.width - trackInset * 2)
            return GlassTrack.position(x: x - trackInset, width: innerWidth, count: segmentCount, rtl: isRTL)
        }

        private func handleDown(at point: NSPoint) {
            downPoint = point
            dragging = false
            cancelled = false
        }

        private func handleDrag(at current: NSPoint) {
            guard segmentCount > 1, bounds.width > 0, let start = downPoint, !cancelled else { return }
            let dx = abs(current.x - start.x)
            let dy = abs(current.y - start.y)
            if dragging && dy > 28 {
                cancelled = true
                dragging = false
                onDragCancel?()
                return
            }
            if !dragging {
                guard dx > 4, dy <= 28 else { return }
                dragging = true
                onDragStart?()
            }
            let pos = trackPosition(for: current.x)
            onDragMove?(pos)
        }

        private func handleUp(at current: NSPoint) {
            defer {
                downPoint = nil
                dragging = false
                cancelled = false
            }
            guard segmentCount > 0, bounds.width > 0, !cancelled else { return }
            if dragging, let start = downPoint, abs(current.y - start.y) > 28 {
                onDragCancel?()
                return
            }
            let pos = trackPosition(for: current.x)
            let target = GlassTrack.clampedIndex(pos, count: segmentCount)
            onCommit?(target)
        }
    }
}
#endif
