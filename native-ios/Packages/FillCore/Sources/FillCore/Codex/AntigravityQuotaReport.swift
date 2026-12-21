import Foundation

/// Only quota measurements are retained. In particular, the presentation history
/// cannot contain an account identifier, a conversation, credentials or a CLI message.
public struct AntigravityQuotaReport: Codable, Equatable, Sendable {
    public typealias Window = QuotaUsabilityResolver.Window

    /// The local quota sidecar normally produces one observation per minute.
    public static let freshness: TimeInterval = 180

    public enum Family: String, CaseIterable, Identifiable, Codable, Sendable {
        case gemini
        case thirdParty = "3p"

        public var id: String { rawValue }
        public var title: String { self == .gemini ? "Gemini" : "Claude / GPT" }

        public static func model(_ name: String?) -> Self? {
            guard let key = name?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() else { return nil }
            let third = key == "3p" || key.contains("claude") || key.contains("gpt")
            let google = key.contains("gemini")
            guard third != google else { return nil }
            return google ? .gemini : .thirdParty
        }

        static func group(_ id: String) -> Self? {
            switch id.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() {
            case "gemini": .gemini
            case "3p", "claude-gpt", "claude/gpt", "claude / gpt": .thirdParty
            default: nil
            }
        }
    }

    public enum Issue: String, Error, Equatable, Codable, Sendable {
        case missing, unreadable, invalid, empty, incompatible, incomplete, conflict
        case newerSample, future, resetDue, stale, switched, unclassified
        case notInstalled, signedOut, timeout, offline, rateLimited, commandFailed
        case disconnected, authorisation, synchronising

        public var message: String {
            switch self {
            case .missing: "未找到额度文件，请检查额度插件"
            case .unreadable: "无法读取额度文件，请检查目录权限"
            case .invalid: "额度数据格式或数值异常"
            case .empty: "插件没有返回额度数据"
            case .incompatible: "额度文件版本不兼容，请更新插件"
            case .incomplete: "本次未返回此窗口"
            case .conflict: "同一时刻返回了不同的额度"
            case .newerSample: "收到更旧的记录，保留上次读数"
            case .future: "上报时间在未来，请检查系统时间"
            case .resetDue: "已到重置时间，等待新读数"
            case .stale: "超过 3 分钟未更新，请检查额度插件"
            case .switched: "已切换账号，等待新读数"
            case .unclassified: "无法确认额度所属的模型组"
            case .notInstalled: "找不到 Antigravity CLI，请检查安装"
            case .signedOut: "登录已失效，请在 Antigravity 中重新登录"
            case .timeout: "查询超时，插件将自动重试"
            case .offline: "网络连接失败，请检查网络"
            case .rateLimited: "额度查询受限，请稍后再试"
            case .commandFailed: "额度查询未成功，请检查 Antigravity 登录状态"
            case .disconnected: "已断开，请在设置中连接 Antigravity"
            case .authorisation: "无法读取 Antigravity 目录，请重新授权"
            case .synchronising: "正在读取本机额度"
            }
        }
    }

    public struct Sample: Codable, Equatable, Sendable {
        public let remaining: Double
        public let resetsAt: Date?
        public let observedAt: Date

        var window: AntigravityQuotaWindow {
            .init(remainingPercent: remaining, usedPercent: 100 - remaining, resetsAt: resetsAt, observedAt: observedAt)
        }

        public var reading: QuotaUsabilityResolver.Reading {
            .init(remaining: remaining, resetsAt: resetsAt, observedAt: observedAt)
        }
    }

    public struct Cell: Codable, Equatable, Sendable {
        public let sample: Sample?
        public let issue: Issue?
        public var current: Sample? { issue == nil ? sample : nil }
        public var lastKnown: Bool { issue != nil && sample != nil }

        func checked(at now: Date, since: Date?, window: Window) -> Self {
            guard let sample else { return self }
            if let since, sample.observedAt < since { return .init(sample: nil, issue: .switched) }
            if sample.observedAt > now { return .init(sample: nil, issue: .future) }
            guard (0...100).contains(sample.remaining), sample.remaining.isFinite,
                  sample.resetsAt.map({ $0.timeIntervalSince(sample.observedAt) <= window.resetHorizon }) ?? true
            else { return .init(sample: nil, issue: .invalid) }
            guard issue == nil else { return self }
            if let reset = sample.resetsAt, reset <= now { return .init(sample: sample, issue: .resetDue) }
            if now.timeIntervalSince(sample.observedAt) > freshness { return .init(sample: sample, issue: .stale) }
            return self
        }
    }

