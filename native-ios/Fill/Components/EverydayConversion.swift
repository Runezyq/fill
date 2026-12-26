#if os(macOS)
import SwiftUI
import FillCore

/// Keep the professional reading in the cycle. The selected reference is
/// independent for tokens and dollars, and never changes the actual total.
struct EverydayConversionChip<Reading: View>: View {
    let mode: EverydayConversionPool.Mode
    @ViewBuilder let reading: () -> Reading
    @AppStorage("experience.conversion-pool.tokens.v1") private var tokenIndex = 0
    @AppStorage("experience.conversion-pool.api.v1") private var costIndex = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var hovered = false

    private var index: Binding<Int> {
        switch mode {
        case .tokens: $tokenIndex
        case .apiUSD: $costIndex
        }
    }

    var body: some View {
        let english = AppLocalization.isEnglish()
        let pool = EverydayConversionPool.items(for: mode, english: english)
        if pool.isEmpty {
            reading()
        } else {
            let position = (1...pool.count).contains(index.wrappedValue) ? index.wrappedValue : 0
            let item = position == 0 ? nil : pool[position - 1]
            Button {
                withAnimation(reduceMotion ? nil : .snappy(duration: 0.24)) {
                    index.wrappedValue = (position + 1) % (pool.count + 1)
                }
            } label: {
                HStack(spacing: 8) {
                    if let item {
                        HStack(spacing: 6) {
                            Image(item.assetName)
                                .renderingMode(.template)
                                .resizable()
                                .scaledToFit()
                                .frame(width: 13.5, height: 13.5)
                                .foregroundStyle(BrandPalette.ink.opacity(hovered ? 0.90 : 0.68))
                                .accessibilityHidden(true)
                            Text(verbatim: item.headline)
                                .font(.caption.weight(.medium))
                                .foregroundStyle(hovered ? BrandPalette.ink : .secondary)
                                .lineLimit(1)
                                .contentTransition(reduceMotion ? .identity : .opacity)
                        }
                    } else {
                        reading()
                    }
                    Spacer(minLength: 4)
                    HStack(spacing: 3) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 9.5, weight: .semibold))
                        Text(position == 0 ? LocalizedStringKey("生活换算")
                             : (position == pool.count ? LocalizedStringKey("原读数") : LocalizedStringKey("换一个")))
                            .font(.caption2.weight(.medium))
                    }
                    .foregroundStyle(hovered ? BrandPalette.ink : BrandPalette.studioSky)
                    .padding(.horizontal, 7)
                    .padding(.vertical, 2.5)
                    .background(
                        (hovered ? BrandPalette.studioSky.opacity(0.14) : Color.primary.opacity(0.045)),
                        in: Capsule()
                    )
                    .overlay {
                        Capsule().strokeBorder(BrandPalette.studioSky.opacity(0.20), lineWidth: 0.6)
                    }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.vertical, 1)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .onHover { hovered = $0 }
            .help((item.map { $0.detail + " · " } ?? "") + (english ? "Click to cycle through comparisons and the original reading" : "点按切换生活换算，再点可回到原读数"))
            .accessibilityIdentifier("overview.conversion-pool")
        }
    }
}
#endif
