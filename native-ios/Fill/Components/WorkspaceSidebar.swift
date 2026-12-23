#if os(macOS)
import SwiftUI
import FillCore

/// Serene porcelain-ink workspace backdrop derived straight from Fill's official App Icon (QuotaLedgerIcon.icon).
struct WorkspaceAtmosphereBackdrop: View {
    let page: Int
    @Environment(\.colorScheme) private var scheme

    var body: some View {
        ZStack {
            BrandPalette.paper
            if scheme == .dark {
                RadialGradient(
                    colors: [Color(red: 0.137, green: 0.165, blue: 0.227).opacity(0.42), .clear],
                    center: .top,
                    startRadius: 20,
                    endRadius: 560
                )
            }
        }
        .ignoresSafeArea()
    }
}

/// Unified functional workspace emblems:
/// - Page 0 (Overview) uses Fill's authentic `FillMark(remaining:)` logo (100% matching the external App Icon!).
/// - Other pages use crisp Apple SF Symbols calibrated to Fill's porcelain-ink palette inside a soft squircle container,
///   ensuring instant recognition and native macOS optical harmony without crude custom wireframes.
struct WorkspaceVesselEmblem: View {
    let page: Int
    var remaining: Double? = nil
    var emptyWhenUnknown: Bool = false
    var active: Bool = false
    var attention: Bool = false
    var size: CGFloat = 28

    @Environment(\.colorScheme) private var scheme

    private var isLowQuota: Bool {
        guard let remaining, remaining.isFinite else { return false }
        return remaining <= 20
    }

    private var symbolName: String {
        switch page {
        case 4, 5: return attention ? "exclamationmark.triangle" : "waveform.path.ecg"
        case 11:   return "person.2"
        case 10:   return "square.and.arrow.up"
        case 1:    return "calendar"
        case 3:    return "slider.horizontal.3"
        default:   return "drop"
        }
    }

    private var symbolColor: Color {
        if attention || (page == 0 && isLowQuota) { return BrandPalette.warning }
        if (page == 4 || page == 5) && active { return BrandPalette.signal }
        return BrandPalette.brandInk
    }

    var body: some View {
        if page == 0 {
            FillMark(remaining: emptyWhenUnknown ? remaining : (remaining ?? 68))
                .foregroundStyle(symbolColor)
                .frame(width: size, height: size)
                .accessibilityHidden(true)
        } else {
            let radius = size * 0.28
            ZStack {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .fill(
                        attention
                            ? BrandPalette.warning.opacity(scheme == .dark ? 0.16 : 0.11)
                            : BrandPalette.brandTileFill.opacity(scheme == .dark ? 0.85 : 0.95)
                    )
                Image(systemName: symbolName)
                    .font(.system(size: size * 0.46, weight: .medium))
                    .foregroundStyle(symbolColor)
            }
            .frame(width: size, height: size)
            .overlay {
                RoundedRectangle(cornerRadius: radius, style: .continuous)
                    .strokeBorder(
                        attention
                            ? BrandPalette.warning.opacity(0.32)
                            : BrandPalette.brandInk.opacity(scheme == .dark ? 0.16 : 0.10),
                        lineWidth: 0.75
                    )
            }
            .accessibilityHidden(true)
        }
    }
}

