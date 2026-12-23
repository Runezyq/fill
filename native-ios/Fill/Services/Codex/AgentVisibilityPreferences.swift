import Foundation
import Observation
import SwiftUI
import FillCore

/// Controls which AI Agent sources are shown & monitored across Fill,
/// plus optional user-defined display names and compact menu-bar abbreviations (e.g. "DSH").
@MainActor
@Observable
final class AgentVisibilityPreferences {
    private static let storageKey = "agent.visibility.enabled.v1"
    private static let customDisplayNameKey = "agent.custom.display-name.v1"
    private static let customShortTagKey = "agent.custom.short-tag.v1"

    private let defaults: UserDefaults
    private var enabledMap: [String: Bool]
    private var customDisplayNameMap: [String: String]
    private var customShortTagMap: [String: String]
    var onChange: (() -> Void)?
    @ObservationIgnored var onMonitoringChange: (() -> Void)?
    // These are not DevTaskSource IDs. Store the policy and selection in one write.
    // An existing user's display switches keep their original display-only semantics.
    private static let scopedKey = "$explicitMonitoring"
    private static let bridgeKey = "$includeBridge"
    var usesExplicitMonitoring: Bool { enabledMap[Self.scopedKey] == true }
    var monitorBridge: Bool { !usesExplicitMonitoring || enabledMap[Self.bridgeKey] == true }

    func shouldMonitor(_ source: DevTaskSource) -> Bool {
        guard source != .cursor && source != .geminiCLI else { return false }
        return !usesExplicitMonitoring || isEnabled(source)
    }

    func connect(_ source: DevTaskSource, startingEmpty: Bool) {
        guard startingEmpty, enabledMap.isEmpty, customDisplayNameMap.isEmpty, customShortTagMap.isEmpty else {
            setEnabled(source, true)
            return
        }
        var selected = [Self.scopedKey: true]
        for option in DevTaskSource.allCases + LocalAgentKind.allCases.map(\.source) {
            selected[option.rawValue] = option == source
        }
        selected[source.rawValue] = true
        enabledMap = selected
        saveSelection()
    }

    func setBridgeEnabled(_ enabled: Bool) {
        guard usesExplicitMonitoring, enabled != monitorBridge else { return }
        enabledMap[Self.bridgeKey] = enabled
        saveSelection()
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        self.enabledMap = (defaults.dictionary(forKey: Self.storageKey) as? [String: Bool]) ?? [:]
        self.customDisplayNameMap = (defaults.dictionary(forKey: Self.customDisplayNameKey) as? [String: String]) ?? [:]
        self.customShortTagMap = (defaults.dictionary(forKey: Self.customShortTagKey) as? [String: String]) ?? [:]
    }

    func isEnabled(_ source: DevTaskSource) -> Bool {
        guard source != .cursor && source != .geminiCLI else { return false }
        return enabledMap[source.rawValue] ?? true
    }

    func setEnabled(_ source: DevTaskSource, _ enabled: Bool) {
        guard isEnabled(source) != enabled else { return }
        enabledMap[source.rawValue] = enabled
        saveSelection()
    }

    private func saveSelection() {
        defaults.set(enabledMap, forKey: Self.storageKey)
        if usesExplicitMonitoring { onMonitoringChange?() }
        onChange?()
    }

    var enabledSources: [DevTaskSource] {
        DevTaskSource.allCases.filter { isEnabled($0) }
    }

    func binding(for source: DevTaskSource) -> Binding<Bool> {
        Binding(
            get: { self.isEnabled(source) },
            set: { self.setEnabled(source, $0) }
        )
    }

    // MARK: - Custom Display Name & Menu Bar Short Tag

    func customDisplayName(for source: DevTaskSource) -> String {
        customDisplayNameMap[source.rawValue] ?? ""
    }

    func displayName(for source: DevTaskSource) -> String {
        if let custom = customDisplayNameMap[source.rawValue]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !custom.isEmpty {
            return custom
        }
        return source.displayName
    }

    func customShortTag(for source: DevTaskSource) -> String {
        customShortTagMap[source.rawValue] ?? ""
    }

