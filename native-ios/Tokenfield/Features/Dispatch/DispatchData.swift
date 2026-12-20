#if os(macOS)
import Foundation
import Observation
import TokenfieldCore

struct DispatchSnapshot: Decodable, Sendable {
    let updatedAt: Date?
    let runners: [DispatchRunner]
    let agents: [String: String]
    let totals: [String: Int]
    let runs: [DispatchRun]
    let schedules: [DispatchRule]
    let policy: DispatchPolicy?
    let cards: [DispatchCard]?

    func agentName(_ id: String) -> String {
        runners.first(where: { $0.id == id })?.name ?? agents[id] ?? id
    }

    var orderedRuns: [DispatchRun] {
        runs.enumerated().sorted {
            ($0.element.attentionPriority, $0.offset) < ($1.element.attentionPriority, $1.offset)
        }.map(\.element)
    }
}

struct DispatchCard: Decodable, Identifiable, Sendable {
    let id: Int
    let rule: String
    let kind: String
    let title: String
    let text: String
    let options: [String]
}

enum DispatchRoute: String, CaseIterable, Identifiable, Encodable {
    case auto, deepseek, codex, claude
    var id: String { rawValue }

    var title: String {
        switch self {
        case .auto: "自动分配"
        case .deepseek: "DeepSeek · 机械文本"
        case .codex: "Codex · 复杂缺陷和开发"
        case .claude: "Claude · 困难界面"
        }
    }
}

struct DispatchDraft: Encodable, Sendable {
    let id: UUID
    let title: String
    let detail: String
    let route: DispatchRoute
}

private struct DispatchReply: Decodable {
    let accepted: Bool
    let run: Int?
}

private struct DispatchActionIssue: LocalizedError {
    let message: String
    var errorDescription: String? { message }
}

struct DispatchPolicy: Decodable, Sendable {
    struct Wallet: Decodable, Sendable {
        let used: Double
        let deepseek: Double
        let claude: Double
        let cap: Int
        let month: String?
        let checkedAt: Date?
        let accounts: [String: SharedUsageSummary.Gateway.Account?]?
        let daily: [SharedUsageSummary.Gateway.DailyCharge]?
    }
    struct Quota: Decodable, Sendable {
        let active: Bool
        let remaining: Double?
        let allowed: Bool
        let resetsAt: Date?
        let checkedAt: Date?
    }
    struct Window: Decodable, Sendable {
        let remaining: Double
        let resetsAt: Date?
        let checkedAt: Date

        var summary: SharedUsageSummary.Codex {
            .init(remaining: remaining, resetsAt: resetsAt, observedAt: checkedAt)
        }
    }
    let wallet: Wallet?
    let codex: Quota
    let codexWindows: [String: Window]?

    var sharedSummary: SharedUsageSummary {
        let spend = wallet.flatMap { wallet -> SharedUsageSummary.Gateway? in
            guard let month = wallet.month, let date = wallet.checkedAt else { return nil }
            return .init(month: month, deepSeek: wallet.deepseek, claude: wallet.claude, limit: wallet.cap, observedAt: date,
                         accounts: wallet.accounts?.compactMapValues { $0 }, daily: wallet.daily)
        }
        let quota: SharedUsageSummary.Codex? = if let remaining = codex.remaining, let date = codex.checkedAt {
            .init(remaining: remaining, resetsAt: codex.resetsAt, observedAt: date)
        } else { nil }
        return .init(gateway: spend, codex: codexWindows?["fiveHour"]?.summary ?? quota,
                     codexWeekly: codexWindows?["weekly"]?.summary)
    }
}

struct DispatchRunner: Decodable, Identifiable, Sendable {
    let id: String
    let name: String
    let role: String
    let online: Bool?
    let rules: [DispatchRule]
}

struct DispatchRule: Decodable, Sendable {
    let name: String
    let agent: String
    let next: Date?
    let `where`: String?
    let every: String
    let paused: Bool
    let running: Int
    let queued: Int
    let retrying: Int
    let unknown: Int
    let done: Int
}