    public struct Pool: Codable, Identifiable, Equatable, Sendable {
        public let family: Family
        public let fiveHour: Cell
        public let weekly: Cell
        public var id: String { family.rawValue }
        public var title: String { family.title }
        public subscript(_ window: Window) -> Cell { window == .weekly ? weekly : fiveHour }
        public var readings: QuotaUsabilityResolver.Readings {
            .init(fiveHour: fiveHour.current?.reading, weekly: weekly.current?.reading)
        }
    }

    public let pools: [Pool]
    public let official: Bool
    public let activeFamily: Family?
    private let activeFamilyObservedAt: Date?
    public var samples: [Sample] { pools.flatMap { [$0.fiveHour.sample, $0.weekly.sample].compactMap { $0 } } }
    public var lastObserved: Date? { samples.map(\.observedAt).max() }
    public var problems: [Issue] {
        var results = [Issue]()
        for pool in pools {
            for issue in [pool.fiveHour.issue, pool.weekly.issue].compactMap({ $0 }) where !results.contains(issue) {
                results.append(issue)
            }
        }
        return results
    }

    private init(pools: [Pool], official: Bool, activeFamily: Family?, activeFamilyObservedAt: Date? = nil) {
        self.pools = pools
        self.official = official
        self.activeFamily = activeFamily
        self.activeFamilyObservedAt = activeFamilyObservedAt
    }

    /// The observation date belongs to the individual window, never the last file read.
    public init(account: AntigravityAccountQuotaSnapshot?, bridge: AntigravityQuotaBridgeSnapshot?,
                previous: Self? = nil, issue: Issue? = nil, now: Date) {
        let model = Family.model(bridge?.activeModel)
        let group = Family.model(bridge?.poolName)
        let conflict = model != nil && group != nil && model != group
        let bridgeFamily = conflict ? nil : group ?? model
        let allowedBridge = account == nil && previous?.official != true && issue == nil &&
            bridge?.hasQuotaPercentages == true && bridge?.schemaVersion == 1
        let declared = account?.pools ?? []
        let bridgeTime = bridge?.updatedAt
        if let bridgeTime, (0...600).contains(now.timeIntervalSince(bridgeTime)),
           bridge?.schemaVersion == 1, let bridgeFamily {
            activeFamily = bridgeFamily
            activeFamilyObservedAt = bridgeTime
        } else {
            activeFamily = nil
            activeFamilyObservedAt = nil
        }
        official = account != nil || previous?.official == true
        let reportTime = account?.updatedAt ?? (allowedBridge ? bridgeTime : nil)
        let reportIssue: Issue? = {
            if let issue { return issue }
            if let account {
                if account.schemaVersion != 1 { return .incompatible }
                if account.pools.isEmpty { return .empty }
                if account.updatedAt > now { return .future }
                if !declared.contains(where: { Family.group($0.id) != nil }) { return .unclassified }
            } else if !allowedBridge { return .missing }
            else if bridgeFamily == nil { return .unclassified }
            return nil
        }()

        func cell(_ family: Family, _ key: Window) -> Cell {
            let prior = previous?.pools.first(where: { $0.family == family })?[key].sample
            func fallback(_ fault: Issue) -> Cell { .init(sample: prior, issue: fault) }
            if let reportIssue, account == nil || account?.schemaVersion != 1 || reportIssue == .future {
                return fallback(reportIssue)
            }
            let matching = declared.filter { Family.group($0.id) == family }
            var candidates = matching.compactMap { key == .weekly ? $0.weekly : $0.fiveHour }
            if allowedBridge, bridgeFamily == family, let bridge,
               let candidate = key == .weekly ? bridge.weekly : bridge.fiveHour {
                candidates.append(candidate)
            }
            var invalid: Issue? = matching.contains(where: { $0.invalidWindows.contains(key) }) ? .invalid : nil
            var latest: Sample?
            var ambiguous = false
            for raw in candidates {
                guard let time = raw.observedAt ?? reportTime else { invalid = .invalid; continue }
                guard time <= now, time <= (reportTime ?? time).addingTimeInterval(1) else { invalid = .future; continue }
                guard raw.remainingPercent.isFinite, (0...100).contains(raw.remainingPercent),
                      raw.usedPercent.isFinite, (0...100).contains(raw.usedPercent),
                      abs(raw.remainingPercent + raw.usedPercent - 100) <= 0.02,
                      raw.resetsAt.map({ $0.timeIntervalSince(time) <= key.resetHorizon }) ?? true else {
                    invalid = .invalid
                    continue
                }
                let sample = Sample(remaining: raw.remainingPercent, resetsAt: raw.resetsAt, observedAt: time)
                if let best = latest, best.observedAt == time {
                    if best != sample { ambiguous = true }
                } else if time > (latest?.observedAt ?? .distantPast) {
                    latest = sample
                    ambiguous = false
                }
            }
            if ambiguous { return fallback(.conflict) }
            guard let sample = latest else { return fallback(reportIssue ?? invalid ?? .incomplete) }
            if let prior, prior.observedAt > sample.observedAt { return fallback(reportIssue ?? .newerSample) }
            if let prior, prior.observedAt == sample.observedAt, prior != sample { return fallback(.conflict) }
            return Cell(sample: sample, issue: reportIssue).checked(at: now, since: nil, window: key)
        }

        pools = Family.allCases.map { family in
            Pool(family: family, fiveHour: cell(family, .fiveHour), weekly: cell(family, .weekly))
        }
    }

