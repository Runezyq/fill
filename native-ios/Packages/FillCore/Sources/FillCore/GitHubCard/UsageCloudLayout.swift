import Foundation

/// Settled positions only. The view interpolates between consecutive layouts
/// with the native spring. No packing or data aggregation runs on a display timer.
public enum UsageCloudLayout {
    public struct Placement: Identifiable, Equatable, Sendable {
        public let id: String
        public let center: CGPoint
        public let radius: CGFloat
    }

    /// Leave space for the rim. The lower value sits on a narrower chord
    /// than the name. The same diameter always yields the same geometry.
    public struct Legend: Equatable, Sendable {
        public let diameter: CGFloat
        public init(radius: CGFloat) {
            diameter = radius.isFinite ? max(0, radius * 2) : 0
        }
        public var showsValue: Bool { diameter >= 68 }
        public var showsTitle: Bool { diameter >= 96 }
        public var iconSize: CGFloat {
            min(54, diameter * (showsTitle ? 0.33 : (showsValue ? 0.39 : 0.53)))
        }
        public var spacing: CGFloat { min(5, max(2, diameter * 0.029)) }
        public var titleSize: CGFloat { min(12.5, max(10, diameter * 0.094)) }
        public var valueSize: CGFloat { min(13, max(10, diameter * 0.104)) }
        public var titleWidth: CGFloat { diameter * 0.78 }
        public var valueWidth: CGFloat { diameter * (showsTitle ? 0.67 : 0.76) }

        public func compactName(id: String, hasDeepSeekSibling: Bool = false) -> String? {
            switch AgentIdentity(source: id) {
            case .deepSeekHarness: hasDeepSeekSibling ? "Harness" : "DeepSeek"
            case .claudeCode: "Claude"
            case .geminiCLI: "Gemini"
            case .qwen: "Qwen"
            case .minimax: "MiniMax"
            default: nil
            }
        }
    }

    /// One short-lived arrangement per time span and unit, owned by a window.
    /// Keep only geometry and weights. A previous frame must never supply a price.
    public struct History: Sendable {
        public init() {}
        private struct Key: Hashable, Sendable {
            let days: Int
            let measure: UsageTrend.Measure
        }
        private struct Weight: Equatable, Sendable {
            let id: String
            let value: Double?
        }
        private struct Snapshot: Sendable {
            let weights: [Weight]
            let size: CGSize
            let pinned: String?
            let points: [Placement]
        }
        private var layouts = [Key: Snapshot]()
        private var previous = [Placement]()

        public mutating func layout(_ sources: [UsageTrend.Source], by measure: UsageTrend.Measure,
                                    days: Int, in size: CGSize, selected: String? = nil) -> [Placement] {
            let key = Key(days: days, measure: measure)
            let weights = sources.enumerated().compactMap { position, item in
                position < 8 || item.id == selected ? Weight(id: item.id, value: item.value(for: measure)) : nil
            }
            let saved = layouts[key]
            if let saved, saved.size == size, saved.pinned == selected, saved.weights == weights {
                previous = saved.points
                return saved.points
            }
            let points = UsageCloudLayout.place(sources, by: measure, in: size,
                                                 previous: saved?.points ?? previous, selected: selected)
            guard !points.isEmpty else { return [] }
            if [5, 24, 7, 30, 90].contains(days) {
                layouts[key] = Snapshot(weights: weights, size: size, pinned: selected, points: points)
            }
            previous = points
            return points
        }
    }

    /// A minimum area keeps even a small, priced agent identifiable. The
    /// remaining area grows in proportion to the selected quantity.
    public static func place(
        _ sources: [UsageTrend.Source], by measure: UsageTrend.Measure,
        in size: CGSize, previous: [Placement] = [], selected: String? = nil
    ) -> [Placement] {
        guard size.width.isFinite, size.height.isFinite, size.width > 0, size.height > 0 else { return [] }
        let available = sources.filter { ($0.value(for: measure) ?? 0) > 0 }
        var visible = Array(available.prefix(8))
        if let selected, !visible.contains(where: { $0.id == selected }),
           let keep = available.first(where: { $0.id == selected }) {
            if visible.count == 8 { visible.removeLast() }
            visible.append(keep)
        }
        guard let highest = visible.compactMap({ $0.value(for: measure) }).max(), highest.isFinite, highest > 0 else { return [] }
        let weights = Dictionary(uniqueKeysWithValues: visible.map { ($0.id, ($0.value(for: measure) ?? 0) / highest) })
        // Reuse slots as long as an agent survives. A change in rank should
        // resize neighbouring circles rather than swap their identities.
        let retained = previous.filter { weights[$0.id] != nil }
        let old = Dictionary(uniqueKeysWithValues: retained.map { ($0.id, $0.center) })
        let order = retained.map(\.id) + visible.map(\.id).filter { old[$0] == nil }
        var result = [Placement]()
        let aspect = min(2.3, max(1, size.width / size.height))
        for id in order {
            let fraction = CGFloat(weights[id] ?? 0)
            let radius = sqrt(32 * 32 + (86 * 86 - 32 * 32) * fraction)
            var best = CGPoint.zero
            var score = CGFloat.infinity
            for anchor in result {
                for step in 0..<40 {
                    let angle = CGFloat(step) * .pi / 20 + 0.12
                    let distance = anchor.radius + radius + 7
                    let p = CGPoint(x: anchor.center.x + cos(angle) * distance, y: anchor.center.y + sin(angle) * distance)
                    guard result.allSatisfy({ hypot($0.center.x-p.x, $0.center.y-p.y) >= $0.radius + radius + 5 }) else { continue }
                    var candidate = hypot(p.x, p.y * aspect)
                    if let before = old[id], let previousFirst = old[order[0]] {
                        candidate += hypot(p.x - (before.x - previousFirst.x), p.y - (before.y - previousFirst.y)) * 0.82
                    }
                    if candidate < score { score = candidate; best = p }
                }
            }
            if !result.isEmpty, !score.isFinite {
                best.x = (result.map { $0.center.x + $0.radius }.max() ?? 0) + radius + 7
            }
            result.append(Placement(id: id, center: best, radius: radius))
        }
        let bounds = result.reduce(CGRect.null) { box, p in
            box.union(CGRect(x:p.center.x-p.radius, y:p.center.y-p.radius, width:2*p.radius, height:2*p.radius))
        }
        let scale = min(1.25, min(size.width / bounds.width, size.height / bounds.height) * 0.968)
        return result.map { p in
            Placement(id:p.id, center:CGPoint(x:(p.center.x - bounds.midX) * scale + size.width/2,
                                              y:(p.center.y - bounds.midY) * scale + size.height/2), radius:p.radius * scale)
        }
    }
}
