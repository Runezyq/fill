import SwiftUI
import FillCore

/// The outline never moves. Only the clipped surface changes height, from the
/// base at 0% to the lip at 100%. A dash, not an empty cup, means unavailable.
struct FillMark: View {
    let remaining: Double?
    var interactive = false
    @State private var impulse = 0
    @State private var dropping = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let known = remaining.flatMap { (0...100).contains($0) ? $0 : nil }
        if interactive, let known, !reduceMotion {
            Button {
                dropping = false
                impulse &+= 1
            } label: {
                // A finite keyframe sequence leaves no clock running when the surface is still.
                KeyframeAnimator(initialValue: 1.0, trigger: impulse) { progress in
                    FillWater(percentage: known, known: true, progress: progress, dropping: dropping)
                        .animation(.spring(duration: 0.51, bounce: 0.12), value: known)
                        .aspectRatio(1, contentMode: .fit)
                        .contentShape(Rectangle())
                } keyframes: { _ in
                    MoveKeyframe(0.0)
                    LinearKeyframe(1.0, duration: 1.05)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel("轻触水面")
            .accessibilityIdentifier("overview.vessel")
            .onChange(of: known) { _, _ in
                dropping = true
                impulse &+= 1
            }
        } else {
            FillWater(percentage: known ?? 0, known: known != nil)
                .animation(reduceMotion ? (interactive ? .linear(duration: 0.2) : nil)
                                        : .spring(duration: 0.51, bounce: 0.12), value: known)
                .transaction { if known == nil { $0.animation = nil } }
                .aspectRatio(1, contentMode: .fit)
                .accessibilityHidden(true)
        }
    }
}

private struct FillWater: View, Animatable {
    var percentage: Double
    let known: Bool
    var progress: Double = 1
    var dropping = false
    var animatableData: Double {
        get { percentage }
        set { percentage = min(100, max(0, newValue)) }
    }

    var body: some View {
        Canvas { canvas, size in
            let unit = min(size.width, size.height) / 100
            canvas.scaleBy(x: unit, y: unit)
            // Drawing with the parent's foreground style also respects increased contrast.
            let impact = dropping ? 0.26 : 0
            if dropping && progress < 1 {
                canvas.fill(FillDrawing.cupWithoutDroplet, with: .foreground)
                var drop = canvas
                if progress < impact {
                    let fall = progress / impact
                    let surface = 64 - 34 * percentage / 100
                    drop.translateBy(x: 0, y: (surface - 14) * fall * fall)
                    drop.opacity = min(1, (1 - fall) * 4)
                } else {
                    drop.opacity = min(1, max(0, (progress - impact) * 3))
                }
                drop.fill(FillDrawing.dropletOnly, with: .foreground)
            } else {
                canvas.fill(FillDrawing.vessel, with: .foreground)
            }
            if known {
                canvas.clip(to: FillDrawing.interior)
                let t = max(0, (progress - impact) / (1 - impact))
                let wave = FillDrawing.water(percentage, ripplePhase: t * 5 * .pi,
                                            rippleAmplitude: 7.5 * (1 - t) * (1 - t) * min(1, t * 18))
                canvas.fill(wave, with: .foreground)
            } else {
                canvas.fill(FillDrawing.unavailable, with: .foreground)
            }
        }
    }
}

enum FillDrawing {
    static let vessel: Path = {
        var p = cupWithoutDroplet
        p.addPath(dropletOnly)
        return p
    }()
    static let dropletOnly: Path = {
        var p = Path()
        p.move(to: .init(x: 50, y: 2))
        p.addCurve(to: .init(x: 50, y: 25), control1: .init(x: 56, y: 8), control2: .init(x: 67, y: 25))
        p.addCurve(to: .init(x: 50, y: 2), control1: .init(x: 33, y: 25), control2: .init(x: 44, y: 8))
        p.closeSubpath()
        return p
    }()
    static let cupWithoutDroplet: Path = {
        var p = Path()
        p.move(to: .init(x: 5, y: 32))
        p.addCurve(to: .init(x: 16, y: 31), control1: .init(x: 4, y: 24), control2: .init(x: 15, y: 23))
        p.addCurve(to: .init(x: 50, y: 70), control1: .init(x: 17, y: 54), control2: .init(x: 32, y: 70))
        p.addCurve(to: .init(x: 84, y: 31), control1: .init(x: 68, y: 70), control2: .init(x: 83, y: 54))
        p.addCurve(to: .init(x: 95, y: 32), control1: .init(x: 85, y: 23), control2: .init(x: 96, y: 24))
        p.addCurve(to: .init(x: 50, y: 81), control1: .init(x: 93, y: 60), control2: .init(x: 75, y: 81))
        p.addCurve(to: .init(x: 5, y: 32), control1: .init(x: 25, y: 81), control2: .init(x: 7, y: 60))
        p.closeSubpath()
        p.addRoundedRect(in: .init(x: 29, y: 87, width: 42, height: 10), cornerSize: .init(width: 5, height: 5))
        return p
    }()
    static let interior: Path = {
        var p = Path()
        p.move(to: .init(x: 21, y: 30))
        p.addCurve(to: .init(x: 50, y: 64), control1: .init(x: 23, y: 52), control2: .init(x: 35, y: 64))
        p.addCurve(to: .init(x: 79, y: 30), control1: .init(x: 65, y: 64), control2: .init(x: 77, y: 52))
        p.closeSubpath()
        return p
    }()
    static let unavailable = Path(roundedRect: CGRect(x: 34, y: 40, width: 32, height: 9), cornerRadius: 4.5)