    func shortTag(for source: DevTaskSource) -> String {
        if let custom = customShortTagMap[source.rawValue]?.trimmingCharacters(in: .whitespacesAndNewlines),
           !custom.isEmpty {
            return String(custom.prefix(12))
        }
        return Self.defaultShortTag(for: source, resolvedDisplayName: displayName(for: source))
    }

    func hasCustomLabels(for source: DevTaskSource) -> Bool {
        !customDisplayName(for: source).isEmpty || !customShortTag(for: source).isEmpty
    }

    func setCustomLabels(for source: DevTaskSource, displayName: String, shortTag: String) {
        let trimmedName = String(displayName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(32))
        let trimmedTag = String(shortTag.trimmingCharacters(in: .whitespacesAndNewlines).prefix(12))
        var changed = false

        if trimmedName.isEmpty {
            if customDisplayNameMap.removeValue(forKey: source.rawValue) != nil { changed = true }
        } else if customDisplayNameMap[source.rawValue] != trimmedName {
            customDisplayNameMap[source.rawValue] = trimmedName
            changed = true
        }

        if trimmedTag.isEmpty {
            if customShortTagMap.removeValue(forKey: source.rawValue) != nil { changed = true }
        } else if customShortTagMap[source.rawValue] != trimmedTag {
            customShortTagMap[source.rawValue] = trimmedTag
            changed = true
        }

        guard changed else { return }
        defaults.set(customDisplayNameMap, forKey: Self.customDisplayNameKey)
        defaults.set(customShortTagMap, forKey: Self.customShortTagKey)
        onChange?()
    }

    func resetCustomLabels(for source: DevTaskSource) {
        setCustomLabels(for: source, displayName: "", shortTag: "")
    }

    static func defaultShortTag(for source: DevTaskSource, resolvedDisplayName: String? = nil) -> String {
        switch source {
        case .antigravity: return "AGY"
        case .codex: return "Codex"
        case .claudeCode: return "Claude"
        case .geminiCLI: return "Gemini"
        case .cursor: return "Cursor"
        case .thirdParty(let id, let rawName):
            let name = (resolvedDisplayName ?? rawName).trimmingCharacters(in: .whitespacesAndNewlines)
            let combined = "\(id) \(name)".lowercased()
            if combined.contains("deepseek") && combined.contains("harness") { return "DSH" }
            if combined.contains("deepseek") { return "DS" }
            if combined.contains("opencode") { return "OC" }
            if combined.contains("qwen") { return "Qwen" }
            if combined.contains("minimax") { return "MM" }
            if combined.contains("workbuddy") { return "WB" }
            if name.count <= 6 && !name.isEmpty { return name }
            let acronym = compactAcronym(from: name.isEmpty ? id : name)
            return acronym.isEmpty ? String((name.isEmpty ? id : name).prefix(6)) : acronym
        }
    }

    private static func compactAcronym(from text: String) -> String {
        let words = text.split { $0 == " " || $0 == "-" || $0 == "_" }
        var letters = ""
        for word in words {
            guard let first = word.first else { continue }
            letters.append(first.uppercased())
            // Capture internal CamelCase capitals (e.g., "DeepSeek" -> "DS")
            var prevLower = first.isLowercase
            for ch in word.dropFirst() {
                if ch.isUppercase && prevLower {
                    letters.append(ch)
                }
                prevLower = ch.isLowercase
            }
            if letters.count >= 4 { break }
        }
        return String(letters.prefix(4))
    }

    static func subtitle(for source: DevTaskSource) -> String {
        switch source {
        case .antigravity: return "Antigravity 本地实时进度与 5h / 7d 周期"
        case .codex: return "Codex 本地会话、5h / 7d 额度与防浪费提醒"
        case .claudeCode: return "Claude Code（~/.claude）只读进度监测"
        case .geminiCLI: return "Gemini CLI（~/.gemini/tmp）只读进度监测"
        case .cursor: return "Cursor 工作区活跃状态只读监测"
        case .thirdParty: return "本机会话与用量只读监测"
        }
    }
}
