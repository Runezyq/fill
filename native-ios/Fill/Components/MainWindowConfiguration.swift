#if os(macOS)
import AppKit
import SwiftUI
import os

/// Keep the native window limit independent of the responsive content's fitting size.
struct MainWindowConfiguration: NSViewRepresentable {
    func makeNSView(context: Context) -> WindowConfigurationView { WindowConfigurationView() }
    func updateNSView(_ nsView: WindowConfigurationView, context: Context) { }

    final class WindowConfigurationView: NSView {
        private var observer: NSObjectProtocol?
        private var reported = false
        private let logger = Logger(subsystem: "app.fill.quota", category: "Startup")

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            if let observer { NotificationCenter.default.removeObserver(observer); self.observer = nil }
            guard let window else { return }
            let minimum = NSSize(width: 860, height: 620)
            if window.contentMinSize != minimum { window.contentMinSize = minimum }
            window.titleVisibility = .hidden
            window.titlebarAppearsTransparent = true
            window.toolbarStyle = .unified
            window.toolbar?.showsBaselineSeparator = false
            window.isMovableByWindowBackground = false
            window.styleMask.insert(.fullSizeContentView)
            #if DEBUG
            if !reported, Bundle.main.bundleIdentifier == "app.fill.quota.localrun" {
                switch ProcessInfo.processInfo.environment["FILL_PREVIEW_APPEARANCE"] {
                case "dark": window.appearance = NSAppearance(named: .darkAqua)
                case "light": window.appearance = NSAppearance(named: .aqua)
                default: break
                }
                switch ProcessInfo.processInfo.environment["FILL_PREVIEW_SCREEN"] {
                case "workspace-compact": window.setContentSize(minimum)
                case "workspace-1000": window.setContentSize(NSSize(width: 1000, height: 660))
                case "workspace-wide": window.setContentSize(NSSize(width: 1120, height: 720))
                case "workspace-1440": window.setContentSize(NSSize(width: 1440, height: 900))
                case "workspace-1920": window.setContentSize(NSSize(width: 1920, height: 1080))
                default: break
                }
                if let snapPath = ProcessInfo.processInfo.environment["FILL_SNAPSHOT_FILE"], !snapPath.isEmpty {
                    let targetWindow = window
                    DispatchQueue.main.asyncAfter(deadline: .now() + 3.5) {
                        Self.captureWindowSnapshot(window: targetWindow, to: snapPath)
                    }
                }
            }
            #endif
            reportVisibleWindow()
            if !reported {
                observer = NotificationCenter.default.addObserver(forName: NSWindow.didUpdateNotification, object: window, queue: .main) { [weak self] _ in
                    Task { @MainActor in self?.reportVisibleWindow() }
                }
            }
        }

        private func reportVisibleWindow() {
            guard !reported, window?.isVisible == true else { return }
            reported = true
            let launched = NSRunningApplication.current.launchDate ?? Date()
            let milliseconds = Int(max(0, Date().timeIntervalSince(launched) * 1000))
            logger.notice("main-window-visible elapsed-ms=\(milliseconds, privacy: .public)")
            if let observer { NotificationCenter.default.removeObserver(observer); self.observer = nil }
        }

        #if DEBUG
        private static func captureWindowSnapshot(window: NSWindow, to path: String) {
            window.layoutIfNeeded()
            guard let targetView = window.contentView?.superview ?? window.contentView else { return }
            let bounds = targetView.bounds
            guard bounds.width > 0, bounds.height > 0,
                  let rep = targetView.bitmapImageRepForCachingDisplay(in: bounds) else { return }
            targetView.cacheDisplay(in: bounds, to: rep)
            let isPNG = path.lowercased().hasSuffix(".png")
            let data = isPNG
                ? rep.representation(using: .png, properties: [:])
                : rep.representation(using: .jpeg, properties: [.compressionFactor: 0.90])
            guard let data else { return }
            try? data.write(to: URL(fileURLWithPath: path), options: .atomic)
            NSApp.terminate(nil)
        }
        #endif

        deinit { if let observer { NotificationCenter.default.removeObserver(observer) } }
    }
}
#endif
