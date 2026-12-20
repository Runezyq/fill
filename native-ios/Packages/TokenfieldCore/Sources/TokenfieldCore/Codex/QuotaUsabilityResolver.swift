import Foundation

public enum QuotaUsabilityResolver {
    public enum Window: String, CaseIterable, Codable, Sendable {
        case fiveHour, weekly

        var resetHorizon: TimeInterval { self == .fiveHour ? 6 * 3_600 : 8 * 86_400 }
    }

    public struct Reading: Equatable, Sendable {
        public let remaining: Double
        public let resetsAt: Date?
        public let observedAt: Date

        public init(remaining: Double, resetsAt: Date?, observedAt: Date) {
            self.remaining = remaining
            self.resetsAt = resetsAt
            self.observedAt = observedAt
        }

        public func fresh(at now: Date, maximumAge: TimeInterval = 300) -> Self? {
            guard isValid, observedAt <= now, now.timeIntervalSince(observedAt) <= maximumAge else { return nil }
            return remaining == 0 || resetsAt.map({ $0 > now && $0.timeIntervalSince1970.isFinite }) != false ? self : nil
        }

        var isValid: Bool {
            observedAt.timeIntervalSince1970.isFinite && remaining.isFinite && (0...100).contains(remaining)
        }
    }

    public struct Readings: Equatable, Sendable {
        public var fiveHour: Reading?
        public var weekly: Reading?

        public init(fiveHour: Reading? = nil, weekly: Reading? = nil) {
            self.fiveHour = fiveHour
            self.weekly = weekly
        }

        public subscript(window: Window) -> Reading? { window == .fiveHour ? fiveHour : weekly }
        public var isEmpty: Bool { fiveHour == nil && weekly == nil }

        public func fresh(at now: Date, maximumAge: TimeInterval = 300) -> Self {
            .init(fiveHour: fiveHour?.fresh(at: now, maximumAge: maximumAge),
                  weekly: weekly?.fresh(at: now, maximumAge: maximumAge))
        }
    }

    public struct Reset: Equatable, Sendable {
        public let window: Window
        public let at: Date
        public let isRecovery: Bool
    }

    public struct Resolution: Equatable, Sendable {
        public let exhausted: [Window]
        public let isTrulyUsable: Bool
        public let resets: [Reset]

        public var recovery: Reset? { resets.first(where: \.isRecovery) }
        public var isBlocked: Bool { !exhausted.isEmpty }
    }

    public static func resolve(_ readings: Readings, at now: Date) -> Resolution {
        let known = Window.allCases.filter { readings[$0]?.isValid == true }
        let exhausted = known.filter { readings[$0]?.remaining == 0 }
        let complete = known.count == Window.allCases.count
        func reset(_ window: Window, recovery: Bool) -> Reset? {
            guard let reading = readings[window], let date = futureReset(for: window, in: reading, at: now) else { return nil }
            return .init(window: window, at: date, isRecovery: recovery)
        }

        if exhausted.isEmpty {
            let resets = known.compactMap { reset($0, recovery: false) }
            return .init(exhausted: [], isTrulyUsable: complete, resets: resets)
        }

        let candidates = exhausted.compactMap { reset($0, recovery: true) }
        // A missing reset never removes the exhausted window from the decision. Weekly wins a tie.
        // If weekly is exhausted with a valid future reset and 5h has already rolled past its window (nil),
        // weekly still gates true usability and establishes the recovery milestone.
        let weeklyOnlyBlockedWithETA = exhausted == [.weekly] && candidates.count == 1
        let milestone = (complete || weeklyOnlyBlockedWithETA) && candidates.count == exhausted.count
            ? candidates.max { lhs, rhs in
                lhs.at == rhs.at ? lhs.window == .fiveHour && rhs.window == .weekly : lhs.at < rhs.at
            }
            : nil
        return .init(exhausted: exhausted, isTrulyUsable: false, resets: milestone.map { [$0] } ?? [])
    }

    public static func futureReset(for window: Window, in reading: Reading, at now: Date) -> Date? {
        guard let date = reading.resetsAt, date > now,
              date.timeIntervalSince(now) <= window.resetHorizon else { return nil }
        return date
    }
}

public extension SharedUsageSummary.Codex {
    var usabilityReading: QuotaUsabilityResolver.Reading {
        .init(remaining: remaining, resetsAt: resetsAt, observedAt: observedAt)
    }
}
