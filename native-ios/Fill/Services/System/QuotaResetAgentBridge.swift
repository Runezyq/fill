#if os(macOS)
import AppKit
import AppIntents
import Foundation
import FillCore

/// Zero-entitlement local bridge publishing privacy-safe quota reset dates and live multi-agent progress to:
/// 1) Shared preferences (`app.fill.quota.widget-shared`) for native macOS App Intents / Shortcuts
/// 2) Container `status.json` & `resets.md` (mirrored to `~/.fill/status.json` & `~/.fill/resets.md` by helper)
/// 3) Direct one-tap handoff to Things 3 (`things:///add`), Calendar/Reminders (`.ics`), and Personal Agents (Dots / Muse / Grok Bot).
enum QuotaResetAgentBridge {
    private static let queue = DispatchQueue(label: "fill.quota.reset.export", qos: .utility)
    private static let suiteName = "app.fill.quota.widget-shared"
    private static let payloadKey = "quota-reset-export-v1"
    private static let autoSyncTargetKey = "quota-reset-autosync-target-v1"
    private static let autoSyncScopeKey = "quota-reset-autosync-scope-v1"
    private static let syncedKeysKey = "quota-reset-autosynced-keys-v1"
    private static var lastPublishedFingerprint: String?
    private static var lastPublishTime: Date = .distantPast
    @MainActor private static var lastRebuildKey: String?
    @MainActor private static var lastRebuildAt: Date = .distantPast

    static var autoSyncTarget: ResetAutoSyncTarget {
        get {
            let raw = UserDefaults(suiteName: suiteName)?.string(forKey: autoSyncTargetKey) ?? ResetAutoSyncTarget.off.rawValue
            return ResetAutoSyncTarget(rawValue: raw) ?? .off
        }
        set {
            UserDefaults(suiteName: suiteName)?.set(newValue.rawValue, forKey: autoSyncTargetKey)
            lastPublishedFingerprint = nil
        }
    }

    static var autoSyncScope: ResetAutoSyncScope {
        get {
            let raw = UserDefaults(suiteName: suiteName)?.string(forKey: autoSyncScopeKey) ?? ResetAutoSyncScope.urgentOnly.rawValue
            return ResetAutoSyncScope(rawValue: raw) ?? .urgentOnly
        }
        set {
            UserDefaults(suiteName: suiteName)?.set(newValue.rawValue, forKey: autoSyncScopeKey)
            lastPublishedFingerprint = nil
        }
    }

    static func resetDeduplicationHistory() {
        UserDefaults(suiteName: suiteName)?.removeObject(forKey: syncedKeysKey)
    }

    private static func dedupKey(for entry: QuotaResetEntry, target: ResetAutoSyncTarget) -> String? {
        guard let resetsAt = entry.resetsAt else { return nil }
        let minuteBucket = Int(resetsAt.timeIntervalSince1970 / 60)
        return "\(target.rawValue)|\(entry.id)|\(minuteBucket)"
    }

    static func eligibleEntries(in entries: [QuotaResetEntry], scope: ResetAutoSyncScope, now: Date = Date()) -> [QuotaResetEntry] {
        entries.filter { entry in
            guard let resetsAt = entry.resetsAt, resetsAt > now else { return false }
            switch scope {
            case .allWindows: return true
            case .urgentOnly:
                guard let pct = entry.remainingPercent else { return false }
                return pct < 20
            }
        }
    }

    @MainActor
    @discardableResult
    static func syncEntry(_ entry: QuotaResetEntry, to target: ResetAutoSyncTarget) -> Bool {
        switch target {
        case .off: return false
        case .things3: return openInThings3(entry)
        case .calendar: return openCalendarReminder(entry)
        case .reminders: return queueReminderSync(entry)
        }
    }

