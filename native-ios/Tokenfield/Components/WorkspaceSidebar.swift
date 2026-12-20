#if os(macOS)
import SwiftUI
import TokenfieldCore

struct WorkspaceSidebar: View {
    @Environment(TelemetryHub.self) private var hub
    let page: Int
    let showLedger: Bool
    let navigate: (Int) -> Void
    var search: () -> Void = {}
    @State private var hovered: Int?
    @Environment(\.colorScheme) private var scheme
    @Namespace private var activeLens
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                TimelineView(.explicit([Date.distantPast, hub.level?.validUntil ?? Date.distantFuture])) { _ in
                    let level = hub.level?.current(at: Date())
                    let hint = level?.fillLabel ?? "暂无可用的单一额度，查看各工具明细"
                    FillMark(remaining: level?.remaining)
                        .foregroundStyle(scheme == .dark ? Color.white : Color(red: 0.10, green: 0.22, blue: 0.26))
                        .frame(width: 24, height: 24)
                        .help(hint)
                        .accessibilityElement(children: .ignore)
                        .accessibilityLabel(Text(verbatim: hint))
                }
                .frame(width: 26, height: 26)
                Text(verbatim: "盏 · Fill").font(.system(size: 15, weight: .semibold))
                    .lineLimit(1).minimumScaleFactor(0.86).layoutPriority(1)
                Spacer(minLength: 1)
                Button(action: search) {
                    Image(systemName: "magnifyingglass").font(.system(size: 13, weight: .medium)).frame(width: 30, height: 30)
                        .foregroundStyle(scheme == .dark ? Color.white : Color.black.opacity(0.84))
                        .continuumGlass(in: Circle(), interactive: true)
                }.buttonStyle(WorkspacePressStyle()).help("快速切换 Agent ⇧⌘K")
                 .accessibilityLabel("快速切换 Agent").accessibilityIdentifier("sidebar.search")
            }
            .frame(height: 34).padding(.horizontal, 6).padding(.top, 12).padding(.bottom, 19)
            VStack(spacing: 4) {
                row(0, "概览", "house", "⌘1")
                if ModuleLibrary.shared.activity {
                    row(4, "活动", "waveform.path.ecg", "⌘2")
                        .accessibilityIdentifier("sidebar.live-progress")
                } else if ModuleLibrary.shared.features.contains("calendar") {
                    row(5, "日历", "calendar", "⌘3")
                }
                if showLedger {
                    row(1, "账本", "wallet.pass", "⌘5")
                        .accessibilityIdentifier("sidebar.subscriptions")
                }
                if ModuleLibrary.shared.sharing {
                    row(10, "分享", "square.and.arrow.up", "⌘4")
                        .accessibilityIdentifier("sidebar.github-card")
                }
            }
            Spacer(minLength: 28)
            if ModuleLibrary.shared.activity && hub.progress.isActive {
                Button { navigate(4) } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            if let source = hub.progress.activeSources.first {
                                ToolMark(id: source.rawValue, size: 20)
                                Text(verbatim: source.displayName).font(.callout.weight(.medium)).lineLimit(1)
                            } else { Text("当前任务").font(.callout) }
                        }
                        Text(LocalizedStringKey(hub.progress.activityStepLabel)).font(.callout)
                            .foregroundStyle(.secondary).lineLimit(2).multilineTextAlignment(.leading)
                    }.padding(.horizontal, 10).padding(.vertical, 14)
                }.buttonStyle(WorkspacePressStyle())
            }
            Divider().padding(.horizontal, 10).padding(.bottom, 9)
            if ModuleLibrary.shared.accounts {
                row(11, "账号", "person.2", "⌘6").accessibilityIdentifier("sidebar.multi-account")
            }
            row(3, "设置", "gearshape", "⌘,")
        }
        .padding(.horizontal, 10).padding(.bottom, 14)
        .animation(TokenfieldMotion.selection(reduceMotion: reduceMotion), value: page)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func row(_ id: Int, _ title: LocalizedStringKey, _ symbol: String, _ shortcut: String) -> some View {
        let active = page == id || (id == 4 && page == 5)
        return Button { navigate(id) } label: {
            HStack(spacing: 11) {
                Image(systemName: symbol).symbolVariant(active ? .fill : .none)
                    .contentTransition(reduceMotion ? .opacity : .symbolEffect(.replace))
                    .font(.system(size: 14, weight: .medium)).frame(width: 18)
                Text(title).font(.system(size: 14, weight: .medium)).lineLimit(1)
                Spacer(minLength: 2)
                if id == 4 && hub.progress.isActive {
                    Text("\(hub.progress.totalActiveCount)").font(.callout.monospacedDigit())
                        .foregroundStyle(BrandPalette.accent)
                } else if hovered == id {
                    Text(verbatim: shortcut).font(.caption).foregroundStyle(.secondary)
                }
            }
            .animation(TokenfieldMotion.interactive(reduceMotion: reduceMotion), value: hovered == id)
            .foregroundStyle(Color.primary.opacity(active ? 1 : 0.88))
            .frame(height: 36).padding(.horizontal, 10)
            .background {
                if active {
                    SelectionLens(radius: 13)
                        .matchedGeometryEffect(id: "sidebar.page", in: activeLens)
                } else {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(Color.primary.opacity(hovered == id ? 0.05 : 0))
                        .animation(TokenfieldMotion.interactive(reduceMotion: reduceMotion), value: hovered == id)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(WorkspacePressStyle()).accessibilityAddTraits(active ? .isSelected : [])
        .onHover { over in
            if over { hovered = id } else if hovered == id { hovered = nil }
        }
    }
}
#endif
