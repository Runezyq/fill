#if os(macOS)
import Foundation
import Observation

@MainActor @Observable
final class CodexMenuBarPreferences {
    enum Mode: String, CaseIterable {
        case compact, detailed, custom

        var title: String {
            switch self {
            case .compact: "简洁"
            case .detailed: "详细"
            case .custom: "自定义"
            }
        }
    }

    enum Field: String, CaseIterable {
        case fiveHour, weekly, nextReset, task, reportedAt, actions

        static var allCases: [Field] { [.fiveHour, .weekly, .nextReset, .task, .reportedAt, .actions] }

        var title: String {
            switch self {
            case .fiveHour: "5 小时剩余"
            case .weekly: "7 天剩余"
            case .nextReset: "下次重置时间"
            case .task: "Codex 任务状态"
            case .reportedAt: "最近上报时间"
            case .actions: "快捷入口"
            }
        }
    }

    private static let modeKey = "codex.menuBar.mode"
    private static let fieldsKey = "codex.menuBar.customFields"
    private let defaults: UserDefaults
    @ObservationIgnored var onChange: (() -> Void)?

    var mode: Mode {
        didSet {
            guard mode != oldValue else { return }
            defaults.set(mode.rawValue, forKey: Self.modeKey)
            onChange?()
        }
    }
    private(set) var customFields: Set<Field>

    var fields: Set<Field> {
        switch mode {
        case .compact: [.fiveHour, .weekly, .nextReset, .task]
        case .detailed: Set(Field.allCases)
        case .custom: customFields
        }
    }

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        mode = defaults.string(forKey: Self.modeKey).flatMap(Mode.init(rawValue:)) ?? .compact
        let saved = Set((defaults.stringArray(forKey: Self.fieldsKey) ?? []).compactMap(Field.init(rawValue:)))
        customFields = saved.isEmpty ? [.fiveHour, .weekly, .nextReset, .task] : saved
    }

    func set(_ field: Field, visible: Bool) {
        var selection = customFields
        if visible { selection.insert(field) } else { selection.remove(field) }
        guard !selection.isEmpty, selection != customFields else { return }
        customFields = selection
        defaults.set(Field.allCases.filter(selection.contains).map(\.rawValue), forKey: Self.fieldsKey)
        onChange?()
    }
}
#endif
