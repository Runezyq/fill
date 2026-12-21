import SwiftUI

struct SettingsSectionHeader: View {
    let title: String
    let symbol: String

    var body: some View {
        Label {
            Text(LocalizedStringKey(title))
                .font(.subheadline.weight(.semibold))
                .foregroundStyle(.primary)
        } icon: {
            Image(systemName: symbol)
                .foregroundStyle(.indigo)
                .imageScale(.medium)
        }
        .textCase(nil)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(.isHeader)
    }
}