struct DispatchRun: Decodable, Identifiable, Sendable {
    let id: Int
    let rule: String
    let agent: String
    let state: String
    let createdAt: Date?
    let claimedAt: Date?
    let finishedAt: Date?
    let retryAt: Date?
    let attempts: Int
    let summary: String
    let error: String
    let usage: DispatchUsage?
    let events: [DispatchEvent]
    let verifiedAt: Date?
    var canStop: Bool { ["claimed", "queued", "retrying", "unknown"].contains(state) }

    var attentionPriority: Int {
        switch state {
        case "unknown": 0
        case "deferred": 2
        case "retrying": 3
        case "claimed", "queued", "stopping": 4
        default: error.isEmpty ? 5 : 1
        }
    }

    var statusLabel: String {
        switch state {
        case "done": "已完成"
        case "nothing": "无需处理"
        case "cancelled": error.isEmpty ? "已停止" : "未完成"
        case "claimed": "执行中"
        case "queued": "排队中"
        case "retrying": "等待重试"
        case "deferred": "额度暂缓"
        case "unknown": "等待确认"
        case "stopping": "停止中"
        default: "状态未知"
        }
    }
}

struct DispatchUsage: Decodable, Sendable {
    let input: Int
    let output: Int
    let cached: Int
}

struct DispatchEvent: Decodable, Sendable {
    let type: String
    let summary: String
}

struct DispatchMoment: Decodable, Identifiable, Sendable {
    let at: Date?
    let title: String
    let detail: String

    var id: String { "\(at?.timeIntervalSince1970 ?? 0)/\(title)/\(detail)" }
}

private let dispatchClock: DateFormatter = {
    let clock = DateFormatter()
    clock.locale = Locale(identifier: "en_US_POSIX")
    clock.timeZone = TimeZone(identifier: "Asia/Taipei")
    clock.dateFormat = "MM/dd HH:mm"
    return clock
}()

func dispatchTime(_ value: Date?) -> String {
    value.map { dispatchClock.string(from: $0) } ?? "—"
}

private struct DispatchDetail: Decodable {
    let timeline: [DispatchMoment]
}

struct DispatchReader: Sendable {
    private final class NoRedirect: NSObject, URLSessionTaskDelegate {
        func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                        newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
            completionHandler(nil)
        }
    }

    private static let session: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        return URLSession(configuration: configuration, delegate: NoRedirect(), delegateQueue: nil)
    }()

    func snapshot() async throws -> DispatchSnapshot {
        let data = try await query("status")
        return try Self.decoder().decode(DispatchSnapshot.self, from: data)
    }

    func usage() async throws -> DispatchPolicy {
        let data = try await query("usage")
        return try Self.decoder().decode(DispatchPolicy.self, from: data)
    }

    func codexUsage() async throws -> SharedUsageSummary {
        let data = try await query("usage?scope=codex", timeout: 25)
        return try Self.decoder().decode(DispatchPolicy.self, from: data).sharedSummary
    }

    func timeline(for id: Int) async throws -> [DispatchMoment] {
        let data = try await query("runs/\(id)")
        return try Self.decoder().decode(DispatchDetail.self, from: data).timeline
    }

    func submit(_ draft: DispatchDraft) async throws -> Int? {
        try await action("tasks", draft).run
    }

    func stop(_ id: Int) async throws { _ = try await action("runs/\(id)/stop", [String: String]()) }

    func answer(_ card: DispatchCard, choice: Int? = nil, text: String? = nil) async throws {
        struct Answer: Encodable { let choice: Int?; let text: String? }
        if card.kind == "ask" {
            _ = try await action("cards/\(card.id)/answer", Answer(choice: choice, text: text))
        } else {
            _ = try await action("cards/\(card.id)/resolve", [String: String]())
        }
    }

    private func action(_ path: String, _ body: some Encodable) async throws -> DispatchReply {
        let data = try await query(path, body: JSONEncoder().encode(body))
        let receipt = try Self.decoder().decode(DispatchReply.self, from: data)
        guard receipt.accepted else { throw DispatchActionIssue(message: "暂时无法确认操作结果。") }
        return receipt
    }

    private func query(_ path: String, body: Data? = nil, timeout: TimeInterval = 16) async throws -> Data {
        let url = URL(string: "http://127.0.0.1:3351/api/\(path)")!
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.setValue("1", forHTTPHeaderField: "X-Tokenfield-Dashboard")
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("1", forHTTPHeaderField: "X-Tokenfield-Action")
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        let (data, response) = try await Self.session.data(for: request)
        guard (response as? HTTPURLResponse)?.statusCode == 200 else {
            if body != nil, let message = (try? JSONDecoder().decode([String: String].self, from: data))?["error"] {
                throw DispatchActionIssue(message: message)
            }
            throw URLError(.badServerResponse)
        }
        return data
    }

    private static func decoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .custom { decoder in
            let container = try decoder.singleValueContainer()
            if let milliseconds = try? container.decode(Double.self) {
                return Date(timeIntervalSince1970: milliseconds / 1_000)
            }
            let value = try container.decode(String.self)
            let withMilliseconds = ISO8601DateFormatter()
            withMilliseconds.formatOptions.insert(.withFractionalSeconds)
            guard let date = withMilliseconds.date(from: value) ?? ISO8601DateFormatter().date(from: value) else {
                throw DecodingError.dataCorruptedError(in: container, debugDescription: "无法读取时间")
            }
            return date
        }
        return decoder
    }
}

