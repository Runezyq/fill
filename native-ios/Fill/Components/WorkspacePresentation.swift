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

/// Shared card surface for editor sheets and settings subpages on both platforms.
struct EditorCard<Content: View>: View {
    var title: String? = nil
    var footer: String? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(LocalizedStringKey(title))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 4)
            }
            VStack(alignment: .leading, spacing: 12) {
                content()
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background { ReadingSurface(radius: 16) }
            if let footer {
                Text(LocalizedStringKey(footer))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
        }
    }
}

struct EditorRow<Content: View>: View {
    let title: String
    @ViewBuilder var content: () -> Content

    var body: some View {
        HStack(alignment: .center, spacing: 12) {
            Text(LocalizedStringKey(title))
                .font(.callout)
                .foregroundStyle(.primary)
            Spacer(minLength: 8)
            content()
        }
    }
}

struct EditorScroll<Content: View>: View {
    var maxWidth: CGFloat = 620
    @ViewBuilder var content: () -> Content

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                content()
            }
            .frame(maxWidth: maxWidth, alignment: .leading)
            .padding(.horizontal, 20)
            .padding(.vertical, 18)
            .frame(maxWidth: .infinity)
        }
        .background { AppBackdrop() }
    }
}

struct DetailBodyText: View {
    let text: String
    init(_ text: String) { self.text = text }
    var body: some View {
        Text(LocalizedStringKey(text))
            .font(.callout)
            .foregroundStyle(.secondary)
            .fixedSize(horizontal: false, vertical: true)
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

/// Shared surface for pushed detail screens. The floating back button sits in
/// the top leading corner, so content starts below it and shares one width.
struct DetailPageScaffold<Content: View>: View {
    let title: String
    var subtitle: String? = nil
    var maxWidth: CGFloat = 780
    @ViewBuilder var content: () -> Content

    var body: some View {
        GeometryReader { proxy in
            let width = min(maxWidth, WorkspaceMetrics.width(proxy.size.width))
            ScrollView {
                VStack(alignment: .leading, spacing: 18) {
                    VStack(alignment: .leading, spacing: 5) {
                        Text(LocalizedStringKey(title))
                            .font(.title2.weight(.semibold))
                            .foregroundStyle(BrandPalette.ink)
                        if let subtitle {
                            Text(LocalizedStringKey(subtitle))
                                .font(.callout)
                                .foregroundStyle(.secondary)
                                .fixedSize(horizontal: false, vertical: true)
                        }
                    }
                    content()
                }
                .frame(width: width, alignment: .leading)
                .padding(.top, 56)
                .padding(.bottom, 48)
                .frame(maxWidth: .infinity, alignment: .center)
            }
        }
    }
}

struct DetailSectionCard<Content: View>: View {
    var title: String? = nil
    var footer: String? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                Text(LocalizedStringKey(title))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .padding(.leading, 4)
            }
            VStack(alignment: .leading, spacing: 12) {
                content()
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background { ReadingSurface(radius: 16) }
            if let footer {
                Text(LocalizedStringKey(footer))
                    .font(.caption)
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 4)
            }
        }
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
