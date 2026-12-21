#if os(macOS)
import CoreGraphics
import Foundation
import FillCore
import UserNotifications

enum CodexQuotaNotificationPermission: Equatable { case notDetermined, allowed, denied, unavailable }

struct CodexQuotaNotificationRequest: Codable, Equatable {
    static let prefix = FillStorage.current.key + "-codex-quota."
    static let recoveryPrefix = FillStorage.current.key + "-codex-recovery."
    static let resetPrefix = FillStorage.current.key + "-codex-reset."
    static let wastePrefix = FillStorage.current.key + "-codex-waste."
    static let resetTestID = FillStorage.current.key + "-codex-reset-test"
    let identifier: String
    let title: String
    let body: String
    let destination: String
    let deliveryDate: Date?
    init(identifier: String, title: String, body: String, destination: String = "codex-quota", deliveryDate: Date? = nil) {
        self.identifier = identifier; self.title = title; self.body = body; self.destination = destination
        self.deliveryDate = deliveryDate
    }
    static func route(for identifier: String) -> String? {
        if identifier.hasPrefix(recoveryPrefix) { return "codex-trends" }
        if identifier.hasPrefix(prefix) || identifier.hasPrefix(resetPrefix) || identifier.hasPrefix(wastePrefix) || identifier == resetTestID {
            return "codex-quota"
        }
        return nil
    }
}

@MainActor protocol CodexQuotaAlertTransport: AnyObject {
    func authorization() async -> CodexQuotaNotificationPermission
    func requestAuthorization() async throws -> CodexQuotaNotificationPermission
    func enqueue(_ request: CodexQuotaNotificationRequest) async throws
    func cancelPending(prefix: String) async
    func cancelPending(identifier: String) async
}

@MainActor protocol CodexQuotaResetNotificationTransport: CodexQuotaAlertTransport {
    func pendingResetReminders() async -> [String: Date]
}

/// Uses the same notification center and delegate as renewal/expiry reminders.
@MainActor final class UNCodexQuotaAlertTransport: CodexQuotaResetNotificationTransport {
    private let center: UNUserNotificationCenter
    private let updateAuthorization: (UNAuthorizationStatus) -> Void
    private var requestError: Error?
    init(center: UNUserNotificationCenter, updateAuthorization: @escaping (UNAuthorizationStatus) -> Void) {
        self.center = center; self.updateAuthorization = updateAuthorization
    }
    func authorization() async -> CodexQuotaNotificationPermission {
        let status = await center.notificationSettings().authorizationStatus
        if status != .notDetermined { requestError = nil }
        updateAuthorization(status)
        return Self.permission(status, requestError: requestError)
    }
    func requestAuthorization() async throws -> CodexQuotaNotificationPermission {
        do {
            _ = try await center.requestAuthorization(options: [.alert, .sound, .badge])
            requestError = nil
        } catch {
            guard Self.permission(.notDetermined, requestError: error) == .unavailable else { throw error }
            requestError = error
        }
        return await authorization()
    }
    func enqueue(_ request: CodexQuotaNotificationRequest) async throws {
        // Never wake a sleeping display with immediate background banners when the host stays powered on 24/7.
        if request.deliveryDate == nil,
           request.identifier != CodexQuotaNotificationRequest.resetTestID,
           Self.areAllDisplaysAsleep() {
            return
        }
        let content = UNMutableNotificationContent()
        content.title = request.title; content.body = request.body; content.sound = .default
        content.userInfo = ["destination": request.destination]
        let trigger: UNNotificationTrigger
        if let date = request.deliveryDate {
            var calendar = Calendar(identifier: .gregorian)
            calendar.timeZone = TimeZone(secondsFromGMT: 0)!
            var components = calendar.dateComponents([.year, .month, .day, .hour, .minute, .second], from: date)
            components.calendar = calendar
            components.timeZone = calendar.timeZone
            let calendarTrigger = UNCalendarNotificationTrigger(dateMatching: components, repeats: false)
            guard calendarTrigger.nextTriggerDate() != nil else { throw CocoaError(.validationMissingMandatoryProperty) }
            trigger = calendarTrigger
        } else {
            // A short trigger allows a superseded in-flight add to be cancelled before presentation.
            trigger = UNTimeIntervalNotificationTrigger(timeInterval: 1, repeats: false)
        }
        try await center.add(UNNotificationRequest(identifier: request.identifier, content: content, trigger: trigger))
    }
    func pendingResetReminders() async -> [String: Date] {
        await pendingScheduledReminders(prefix: CodexQuotaNotificationRequest.resetPrefix)
    }
    func pendingScheduledReminders(prefix: String) async -> [String: Date] {
        let requests = await center.pendingNotificationRequests()
        var dates: [String: Date] = [:]
        for request in requests where request.identifier.hasPrefix(prefix) {
            dates[request.identifier] = (request.trigger as? UNCalendarNotificationTrigger)?.nextTriggerDate()
        }
        return dates
    }
    func cancelPending(prefix: String) async {
        let requests = await center.pendingNotificationRequests()
        let ids = requests.map(\.identifier).filter { $0.hasPrefix(prefix) }
        center.removePendingNotificationRequests(withIdentifiers: ids)
    }
    func cancelPending(identifier: String) async { center.removePendingNotificationRequests(withIdentifiers: [identifier]) }
    static func areAllDisplaysAsleep() -> Bool {
        var count: UInt32 = 0
        var displays = [CGDirectDisplayID](repeating: 0, count: 64)
        guard CGGetOnlineDisplayList(UInt32(displays.count), &displays, &count) == .success, count > 0 else {
            return false
        }
        return !displays.prefix(Int(count)).contains { CGDisplayIsAsleep($0) == 0 }
    }
    static func permission(_ status: UNAuthorizationStatus, requestError: Error? = nil) -> CodexQuotaNotificationPermission {
        switch status {
        case .notDetermined:
            if let error = requestError as NSError?, error.domain == UNErrorDomain,
               error.code == UNError.Code.notificationsNotAllowed.rawValue { return .unavailable }
            return .notDetermined
        case .authorized, .provisional: return .allowed
        case .denied: return .denied
        @unknown default: return .unavailable
        }
    }
}
#endif
