#if os(macOS)
import SwiftUI

enum MacDetailRoute: Hashable {
    case remoteSentinel
    case automationPlugins
    case codexApprovalReminders
    case aiServicesUsage
    case backupCenter(openImport: Bool = false)
    case pricingCatalog
    case pricingSources
    case gettingStartedGuide
    case about
    case privacy
    case disclaimer
}

extension EnvironmentValues {
    @Entry fileprivate(set) var tokenfieldJumpToTab: WorkspaceJump?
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
    @ObservationIgnored private var history: [Int: DetailPath] = [:]

    func select(_ target: Int) {
        guard page != target else {
            if !path.routes.isEmpty { path.routes.removeAll() }
            return
        }
        // Capture an actual detail's binding by identity. A late write from
        // the Back animation must never clear the next page's history.
        let next = history.removeValue(forKey: target)
        if !path.routes.isEmpty {
            history[page] = path
            path = next ?? DetailPath()
        } else if let next {
            path = next
        }
        page = target
    }

    func restrict(to allowed: Set<Int>) {
        if !allowed.contains(page) { select(0) }
        history = history.filter { allowed.contains($0.key) }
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

    var body: some View {
        @Bindable var path = selection.path
        NavigationStack(path: $path.routes) {
            PageHost(selection: selection, allowedPages: allowedPages, reduceMotion: reduceMotion,
                     onJumpToTab: onJumpToTab, pageBuilder: pageBuilder)
                .navigationDestination(for: MacDetailRoute.self) { route in
                    detailBuilder(route)
                        .environment(\.tokenfieldJumpToTab, WorkspaceJump(onJumpToTab))
                }
        }
        .onChange(of: allowedPages) { _, allowed in
            selection.restrict(to: allowed)
        }
    }
}

private struct PageHost: NSViewControllerRepresentable {
    let selection: WorkspaceSelection
    let allowedPages: Set<Int>
    let reduceMotion: Bool
    let onJumpToTab: (Int) -> Void
    let pageBuilder: (Int) -> AnyView

    func makeNSViewController(context: Context) -> MacPageContainerViewController {
        let jump = WorkspaceJump(onJumpToTab)
        let controller = MacPageContainerViewController { [pageBuilder] page, activity in
            AnyView(pageBuilder(page)
                .environment(activity)
                .environment(\.tokenfieldJumpToTab, jump))
        }
        controller.show(page: selection.page, reduceMotion: true)
        return controller
    }

    func updateNSViewController(_ controller: MacPageContainerViewController, context: Context) {
        controller.show(page: selection.page, reduceMotion: reduceMotion)
        controller.invalidatePages(notIn: allowedPages)
    }
}
#endif
