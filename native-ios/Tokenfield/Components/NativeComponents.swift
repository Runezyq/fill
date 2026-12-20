import SwiftUI
import TokenfieldCore

enum NativeFormat {
    static func money(_ amount: Double, currency: Currency = .cny) -> String {
        money(amount, displayCurrency: DisplayCurrency(currency: currency))
    }

    static func money(_ amount: Double, displayCurrency: DisplayCurrency) -> String {
        guard amount.isFinite else { return "超出显示范围" }
        if amount.isFinite, amount >= 1e15 {
            return displayCurrency.resolvedSymbol + amount.formatted(.number.notation(.scientific).precision(.significantDigits(1...6)).locale(Locale(identifier: "zh_CN")))
        }
        let maxFraction = displayCurrency.zeroFractionDigits ? 0 : 2
        return displayCurrency.resolvedSymbol + amount.formatted(.number.precision(.fractionLength(0...maxFraction)).locale(Locale(identifier: "zh_CN")))
    }

    static func displayMoney(cny amount: Double, settings: AppSettings) -> String {
        let converted = Finance.convertFromCNY(amount, to: settings.effectiveDisplayCurrency, settings: settings)
        let text = money(converted.amount, displayCurrency: converted.currency)
        return converted.isFallbackUSD ? "\(text) (USD)" : text
    }

    static func displayMoney(usd amount: Double, settings: AppSettings) -> String {
        let converted = Finance.convertFromUSD(amount, to: settings.effectiveDisplayCurrency, settings: settings)
        let text = money(converted.amount, displayCurrency: converted.currency)
        return converted.isFallbackUSD ? "\(text) (USD)" : text
    }

    static func convertedMoney(_ amount: Double, currency: Currency, settings: AppSettings) -> String {
        let converted = Finance.convertToDisplay(amount, from: currency, to: settings.effectiveDisplayCurrency, settings: settings)
        let text = money(converted.amount, displayCurrency: converted.currency)
        return converted.isFallbackUSD ? "\(text) (USD)" : text
    }

    static func progressValue(numerator: Double, denominator: Double) -> Double? {
        guard !numerator.isNaN, !denominator.isNaN,
              numerator.isFinite || denominator.isFinite else { return nil }
        return min(1, max(0, denominator > 0 ? numerator / denominator : 1))
    }

    static func color(_ hex: String) -> Color {
        let value = UInt64(hex.replacingOccurrences(of: "#", with: ""), radix: 16) ?? 0x6E6E6E
        return Color(red: Double((value >> 16) & 255) / 255, green: Double((value >> 8) & 255) / 255, blue: Double(value & 255) / 255)
    }
}

struct ProviderBadge: View {
    let provider: Provider
    var size: CGFloat = 36
    private let assetKeys = ["chatgpt", "claude", "gemini", "deepseek", "kimi", "glm", "qwen", "doubao", "minimax"]

    var body: some View {
        Group {
            if assetKeys.contains(provider.key) {
                Image(provider.key).resizable().scaledToFit().padding(6)
            } else {
                Text(String(provider.name.prefix(1))).font(.headline).foregroundStyle(NativeFormat.color(provider.color))
            }
        }
        .frame(width: size, height: size)
        .background(Color.white.opacity(0.9), in: RoundedRectangle(cornerRadius: size * 0.28))
        .accessibilityHidden(true)
    }
}

struct NativeCard<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(alignment: .leading, spacing: 16) { content }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(NativeLayoutMetrics.cardInset)
            .modifier(NativeSurfaceStyle(kind: .content,
                minimumRadius: NativeLayoutMetrics.cardRadius, inset: NativeLayoutMetrics.cardInset))
    }
}

enum NativeLayoutMetrics {
    #if os(iOS)
    static let cardRadius: CGFloat = 28
    static let cardInset: CGFloat = 16
    static let pageInset: CGFloat = 16
    static let expandedActions = true
    #else
    static let cardRadius: CGFloat = 16
    static let cardInset: CGFloat = 20
    static let pageInset: CGFloat = 24
    static let expandedActions = false
    #endif
    static let controlRadius: CGFloat = 12
    static let barRadius: CGFloat = 28
    static let barInset: CGFloat = 12
}

