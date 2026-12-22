import Foundation

/// Recent events retained by the source, not a fabricated completion percentage.
public struct ActivityTrace: Equatable, Sendable {
    public static let slots = 60
    public static let period: TimeInterval = 1800
    public static let slotDuration = period / Double(slots)
    public let counts: [Int]
    public var total: Int { counts.reduce(0, +) }

    public init(timestamps: some Sequence<Date>, now: Date) {
        var values = Array(repeating: 0, count: Self.slots)
        for event in timestamps {
            let age = now.timeIntervalSince(event)
            guard age.isFinite, age >= 0, age < Self.period else { continue }
            let index = Int(age / Self.slotDuration)
            values[Self.slots - 1 - index] += 1
        }
        counts = values
    }
}