    /// Writes a lightweight one-shot request file in Fill's app support directory that the non-sandboxed
    /// account helper immediately fulfills via native Apple Reminders (`osascript`), with `.ics` fallback if helper is idle.
    @MainActor
    @discardableResult
    static func queueReminderSync(_ entry: QuotaResetEntry) -> Bool {
        guard entry.resetsAt != nil else { return false }
        let directory = FillStorage.current.directory
        let reqURL = directory.appendingPathComponent("reminder-sync-requests.json")
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            let payload = try encoder.encode([entry])
            try payload.write(to: reqURL, options: .atomic)
            return true
        } catch {
            return openCalendarReminder(entry)
        }
    }

    @MainActor
    static func syncAllEligibleNow(_ entries: [QuotaResetEntry], target: ResetAutoSyncTarget, scope: ResetAutoSyncScope) -> Int {
        guard target != .off else { return 0 }
        let eligible = eligibleEntries(in: entries, scope: scope)
        if target == .reminders {
            guard !eligible.isEmpty else { return 0 }
            let directory = FillStorage.current.directory
            let reqURL = directory.appendingPathComponent("reminder-sync-requests.json")
            let encoder = JSONEncoder()
            encoder.dateEncodingStrategy = .iso8601
            if let data = try? encoder.encode(eligible) {
                try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try? data.write(to: reqURL, options: .atomic)
                return eligible.count
            }
            return 0
        }
        var count = 0
        for entry in eligible {
            if syncEntry(entry, to: target) { count += 1 }
        }
        return count
    }

    private static func runAutoSyncIfNeeded(_ snapshot: QuotaResetExportSnapshot) {
        let target = snapshot.autoSyncTarget
        guard target == .things3 || target == .calendar else { return }
        let defaults = UserDefaults(suiteName: suiteName)
        var seen = Set(defaults?.stringArray(forKey: syncedKeysKey) ?? [])
        let eligible = eligibleEntries(in: snapshot.resets, scope: snapshot.autoSyncScope)
        var newlySynced: [QuotaResetEntry] = []
        for entry in eligible {
            guard let key = dedupKey(for: entry, target: target), !seen.contains(key) else { continue }
            seen.insert(key)
            newlySynced.append(entry)
        }
        guard !newlySynced.isEmpty else { return }
        defaults?.set(Array(seen.suffix(120)), forKey: syncedKeysKey)
        Task { @MainActor in
            for entry in newlySynced {
                _ = syncEntry(entry, to: target)
            }
        }
    }

    @MainActor
    static func shouldRebuild(stateKey: String, now: Date) -> Bool {
        if stateKey != lastRebuildKey || now.timeIntervalSince(lastRebuildAt) >= 4.0 {
            lastRebuildKey = stateKey
            lastRebuildAt = now
            return true
        }
        return false
    }

    static func publish(_ snapshot: QuotaResetExportSnapshot) {
        let directory = FillStorage.current.directory
        queue.async {
            let now = Date()
            let fp = snapshot.semanticFingerprint
            if fp == lastPublishedFingerprint && now.timeIntervalSince(lastPublishTime) < 30 {
                return
            }
            lastPublishedFingerprint = fp
            lastPublishTime = now
            guard let data = try? snapshot.encodedJSON() else { return }
            let defaults = UserDefaults(suiteName: suiteName)
            defaults?.set(data, forKey: payloadKey)

            let jsonURL = directory.appendingPathComponent("status.json")
            let mdURL = directory.appendingPathComponent("resets.md")
            do {
                try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
                try data.write(to: jsonURL, options: .atomic)
                if let mdData = snapshot.markdownSummary().data(using: .utf8) {
                    try mdData.write(to: mdURL, options: .atomic)
                }
            } catch {
                // Shared UserDefaults remains the authoritative fallback for App Intents.
            }
            runAutoSyncIfNeeded(snapshot)
        }
    }

    static func latestSnapshot() -> QuotaResetExportSnapshot? {
        if let data = UserDefaults(suiteName: suiteName)?.data(forKey: payloadKey),
           let decoded = try? QuotaResetExportSnapshot.decodeJSON(data) {
            return decoded
        }
        let jsonURL = FillStorage.current.directory.appendingPathComponent("status.json")
        if let data = try? Data(contentsOf: jsonURL),
           let decoded = try? QuotaResetExportSnapshot.decodeJSON(data) {
            return decoded
        }
        return nil
    }

    @MainActor
    @discardableResult
    static func openInThings3(_ entry: QuotaResetEntry) -> Bool {
        guard let url = QuotaResetActions.things3URL(for: entry) else { return false }
        return NSWorkspace.shared.open(url)
    }

    @MainActor
    @discardableResult
    static func openCalendarReminder(_ entry: QuotaResetEntry) -> Bool {
        guard let ics = QuotaResetActions.icsCalendarEvent(for: entry),
              let data = ics.data(using: .utf8) else { return false }
        let safeID = entry.id.replacingOccurrences(of: ":", with: "-")
        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("fill-reset-\(safeID).ics")
        do {
            try data.write(to: url, options: .atomic)
            return NSWorkspace.shared.open(url)
        } catch {
            return false
        }
    }

    @MainActor
    @discardableResult
    static func copyForPersonalAgent(_ entry: QuotaResetEntry) -> Bool {
        let prompt = QuotaResetActions.personalAgentPrompt(for: entry)
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.setString(prompt, forType: .string)
    }

    @MainActor
    @discardableResult
    static func copyAllForPersonalAgent(_ entries: [QuotaResetEntry]) -> Bool {
        let snap = QuotaResetExportSnapshot(resets: entries)
        let text = "以下是 盏 · Fill 当前的 AI 额度重置时间，请帮我按需加入提醒事项或 Things 3：\n" + snap.shortcutsText()
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.setString(text, forType: .string)
    }

    @MainActor
    @discardableResult
    static func copyLiveProgressForPersonalAgent(_ snapshot: QuotaResetExportSnapshot? = nil) -> Bool {
        let resolved = snapshot ?? latestSnapshot() ?? QuotaResetExportSnapshot(resets: [])
        let text = QuotaResetActions.liveStatusPrompt(for: resolved)
        NSPasteboard.general.clearContents()
        return NSPasteboard.general.setString(text, forType: .string)
    }
}

