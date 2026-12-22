#if os(macOS)
import Observation
import SwiftUI

/// A stable, per-window activity reference. Reading the flag tracks only the
/// timer, task or observer that consumes it. Changing a Boolean environment
/// value used to invalidate both entire navigation stacks on every click.
@MainActor @propertyWrapper
struct PageIsActive: DynamicProperty {
    @Environment(PageActivity.self) private var activity: PageActivity?
    var wrappedValue: Bool { activity?.isActive ?? true }
}

/// Isolate activity changes in a tiny child, so pausing a task or resetting
/// focus never forces the complete page body to be rebuilt on tab changes.
private struct PageTask<ID: Equatable>: ViewModifier {
    @PageIsActive private var active: Bool
    let id: ID
    let operation: @MainActor () async -> Void
    func body(content: Content) -> some View {
        let shouldRun = active
        return content.task(id: shouldRun ? id : nil) {
            guard shouldRun, active, !Task.isCancelled else { return }
            await operation()
        }
    }
}

/// SwiftUI may remove a host before it delivers the final onChange when a
/// module is turned off. Balance every activation even on immediate removal.
private struct PageLifecycle: ViewModifier {
    @PageIsActive private var active: Bool
    @State private var delivered: Bool?
    let initial: Bool
    let handler: @MainActor (Bool) -> Void

    func body(content: Content) -> some View {
        content
            .onChange(of: active, initial: true) { _, current in
                guard delivered != current else { return }
                let notify = initial || delivered != nil
                delivered = current
                if notify { handler(current) }
            }
            .onDisappear {
                if delivered == true { handler(false) }
                delivered = nil
            }
    }
}

private struct PageObserver<Value: Equatable>: ViewModifier {
    @PageIsActive private var active: Bool
    let initial: Bool
    let value: @MainActor () -> Value
    let handler: @MainActor (Value?, Value?) -> Void
    func body(content: Content) -> some View {
        content.onChange(of: active ? value() : nil, initial: initial, handler)
    }
}

extension View {
    func pageTask<ID: Equatable>(id: ID, operation: @escaping @MainActor () async -> Void) -> some View {
        modifier(PageTask(id: id, operation: operation))
    }

    func pageTask(_ operation: @escaping @MainActor () async -> Void) -> some View {
        pageTask(id: true, operation: operation)
    }

    func onPageActivity(initial: Bool = false, _ handler: @escaping @MainActor (Bool) -> Void) -> some View {
        modifier(PageLifecycle(initial: initial, handler: handler))
    }

    func onActiveChange<Value: Equatable>(
        of value: @autoclosure @escaping @MainActor () -> Value,
        initial: Bool = false,
        _ handler: @escaping @MainActor (Value?, Value?) -> Void
    ) -> some View {
        modifier(PageObserver(initial: initial, value: value, handler: handler))
    }
}

/// An active page owns one cancellable clock. Reusing its date preserves the
/// visible content on fast returns. Never replay missed ticks after a sleep.
struct PageTimeline<Content: View>: View {
    private struct Schedule: Equatable {
        let interval: TimeInterval
        let boundaries: [Date]
        let until: Date?
    }

    @State private var date = Date()
    let interval: TimeInterval
    var boundaries: [Date] = []
    var until: Date? = nil
    @ViewBuilder var content: (Date) -> Content

    var body: some View {
        content(date)
            .pageTask(id: Schedule(interval: interval, boundaries: boundaries, until: until)) {
                let period = max(interval, 1)
                while !Task.isCancelled {
                    if let until, date >= until { return }
                    // Fire at a known reset even when the next refresh would be much later.
                    let next = boundaries.reduce(date.addingTimeInterval(period)) { candidate, reset in
                        reset > date && reset < candidate ? reset : candidate
                    }
                    let remaining = min(next, until ?? next).timeIntervalSinceNow
                    if remaining > 0, remaining <= period {
                        do { try await Task.sleep(for: .seconds(remaining)) }
                        catch { return }
                    }
                    guard !Task.isCancelled else { return }
                    date = .now
                }
            }
    }
}

/// Retain the last presentation while the page is hidden and resume observing its inputs on return.
/// Defers re-evaluation slightly on revisit, and skips redraws when unchanged.
struct PageSnapshot<ID: Equatable, Value, Content: View>: View {
    @State private var value: Value?
    let refreshID: ID
    let read: () -> Value
    let isEqual: (Value, Value) -> Bool
    @ViewBuilder var content: (Value) -> Content

    init(
        refreshID: ID,
        read: @escaping () -> Value,
        isEqual: @escaping (Value, Value) -> Bool = { _, _ in false },
        @ViewBuilder content: @escaping (Value) -> Content
    ) {
        self.refreshID = refreshID
        self.read = read
        self.isEqual = isEqual
        self.content = content
    }

    var body: some View {
        ZStack(alignment: .topLeading) {
            if let value {
                content(value)
            } else {
                Color.clear.frame(height: 1).accessibilityHidden(true)
            }
        }
        .pageTask(id: refreshID) {
            let (changes, updates) = AsyncStream<Void>.makeStream(bufferingPolicy: .bufferingNewest(1))
            defer { updates.finish() }

            if value != nil {
                // Keep previously rendered page visible immediately; refresh after the transition finishes.
                try? await Task.sleep(for: .milliseconds(220))
                guard !Task.isCancelled else { return }
            }

            updates.yield()
            for await _ in changes {
                guard !Task.isCancelled else { return }
                // Observable writes signal before committing. Read again on the actor after the write.
                let next = withObservationTracking(read) { updates.yield() }
                if let current = value, isEqual(current, next) {
                    continue
                }
                value = next
            }
        }
    }
}

extension PageSnapshot where Value: Equatable {
    init(
        refreshID: ID,
        read: @escaping () -> Value,
        @ViewBuilder content: @escaping (Value) -> Content
    ) {
        self.init(refreshID: refreshID, read: read, isEqual: ==, content: content)
    }
}
#endif
