import Foundation
import Observation
import SwiftUI
import FillCore
#if os(macOS)
import AppKit
#endif

enum AppLocalization {
    static let storageKey = "appLanguage"

    @Observable
    final class Observer: @unchecked Sendable {
        var preference: String

        init(_ preference: String) {
            self.preference = preference
        }
    }

    private final class Cache: @unchecked Sendable {
        let lock = NSLock()
        var preference: String
        let systemLanguageCode: String
        let launchLanguageCode: String
        var bundles: [String: Bundle] = [:]
        var tables: [String: [String: String]] = [:]

        init() {
            let saved = UserDefaults.standard.string(forKey: AppLocalization.storageKey) ?? "system"
            self.preference = saved
            let sysCode = SystemLocaleDefaults.resolve().languageCode
            self.systemLanguageCode = sysCode
            if let preferred = Bundle.main.preferredLocalizations.first?.lowercased() {
                self.launchLanguageCode = preferred.hasPrefix("en") ? "en" : "zh-Hans"
            } else {
                self.launchLanguageCode = (saved == "en") ? "en" : ((saved == "zh-Hans") ? "zh-Hans" : sysCode)
            }
        }
    }

    private static let cache = Cache()
    private static let observer = Observer(cache.preference)

    static var systemLanguageCode: String {
        cache.systemLanguageCode
    }

    static var currentPreference: String {
        if Thread.isMainThread {
            return observer.preference
        }
        cache.lock.lock()
        defer { cache.lock.unlock() }
        return cache.preference
    }

    static var launchLanguageCode: String {
        cache.launchLanguageCode
    }

    static func applyLanguagePreference(_ preference: String) {
        cache.lock.lock()
        cache.preference = preference
        cache.lock.unlock()

        let defaults = UserDefaults.standard
        if defaults.string(forKey: storageKey) != preference {
            defaults.set(preference, forKey: storageKey)
        }
        switch preference {
        case "zh-Hans", "en":
            if defaults.stringArray(forKey: "AppleLanguages") != [preference] {
                defaults.set([preference], forKey: "AppleLanguages")
            }
        default:
            if defaults.object(forKey: "AppleLanguages") != nil {
                defaults.removeObject(forKey: "AppleLanguages")
            }
        }

        if Thread.isMainThread {
            if observer.preference != preference {
                observer.preference = preference
            }
        } else {
            DispatchQueue.main.async {
                if observer.preference != preference {
                    observer.preference = preference
                }
            }
        }
    }

    static func languageBinding(
        for storage: Binding<String>,
        onChanged: ((String) -> Void)? = nil
    ) -> Binding<String> {
        Binding(
            get: { storage.wrappedValue },
            set: { next in
                applyLanguagePreference(next)
                storage.wrappedValue = next
                onChanged?(next)
            }
        )
    }

    static func needsRestart(for preference: String = currentPreference) -> Bool {
        resolvedLanguageCode(for: preference) != cache.launchLanguageCode
    }

    #if os(macOS)
    @MainActor
    static func relaunchApp() {
        let url = Bundle.main.bundleURL
        let config = NSWorkspace.OpenConfiguration()
        config.createsNewApplicationInstance = true
        NSWorkspace.shared.openApplication(at: url, configuration: config) { _, _ in
            Task { @MainActor in
                NSApp.terminate(nil)
            }
        }
    }
    #endif

    static func resolvedLanguageCode(for preference: String = currentPreference) -> String {
        switch preference {
        case "zh-Hans":
            return "zh-Hans"
        case "en":
            return "en"
        default:
            return cache.systemLanguageCode
        }
    }

    static func locale(for preference: String) -> Locale {
        Locale(identifier: resolvedLanguageCode(for: preference))
    }

    static func isEnglish(preference: String = currentPreference) -> Bool {
        resolvedLanguageCode(for: preference) == "en"
    }

    static func bundle(for preference: String = currentPreference) -> Bundle {
        let code = resolvedLanguageCode(for: preference)
        cache.lock.lock()
        if let existing = cache.bundles[code] {
            cache.lock.unlock()
            return existing
        }
        cache.lock.unlock()

        let resolved: Bundle
        if let path = Bundle.main.path(forResource: code, ofType: "lproj"),
           let localizedBundle = Bundle(path: path) {
            resolved = localizedBundle
        } else {
            resolved = .main
        }

        cache.lock.lock()
        cache.bundles[code] = resolved
        cache.lock.unlock()
        return resolved
    }

    private static func stringTable(for code: String) -> [String: String] {
        cache.lock.lock()
        if let existing = cache.tables[code] {
            cache.lock.unlock()
            return existing
        }
        cache.lock.unlock()

        var loaded: [String: String] = [:]
        if let url = Bundle.main.url(forResource: "Localizable", withExtension: "strings", subdirectory: "\(code).lproj"),
           let data = try? Data(contentsOf: url),
           let plist = try? PropertyListSerialization.propertyList(from: data, options: [], format: nil) as? [String: String] {
            loaded = plist
        }

        cache.lock.lock()
        cache.tables[code] = loaded
        cache.lock.unlock()
        return loaded
    }

