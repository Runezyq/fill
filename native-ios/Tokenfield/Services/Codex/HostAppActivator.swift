#if os(macOS)
import AppKit
import TokenfieldCore

/// Brings the corresponding host IDE or terminal window to the front using standard public AppKit APIs.
@MainActor
enum HostAppActivator {
    private static let terminalBundleIDs: [String] = [
        "com.googlecode.iterm2",
        "com.mitchellh.ghostty",
        "dev.warp.Warp-Stable",
        "com.apple.Terminal",
        "com.todesktop.230313mzl4w4u92", // Cursor
        "com.microsoft.VSCode"
    ]

    static func displayTargetName(for source: DevTaskSource) -> String {
        source.displayName
    }

    /// Activates the best matching running application for the given agent source.
    /// Returns `true` if a running host application was found and activated.
    @discardableResult
    static func activate(source: DevTaskSource) -> Bool {
        let running = NSWorkspace.shared.runningApplications.filter {
            !$0.isTerminated && $0.activationPolicy == .regular
        }

        let targetApp: NSRunningApplication?
        switch source {
        case .antigravity:
            targetApp = running.first(where: {
                ($0.bundleIdentifier?.localizedCaseInsensitiveContains("antigravity") == true)
                    || ($0.localizedName?.localizedCaseInsensitiveContains("antigravity") == true)
            })
        case .codex:
            targetApp = running.first(where: {
                ($0.bundleIdentifier?.localizedCaseInsensitiveContains("codex") == true)
                    || ($0.localizedName?.localizedCaseInsensitiveContains("codex") == true)
            }) ?? firstTerminal(in: running)
        case .claudeCode:
            targetApp = running.first(where: {
                ($0.bundleIdentifier?.localizedCaseInsensitiveContains("claude") == true)
                    || ($0.localizedName?.localizedCaseInsensitiveContains("claude") == true)
            }) ?? firstTerminal(in: running)
        case .geminiCLI:
            targetApp = firstTerminal(in: running)
        case .cursor:
            targetApp = running.first(where: {
                $0.bundleIdentifier == "com.todesktop.230313mzl4w4u92"
                    || ($0.localizedName?.localizedCaseInsensitiveContains("cursor") == true)
            })
        case .thirdParty:
            return false
        }

        guard let app = targetApp else { return false }
        if app.isHidden {
            app.unhide()
        }
        // Cooperative `app.activate()` on macOS 14+ can silently no-op when invoked from a menu bar popover or notification.
        // Opening the running bundle via NSWorkspace reliably brings its windows forward across Spaces.
        if let bundleURL = app.bundleURL {
            let config = NSWorkspace.OpenConfiguration()
            config.activates = true
            config.createsNewApplicationInstance = false
            NSWorkspace.shared.openApplication(at: bundleURL, configuration: config) { _, _ in }
        }
        app.activate(options: [.activateAllWindows])
        return true
    }

    /// Returns true if the target agent's host app is already the frontmost active macOS application.
    static func isHostFrontmost(for source: DevTaskSource) -> Bool {
        guard let front = NSWorkspace.shared.frontmostApplication else { return false }
        let bid = (front.bundleIdentifier ?? "").lowercased()
        let name = (front.localizedName ?? "").lowercased()
        switch source {
        case .antigravity:
            return bid.contains("antigravity") || name.contains("antigravity")
        case .codex:
            return bid.contains("codex") || name.contains("codex")
        case .claudeCode:
            return bid.contains("claude") || name.contains("claude")
        case .geminiCLI:
            return terminalBundleIDs.contains { $0.lowercased() == bid }
        case .cursor:
            return bid == "com.todesktop.230313mzl4w4u92" || name.contains("cursor")
        case .thirdParty:
            return false
        }
    }

    private static func firstTerminal(in running: [NSRunningApplication]) -> NSRunningApplication? {
        for bundleID in terminalBundleIDs {
            if let match = running.first(where: { $0.bundleIdentifier == bundleID }) {
                return match
            }
        }
        return nil
    }
}
#endif
