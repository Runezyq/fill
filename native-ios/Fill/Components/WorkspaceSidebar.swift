#if os(macOS)
import SwiftUI
import FillCore

/// Flat Porcelain Paper (#FBFAF6) / Neutral Obsidian (#151514) workspace canvas aligned with DESIGN.md.
struct WorkspaceAtmosphereBackdrop: View {
    let page: Int

    var body: some View {
        BrandPalette.paper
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

/// Compact single-row 44pt macOS page masthead: 28pt emblem + 17pt title + inline porcelain subtitle + trailing controls.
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
        HStack(alignment: .center, spacing: 12) {
            identityCluster
            Spacer(minLength: 10)
            HStack(spacing: 8) { trailing() }
                .fixedSize(horizontal: true, vertical: false)
        }
        .frame(maxWidth: .infinity, minHeight: WorkspaceMetrics.controlHeight, maxHeight: WorkspaceMetrics.controlHeight, alignment: .leading)
    }

    private var identityCluster: some View {
        HStack(alignment: .center, spacing: 9) {
            if showsSymbol {
                WorkspaceVesselEmblem(
                    page: page,
                    remaining: remaining,
                    active: active,
                    attention: attention,
                    size: 28
                )
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text(title)
                    .font(.system(size: 17, weight: .semibold, design: .default))
                    .foregroundStyle(BrandPalette.ink)
                    .lineLimit(1)
                    .fixedSize(horizontal: true, vertical: false)
                if let subtitle, !subtitle.isEmpty {
                    Text(verbatim: "· " + AppLocalization.localize(subtitle))
                        .font(.callout)
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .truncationMode(.tail)
                }
            }
        }
        .frame(minWidth: 0, alignment: .leading)
    }
}

/// Native macOS unified toolbar segmented rail (`ToolbarItem(placement: .principal)`).
/// Mounting directly inside AppKit's `NSToolbarView` guarantees macOS excludes the pill's
/// exact frame from WindowServer's titlebar drag region, so dragging across tabs switches
/// pages smoothly while dragging empty titlebar space moves the window natively.
struct WorkspaceToolbarRail: View {
    private struct NavItem: Identifiable {
        let id: Int
        let title: LocalizedStringKey
        let shortcut: String
        let accessibilityID: String?
    }

    @Environment(TelemetryHub.self) private var hub
    let page: Int
    let showLedger: Bool
    let navigate: (Int) -> Void

    private var hasPendingAttention: Bool {
        guard let phase = hub.progress.activeTaskState?.phase else { return false }
        return phase == .waitingForApproval || phase == .waitingForInput
    }

    private var navItems: [NavItem] {
        var list: [NavItem] = [
            .init(id: 0, title: "概览", shortcut: "⌘1", accessibilityID: nil)
        ]
        if ModuleLibrary.shared.activity {
            list.append(.init(id: 4, title: "活动", shortcut: "⌘2", accessibilityID: "sidebar.live-progress"))
        }
        if ModuleLibrary.shared.accounts {
            list.append(.init(id: 11, title: "账号", shortcut: "⌘6", accessibilityID: "sidebar.multi-account"))
        }
        if ModuleLibrary.shared.sharing {
            list.append(.init(id: 10, title: "分享", shortcut: "⌘4", accessibilityID: "sidebar.github-card"))
        }
        if showLedger {
            list.append(.init(id: 1, title: "账本", shortcut: "⌘5", accessibilityID: "sidebar.subscriptions"))
        }
        return list
    }

    private var railSelection: Binding<Int> {
        Binding(
            get: {
                if page == 5 && ModuleLibrary.shared.activity { return 4 }
                return page
            },
            set: { next in
                guard next != page else { return }
                navigate(next)
            }
        )
    }

    var body: some View {
        GlassSelectionRail(
            items: navItems,
            selection: railSelection,
            compact: true,
            horizontalPadding: 15,
            accessibilityID: \.accessibilityID,
            helpText: { AppLocalization.tr($0.shortcut) },
            title: { Text($0.title) }
        ) { item in
            Text(item.title)
                .font(.system(size: 13, weight: .medium, design: .default))
                .overlay(alignment: .topTrailing) {
                    if item.id == 4 && hub.progress.isActive {
                        Circle()
                            .fill(hasPendingAttention ? BrandPalette.warning : BrandPalette.signal)
                            .frame(width: 5.5, height: 5.5)
                            .offset(x: 8, y: 1)
                            .accessibilityHidden(true)
                    }
                }
        }
        .fixedSize(horizontal: true, vertical: false)
    }
}

/// Conditional toolbar attention pill shown only when a running agent is blocked waiting for approval.
struct WorkspaceAttentionPill: View {
    @Environment(TelemetryHub.self) private var hub
    @Environment(\.colorScheme) private var scheme
    let page: Int
    let navigate: (Int) -> Void

    private var hasPendingAttention: Bool {
        guard let phase = hub.progress.activeTaskState?.phase else { return false }
        return phase == .waitingForApproval || phase == .waitingForInput
    }

    var body: some View {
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
    }
}

struct WorkspaceSidebar: View {
    let page: Int
    let showLedger: Bool
    let navigate: (Int) -> Void

    var body: some View {
        WorkspaceToolbarRail(page: page, showLedger: showLedger, navigate: navigate)
    }
}
#endif
