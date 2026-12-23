import SwiftUI

private struct ReopenWelcomeKey: EnvironmentKey {
    static let defaultValue: (() -> Void)? = nil
}

extension EnvironmentValues {
    var reopenWelcome: (() -> Void)? {
        get { self[ReopenWelcomeKey.self] }
        set { self[ReopenWelcomeKey.self] = newValue }
    }
}

#if os(macOS)
extension EnvironmentValues {
    @Entry var workspaceProvidesMaterial = false
}

/// Sheets and pushed detail screens share a single unbroken surface.
/// Suppress pre-existing page backgrounds inside them to avoid stacking
/// multiple blurs or covering glass with an opaque form.
private struct WorkspaceGlassBacking: View {
    var body: some View {
        Color.clear.continuumGlass(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

extension View {
    func workspaceDetail() -> some View {
        self
            .environment(\.workspaceProvidesMaterial, true)
            .scrollContentBackground(.hidden)
            .background { WorkspaceGlassBacking() }
            .padding(.horizontal, 12)
            .padding(.bottom, 12)
    }
}
#endif

/// One background for the sheet. Native sheets still own focus, dismissal,
/// accessibility and their own resize behavior. Do not warm up offscreen pages.
private struct WorkspaceSurface: ViewModifier {
    @AppStorage(AppLocalization.storageKey) private var appLanguage = "system"

    func body(content: Content) -> some View {
        let localized = content.environment(\.locale, AppLocalization.locale(for: appLanguage))
        #if os(macOS)
        localized
            .environment(\.workspaceProvidesMaterial, true)
            .scrollContentBackground(.hidden)
            .presentationBackground { WorkspaceGlassBacking() }
        #else
        localized
        #endif
    }
}

extension View {
    func workspaceSheet<Panel: View>(
        isPresented: Binding<Bool>, onDismiss: (() -> Void)? = nil,
        @ViewBuilder content: @escaping () -> Panel
    ) -> some View {
        sheet(isPresented: isPresented, onDismiss: onDismiss) {
            content().modifier(WorkspaceSurface())
        }
    }

    func workspaceSheet<Item: Identifiable, Panel: View>(
        item: Binding<Item?>, onDismiss: (() -> Void)? = nil,
        @ViewBuilder content: @escaping (Item) -> Panel
    ) -> some View {
        sheet(item: item, onDismiss: onDismiss) { value in
            content(value).modifier(WorkspaceSurface())
        }
    }

    @ViewBuilder
    func workspaceAction(prominent: Bool = false) -> some View {
        #if os(macOS)
        buttonStyle(ContinuumGlassButtonStyle(prominent: prominent, size: nil))
        #else
        if prominent { buttonStyle(.borderedProminent) }
        else { buttonStyle(.bordered) }
        #endif
    }
}
