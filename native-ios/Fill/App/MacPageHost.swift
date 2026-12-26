#if os(macOS)
import AppKit
import Observation
import QuartzCore
import SwiftUI

extension Notification.Name {
    static let fillReleaseMainWindowResources = Notification.Name("app.fill.quota.releaseMainWindowResources")
}

/// Per-page active flag injected into each isolated NSHostingController so hidden pages
/// suspend timers, snapshots, and background observers immediately on switch.
@MainActor
@Observable
final class PageActivity {
    var isActive: Bool
    init(isActive: Bool) { self.isActive = isActive }
}

/// A small AppKit page cache for the macOS workspace.
/// - Each tab owns an isolated `NSHostingController` with its own `AttributeGraph` and `sizingOptions = []`.
/// - Warm pages stay hidden, inactive and excluded from resizing while in the bounded cache.
/// - The incoming page is always the sole hit target. Only presentation values are animated.
@MainActor
final class MacPageContainerViewController: NSViewController {
    // A separate backing layer keeps transforms, stacking order and clipping
    // out of NSHostingView's private layout and glass layers.
    private final class PageSlot: NSView {
        var acceptsInput = false
        override func hitTest(_ point: NSPoint) -> NSView? {
            acceptsInput ? super.hitTest(point) : nil
        }
        override func performKeyEquivalent(with event: NSEvent) -> Bool {
            acceptsInput && super.performKeyEquivalent(with: event)
        }
    }

    @MainActor private final class Entry {
        let page: Int
        let controller: NSHostingController<AnyView>
        let slot: PageSlot
        let activity: PageActivity
        var lastHiddenAt: ContinuousClock.Instant?

        init(page: Int, controller: NSHostingController<AnyView>, activity: PageActivity) {
            self.page = page
            self.slot = PageSlot(frame: controller.view.frame)
            self.slot.wantsLayer = true
            self.slot.addSubview(controller.view)
            self.controller = controller
            self.activity = activity
        }
    }

    private let permanentPages: Set<Int> = [0]
    private let maxCachedTransientPages = 1
    private let cacheLifetime: Duration

    private var entries: [Int: Entry] = [:]
    private var currentPage: Int?
    private var detailPresented = false
    private var transitionGeneration: UInt64 = 0
    private var evictionTask: Task<Void, Never>?
    private var releaseObserver: NSObjectProtocol?

    private let pageBuilder: (Int, PageActivity) -> AnyView