private struct NativeActionCornerKey: EnvironmentKey {
    static let defaultValue = NativeLayoutMetrics.controlRadius
}
private struct NativeToolbarActionKey: EnvironmentKey {
    static let defaultValue = false
}
extension EnvironmentValues {
    var nativeActionCornerRadius: CGFloat {
        get { self[NativeActionCornerKey.self] }
        set { self[NativeActionCornerKey.self] = newValue }
    }
    var nativeToolbarAction: Bool {
        get { self[NativeToolbarActionKey.self] }
        set { self[NativeToolbarActionKey.self] = newValue }
    }
}

private struct NativeSurfaceRadii: Equatable {
    var topLeading: CGFloat = 28
    var bottomLeading: CGFloat = 28
    var bottomTrailing: CGFloat = 28
    var topTrailing: CGFloat = 28

    var shape: UnevenRoundedRectangle {
        UnevenRoundedRectangle(topLeadingRadius: topLeading, bottomLeadingRadius: bottomLeading,
            bottomTrailingRadius: bottomTrailing, topTrailingRadius: topTrailing, style: .continuous)
    }
    #if os(iOS)
    @available(iOS 27, *)
    init(geometry: GeometryProxy, minimum: CGFloat) {
        let radii = geometry.concentricCornerRadii
        topLeading = max(minimum, radii?.topLeading ?? minimum)
        bottomLeading = max(minimum, radii?.bottomLeading ?? minimum)
        bottomTrailing = max(minimum, radii?.bottomTrailing ?? minimum)
        topTrailing = max(minimum, radii?.topTrailing ?? minimum)
    }
    #endif
    init() {}
}

/// Publishes the drawn surface to its contents so nested controls resolve the
/// same corner centers. Its background measures the enclosing system container,
/// outside that publication, preventing a self-referential geometry update.
struct NativeSurfaceStyle: ViewModifier {
    enum Kind: Equatable { case content, floatingControls }
    let kind: Kind
    let minimumRadius: CGFloat
    let inset: CGFloat
    @Environment(\.colorScheme) private var scheme
    @Environment(\.colorSchemeContrast) private var contrast
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency
    @State private var resolvedRadii = NativeSurfaceRadii()

    @ViewBuilder func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 27, *) {
            content
                .environment(\.nativeActionCornerRadius, max(0, minimumRadius - inset))
                .containerShape(resolvedRadii.shape)
                .background {
                    background(in: resolvedRadii.shape)
                        .onGeometryChange(for: NativeSurfaceRadii.self) { geometry in
                            NativeSurfaceRadii(geometry: geometry, minimum: minimumRadius)
                        } action: { resolvedRadii = $0 }
                }
                .overlay {
                    if kind == .content { resolvedRadii.shape.strokeBorder(outline, lineWidth: 1) }
                }
        } else if #available(iOS 26, *) {
            content
                .environment(\.nativeActionCornerRadius, max(0, minimumRadius - inset))
                .containerShape(RoundedRectangle(cornerRadius: minimumRadius, style: .continuous))
                .background {
                    background(in: ConcentricRectangle(corners: .concentric(minimum: .fixed(minimumRadius))))
                }
                .overlay {
                    if kind == .content {
                        ConcentricRectangle(corners: .concentric(minimum: .fixed(minimumRadius)))
                            .stroke(outline, lineWidth: 1)
                    }
                }
        } else {
            fallback(content)
        }
        #else
        fallback(content)
        #endif
    }

    private var outline: Color { Color.primary.opacity(contrast == .increased ? 0.35 : 0.1) }

    private func fallback(_ content: Content) -> some View {
        let shape = RoundedRectangle(cornerRadius: minimumRadius, style: .continuous)
        #if os(macOS)
        if kind == .content {
            let fill: Color = reduceTransparency
                ? Color.nativeCardBackground
                : (scheme == .dark ? Color.white.opacity(0.068) : Color.white.opacity(0.84))
            return AnyView(
                content
                    .environment(\.nativeActionCornerRadius, max(0, minimumRadius - inset))
                    .containerShape(shape)
                    .background(fill, in: shape)
                    .overlay {
                        shape.strokeBorder(
                            LinearGradient(
                                colors: [
                                    Color.white.opacity(scheme == .dark ? 0.16 : 0.88),
                                    Color.primary.opacity(contrast == .increased ? 0.24 : (scheme == .dark ? 0.08 : 0.085))
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            ),
                            lineWidth: contrast == .increased ? 1.2 : 0.85
                        )
                        .allowsHitTesting(false)
                    }
                    .shadow(
                        color: Color.black.opacity(scheme == .dark ? 0.22 : 0.042),
                        radius: 10,
                        y: 3
                    )
            )
        }
        #endif
        return AnyView(
            content
                .environment(\.nativeActionCornerRadius, max(0, minimumRadius - inset))
                .containerShape(shape)
                .background { background(in: shape) }
                .overlay { if kind == .content { shape.strokeBorder(outline, lineWidth: 1) } }
        )
    }

    @ViewBuilder private func background<S: Shape>(in shape: S) -> some View {
        if reduceTransparency {
            shape.fill(Color.nativeCardBackground)
        } else {
            if #available(macOS 26, iOS 26, *) {
                Color.clear.glassEffect(.regular, in: shape)
            } else {
                shape.fill(.ultraThinMaterial)
            }
        }
    }
}