    /// Programmatic localization lookup for non-SwiftUI strings (AppKit menu bar items, alerts, errors, window titles).
    static func tr(_ key: String, preference: String = currentPreference) -> String {
        let code = resolvedLanguageCode(for: preference)
        let table = stringTable(for: code)
        if let hit = table[key] {
            return hit
        }
        return key
    }

    /// Translates static keys and dynamic Chinese telemetry/countdown/cycle strings into clean Apple-style English
    /// when the active app language is English; returns the input unchanged in Chinese.
    static func localize(_ raw: String) -> String {
        guard isEnglish(), !raw.isEmpty else { return raw }
        let exact = tr(raw)
        if exact != raw { return exact }

        let s = raw
        if s.hasPrefix("已接入 ") && s.hasSuffix(" · 事件驱动低耗监测") {
            let inner = String(s.dropFirst("已接入 ".count).dropLast(" · 事件驱动低耗监测".count))
            return "Connected to \(inner) · Event-driven low-power monitor"
        }
        if s.hasPrefix("已接入 ") && s.hasSuffix("，事件驱动低耗同步") {
            let inner = String(s.dropFirst("已接入 ".count).dropLast("，事件驱动低耗同步".count))
            return "Connected to \(inner) · Event-driven low-power sync"
        }
        if s.hasPrefix("已连接 ") {
            return "Connected: \(s.dropFirst("已连接 ".count))"
        }
        if s.hasPrefix("已追踪周期 · 5h 窗口 ") && s.hasSuffix("后重置") {
            let inner = String(s.dropFirst("已追踪周期 · 5h 窗口 ".count).dropLast("后重置".count))
            return "Tracked cycle · 5h resets in \(localizeDuration(inner))"
        }
        if s.hasPrefix("已追踪周期 · ") && s.hasSuffix("后重置") {
            let inner = String(s.dropFirst("已追踪周期 · ".count).dropLast("后重置".count))
            return "Tracked cycle · Resets in \(localizeDuration(inner))"
        }
        if s.hasPrefix("按账本周期 · ") && s.hasSuffix(" 重置") {
            let inner = String(s.dropFirst("按账本周期 · ".count).dropLast(" 重置".count))
            return "Ledger cycle · Resets \(inner)"
        }
        if s.hasPrefix("预计重置 ") {
            return "Resets \(s.dropFirst("预计重置 ".count))"
        }
        if s.hasPrefix("预计 ") && s.hasSuffix(" 重置") {
            let inner = String(s.dropFirst("预计 ".count).dropLast(" 重置".count))
            return "Resets \(inner)"
        }
        if s.hasPrefix("更新于 ") {
            return "Updated \(s.dropFirst("更新于 ".count))"
        }
        if s.hasPrefix("手机同步 ") {
            return "iPhone synced \(s.dropFirst("手机同步 ".count))"
        }
        if s.hasPrefix("专注进行中 · 后台共有 ") && s.hasSuffix(" 个 Agent 并行运行") {
            let inner = String(s.dropFirst("专注进行中 · 后台共有 ".count).dropLast(" 个 Agent 并行运行".count))
            return "Focusing · \(inner) agents active in background"
        }
        if s.contains(" · ") {
            let parts = s.components(separatedBy: " · ")
            let mapped = parts.map { localizeClause($0) }
            let joined = mapped.joined(separator: " · ")
            if joined != s { return joined }
        }
        return localizeClause(s)
    }