@MainActor @Observable
final class DispatchStore {
    private(set) var snapshot: DispatchSnapshot?
    private(set) var issue: String?
    private(set) var isRefreshing = false
    private(set) var selectedID: Int?
    private(set) var timeline: [DispatchMoment] = []
    private(set) var timelineIssue: String?
    private(set) var isLoadingTimeline = false
    private(set) var confirmation: String?
    private var selectOnRefresh: Int?
    private var refreshAgain = false
    @ObservationIgnored private let reader: DispatchReader
    @ObservationIgnored private var detailTask: Task<Void, Never>?
    @ObservationIgnored private var detailGeneration = 0

    init(reader: DispatchReader) { self.reader = reader }

    func refresh(afterAction: Bool = false) {
        guard !isRefreshing else { if afterAction { refreshAgain = true }; return }
        isRefreshing = true
        Task {
            defer {
                isRefreshing = false
                if refreshAgain { refreshAgain = false; refresh() }
            }
            do {
                let next = try await reader.snapshot()
                let previousRun = snapshot?.runs.first(where: { $0.id == selectedID })
                let updatedRun = next.runs.first(where: { $0.id == selectedID })
                let isFirst = snapshot == nil
                snapshot = next
                issue = nil
                if let id = selectOnRefresh, next.runs.contains(where: { $0.id == id }) {
                    selectOnRefresh = nil
                    select(id)
                } else if isFirst || (selectedID != nil && updatedRun == nil) {
                    select(next.orderedRuns.first?.id)
                } else if let updatedRun, previousRun?.state != updatedRun.state ||
                            previousRun?.attempts != updatedRun.attempts || timelineIssue != nil {
                    select(updatedRun.id)
                }
            } catch {
                issue = "暂时连不上本机派工服务。确认服务正在运行后，点刷新重试。"
            }
        }
    }

    func submit(_ draft: DispatchDraft) async throws {
        let id = try await reader.submit(draft)
        selectOnRefresh = id
        confirmation = id.map { "已提交第 \($0) 轮" } ?? "已提交，等待任务列表更新。"
        refresh(afterAction: true)
    }

    func stop(_ id: Int) async throws {
        try await reader.stop(id)
        confirmation = "已请求停止第 \(id) 轮"
        refresh(afterAction: true)
    }

    func answer(_ card: DispatchCard, choice: Int? = nil, text: String? = nil) async throws {
        try await reader.answer(card, choice: choice, text: text)
        refresh(afterAction: true)
    }

    func clearConfirmation() { confirmation = nil }

    func select(_ id: Int?) {
        detailTask?.cancel()
        detailGeneration += 1
        let generation = detailGeneration
        if selectedID != id { timeline = [] }
        selectedID = id
        timelineIssue = nil
        isLoadingTimeline = id != nil
        guard let id else { return }
        detailTask = Task {
            do {
                let next = try await reader.timeline(for: id)
                guard !Task.isCancelled, generation == detailGeneration else { return }
                timeline = next
            } catch {
                guard !Task.isCancelled, generation == detailGeneration else { return }
                timelineIssue = "暂时读不到这轮的时间线。"
            }
            isLoadingTimeline = false
        }
    }
}

#endif
