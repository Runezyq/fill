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

struct WorkspaceSpendingLayout<Summary: View, Chart: View, Days: View>: View {
    let width: CGFloat
    let period: String
    let source: String
    @ViewBuilder let summary: () -> Summary
    @ViewBuilder let chart: () -> Chart
    @ViewBuilder let days: () -> Days

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    private var usesColumns: Bool {
        width > 680 && !dynamicTypeSize.isAccessibilitySize
    }

    private var summaryColumnWidth: CGFloat {
        min(340, max(260, width * 0.36))
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                SectionHeading(title: period, subtitle: nil)
                Label(source, systemImage: "clock.arrow.circlepath")
                    .font(.footnote)
                    .foregroundStyle(.secondary)
                    .lineLimit(2)
            }
            .accessibilityElement(children: .combine)

            if usesColumns {
                HStack(alignment: .top, spacing: 20) {
                    VStack(alignment: .leading, spacing: 12) {
                        summary()
                    }
                    .frame(width: summaryColumnWidth, alignment: .topLeading)

                    chartCard
                        .frame(maxWidth: .infinity, minHeight: 300, alignment: .topLeading)
                }
            } else {
                VStack(alignment: .leading, spacing: 12) {
                    summary()
                }
                .frame(maxWidth: .infinity, alignment: .leading)

                chartCard
                    .frame(maxWidth: .infinity, minHeight: 220, alignment: .topLeading)
            }

            NativeCard {
                VStack(alignment: .leading, spacing: 12) {
                    SectionHeading(title: "每日明细", subtitle: nil)
                        .accessibilityAddTraits(.isHeader)
                    LazyVStack(alignment: .leading, spacing: 0, pinnedViews: [.sectionHeaders]) {
                        days()
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .accessibilityElement(children: .contain)
        }
        .tint(.indigo)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var chartCard: some View {
        NativeCard {
            chart()
                .frame(maxWidth: .infinity, alignment: .topLeading)
        }
        .accessibilityElement(children: .contain)
    }
}

struct DispatchChecklistRow<Actions: View>: View {
    let id: Int
    let title: String
    let state: String
    let stateSymbol: String
    let stateColor: Color
    let detail: String?
    let isVerified: Bool
    @ViewBuilder let actions: () -> Actions

    @Environment(\.dynamicTypeSize) private var dynamicTypeSize

    var body: some View {
        Group {
            if dynamicTypeSize.isAccessibilitySize {
                VStack(alignment: .leading, spacing: 8) {
                    statusAndTitle
                    if !isVerified {
                        actionArea
                    }
                }
            } else {
                HStack(alignment: .firstTextBaseline, spacing: 10) {
                    statusAndTitle
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !isVerified {
                        actionArea
                            .fixedSize(horizontal: true, vertical: false)
                    }
                }
            }
        }
        .padding(.vertical, 6)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("dispatch-row-\(id)")
    }

    private var statusAndTitle: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Image(systemName: isVerified ? "checkmark.circle.fill" : stateSymbol)
                .symbolRenderingMode(.hierarchical)
                .foregroundStyle(isVerified ? Color.green : stateColor)
                .imageScale(.medium)
                .accessibilityHidden(true)

            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.body)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)

                if !isVerified {
                    Text(state)
                        .font(.footnote.weight(.medium))
                        .foregroundStyle(stateColor)
                }

                if let detail, !detail.isEmpty {
                    Text(detail)
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .fixedSize(horizontal: false, vertical: true)
                }
            }
        }
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(Text(title))
        .accessibilityValue(Text(isVerified ? "已验证" : [state, detail].compactMap { $0 }.joined(separator: "，")))
    }

    private var actionArea: some View {
        HStack(spacing: 8) {
            actions()
        }
        .controlSize(.small)
        .buttonStyle(.bordered)
        .tint(.indigo)
    }
}