    static func water(_ percentage: Double) -> Path {
        water(percentage, ripplePhase: 0, rippleAmplitude: 0)
    }

    static func water(_ percentage: Double, ripplePhase: CGFloat, rippleAmplitude: CGFloat) -> Path {
        guard percentage.isFinite, percentage > 0 else { return Path() }
        let clamped = min(100, max(0, percentage))
        let top: CGFloat = 64 - 34 * CGFloat(clamped) / 100
        let baseRipple = min(4, top - 30, 64 - top)
        // Full vessel settles flatter; lower water carries a slightly softer meniscus
        let meniscusFactor: CGFloat = clamped >= 92 ? 0.55 : (clamped <= 20 ? 1.15 : 1.0)
        let calm = baseRipple * meniscusFactor
        let amp = min(7.5, max(0, rippleAmplitude))
        let wave1 = amp * sin(ripplePhase)
        let wave2 = amp * sin(ripplePhase + .pi * 0.85)
        var p = Path()
        p.move(to: .init(x: 20, y: top + wave1 * 0.35))
        p.addCurve(to: .init(x: 80, y: top - wave2 * 0.35),
                   control1: .init(x: 39, y: top - 2 * calm - wave1),
                   control2: .init(x: 61, y: top + 2 * calm + wave2))
        p.addLine(to: .init(x: 80, y: 65))
        p.addLine(to: .init(x: 20, y: 65))
        p.closeSubpath()
        return p
    }

    #if os(macOS)
    /// Preserve alpha, including the space between water and cup. AppKit supplies all colour.
    static func template(_ value: Double?) -> NSImage {
        let result = NSImage(size: NSSize(width: 17, height: 17), flipped: true) { bounds in
            guard let ctx = NSGraphicsContext.current?.cgContext else { return false }
            ctx.saveGState()
            defer { ctx.restoreGState() }
            ctx.scaleBy(x: bounds.width / 100, y: bounds.height / 100)
            ctx.setFillColor(CGColor(gray: 0, alpha: 1))
            ctx.addPath(vessel.cgPath)
            ctx.fillPath()
            if let value, (0...100).contains(value) {
                ctx.addPath(interior.cgPath)
                ctx.clip()
                ctx.addPath(water(value).cgPath)
            } else {
                ctx.addPath(unavailable.cgPath)
            }
            ctx.fillPath()
            return true
        }
        result.isTemplate = true
        return result
    }
    #endif
}

extension QuotaLevel {
    var fillLabel: String {
        let amount = (remaining / 100).formatted(.percent.precision(.fractionLength(0...1)))
        return "\(source) · \(weekly ? "7 天" : "5 小时") 剩余 \(amount)"
    }
}