struct NativeSectionTitle: View {
    let title: String
    var body: some View {
        Text(title).font(.headline).frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct NativeControlGroup<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        // Content controls use standard surfaces; system navigation owns Liquid Glass.
        content
    }
}

/// One set of native metrics for content actions. Toolbars and navigation rows
/// retain the system's own presentation instead of inheriting content styling.
private struct ActionControlMetrics: ViewModifier {
    @Environment(\.nativeActionCornerRadius) private var minimumRadius
    @State private var resolvedRadius = NativeLayoutMetrics.controlRadius
    @ViewBuilder func body(content: Content) -> some View {
        #if os(macOS)
        content.font(.body.weight(.medium))
            .buttonBorderShape(.roundedRectangle(radius: 10)).controlSize(.large)
        #else
        if #available(iOS 27, *) {
            content.font(.body.weight(.medium)).controlSize(.regular)
                .buttonBorderShape(.roundedRectangle(radius: resolvedRadius))
                .onGeometryChange(for: CGFloat.self) { geometry in
                    let radii = geometry.concentricCornerRadii
                    let outer = max(max(radii?.topLeading ?? 0, radii?.topTrailing ?? 0),
                                    max(radii?.bottomLeading ?? 0, radii?.bottomTrailing ?? 0))
                    return min(geometry.size.height / 2, max(minimumRadius, outer))
                } action: { resolvedRadius = $0 }
        } else {
            content.font(.body.weight(.medium)).controlSize(.regular)
                .buttonBorderShape(.roundedRectangle(radius: minimumRadius))
        }
        #endif
    }
}

struct PrimaryActionStyle: ViewModifier {
    func body(content: Content) -> some View {
        content.modifier(NativeActionPresentation(prominent: true, tint: BrandPalette.control))
    }
}

struct SecondaryActionStyle: ViewModifier {
    var tint: Color = BrandPalette.control
    func body(content: Content) -> some View {
        content.modifier(NativeActionPresentation(prominent: false, tint: tint))
    }
}

struct DestructiveActionStyle: ViewModifier {
    func body(content: Content) -> some View {
        content.modifier(NativeActionPresentation(prominent: true, tint: .red))
    }
}

private struct NativeActionPresentation: ViewModifier {
    let prominent: Bool
    let tint: Color
    @Environment(\.nativeToolbarAction) private var inToolbar

    @ViewBuilder func body(content: Content) -> some View {
        #if os(iOS)
        if #available(iOS 26, *), inToolbar {
            if prominent {
                content.buttonStyle(.glassProminent).buttonBorderShape(.capsule)
                    .controlSize(.large).font(.body.weight(.medium)).tint(tint)
            } else {
                content.buttonStyle(.glass).buttonBorderShape(.capsule)
                    .controlSize(.large).font(.body.weight(.medium)).tint(tint)
            }
        } else { contentAction(content) }
        #else
        if #available(macOS 26, *) {
            if prominent {
                content
                    .buttonStyle(.glassProminent)
                    .buttonBorderShape(.capsule)
                    .controlSize(.regular)
                    .font(.subheadline.weight(.medium))
                    .tint(tint)
            } else {
                content
                    .buttonStyle(.glass)
                    .buttonBorderShape(.capsule)
                    .controlSize(.regular)
                    .font(.subheadline.weight(.medium))
            }
        } else {
            contentAction(content)
        }
        #endif
    }

    @ViewBuilder private func contentAction(_ content: Content) -> some View {
        if prominent {
            content.buttonStyle(.borderedProminent).modifier(ActionControlMetrics()).tint(tint)
        } else {
            content.buttonStyle(.bordered).modifier(ActionControlMetrics()).tint(tint)
        }
    }
}
