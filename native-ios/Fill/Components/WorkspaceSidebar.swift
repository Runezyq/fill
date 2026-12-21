#if os(macOS)
import SwiftUI
import FillCore

struct WorkspaceSidebar: View {
    @Environment(TelemetryHub.self) private var hub
    let page: Int
    let showLedger: Bool
    let navigate: (Int) -> Void
    var search: () -> Void = {}
    @State private var hovered: Int?
    @State private var overTitle = false
    @State private var overSearch = false
    @FocusState private var focus: Int?
    @Namespace private var activeLens
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 5) {
                Button { navigate(0) } label: {
                    HStack(spacing: 5) {
                        TimelineView(.explicit([Date.distantPast, hub.level?.validUntil ?? Date.distantFuture])) { _ in
                            let level = hub.level?.current(at: Date())
                            let hint = level?.fillLabel ?? "暂无可用的单一额度，查看各工具明细"
                            FillMark(remaining: level?.remaining)
                                .foregroundStyle(Color.primary)
                                .frame(width: 24, height: 24)
                                .help(hint)
                                .accessibilityElement(children: .ignore)
                                .accessibilityLabel(Text(verbatim: hint))
                        }
                        .frame(width: 26, height: 26)
                        .rotationEffect(.degrees(overTitle && !reduceMotion ? -7 : 0))
                        .scaleEffect(overTitle && !reduceMotion ? 1.10 : 1)
                        Text(verbatim: "盏 · Fill").font(.system(size: 15, weight: .semibold))
                            .lineLimit(1).minimumScaleFactor(0.86)
                            .foregroundStyle(Color.primary)
                            .offset(x: overTitle && !reduceMotion ? 1.5 : 0)
                    }
                    .frame(height: 32)
                    .contentShape(Rectangle())
                }
                .layoutPriority(1)
                .buttonStyle(WorkspacePressStyle())
                .onHover { overTitle = $0 }
                .animation(FillMotion.interactive(reduceMotion: reduceMotion), value: overTitle)
                .accessibilityHint("返回概览")
                .accessibilityIdentifier("sidebar.home")
                Spacer(minLength: 1)
                if ModuleLibrary.shared.activity {
                    Button(action: search) {
                        Image(systemName: "magnifyingglass").font(.body.weight(.medium))
                            .scaleEffect(overSearch && !reduceMotion ? 1.16 : 1)
                            .rotationEffect(.degrees(overSearch && !reduceMotion ? -9 : 0))
                            .frame(width: 30, height: 30)
                            .foregroundStyle(.primary)
                            .background {
                                Color.clear.continuumGlass(in: Circle(), interactive: !reduceMotion)
                                    .allowsHitTesting(false)
                            }
                            .contentShape(Circle())
                    }
                    .buttonStyle(WorkspacePressStyle())
                    .onHover { overSearch = $0 }
                    .animation(FillMotion.interactive(reduceMotion: reduceMotion), value: overSearch)
                    .help("快速切换 Agent ⇧⌘K")
                    .accessibilityLabel("快速切换 Agent").accessibilityIdentifier("sidebar.search")
                }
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
                }
                .background(Color.primary.opacity(hovered == -1 ? 0.05 : 0), in: RoundedRectangle(cornerRadius: 13))
                .animation(FillMotion.interactive(reduceMotion: reduceMotion), value: hovered == -1)
                .onHover { over in
                    if over { hovered = -1 } else if hovered == -1 { hovered = nil }
                }
                .buttonStyle(WorkspacePressStyle())
            }
            Divider().padding(.horizontal, 10).padding(.bottom, 9)
            if ModuleLibrary.shared.accounts {
                row(11, "账号", "person.2", "⌘6").accessibilityIdentifier("sidebar.multi-account")
            }
            row(3, "设置", "gearshape", "⌘,")
        }
        .padding(.horizontal, 10).padding(.bottom, 14)
        .onDisappear { hovered = nil; overTitle = false; overSearch = false }
        .animation(reduceMotion ? nil : FillMotion.selectionSpring, value: page)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private func moveFocus(from id: Int, by step: Int) -> KeyPress.Result {
        let modules = ModuleLibrary.shared
        let activity = modules.activity ? 4 : modules.features.contains("calendar") ? 5 : nil
        let ids = [0, activity, showLedger ? 1 : nil, modules.sharing ? 10 : nil,
                   modules.accounts ? 11 : nil, 3].compactMap { $0 }
        guard let index = ids.firstIndex(of: id), ids.indices.contains(index + step) else { return .ignored }
        let next = ids[index + step]
        focus = next
        navigate(next)
        return .handled
    }

    private func row(_ id: Int, _ title: LocalizedStringKey, _ symbol: String, _ shortcut: String) -> some View {
        let active = page == id || (id == 4 && page == 5 && ModuleLibrary.shared.activity)
        return Button { navigate(id) } label: {
            HStack(spacing: 11) {
                SidebarGlyph(name: symbol, page: page, active: active)
                    .scaleEffect(hovered == id && !reduceMotion ? 1.13 : 1)
                    .offset(x: hovered == id && !reduceMotion ? 1 : 0)
                    .foregroundStyle(Color.primary.opacity(active || hovered == id ? 1 : 0.82))
                Text(title).font(.body.weight(active ? .semibold : .medium)).lineLimit(1)
                    .offset(x: hovered == id && !reduceMotion ? 2 : 0)
                Spacer(minLength: 2)
                if id == 4 && hub.progress.isActive {
                    Text("\(hub.progress.totalActiveCount)").font(.callout.monospacedDigit())
                        .foregroundStyle(.secondary)
                } else if hovered == id {
                    Text(verbatim: shortcut).font(.caption).foregroundStyle(.secondary)
                        .transition(.opacity)
                }
            }
            .animation(FillMotion.interactive(reduceMotion: reduceMotion), value: hovered == id)
            .foregroundStyle(Color.primary.opacity(active ? 1 : 0.88))
            .frame(height: 36).padding(.horizontal, 10)
            .background {
                if active {
                    SelectionLens(radius: 13)
                        .matchedGeometryEffect(id: "sidebar.page", in: activeLens)
                } else {
                    RoundedRectangle(cornerRadius: 13, style: .continuous)
                        .fill(Color.primary.opacity(hovered == id ? 0.05 : 0))
                        .animation(FillMotion.interactive(reduceMotion: reduceMotion), value: hovered == id)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(WorkspacePressStyle())
        .focused($focus, equals: id)
        .onKeyPress(.upArrow) { moveFocus(from: id, by: -1) }
        .onKeyPress(.downArrow) { moveFocus(from: id, by: 1) }
        .accessibilityLabel(Text(title))
        .accessibilityAddTraits(active ? .isSelected : [])
        .onHover { over in
            if over { hovered = id } else if hovered == id { hovered = nil }
        }
    }
}

/// An ECG has no filled variant. Trigger the incoming glyph explicitly, even
/// for keyboard navigation or two destinations sharing one sidebar item.
private struct SidebarGlyph: View {
    let name: String
    let page: Int
    let active: Bool
    @State private var pulse = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: name)
            .symbolVariant(active ? .fill : .none)
            .font(.body.weight(.medium))
            .symbolEffect(.bounce.byLayer, options: .speed(1.32), value: pulse)
            .frame(width: 18, height: 20)
            .onChange(of: page) { _, _ in
                if active && !reduceMotion { pulse &+= 1 }
            }
            .accessibilityHidden(true)
    }
}
#endif
