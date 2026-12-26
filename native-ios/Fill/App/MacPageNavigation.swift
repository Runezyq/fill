#if os(macOS)
import SwiftUI

enum MacDetailRoute: Hashable {
    case codexApprovalReminders
    case syncFolder
    case pricingCatalog
    case about
    case privacyAndDisclaimer
}

extension EnvironmentValues {
    @Entry fileprivate(set) var fillJumpToTab: WorkspaceJump?
    @Entry var fillOpenDetail: ((MacDetailRoute) -> Void)? = nil
    @Entry var fillCloseDetail: (() -> Void)? = nil
}

/// Keep one stable callback for cached pages. Detail screens are presented
/// separately by the split view and receive their action at the destination.
@MainActor
final class WorkspaceJump {
    private let navigate: (Int) -> Void
    fileprivate init(_ navigate: @escaping (Int) -> Void) { self.navigate = navigate }
    func callAsFunction(_ page: Int) { navigate(page) }
}

/// Keep selection changes local to the sidebar, title and AppKit host. Most
/// switches are between root pages and must not update the navigation path.
@MainActor @Observable
final class WorkspaceSelection {
    @MainActor @Observable
    final class DetailPath {
        var routes: [MacDetailRoute] = []
    }

    private(set) var page = 0
    private(set) var path = DetailPath()

    func select(_ target: Int) {
        // The five top tabs always land on their top-level page. Never restore
        // a previously opened secondary screen on tab switch.
        path = DetailPath()
        if page != target { page = target }
    }

    func restrict(to allowed: Set<Int>) {
        if !allowed.contains(page) { select(0) }
    }
}

/// A split view has one native detail column. Keep one path per page here:
/// a stack inside an embedded NSHostingController can push on the *outer*
/// column, losing its environment and leaving sidebar clicks behind the detail.
struct MacPageStack: View {
    let selection: WorkspaceSelection
    let allowedPages: Set<Int>
    let reduceMotion: Bool
    let onJumpToTab: (Int) -> Void
    let pageBuilder: (Int) -> AnyView
    let detailBuilder: (MacDetailRoute) -> AnyView
    @State private var detailForward = true

    private var detailTransition: AnyTransition {
        guard !reduceMotion else { return .opacity }
        let enterY: CGFloat = detailForward ? 14 : -14
        let exitY: CGFloat = detailForward ? -10 : 10
        return .asymmetric(
            insertion: .opacity.combined(with: .offset(y: enterY)).combined(with: .scale(scale: 0.985, anchor: .center)),
            removal: .opacity.combined(with: .offset(y: exitY)).combined(with: .scale(scale: 0.992, anchor: .center))
        )
    }

    private var detailAnimation: Animation? {
        reduceMotion ? .easeOut(duration: 0.16) : .spring(duration: 0.36, bounce: 0.08)
    }

    var body: some View {
        let routes = selection.path.routes
        ZStack(alignment: .topLeading) {
            PageHost(selection: selection, allowedPages: allowedPages, reduceMotion: reduceMotion,
                     detailPresented: !routes.isEmpty,
                     onJumpToTab: onJumpToTab,
                     openDetail: { next in
                         detailForward = true
                         selection.path.routes.append(next)
                     },
                     pageBuilder: pageBuilder)
                .opacity(routes.isEmpty ? 1 : 0)
                .allowsHitTesting(routes.isEmpty)
                .accessibilityHidden(!routes.isEmpty)
            if let route = routes.last {
                detailBuilder(route)
                    .environment(\.fillJumpToTab, WorkspaceJump(onJumpToTab))
                    .environment(\.fillOpenDetail, { next in
                        detailForward = true
                        selection.path.routes.append(next)
                    })
                    .environment(\.fillCloseDetail, {
                        detailForward = false
                        if !selection.path.routes.isEmpty { selection.path.routes.removeLast() }
                    })
                    .transition(detailTransition)
                    .zIndex(1)
            }
            if !routes.isEmpty {
                Button {
                    detailForward = false
                    if !selection.path.routes.isEmpty { selection.path.routes.removeLast() }
                } label: {
                    Label("返回", systemImage: "chevron.left")
                        .font(.callout.weight(.medium))
                        .padding(.horizontal, 10)
                        .frame(height: 30)
                        .background(.ultraThinMaterial, in: Capsule())
                        .overlay(Capsule().strokeBorder(Color.primary.opacity(0.12), lineWidth: 0.8))
                }
                .buttonStyle(.plain)
                .padding(.leading, 20).padding(.top, 12)
                .transition(.opacity)
                .zIndex(2)
                .accessibilityIdentifier("detail.back")
            }
        }
        .animation(detailAnimation, value: routes)
        .onChange(of: allowedPages) { _, allowed in
            selection.restrict(to: allowed)
        }
        .onChange(of: selection.page) { _, _ in
            detailForward = true
        }
    }
}

private struct PageHost: NSViewControllerRepresentable {
    let selection: WorkspaceSelection
    let allowedPages: Set<Int>
    let reduceMotion: Bool
    let detailPresented: Bool
    let onJumpToTab: (Int) -> Void
    let openDetail: (MacDetailRoute) -> Void
    let pageBuilder: (Int) -> AnyView

    func makeNSViewController(context: Context) -> MacPageContainerViewController {
        let jump = WorkspaceJump(onJumpToTab)
        let open = openDetail
        let controller = MacPageContainerViewController { [pageBuilder] page, activity in
            AnyView(pageBuilder(page)
                .environment(activity)
                .environment(\.fillJumpToTab, jump)
                .environment(\.fillOpenDetail, open))
        }
        controller.show(page: selection.page, reduceMotion: true)
        return controller
    }

    func updateNSViewController(_ controller: MacPageContainerViewController, context: Context) {
        controller.show(page: selection.page, reduceMotion: reduceMotion)
        controller.setDetailPresented(detailPresented)
        controller.invalidatePages(notIn: allowedPages)
    }
}
#endif
