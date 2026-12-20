import CoreFoundation
import Foundation

/// The allowlisted values retained from an Agent's normal session files.
struct LocalAgentRecords {
    private struct Session {
        var first: Date
        var last: Date
        var lifecycle: [String: Lifecycle] = [:]
    }

    private struct Lifecycle {
        let date: Date
        let startedAt: Date?
        let phase: CodexTaskPhase
        let expiresAt: Date?

        func isLater(than other: Self) -> Bool {
            date > other.date || (date == other.date && phase != .running && other.phase == .running)
        }
    }

    private struct Usage {
        let date: Date
        let tokens: Int64
        let requests: Int64
        let inputTokens: Int64?
        let cachedTokens: Int64?
        let outputTokens: Int64?
        let model: String?

        func isLater(than other: Self) -> Bool {
            (date, tokens) > (other.date, other.tokens)
        }
    }

    private var sessions: [String: Session] = [:]
    private var usage: [String: Usage] = [:]

    var hasUsage: Bool { !usage.isEmpty }

    mutating func ingest(_ data: Data, kind: LocalAgentKind, fallbackSessionID: String) {
        guard let record = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else { return }
        let message = record["message"] as? [String: Any]
        let sessionID = string(record["sessionId"]) ?? string(record["session_id"]) ?? fallbackSessionID
        guard let date = Self.timestamp(record["timestamp"]) ?? Self.timestamp(message?["timestamp"]) else { return }

        switch kind {
        case .deepSeekHarness:
            return
        case .qwenCode:
            ingestQwen(record, sessionID: sessionID, date: date)
        case .workBuddy:
            let type = string(record["type"])
            guard ["assistant", "user", "tool_result"].contains(type ?? "") else { return }
            observe(sessionID: sessionID, at: date)
            guard type == "assistant", let usage = message?["usage"] as? [String: Any],
                  let request = string(message?["id"])
                    ?? string((record["providerData"] as? [String: Any])?["messageId"])
                    ?? string(record["uuid"]) else { return }
            // WorkBuddy counts cache reads within input_tokens.
            if let total = Self.count(usage["total_tokens"]) ?? Self.sum(usage["input_tokens"], usage["output_tokens"]) {
                addUsage(requestID: request, sessionID: sessionID, date: date, tokens: total)
            }
        case .miniMaxCode:
            guard let role = string(message?["role"]), ["assistant", "user", "toolResult"].contains(role) else { return }
            observe(sessionID: sessionID, at: date)
            guard role == "assistant", let usage = message?["usage"] as? [String: Any],
                  let request = string(record["message_id"]) ?? string(message?["responseId"]) else { return }
            if let total = Self.sum(usage["input"], usage["output"], usage["cacheRead"], usage["cacheWrite"])
                ?? Self.count(usage["totalTokens"]) {
                addUsage(requestID: request, sessionID: sessionID, date: date, tokens: total)
            }
        }
    }

    private mutating func ingestQwen(_ record: [String: Any], sessionID: String, date: Date) {
        let type = string(record["type"])
        if ["user", "assistant", "tool_result"].contains(type ?? "") {
            observe(sessionID: sessionID, at: date)
        }
        if type == "assistant", let usage = record["usageMetadata"] as? [String: Any],
           let request = string(record["uuid"]),
           let total = Self.count(usage["totalTokenCount"])
                ?? Self.sum(usage["promptTokenCount"], usage["candidatesTokenCount"], usage["thoughtsTokenCount"]) {
            addUsage(requestID: request, sessionID: sessionID, date: date, tokens: total)
        }
        guard type == "system", record["subtype"] as? String == "ui_telemetry",
              let payload = record["systemPayload"] as? [String: Any],
              let event = payload["uiEvent"] as? [String: Any],
              event["event.name"] as? String == "request_lifecycle",
              let execution = string(event["executionId"]),
              let startedAt = Self.timestamp(event["startedAt"]) else { return }
        switch event["phase"] as? String {
        case "started":
            setLifecycle(sessionID: sessionID, id: execution, date: startedAt, startedAt: startedAt, phase: .running)
        case "ended":
            let endedAt = Self.timestamp(event["endedAt"]) ?? date
            setLifecycle(sessionID: sessionID, id: execution, date: endedAt, startedAt: startedAt, phase: .quiet)
        default:
            break
        }
    }

