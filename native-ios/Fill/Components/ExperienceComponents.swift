import SwiftUI
import FillCore

/// Uses the offered scene width, including after a fold or live window resize.
struct ExperiencePage<Content: View>: View {
    var maximumWidth: CGFloat = 1160
    @ViewBuilder var content: (CGFloat) -> Content

    var body: some View {
        GeometryReader { geometry in
            let margin = NativeLayoutMetrics.pageInset
            let width = max(0, min(maximumWidth, geometry.size.width - margin * 2))
            ScrollView {
                content(width)
                    .frame(maxWidth: maximumWidth, alignment: .leading)
                    .padding(.horizontal, margin)
                    .padding(.top, 20)
                    .padding(.bottom, 32)
                    .frame(maxWidth: .infinity, alignment: .top)
            }
            .nativeScrollDismissesKeyboard()
        }
        .background { AppBackdrop() }
    }
}

/// Strict equal-width two-column layout with guaranteed column gutter.
private struct EqualTwoColumnLayout: Layout {
    var spacing: CGFloat = 20

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        guard subviews.count >= 2 else {
            return subviews.first?.sizeThatFits(proposal) ?? .zero
        }
        let totalWidth = proposal.width ?? 0
        let colWidth = max(0, floor((totalWidth - spacing) / 2))
        let colProposal = ProposedViewSize(width: colWidth, height: nil)
        let s0 = subviews[0].sizeThatFits(colProposal)
        let s1 = subviews[1].sizeThatFits(colProposal)
        return CGSize(width: totalWidth, height: max(s0.height, s1.height))
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        guard subviews.count >= 2 else {
            subviews.first?.place(at: bounds.origin, anchor: .topLeading, proposal: proposal)
            return
        }
        let colWidth = max(0, floor((bounds.width - spacing) / 2))
        let colProposal = ProposedViewSize(width: colWidth, height: nil)
        subviews[0].place(
            at: CGPoint(x: bounds.minX, y: bounds.minY),
            anchor: .topLeading,
            proposal: colProposal
        )
        subviews[1].place(
            at: CGPoint(x: bounds.minX + colWidth + spacing, y: bounds.minY),
            anchor: .topLeading,
            proposal: colProposal
        )
    }
}

/// Guarantees a true 50/50 split with an exact 20pt gutter when `wide` is true
/// and stacks cleanly into a single column on narrow widths.
struct AdaptiveColumns<Leading: View, Trailing: View>: View {
    let wide: Bool
    var width: CGFloat? = nil
    @ViewBuilder var leading: Leading
    @ViewBuilder var trailing: Trailing
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Group {
            if wide, let width {
                // Page shells already know their content width. Give each column a single width proposal.
                let columnWidth = max(0, (width - 20) / 2)
                HStack(alignment: .top, spacing: 20) {
                    leading.frame(width: columnWidth, alignment: .topLeading)
                    trailing.frame(width: columnWidth, alignment: .topLeading)
                }
            } else if wide {
                EqualTwoColumnLayout(spacing: 20) {
                    leading.frame(minWidth: 0, maxWidth: .infinity, alignment: .topLeading)
                    trailing.frame(minWidth: 0, maxWidth: .infinity, alignment: .topLeading)
                }
            } else {
                VStack(alignment: .leading, spacing: 20) {
                    leading.frame(minWidth: 0, maxWidth: .infinity, alignment: .topLeading)
                    trailing.frame(minWidth: 0, maxWidth: .infinity, alignment: .topLeading)
                }
            }
        }
        .animation(FillMotion.page(reduceMotion: reduceMotion), value: wide)
    }
}

struct PageIntro: View {
    let eyebrow: String
    let title: String
    var detail: String?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(LocalizedStringKey(eyebrow)).font(.subheadline).foregroundStyle(.secondary)
            Text(LocalizedStringKey(title)).font(.title.bold())
                .fixedSize(horizontal: false, vertical: true)
            if let detail {
                Text(LocalizedStringKey(detail)).font(.subheadline).foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.vertical, 6)
    }
}

struct SectionHeading: View {
    let title: String
    var subtitle: String?
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            Text(LocalizedStringKey(title)).font(.title3.weight(.semibold))
            if let subtitle { Text(LocalizedStringKey(subtitle)).font(.caption).foregroundStyle(.secondary) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }
}

/// Restrict number rolling to explicit user actions, and honor Reduce Motion.
struct NativeNumericFeedback: ViewModifier {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func body(content: Content) -> some View {
        content.contentTransition(reduceMotion ? .identity : .numericText())
    }
}