// MARK: - Native macOS App Intents (Shortcuts / Siri / Dots / Muse / Grok Bot)

@available(macOS 14.0, *)
struct GetQuotaResetsIntent: AppIntent {
    static var title: LocalizedStringResource = "获取 AI 额度重置时间"
    static var description = IntentDescription("读取 盏 · Fill 当前的 Antigravity 与 Codex 额度剩余和精确重置时间，供提醒事项、Things 3 或 Personal Agent 使用。")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "返回 JSON", default: false)
    var asJSON: Bool

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        guard let snapshot = QuotaResetAgentBridge.latestSnapshot() else {
            return .result(value: asJSON ? #"{"schemaVersion":2,"agents":[],"resets":[]}"# : "盏 · Fill：尚未读取到额度重置时间，请先打开一次 盏。")
        }
        if asJSON, let data = try? snapshot.encodedJSON(), let text = String(data: data, encoding: .utf8) {
            return .result(value: text)
        }
        return .result(value: snapshot.shortcutsText())
    }
}

@available(macOS 14.0, *)
struct GetLiveAgentStatusIntent: AppIntent {
    static var title: LocalizedStringResource = "获取 AI 当前进度"
    static var description = IntentDescription("读取 Codex、Antigravity、Claude Code 等本地编程 Agent 当前正在做什么与实时阶段，供 Dots、Muse、Grok Bot 或快捷指令直接播报。")
    static var openAppWhenRun: Bool = false

    @Parameter(title: "返回 JSON", default: false)
    var asJSON: Bool

    func perform() async throws -> some IntentResult & ReturnsValue<String> {
        guard let snapshot = QuotaResetAgentBridge.latestSnapshot() else {
            return .result(value: asJSON ? #"{"schemaVersion":2,"agents":[],"resets":[]}"# : "盏 · Fill：尚未读取到本机 Agent 活动状态，请先打开一次 盏。")
        }
        if asJSON, let data = try? snapshot.encodedJSON(), let text = String(data: data, encoding: .utf8) {
            return .result(value: text)
        }
        return .result(value: snapshot.liveProgressText())
    }
}

@available(macOS 14.0, *)
struct FillAppShortcutsProvider: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(
            intent: GetLiveAgentStatusIntent(),
            phrases: [
                "用 \(.applicationName) 查看 AI 当前进度",
                "问 \(.applicationName) 现在在干什么"
            ],
            shortTitle: "获取 AI 当前进度",
            systemImageName: "waveform.path.ecg"
        )
        AppShortcut(
            intent: GetQuotaResetsIntent(),
            phrases: [
                "用 \(.applicationName) 获取 AI 额度重置时间",
                "查看 \(.applicationName) 额度重置时间"
            ],
            shortTitle: "获取 AI 额度重置时间",
            systemImageName: "drop"
        )
    }
}
#endif
