#if os(macOS)
import AppKit
import SwiftUI

/// Display each source image at its preview size without mutating shared assets.
struct AgentSegments<Value: Hashable>: View {
    struct Item: Identifiable {
        let value: Value
        let label: String
        let image: NSImage?
        var id: Value { value }
    }

    let items: [Item]
    @Binding var selection: Value
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GlassSelectionRail(items: items, selection: $selection,
                           compact: true, horizontalPadding: 13, title: { Text(verbatim: $0.label) }) { item in
            HStack(spacing: 6) {
                if let image = item.image {
                    Image(nsImage: image)
                        .renderingMode(image.isTemplate ? .template : .original)
                        .resizable().interpolation(.high).scaledToFit()
                        .frame(width: 16, height: 16)
                        .accessibilityHidden(true)
                }
                Text(verbatim: item.label)
            }
        }
    }
}
#endif