/// Clean macOS native page masthead with generous breathing room, authentic symbol, plain Chinese title, and trailing controls.
struct WorkspacePageMasthead<Trailing: View>: View {
    let page: Int
    let title: LocalizedStringKey
    let subtitle: String?
    var showsSymbol: Bool = true
    var remaining: Double? = nil
    var active: Bool = false
    var attention: Bool = false
    @ViewBuilder var trailing: () -> Trailing

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(alignment: .center, spacing: 14) {
                identityCluster
                Spacer(minLength: 16)
                HStack(spacing: 8) { trailing() }
                    .fixedSize(horizontal: true, vertical: false)
            }
            VStack(alignment: .leading, spacing: 10) {
                identityCluster
                HStack(spacing: 8) { trailing() }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var identityCluster: some View {
        HStack(alignment: .center, spacing: 12) {
            if showsSymbol {
                WorkspaceVesselEmblem(
                    page: page,
                    remaining: remaining,
                    active: active,
                    attention: attention,
                    size: 34
                )
            }
            VStack(alignment: .leading, spacing: 2.5) {
                Text(title)
                    .font(.system(size: 20, weight: .semibold, design: .default))
                    .foregroundStyle(BrandPalette.ink)
                    .lineLimit(1)
                if let subtitle, !subtitle.isEmpty {
                    Text(verbatim: AppLocalization.localize(subtitle))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
        }
    }
}

/// Native macOS integrated titlebar navigation with proper traffic-light midline alignment and safe margins:
/// - Aligned directly to the top traffic-light band (zero orphaned gap, 90pt left safe clearance, 30pt right safe margin)
/// - Functional tabs and Settings button only (zero decorative logo buttons, zero non-functional status pills)
struct WorkspaceSidebar: View {
    @Environment(TelemetryHub.self) private var hub
    let page: Int
    let showLedger: Bool
    let navigate: (Int) -> Void
    @State private var hovered: Int?
    @FocusState private var focus: Int?
    @Namespace private var activeRail
    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.colorSchemeContrast) private var contrast

    private var hasPendingAttention: Bool {
        guard let phase = hub.progress.activeTaskState?.phase else { return false }
        return phase == .waitingForApproval || phase == .waitingForInput
    }

    var body: some View {
        ZStack {
            // Centered clean functional navigation tabs only (zero decorative logo button, zero fake status buttons)
            HStack(spacing: 4) {
                tabItem(0, "概览", "⌘1")
                if ModuleLibrary.shared.activity {
                    tabItem(4, "活动", "⌘2")
                        .accessibilityIdentifier("sidebar.live-progress")
                } else if ModuleLibrary.shared.features.contains("calendar") {
                    tabItem(5, "日历", "⌘3")
                }
                if ModuleLibrary.shared.accounts {
                    tabItem(11, "账号", "⌘6")
                        .accessibilityIdentifier("sidebar.multi-account")
                }
                if ModuleLibrary.shared.sharing {
                    tabItem(10, "分享", "⌘4")
                        .accessibilityIdentifier("sidebar.github-card")
                }
                if showLedger {
                    tabItem(1, "账本", "⌘5")
                        .accessibilityIdentifier("sidebar.subscriptions")
                }
            }

            HStack(spacing: 0) {
                Spacer(minLength: 90)

                // Trailing functional controls ONLY: pending approval action (only when needed) + Settings
                HStack(spacing: 10) {
                    if ModuleLibrary.shared.activity && hasPendingAttention && page != 4 {
                        Button { navigate(4) } label: {
                            HStack(spacing: 6) {
                                Circle()
                                    .fill(BrandPalette.warning)
                                    .frame(width: 6, height: 6)
                                Text("去审批")
                                    .font(.caption.weight(.semibold))
                                    .foregroundStyle(BrandPalette.warning)
                            }
                            .padding(.horizontal, 11)
                            .frame(height: 28)
                            .background(BrandPalette.warning.opacity(scheme == .dark ? 0.16 : 0.10), in: Capsule())
                        }
                        .buttonStyle(WorkspacePressStyle())
                        .help("查看等待审批的任务")
                    }

                    let settingsActive = page == 3
                    Button { navigate(3) } label: {
                        SidebarGlyph(name: "slider.horizontal.3", page: page, active: settingsActive)
                            .foregroundStyle(settingsActive ? BrandPalette.pillActiveInk : BrandPalette.ink.opacity(hovered == 3 ? 0.95 : 0.68))
                            .frame(width: 29, height: 29)
                            .background {
                                if settingsActive {
                                    Circle().fill(BrandPalette.pillActiveFill)
                                } else {
                                    Circle().fill(Color.primary.opacity(hovered == 3 ? 0.10 : 0.045))
                                }
                            }
                    }
                    .buttonStyle(WorkspacePressStyle())
                    .onHover { over in
                        if over { hovered = 3 } else if hovered == 3 { hovered = nil }
                    }
                    .help("设置（⌘,）")
                    .accessibilityLabel("设置")
                    .accessibilityAddTraits(settingsActive ? .isSelected : [])
                    .accessibilityIdentifier("sidebar.settings")
                }
                .padding(.trailing, 30)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 50)
        .padding(.top, 2)
        .onDisappear { hovered = nil }
        .animation(reduceMotion ? nil : FillMotion.selectionSpring, value: page)
    }

    private func moveFocus(from id: Int, by step: Int) -> KeyPress.Result {
        let modules = ModuleLibrary.shared
        let activity = modules.activity ? 4 : modules.features.contains("calendar") ? 5 : nil
        let ids = [0, activity, modules.accounts ? 11 : nil, modules.sharing ? 10 : nil,
                   showLedger ? 1 : nil, 3].compactMap { $0 }
        guard let index = ids.firstIndex(of: id), ids.indices.contains(index + step) else { return .ignored }
        let next = ids[index + step]
        focus = next
        navigate(next)
        return .handled
    }

    private func tabItem(_ id: Int, _ title: LocalizedStringKey, _ shortcut: String) -> some View {
        let active = page == id || (id == 4 && page == 5 && ModuleLibrary.shared.activity)
        return Button { navigate(id) } label: {
            HStack(spacing: 5) {
                Text(title)
                    .font(.system(size: 13.5, weight: active ? .semibold : .medium, design: .default))
                    .foregroundStyle(active ? BrandPalette.ink : BrandPalette.ink.opacity(hovered == id ? 0.88 : 0.58))
                    .lineLimit(1)
                if id == 4 && hub.progress.isActive {
                    Circle()
                        .fill(hasPendingAttention ? BrandPalette.warning : BrandPalette.signal)
                        .frame(width: 5.5, height: 5.5)
                        .accessibilityHidden(true)
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 29)
            .background {
                if active {
                    ZStack {
                        SelectionLens(radius: 999)
                        Capsule()
                            .fill(scheme == .dark ? Color.white.opacity(0.115) : Color.white)
                            .shadow(color: Color.black.opacity(scheme == .dark ? 0.0 : 0.06), radius: 4, y: 1.5)
                    }
                    .matchedGeometryEffect(id: "sidebar.pill", in: activeRail)
                } else {
                    Capsule()
                        .fill(Color.primary.opacity(hovered == id ? 0.055 : 0))
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(WorkspacePressStyle())
        .focused($focus, equals: id)
        .onKeyPress(.leftArrow) { moveFocus(from: id, by: -1) }
        .onKeyPress(.rightArrow) { moveFocus(from: id, by: 1) }
        .help("\(AppLocalization.tr(shortcut))")
        .accessibilityLabel(Text(title))
        .accessibilityAddTraits(active ? .isSelected : [])
        .onHover { over in
            if over { hovered = id } else if hovered == id { hovered = nil }
        }
    }
}

/// Subtle bounce confirmation when switching directly into Settings.
private struct SidebarGlyph: View {
    let name: String
    let page: Int
    let active: Bool
    @State private var pulse = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(systemName: name)
            .font(.system(size: 13.5, weight: .medium))
            .symbolEffect(.bounce.byLayer, options: .speed(1.32), value: pulse)
            .frame(width: 16, height: 16)
            .onChange(of: page) { _, _ in
                if active && !reduceMotion { pulse &+= 1 }
            }
            .accessibilityHidden(true)
    }
}
#endif
