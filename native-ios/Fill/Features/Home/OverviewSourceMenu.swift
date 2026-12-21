#if os(macOS)
import SwiftUI

/// The native menu measures images at their intrinsic height, even when a
/// mark is scaled to 19 pt. Keep the mark out of its label so choosing an
/// agent never pushes the entire overview down by the bitmap's height.
struct OverviewSourceMenu<Mark: View, Items: View>: View {
    let title: String
    @ViewBuilder var mark: () -> Mark
    @ViewBuilder var items: () -> Items

    var body: some View {
        HStack(spacing: 5) {
            mark()
                .frame(width: 20, height: 20)
                .accessibilityHidden(true)
            Menu(content: items) {
                Text(verbatim: title)
                    .font(.headline)
                    .lineLimit(1).truncationMode(.tail)
                    .contentTransition(.opacity)
            }
            .menuStyle(.borderlessButton)
        }
        .frame(height: 30)
    }
}
#endif
