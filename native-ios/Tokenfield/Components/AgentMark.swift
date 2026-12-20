import SwiftUI
import TokenfieldCore

/// The two choices are visual preferences. They never change a provider ID,
/// the user's login, the Codex app bundle, or the name used in a ledger.
enum CodexLogo: String, CaseIterable {
    case classic
    case gpt

    static let appKey = "appearance.codex.logo.in-app.v1"
    static let menuKey = "appearance.codex.logo.menu.v1"
    static func menu(in defaults: UserDefaults = .standard) -> Self {
        defaults.string(forKey: menuKey).flatMap(Self.init(rawValue:)) ?? .classic
    }

    var title: String { self == .classic ? "旧版 Codex" : "GPT" }
    var asset: String { self == .classic ? AgentIdentity.codex.asset : "agent-gpt" }
    var menuAsset: String { self == .classic ? asset : "agent-gpt-menu" }
}

// Only views representing Codex need to observe a change to this preference.
private struct CodexToolMark: View {
    @AppStorage(CodexLogo.appKey) private var logo = CodexLogo.classic
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(logo.asset)
            .renderingMode(.original)
            .resizable().interpolation(.high).scaledToFit()
            .scaleEffect(1.15)
            .contentTransition(.opacity)
            .animation(TokenfieldMotion.selection(reduceMotion: reduceMotion), value: logo)
    }
}

struct CodexLogoPicker: View {
    var menu = false
    @AppStorage(CodexLogo.appKey) private var appLogo = CodexLogo.classic
    @AppStorage(CodexLogo.menuKey) private var menuLogo = CodexLogo.classic

    private func preview(_ logo: CodexLogo) -> Image {
        #if os(macOS)
        if menu, let image = LiveIslandStatusItemController.menuBarMark(.codex, logo: logo) {
            return Image(nsImage: image).renderingMode(.template)
        }
        #endif
        return Image(logo.asset).renderingMode(.original)
    }

    var body: some View {
        let label: LocalizedStringKey = menu ? "Codex 菜单栏图标" : "Codex 应用内图标"
        HStack(spacing: 12) {
            Text(label)
            Spacer(minLength: 0)
            CohesiveSegmentedBar(
                items: CodexLogo.allCases.map { .init($0, $0.title, preview: preview($0)) },
                selection: menu ? $menuLogo : $appLogo, expandsHorizontally: true, label: label, compact: true
            )
            #if os(macOS)
            .frame(width: 262)
            #else
            .frame(maxWidth: 235)
            #endif
            .accessibilityIdentifier(menu ? "settings.codex.logo.menu" : "settings.codex.logo.app")
        }
    }
}

#if os(macOS)
struct MenuAgentMark: View {
    let source: DevTaskSource
    @AppStorage(CodexLogo.menuKey) private var logo = CodexLogo.classic

    var body: some View {
        if let brand = AgentIdentity(source: source.rawValue),
           let image = LiveIslandStatusItemController.menuBarMark(brand, logo: logo) {
            Image(nsImage: image).renderingMode(.template).accessibilityHidden(true)
        }
    }
}
#endif

/// Native app icons contain their own backgrounds. Bare provider marks need a light backing.
struct ToolMark: View {
    let id: String
    var size: CGFloat

    var body: some View {
        Group {
            if let brand = AgentIdentity(source: id) {
                switch brand {
                case .codex:
                    CodexToolMark()
                case .deepSeekHarness, .antigravity, .opencode:
                    Image(brand.asset).resizable().interpolation(.high).scaledToFit().scaleEffect(1.15)
                case .cursor, .workbuddy:
                    Image(brand.asset).resizable().interpolation(.high).scaledToFit()
                default:
                    Image(brand.asset).resizable().interpolation(.high).scaledToFit()
                        .padding(size * 0.15)
                        .background(.white, in: RoundedRectangle(cornerRadius: size * 0.23, style: .continuous))
                }
            } else {
                // Unknown agents use text. Never assign another product’s logo.
                let label = id.split(whereSeparator: { $0 == ":" || $0 == "/" }).last.map(String.init) ?? id
                Text(verbatim: String(label.prefix(2)).uppercased())
                    .font(.system(size: size * 0.42, weight: .semibold))
                    .frame(width: size, height: size)
                    .background(.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: size * 0.24))
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}
