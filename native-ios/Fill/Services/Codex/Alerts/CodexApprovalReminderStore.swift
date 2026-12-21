#if os(macOS)
import AppKit
import Foundation
import FillCore
import Observation

@MainActor @Observable
final class CodexApprovalReminderStore {
    struct Reading: Decodable {
        struct Episode: Decodable {
            enum Destination: String, Decodable { case mac, apns, waitingDisplay }
            let id: UUID
            let destination: Destination
        }

        enum Source: String, Decodable { case ready, permissionRequired, codexClosed, unavailable, helperMissing }
        enum Display: String, Decodable { case awake, asleep, unknown }
        let source: Source
        let display: Display
        let pending: Bool
        let episode: Episode?
    }

    static let notificationPrefix = FillStorage.current.key + "-codex-approval."
    private static let lastDeliveryKey = "codex-approval.last-delivery.v1"
    private(set) var reading: Reading?
    private(set) var testResult: String?
    private(set) var deliveryIssue: String?
    private(set) var testing = false
    @ObservationIgnored private let transport: UNCodexQuotaAlertTransport
    @ObservationIgnored private var poll: Task<Void, Never>?
    @ObservationIgnored private let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.timeoutIntervalForRequest = 2
        configuration.timeoutIntervalForResource = 3
        return URLSession(configuration: configuration)
    }()

    init(transport: UNCodexQuotaAlertTransport) { self.transport = transport }

    var statusText: String {
        guard let reading else { return "正在连接派工后台" }
        switch reading.source {
        case .ready: return reading.pending ? "Codex 正在等你批准" : "已连接，暂无待批准请求"
        case .permissionRequired: return "等待系统辅助功能授权"
        case .codexClosed: return "等待打开 Codex"
        case .unavailable: return "暂时读不到 Codex 窗口"
        case .helperMissing: return "找不到审批观察组件"
        }
    }

    var destinationText: String? {
        guard reading?.pending == true else { return nil }
        switch reading?.episode?.destination {
        case .mac: return "Mac 系统通知"
        case .apns: return "iPhone · 等待接通 APNs"
        case .waitingDisplay: return "正在确认显示器状态"
        case nil: return nil
        }
    }

    func stop() {
        poll?.cancel()
        poll = nil
        reading = nil
    }

    func start() {
        guard poll == nil else { return }
        poll = Task { [weak self] in
            while !Task.isCancelled, self != nil {
                await self?.refresh()
                do { try await Task.sleep(for: .seconds(4)) }
                catch { return }
            }
        }
    }

    private func refresh() async {
        var request = URLRequest(url: URL(string: "http://127.0.0.1:3351/api/approval-reminders")!)
        request.setValue("1", forHTTPHeaderField: "X-\(FillStorage.current.name)-Dashboard")
        do {
            let (data, response) = try await session.data(for: request)
            guard !Task.isCancelled else { return }
            guard let http = response as? HTTPURLResponse, http.statusCode == 200 else {
                reading = nil
                return
            }
            let value = try JSONDecoder().decode(Reading.self, from: data)
            reading = value
            guard value.source == .ready, value.pending, value.display == .awake,
                  let episode = value.episode, episode.destination == .mac,
                  Bundle.main.bundleIdentifier == "app.fill.quota" else { return }
            let id = episode.id.uuidString
            guard UserDefaults.standard.string(forKey: Self.lastDeliveryKey) != id else { return }
            guard await transport.authorization() == .allowed else {
                deliveryIssue = "请在 盏 · Fill 或系统设置里开启通知。"
                return
            }
            do {
                try await transport.enqueue(.init(identifier: Self.notificationPrefix + id, title: "Codex 等你批准",
                                                  body: "点按打开 Codex，查看待批准请求。", destination: "codex-approval"))
                UserDefaults.standard.set(id, forKey: Self.lastDeliveryKey)
                deliveryIssue = nil
            } catch {
                deliveryIssue = "Mac 暂时无法安排这条审批提醒。"
            }
        } catch {
            reading = nil
        }
    }

    func requestObservationAccess() {
        let helper = Bundle.main.bundleURL.appendingPathComponent("Contents/Helpers/FillApprovalObserver.app")
        guard FileManager.default.fileExists(atPath: helper.path) else {
            testResult = "请在已安装的 盏 · Fill 中授权。"
            return
        }
        let configuration = NSWorkspace.OpenConfiguration()
        configuration.arguments = ["--request-access"]
        configuration.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: helper, configuration: configuration) { _, error in
            if error == nil { return }
            Task { @MainActor in
                NSWorkspace.shared.open(URL(string: "x-apple.systempreferences:com.apple.preference.security?Privacy_Accessibility")!)
            }
        }
    }

    func sendTest() async {
        guard !testing else { return }
        testing = true
        defer { testing = false }
        do {
            var permission = await transport.authorization()
            if permission == .notDetermined { permission = try await transport.requestAuthorization() }
            guard permission == .allowed else {
                testResult = "请在系统设置中允许 盏 · Fill 发送通知。"
                return
            }
            try await transport.enqueue(.init(identifier: Self.notificationPrefix + "test", title: "Codex 审批提醒测试",
                                              body: "点按打开 Codex。", destination: "codex-approval"))
            testResult = "已交给 macOS 通知中心。"
        } catch {
            testResult = "未能安排测试通知。"
        }
    }
}
#endif
