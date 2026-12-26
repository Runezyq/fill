import SwiftUI

/// A quiet, finite water-line ripple used when a card refreshes, expands or switches panels.
/// The gesture itself already shows state; this only adds a short recognition cue.
struct WaterRippleField: View {
    var trigger: Int
    var tint: Color = BrandPalette.studioSky
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if trigger > 0, !reduceMotion {
            KeyframeAnimator(initialValue: 0.0, trigger: trigger) { progress in
                GeometryReader { proxy in
                    Ellipse()
                        .stroke(tint.opacity(0.34 * (1 - progress)), lineWidth: 1.1)
                        .frame(width: proxy.size.width * (0.28 + 0.62 * progress),
                               height: 22 + 26 * progress)
                        .position(x: proxy.size.width * 0.5, y: proxy.size.height - 4)
                }
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            } keyframes: { _ in
                MoveKeyframe(0.0)
                LinearKeyframe(1.0, duration: 0.44)
            }
        }
    }
}

extension View {
    func waterRipple(trigger: Int, tint: Color = BrandPalette.studioSky, cornerRadius: CGFloat = 16) -> some View {
        overlay {
            WaterRippleField(trigger: trigger, tint: tint)
                .clipShape(RoundedRectangle(cornerRadius: cornerRadius, style: .continuous))
        }
    }
}

/// Refresh acknowledgement drawn as a falling droplet and a single water ring.
/// While idle it is the same calm clockwise arrow used elsewhere.
struct WaterRefreshGlyph: View {
    var isRefreshing: Bool
    var tint: Color = BrandPalette.studioSky
    var idleColor: Color = .secondary
    var fontSize: CGFloat = 12
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if isRefreshing {
            if reduceMotion {
                Image(systemName: "drop.fill")
                    .font(.system(size: fontSize, weight: .semibold))
                    .foregroundStyle(tint)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 20.0)) { context in
                    let phase = context.date.timeIntervalSinceReferenceDate
                        .truncatingRemainder(dividingBy: 0.9) / 0.9
                    ZStack {
                        Ellipse()
                            .stroke(tint.opacity(0.42 * (1 - phase)), lineWidth: 1)
                            .frame(width: 16, height: 6)
                            .offset(y: 5)
                            .scaleEffect(0.55 + 0.55 * phase)
                        Image(systemName: "drop.fill")
                            .font(.system(size: fontSize - 2, weight: .semibold))
                            .foregroundStyle(tint)
                            .offset(y: -3 + 4 * phase)
                            .opacity(0.55 + 0.45 * (1 - phase))
                    }
                    .frame(width: 22, height: 22)
                }
            }
        } else {
            Image(systemName: "arrow.clockwise")
                .font(.system(size: fontSize, weight: .semibold))
                .foregroundStyle(idleColor)
        }
    }
}

/// Concentric water rings behind the vessel while an Agent is waiting for approval.
/// Paused and static under Reduce Motion, and never shown unless attention is needed.
struct WaterAttentionRings: View {
    var active: Bool
    var tint: Color = BrandPalette.warning

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if active {
            if reduceMotion {
                Circle()
                    .strokeBorder(tint.opacity(0.28), lineWidth: 1)
                    .frame(width: 64, height: 64)
            } else {
                TimelineView(.animation(minimumInterval: 1.0 / 14.0)) { context in
                    let base = context.date.timeIntervalSinceReferenceDate
                        .truncatingRemainder(dividingBy: 1.8) / 1.8
                    ZStack {
                        ForEach(0..<2, id: \.self) { index in
                            let phase = (base + Double(index) * 0.5).truncatingRemainder(dividingBy: 1)
                            Circle()
                                .strokeBorder(tint.opacity(0.26 * (1 - phase)), lineWidth: 1)
                                .scaleEffect(0.72 + 0.42 * phase)
                        }
                    }
                }
                .frame(width: 78, height: 78)
            }
        }
    }
}

/// A very light water-line wash at the bottom of the workspace after a page or panel switch.
struct WaterPageWash: View {
    var trigger: Int
    var tint: Color = BrandPalette.studioSky

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if trigger > 0, !reduceMotion {
            KeyframeAnimator(initialValue: 0.0, trigger: trigger) { progress in
                LinearGradient(
                    colors: [
                        .clear,
                        tint.opacity(0.10 * progress),
                        tint.opacity(0.035 * progress)
                    ],
                    startPoint: .top,
                    endPoint: .bottom
                )
                .frame(height: 74)
                .frame(maxWidth: .infinity, alignment: .bottom)
                .offset(y: 12 * (1 - progress))
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            } keyframes: { _ in
                MoveKeyframe(0.0)
                LinearKeyframe(1.0, duration: 0.16)
                LinearKeyframe(0.0, duration: 0.30)
            }
        }
    }
}