    /// Reads one plaintext DeepSeek Harness session projection. Only session timing, a
    /// coarse phase, per-day token totals and the model name are retained; prompts,
    /// generated titles, tool arguments and absolute workspace paths stay on disk.
    mutating func ingestDeepSeekHarnessSnapshot(
        _ data: Data, sessionID: String, fallbackDate: Date, now: Date, calendar: Calendar
    ) throws {
        guard let top = try JSONSerialization.jsonObject(with: data) as? [String: Any],
              let record = top["record"] as? [String: Any],
              let identity = record["identity"] as? [String: Any],
              let rows = record["rows"] as? [String: Any] else {
            throw CocoaError(.fileReadCorruptFile)
        }

        func value(_ key: String) -> [String: Any]? {
            (rows[key] as? [String: Any])?["val"] as? [String: Any]
        }

        let createdAt = Self.millisecondDate(identity["createdAt"]) ?? fallbackDate
        let boundary = value("turnBoundary")
        let stats = value("sessionStats")
        let approval = value("approvalState")
        let questions = value("userQuestions")
        let timeContext = value("timeContext")
        let metadata = value("sessionListMetadata")

        let lastMessage = Self.millisecondDate(timeContext?["lastMessageTime"])
        let lastPrompt = Self.millisecondDate(metadata?["lastPromptAt"])
        let lastActivity = [lastMessage, lastPrompt, createdAt].compactMap { $0 }.max() ?? fallbackDate

        let openTurn = boundary?["openTurnStartSeq"] as? NSNumber
        let stepBoundary = (boundary?["lastStepBoundary"] as? [String: Any])?["kind"] as? String
        let openStep = (stats?["openStep"] as? [String: Any]) != nil
        let turnOpenFromApproval = (approval?["turnOpen"] as? NSNumber)?.boolValue == true
        let activeQuestions = ((questions?["questions"] as? [String: Any])?["active"] as? [Any])?.count ?? 0

        var phase: CodexTaskPhase
        if activeQuestions > 0 {
            phase = .waitingForInput
        } else if openTurn != nil || openStep || turnOpenFromApproval {
            phase = .running
        } else if stepBoundary == "end" {
            phase = .completed
        } else {
            phase = .unknown
        }
        let age = now.timeIntervalSince(lastActivity)
        if age > 300 || (phase == .running && age > 90) {
            if phase == .running || phase == .waitingForInput || phase == .waitingForApproval {
                phase = .quiet
            }
        }

        setLifecycle(
            sessionID: sessionID, id: "snapshot", date: lastActivity,
            startedAt: createdAt, phase: phase
        )

        guard let activity = value("contextActivity"),
              let days = activity["days"] as? [String: Any] else { return }
        for (dayKey, raw) in days {
            guard let day = raw as? [String: Any],
                  let dayStart = Self.startOfDay(dayKey, calendar: calendar) else { continue }
            let tokens = Self.count(day["tokens"]) ?? 0
            let requests = Self.count(day["requests"]) ?? 0
            guard tokens > 0 || requests > 0 else { continue }

            var input: Int64 = 0
            var cached: Int64 = 0
            var output: Int64 = 0
            var sawCost = false
            var modelTotals: [String: Int64] = [:]
            if let cost = day["cost"] as? [String: Any] {
                for (_, models) in cost {
                    guard let models = models as? [String: Any] else { continue }
                    for (model, efforts) in models {
                        guard let efforts = efforts as? [String: Any] else { continue }
                        for (_, bucket) in efforts {
                            guard let bucket = bucket as? [String: Any] else { continue }
                            let uncached = Self.count(bucket["uncached"]) ?? 0
                            let cacheRead = Self.count(bucket["cacheRead"]) ?? 0
                            let cacheWrite = Self.count(bucket["cacheWrite"]) ?? 0
                            let produced = Self.count(bucket["output"]) ?? 0
                            sawCost = true
                            input += uncached
                            cached += cacheRead + cacheWrite
                            output += produced
                            modelTotals[model, default: 0] += uncached + cacheRead + cacheWrite + produced
                        }
                    }
                }
            }
            let model = modelTotals.sorted { ($0.value, $1.key) > ($1.value, $0.key) }.first?.key

            addUsage(
                requestID: "harness:\(sessionID):\(dayKey)", sessionID: sessionID,
                date: dayStart, tokens: tokens, requests: requests,
                inputTokens: sawCost ? input : nil,
                cachedTokens: sawCost ? cached : nil,
                outputTokens: sawCost ? output : nil,
                model: model
            )
        }
    }

