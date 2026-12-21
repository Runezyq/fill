#if os(macOS)
import SwiftUI

/// Height follows the *remaining* fraction. An unverified window has no water surface.
struct QuotaVessel: View {
    let fraction: Double?
    let tint: Color
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.colorScheme) private var scheme

    static func readable(_ fraction: Double?) -> Double? {
        fraction.flatMap { $0.isFinite && (0...1).contains($0) ? $0 : nil }
    }

    var body: some View {
        let value = Self.readable(fraction)
        let strong = opaque || contrast == .increased
        let wall = RoundedRectangle(cornerRadius: 12, style: .continuous)
        ZStack {
            wall.fill(BrandPalette.sheet)
            wall.fill(tint.opacity(strong ? 0.02 : 0.075))
            if let value {
                let colors = strong ? [tint, tint] : [tint.opacity(0.66), tint]
                WaterLine(level: value)
                    .fill(LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom))
                    .clipShape(wall.inset(by: 2))
                    .animation(reduceMotion ? nil : FillMotion.meterSpring, value: value)
                    .transition(.identity)
                if !strong {
                    wall.inset(by: 2).strokeBorder(
                        LinearGradient(colors: [.white.opacity(0.75), .clear, .white.opacity(0.19)],
                                       startPoint: .topLeading, endPoint: .bottomTrailing), lineWidth: 1.35)
                }
                VStack(spacing: 0) {
                    ForEach(1...3, id: \.self) { index in
                        Spacer(minLength: 0)
                        Capsule().fill(BrandPalette.ink.opacity(strong ? 0.8 : 0.43))
                            .frame(width: index == 2 ? 9 : 5, height: 1.1)
                    }
                    Spacer(minLength: 0)
                }
                .frame(maxWidth: .infinity, alignment: .trailing)
                .padding(.trailing, 5)
            } else {
                Image(systemName: "minus").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
            }
            wall.strokeBorder(BrandPalette.ink.opacity(strong ? 0.62 : scheme == .dark ? 0.24 : 0.16),
                              style: StrokeStyle(lineWidth: strong ? 1.35 : 0.9, dash: value == nil ? [3,3] : []))
        }
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

private struct WaterLine: Shape {
    var level: Double
    var animatableData: Double {
        get { level }
        set { level = newValue }
    }

    func path(in rect: CGRect) -> Path {
        let inside = rect.insetBy(dx: 2, dy: 2)
        guard level.isFinite, level > 0, !inside.isEmpty else { return Path() }
        let y = inside.maxY - inside.height * min(1, level)
        let wave = min(inside.width * 0.14, y - inside.minY, inside.maxY - y)
        var water = Path()
        water.move(to: CGPoint(x: inside.minX, y: y))
        water.addCurve(to: CGPoint(x: inside.maxX, y: y),
                       control1: .init(x: inside.minX + inside.width * 0.35, y: y - wave),
                       control2: .init(x: inside.maxX - inside.width * 0.35, y: y + wave))
        water.addLine(to: CGPoint(x: inside.maxX, y: inside.maxY))
        water.addLine(to: CGPoint(x: inside.minX, y: inside.maxY))
        water.closeSubpath()
        return water
    }
}
#endif