    init(
        cacheLifetime: Duration = .seconds(15),
        pageBuilder: @escaping (Int, PageActivity) -> AnyView
    ) {
        self.cacheLifetime = cacheLifetime
        self.pageBuilder = pageBuilder
        super.init(nibName: nil, bundle: nil)
        releaseObserver = NotificationCenter.default.addObserver(
            forName: .fillReleaseMainWindowResources,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.releaseAllPages()
            }
        }
    }

    deinit {
        evictionTask?.cancel()
        if let releaseObserver {
            NotificationCenter.default.removeObserver(releaseObserver)
        }
    }

    @available(*, unavailable)
    required init?(coder: NSCoder) { nil }

    override func loadView() {
        let root = NSView(frame: .zero)
        root.wantsLayer = true
        root.autoresizingMask = [.width, .height]
        self.view = root
    }

    override func viewDidLayout() {
        super.viewDidLayout()
        guard let page = currentPage, let entry = entries[page] else { return }
        if entry.slot.frame != view.bounds {
            entry.slot.frame = view.bounds
        }
    }

    func show(page: Int, reduceMotion: Bool) {
        guard currentPage != page else { return }
        let incoming = entry(for: page)

        transitionGeneration &+= 1
        let gen = transitionGeneration

        // Keep completed pages in the same window until eviction. Detaching
        // every switch tears down the AppKit backing of every SwiftUI control.
        let previousPage = currentPage
        let outgoing = previousPage.flatMap { entries[$0] }
        for subview in view.subviews where !subview.isHidden &&
            subview !== outgoing?.slot && subview !== incoming.slot {
            park(subview)
        }

        if let outgoing {
            if let responder = view.window?.firstResponder as? NSView, responder.isDescendant(of: outgoing.slot) {
                view.window?.makeFirstResponder(nil)
            }
            outgoing.slot.acceptsInput = false
            outgoing.slot.layer?.zPosition = 1
            outgoing.activity.isActive = false
            outgoing.lastHiddenAt = .now
        }

        incoming.slot.acceptsInput = !detailPresented
        incoming.activity.isActive = !detailPresented
        incoming.lastHiddenAt = nil
        currentPage = page
        // Bookkeeping is independent of Core Animation. A disabled module
        // can destroy its outgoing slot before the visual completion runs.
        trimAndScheduleEviction()

        let incomingView = incoming.slot
        // Capture presentation values before cancelling a fast back-and-forth.
        // Both hosting views keep their final frames, hit regions and scroll positions.
        let returning = incomingView.superview === view && !incomingView.isHidden ? incomingView.layer?.presentation() : nil
        let startAlpha = returning?.opacity ?? 0
        let startY = returning?.transform.m42 ?? -6
        stopTransition(incomingView)
        incomingView.isHidden = false
        if incomingView.frame != view.bounds { incomingView.frame = view.bounds }
        incomingView.autoresizingMask = [.width, .height]
        if incomingView.superview !== view { view.addSubview(incomingView) }
        // Keep the native hierarchy stable. Only two layers can participate in
        // this transition. Inactive slots reject events regardless of z-order.
        incomingView.layer?.zPosition = 2
        // AppKit performs a single layout pass at the end of this turn.

        guard let outgoing, outgoing.slot !== incomingView else {
            incomingView.alphaValue = 1
            incomingView.layer?.transform = CATransform3DIdentity
            return
        }

        let outgoingView = outgoing.slot
        let presented = outgoingView.layer?.presentation()
        let visibleAlpha = presented?.opacity ?? 1
        let visibleY = presented?.transform.m42 ?? 0
        stopTransition(outgoingView)

        if reduceMotion || NSWorkspace.shared.accessibilityDisplayShouldReduceMotion {
            incomingView.alphaValue = 1
            incomingView.layer?.transform = CATransform3DIdentity
            park(outgoingView)
            return
        }

        incomingView.wantsLayer = true
        outgoingView.wantsLayer = true
        incomingView.alphaValue = 1
        outgoingView.alphaValue = 1

        // Change only the presentation layer. No delayed state change or layout jump.
        func settle(from distance: CGFloat) -> CASpringAnimation {
            let lift = CASpringAnimation(perceptualDuration: 0.36, bounce: 0.08)
            lift.keyPath = "transform.translation.y"
            lift.fromValue = distance
            lift.toValue = 0
            lift.duration = lift.settlingDuration
            return lift
        }
        let entering = CASpringAnimation(perceptualDuration: 0.34, bounce: 0.08)
        entering.keyPath = "opacity"
        entering.fromValue = startAlpha
        entering.toValue = 1
        entering.duration = entering.settlingDuration
        let leaving = CASpringAnimation(perceptualDuration: 0.24, bounce: 0)
        leaving.keyPath = "opacity"
        leaving.fromValue = visibleAlpha
        leaving.toValue = 0
        leaving.duration = leaving.settlingDuration
        CATransaction.begin()
        CATransaction.setDisableActions(true)
        CATransaction.setCompletionBlock { [weak self, weak outgoingView] in
            Task { @MainActor in
                guard let self, self.transitionGeneration == gen, let outgoingView,
                      outgoingView !== self.currentPage.flatMap({ self.entries[$0]?.slot }) else { return }
                self.park(outgoingView)
            }
        }
        outgoingView.layer?.opacity = 0
        incomingView.layer?.opacity = 1
        outgoingView.layer?.add(leaving, forKey: "fill.page.fade")
        incomingView.layer?.add(entering, forKey: "fill.page.fade")
        if abs(visibleY) > 0.1 {
            outgoingView.layer?.add(settle(from: visibleY), forKey: "fill.page.settle")
        }
        incomingView.layer?.add(settle(from: startY), forKey: "fill.page.settle")
        CATransaction.commit()
    }

    /// A pushed detail screen temporarily suspends the page underneath it.
    func setDetailPresented(_ presented: Bool) {
        guard detailPresented != presented else { return }
        detailPresented = presented
        guard let entry = currentPage.flatMap({ entries[$0] }) else { return }
        entry.activity.isActive = !presented
        entry.slot.acceptsInput = !presented
    }

    private func stopTransition(_ page: NSView) {
        page.layer?.removeAnimation(forKey: "fill.page.fade")
        page.layer?.removeAnimation(forKey: "fill.page.settle")
        page.layer?.opacity = 1
    }

    private func park(_ page: NSView) {
        page.layer?.zPosition = 0
        page.isHidden = true
        page.autoresizingMask = []
        stopTransition(page)
    }

    func invalidatePages(notIn allowed: Set<Int>) {
        for (page, entry) in entries where !allowed.contains(page) && page != currentPage {
            evict(entry)
        }
    }

    func releaseAllPages() {
        evictionTask?.cancel()
        evictionTask = nil
        let all = Array(entries.values)
        for entry in all {
            evict(entry)
        }
        currentPage = nil
    }

    private func entry(for page: Int) -> Entry {
        if let existing = entries[page] {
            return existing
        }
        let activity = PageActivity(isActive: true)
        let host = NSHostingController(rootView: pageBuilder(page, activity))
        // Prevent NSHostingView from injecting intrinsic-size AutoLayout constraints into the window tree.
        host.sizingOptions = []
        host.view.frame = view.bounds
        host.view.wantsLayer = true
        host.view.autoresizingMask = [.width, .height]
        addChild(host)
        let created = Entry(page: page, controller: host, activity: activity)
        entries[page] = created
        return created
    }

    private func trimAndScheduleEviction() {
        evictionTask?.cancel()
        let now = ContinuousClock.now
        let hidden = entries.values.compactMap { entry -> (Entry, ContinuousClock.Instant)? in
            guard !permanentPages.contains(entry.page), entry.page != currentPage,
                  let time = entry.lastHiddenAt else { return nil }
            return (entry, time)
        }.sorted { $0.1 > $1.1 }

        var nextExpiry: ContinuousClock.Instant?
        for (index, item) in hidden.enumerated() {
            let (candidate, hiddenAt) = item
            let expiry = hiddenAt.advanced(by: cacheLifetime)
            if index >= maxCachedTransientPages || expiry <= now {
                evict(candidate)
            } else {
                nextExpiry = expiry
            }
        }

        guard let nextExpiry else { evictionTask = nil; return }
        evictionTask = Task { [weak self] in
            do { try await Task.sleep(until: nextExpiry, clock: .continuous) }
            catch { return }
            guard !Task.isCancelled else { return }
            self?.trimAndScheduleEviction()
        }
    }

    private func evict(_ entry: Entry) {
        entry.activity.isActive = false
        entry.slot.removeFromSuperview()
        entry.controller.removeFromParent()
        entries.removeValue(forKey: entry.page)
    }
}

#endif