    private static func millisecondDate(_ value: Any?) -> Date? {
        guard let count = count(value), count > 0 else { return nil }
        return Date(timeIntervalSince1970: Double(count) / 1000)
    }

    private static func startOfDay(_ key: String, calendar: Calendar) -> Date? {
        let parts = key.split(separator: "-", omittingEmptySubsequences: false)
        guard parts.count == 3,
              let year = Int(parts[0]), let month = Int(parts[1]), let day = Int(parts[2]),
              (1...12).contains(month), (1...31).contains(day),
              let date = calendar.date(from: DateComponents(year: year, month: month, day: day)) else {
            return nil
        }
        return calendar.startOfDay(for: date)
    }

    mutating func addUsage(
        requestID: String, sessionID: String, date: Date, tokens: Int64,
        requests: Int64 = 1, inputTokens: Int64? = nil, cachedTokens: Int64? = nil,
        outputTokens: Int64? = nil, model: String? = nil
    ) {
        observe(sessionID: sessionID, at: date)
        let reading = Usage(
            date: date, tokens: tokens, requests: max(0, requests),
            inputTokens: inputTokens, cachedTokens: cachedTokens, outputTokens: outputTokens, model: model
        )
        if let previous = usage[requestID], !reading.isLater(than: previous) { return }
        usage[requestID] = reading
    }

    mutating func setLifecycle(
        sessionID: String, id: String, date: Date, startedAt: Date?,
        phase: CodexTaskPhase, expiresAt: Date? = nil
    ) {
        observe(sessionID: sessionID, at: date)
        let update = Lifecycle(date: date, startedAt: startedAt, phase: phase, expiresAt: expiresAt)
        if let previous = sessions[sessionID]?.lifecycle[id], !update.isLater(than: previous) { return }
        sessions[sessionID]?.lifecycle[id] = update
    }

    private mutating func observe(sessionID: String, at date: Date) {
        if let previous = sessions[sessionID] {
            sessions[sessionID]?.first = min(previous.first, date)
            sessions[sessionID]?.last = max(previous.last, date)
        } else {
            sessions[sessionID] = Session(first: date, last: date)
        }
    }

    mutating func merge(_ other: Self, includeUsage: Bool = true) {
        sessions.merge(other.sessions) { old, new in
            Session(first: min(old.first, new.first), last: max(old.last, new.last),
                    lifecycle: old.lifecycle.merging(new.lifecycle) { $1.isLater(than: $0) ? $1 : $0 })
        }
        if includeUsage { usage.merge(other.usage) { $1.isLater(than: $0) ? $1 : $0 } }
    }