    private static func localizeClause(_ raw: String) -> String {
        let exact = tr(raw)
        if exact != raw { return exact }
        var s = raw
        if s.hasPrefix("上次 ") {
            return "Last \(s.dropFirst("上次 ".count))"
        }
        if s.hasPrefix("已耗 ") {
            return "Used \(s.dropFirst("已耗 ".count))"
        }
        if s.hasPrefix("已运行 ") {
            return "Elapsed \(localizeDuration(String(s.dropFirst("已运行 ".count))))"
        }
        if s.hasPrefix("更新于 ") {
            return "Updated \(s.dropFirst("更新于 ".count))"
        }
        if s.hasPrefix("正在调用 ") {
            return "Calling \(s.dropFirst("正在调用 ".count))"
        }
        if s.hasPrefix("终端 · ") {
            return "Terminal · \(s.dropFirst("终端 · ".count))"
        }
        let tokenReplacements: [(String, String)] = [
            ("菜单栏灵动胶囊已显示", "Menu Bar Capsule active"),
            ("事件驱动低耗监测", "Event-driven low-power monitor"),
            ("事件驱动低耗同步", "Event-driven low-power sync"),
            ("开始任务后自动刷新", "Auto-updates on task"),
            ("本轮任务已结束", "Turn finished"),
            ("实时追踪中", "Tracking live"),
            ("正在处理工具结果", "Processing tool result"),
            ("工具执行", "Tool Execution"),
            ("新指令", "New Prompt"),
            ("模型规划", "Planning"),
            ("调用工具", "Tool Call"),
            ("执行命令", "Command"),
            ("修改文件", "File Edit"),
            ("整理上下文", "Compacting"),
            ("查阅文件", "Reading Files"),
            ("搜索代码", "Searching"),
            ("联网检索", "Web Search"),
            ("生成回复", "Writing"),
            ("生成中", "Thinking"),
            ("任务开始", "Starting"),
            ("等待审批", "Awaiting Approval"),
            ("待审批", "Approval"),
            ("等待回复", "Awaiting Input"),
            ("待回复", "Input"),
            ("正在活动", "Active"),
            ("执行中", "Running"),
            ("本轮已完成", "Turn Complete"),
            ("本轮完成", "Turn Complete"),
            ("已完成", "Done"),
            ("本轮已停止", "Stopped"),
            ("暂无新活动", "Quiet"),
            ("等待状态上报", "Waiting"),
            ("待刷新", "Pending"),
            ("终端", "Terminal"),
            ("盏 · Fill", "Fill"),
            ("思考", "Thinking"),
            ("5h 重置", "5h Reset"),
            ("7d 重置", "7d Reset"),
            ("周重置", "Weekly Reset"),
            ("即将重置", "Resetting soon"),
            ("已到期", "Due"),
            ("今天到期", "Due today"),
            ("明天到期", "Due tomorrow")
        ]
        for (zh, en) in tokenReplacements {
            if s.contains(zh) {
                s = s.replacingOccurrences(of: zh, with: en)
            }
        }
        let regexPatterns: [(String, String)] = [
            (#"(\d+)\s*个今日会话"#, "$1 sessions today"),
            (#"(\d+)\s*会话"#, "$1 sessions"),
            (#"约\s*(\d+)\s*分钟?"#, "~$1m"),
            (#"(\d+)\s*个活动"#, "$1 active"),
            (#"(\d+)\s*路"#, "$1 active"),
            (#"(\d+)\s*轮"#, "$1 sessions"),
            (#"^(\d+)\s*个$"#, "$1"),
            (#"本轮\s*([0-9.,]+[KMBkmb]?)\s*tok"#, "Turn $1 tok"),
            (#"今日\s*([0-9.,]+[KMBkmb]?)\s*tok"#, "Today $1 tok"),
            (#"今日\s*(\d+)\s*次"#, "$1 today"),
            (#"7天\s*(\d+)\s*次"#, "$1 in 7d"),
            (#"(\d+)\s*次"#, "$1 calls"),
            (#"^剩\s*(\d+%?)$"#, "$1 left"),
            (#"剩余\s*([0-9.]+%?)"#, "$1 left"),
            (#"^(.+)\s+重置$"#, "Resets $1"),
            (#"(\S+)/月"#, "$1/mo"),
            (#"(\S+)/天"#, "$1/day")
        ]
        for (pattern, template) in regexPatterns {
            s = s.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        return localizeDuration(s)
    }

    static func localizeDuration(_ input: String) -> String {
        guard isEnglish() else { return input }
        var out = input
        let patterns: [(String, String)] = [
            (#"(\d+)\s*天\s*(\d+)\s*小时"#, "$1d $2h"),
            (#"(\d+)\s*天\s*(\d+)\s*时"#, "$1d $2h"),
            (#"(\d+)\s*小时\s*(\d+)\s*分钟?"#, "$1h $2m"),
            (#"(\d+)\s*时\s*(\d+)\s*分钟?"#, "$1h $2m"),
            (#"(\d+)\s*分\s*(\d+)\s*秒"#, "$1m $2s"),
            (#"(\d+)\s*天"#, "$1d"),
            (#"(\d+)\s*小时"#, "$1h"),
            (#"(\d+)\s*分钟"#, "$1 min"),
            (#"(\d+)\s*分"#, "$1m"),
            (#"(\d+)\s*秒"#, "$1s")
        ]
        for (pattern, template) in patterns {
            out = out.replacingOccurrences(of: pattern, with: template, options: .regularExpression)
        }
        return out
    }
}

private struct LocalizedNavigationTitleModifier: ViewModifier {
    let key: String
    @AppStorage(AppLocalization.storageKey) private var appLanguage = "system"

    func body(content: Content) -> some View {
        content.navigationTitle(AppLocalization.tr(key, preference: appLanguage))
    }
}

extension View {
    /// Sets a macOS/iOS navigation title that reacts live to the in-app language switcher.
    func localizedNavigationTitle(_ key: String) -> some View {
        modifier(LocalizedNavigationTitleModifier(key: key))
    }
}
