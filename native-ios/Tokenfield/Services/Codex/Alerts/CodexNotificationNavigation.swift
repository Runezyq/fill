#if os(macOS)
import Foundation
import Observation
import AppKit

@MainActor @Observable
final class CodexNotificationNavigation {
    enum Destination { case quota, alerts, trends, dispatch, settings }
    private(set) var revision = 0
    private(set) var hasPendingRequest = false
    private(set) var destination = Destination.quota
    @ObservationIgnored private var pendingAlertsPresentation = false
    @ObservationIgnored private var pendingQuotaPresentation = false
    @ObservationIgnored private var pendingTrendsPresentation = false
    var alertsSheetVisible = false
    @ObservationIgnored private var sheetObserver: NSObjectProtocol?
    @ObservationIgnored var openMainWindow: (() -> Void)?

    init() {
        sheetObserver = NotificationCenter.default.addObserver(forName: NSWindow.didEndSheetNotification, object: nil, queue: .main) { [weak self] _ in
            Task { @MainActor in self?.resumeAfterSheet() }
        }
    }
    func openQuota() { request(.quota) }
    func openAlerts() { request(.alerts) }
    func openTrends() { request(.trends) }
    func openDispatch() { request(.dispatch) }
    func openSettings() { request(.settings) }
    private func request(_ target: Destination) {
        destination = target
        hasPendingRequest = true
        revision &+= 1
        openMainWindow?()
    }
    func resumeAfterSheet() { if hasPendingRequest { revision &+= 1 } }
    func markHandled(prepareAlerts: Bool = false, prepareTrends: Bool = false, prepareQuota: Bool = false) {
        hasPendingRequest = false
        pendingAlertsPresentation = prepareAlerts
        pendingTrendsPresentation = prepareTrends
        pendingQuotaPresentation = prepareQuota
    }
    func takeAlertsPresentation() -> Bool {
        defer { pendingAlertsPresentation = false }
        return pendingAlertsPresentation
    }
    func takeTrendsPresentation() -> Bool {
        defer { pendingTrendsPresentation = false }
        return pendingTrendsPresentation
    }
    func takeQuotaPresentation() -> Bool {
        defer { pendingQuotaPresentation = false }
        return pendingQuotaPresentation
    }
    deinit { if let sheetObserver { NotificationCenter.default.removeObserver(sheetObserver) } }
}
#endif