    func report(kind: LocalAgentKind, since: Date, now: Date, timeZone: TimeZone) -> AgentBridgeReport? {
        let latestValid = now.addingTimeInterval(30)
        let recent = sessions.filter { $0.value.last <= latestValid }
        guard let last = recent.values.map(\.last).max() else { return nil }
        let projected = recent.sorted { ($0.value.last, $0.key) > ($1.value.last, $1.key) }.prefix(32).map { id, session in
            let active = session.lifecycle.values.filter { event in
                guard event.date <= latestValid else { return false }
                switch event.phase {
                case .running: return event.expiresAt.map { $0 > now } ?? (now.timeIntervalSince(event.date) <= 90)
                case .waitingForApproval, .waitingForInput: return now.timeIntervalSince(event.date) <= 300
                default: return false
                }
            }
            let attention = active.filter { $0.phase != .running }.max { $0.date < $1.date }
            let latest = attention ?? active.max { $0.date < $1.date }
            let terminal = session.lifecycle.values.max { $0.date < $1.date }
            let terminalPhases: Set<CodexTaskPhase> = kind == .deepSeekHarness
                ? [.completed, .stopped, .quiet] : [.completed, .stopped]
            let terminalPhase: CodexTaskPhase = terminalPhases.contains(terminal?.phase ?? .unknown)
                ? terminal?.phase ?? .unknown : .unknown
            let phase = latest?.phase ?? terminalPhase
            let observedAt = latest?.expiresAt != nil ? max(session.last, now) : session.last
            return ExternalAgentSessionSnapshot(
                id: kind == .deepSeekHarness ? id : LocalAgentLogReader.id(for: id), source: kind.source, title: kind.displayName,
                startedAt: latest?.startedAt ?? session.first,
                lastActivityAt: observedAt, phase: phase
            )
        }
        var days: [String: (tokens: Int64, requests: Int64, input: Int64?, cached: Int64?, output: Int64?, model: String?)] = [:]
        for item in usage.values where item.date >= since && item.date <= latestValid {
            let date = yyyyMMdd(item.date, timeZone: timeZone)
            var prior = days[date] ?? (0, 0, nil, nil, nil, nil)
            prior.tokens = prior.tokens + min(Int64.max - prior.tokens, item.tokens)
            prior.requests = prior.requests + min(Int64.max - prior.requests, item.requests)
            if let input = item.inputTokens {
                prior.input = (prior.input ?? 0) + min(Int64.max - (prior.input ?? 0), input)
            }
            if let cached = item.cachedTokens {
                prior.cached = (prior.cached ?? 0) + min(Int64.max - (prior.cached ?? 0), cached)
            }
            if let output = item.outputTokens {
                prior.output = (prior.output ?? 0) + min(Int64.max - (prior.output ?? 0), output)
            }
            if let model = item.model, prior.model == nil { prior.model = model }
            days[date] = prior
        }
        let daily = days.keys.sorted(by: >).compactMap { key in
            days[key].map {
                AgentBridgeReport.DailyUsage(
                    date: key, totalTokens: $0.tokens, requests: $0.requests,
                    inputTokens: $0.input, cachedTokens: $0.cached, outputTokens: $0.output, model: $0.model
                )
            }
        }
        return AgentBridgeReport(id: kind.id, displayName: kind.displayName, updatedAt: last,
                                 providesSessionStatus: !projected.isEmpty, sessions: projected,
                                 quotaWindows: [], dailyUsage: daily)
    }

    private func string(_ value: Any?) -> String? {
        guard let text = value as? String, !text.isEmpty, text.utf8.count <= 256 else { return nil }
        return text
    }

    private static func timestamp(_ value: Any?) -> Date? {
        if let input = value as? String {
            return (try? Date.ISO8601FormatStyle(includingFractionalSeconds: true).parse(input))
                ?? (try? Date.ISO8601FormatStyle().parse(input))
        }
        guard let number = count(value), number > 0 else { return nil }
        let interval = Double(number) / (number > 100_000_000_000 ? 1000 : 1)
        return Date(timeIntervalSince1970: interval)
    }

    private static func count(_ value: Any?) -> Int64? {
        guard let number = value as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              let count = Int64(exactly: number.doubleValue), count >= 0 else { return nil }
        return count
    }

    private static func sum(_ values: Any?...) -> Int64? {
        let counts = values.compactMap(count)
        guard !counts.isEmpty else { return nil }
        return counts.reduce(0) { $0 + min(Int64.max - $0, $1) }
    }
}
