#if os(macOS)
import Foundation
import Observation
import AppKit

@MainActor @Observable
final class CodexNotificationNavigation {
    enum Destination { case quota, activity, alerts, trends, settings, accounts }
    private(set) var revision = 0
    private(set) var hasPendingRequest = false
    private(set) var destination = Destination.quota
    private(set) var presentationRevision = 0
    @ObservationIgnored private var pendingPresentation: Destination?
    var alertsSheetVisible = false
    @ObservationIgnored private var sheetObserver: NSObjectProtocol?
    @ObservationIgnored var openMainWindow: (() -> Void)?

    init() {
        sheetObserver = NotificationCenter.default.addObserver(forName: NSWindow.didEndSheetNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.resumeAfterSheet() }
        }
    }
    func openQuota() { request(.quota) }
    func openAccounts() { request(.accounts) }
    func openActivity() { request(.activity) }
    func openAlerts() { request(.alerts) }
    func openTrends() { request(.trends) }
    func openSettings() { request(.settings) }
    private func request(_ target: Destination) {
        destination = target
        hasPendingRequest = true
        revision &+= 1
        openMainWindow?()
    }
    func resumeAfterSheet() { if hasPendingRequest { revision &+= 1 } }
    func markHandled(presentInActivity: Bool = false) {
        hasPendingRequest = false
        pendingPresentation = presentInActivity ? destination : nil
        if presentInActivity { presentationRevision &+= 1 }
    }

    func takePresentation() -> Destination? {
        defer { pendingPresentation = nil }
        return pendingPresentation
    }
    deinit { if let sheetObserver { NotificationCenter.default.removeObserver(sheetObserver) } }
}
#endif