    /// A clock tick can retire a reading, never refill it. An older account's history
    /// must not be visible or used to trigger a reminder after a switch.
    public func at(_ now: Date, since: Date? = nil) -> Self {
        let checked = pools.map { pool in
            Pool(family: pool.family,
                 fiveHour: pool.fiveHour.checked(at: now, since: since, window: .fiveHour),
                 weekly: pool.weekly.checked(at: now, since: since, window: .weekly))
        }
        let activeTime = activeFamilyObservedAt.flatMap { time -> Date? in
            guard (0...600).contains(now.timeIntervalSince(time)), time >= (since ?? .distantPast) else { return nil }
            return time
        }
        return Self(pools: checked, official: official, activeFamily: activeTime == nil ? nil : activeFamily,
                    activeFamilyObservedAt: activeTime)
    }

    public func unavailable(_ fault: Issue) -> Self {
        let rows = pools.map { pool in
            Pool(family: pool.family,
                 fiveHour: .init(sample: pool.fiveHour.sample, issue: fault),
                 weekly: .init(sample: pool.weekly.sample, issue: fault))
        }
        return Self(pools: rows, official: official, activeFamily: nil)
    }

    var account: AntigravityAccountQuotaSnapshot? {
        guard official else { return nil }
        let current = pools.compactMap { row -> AntigravityAccountQuotaSnapshot.Pool? in
            guard !row.readings.isEmpty else { return nil }
            return .init(id: row.id, fiveHour: row.fiveHour.current?.window, weekly: row.weekly.current?.window)
        }
        guard let updatedAt = current.flatMap({ [$0.fiveHour?.observedAt, $0.weekly?.observedAt] }).compactMap({ $0 }).max() else { return nil }
        return .init(schemaVersion: 1, updatedAt: updatedAt, pools: current)
    }
}

public extension AntigravityQuotaReport {
    /// Round up the last fraction of a second so a positive duration never
    /// renders as zero. Re-evaluate against the absolute deadline after sleep.
    static func countdown(until date: Date, at now: Date) -> String? {
        let seconds = date.timeIntervalSince(now)
        guard seconds.isFinite, seconds > 0, seconds <= 8 * 86_400 else { return nil }
        let whole = Int(ceil(seconds))
        let clock = String(format: "%02d:%02d:%02d", whole / 3600 % 24, whole / 60 % 60, whole % 60)
        return whole >= 86_400 ? "\(whole / 86_400) 天 " + clock : clock
    }

    static func percent(_ remaining: Double) -> String {
        guard remaining.isFinite, (0...100).contains(remaining) else { return "未上报" }
        if remaining > 0, remaining < 0.01 { return "<0.01%" }
        if remaining < 100, remaining > 99.99 { return ">99.99%" }
        return remaining.formatted(.number.locale(Locale(identifier: "zh_CN")).precision(.fractionLength(0...2))) + "%"
    }
}
