import SwiftUI
import FillCore

/// The two choices are visual preferences. They never change a provider ID,
/// the user's login, the Codex app bundle, or the name used in a ledger.
enum CodexLogo: String, CaseIterable {
    case gpt

    static let appKey = "appearance.codex.logo.in-app.v1"
    static let menuKey = "appearance.codex.logo.menu.v1"
    static let currentAsset = "agent-gpt"
    static let currentMenuAsset = "agent-gpt-menu"
    static func menu(in defaults: UserDefaults = .standard) -> Self { .gpt }

    var title: String { "GPT" }
    var asset: String { Self.currentAsset }
    var menuAsset: String { Self.currentMenuAsset }
}

// Only views representing Codex need to observe a change to this preference.
private struct CodexToolMark: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        Image(CodexLogo.currentAsset)
            .renderingMode(.original)
            .resizable().interpolation(.high).scaledToFit()
            .scaleEffect(1.15)
            .contentTransition(.opacity)
    }
}

#if os(macOS)
struct MenuAgentMark: View {
    let source: DevTaskSource

    var body: some View {
        if let brand = AgentIdentity(source: source.rawValue),
           let image = LiveIslandStatusItemController.menuBarMark(brand, logo: .gpt) {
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
