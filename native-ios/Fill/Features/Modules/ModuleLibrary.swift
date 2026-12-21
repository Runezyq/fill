#if os(macOS)
import Foundation
import Observation
import FillCore

/// Native code stays signed. The selected modules own their extracted
/// manifests. The core monitor is shared by the consumers that need it.
@MainActor @Observable
final class ModuleLibrary {
    static let shared: ModuleLibrary = {
        let testing = ProcessInfo.processInfo.arguments.contains("--ui-testing") ||
            Bundle.main.bundleIdentifier?.hasSuffix(".fixturechecks") == true
        let testName = "tf-modules-" + String(ProcessInfo.processInfo.processIdentifier)
        let base = testing ? FileManager.default.temporaryDirectory.appendingPathComponent(testName)
            : FillStorage.current.directory
        let defaults = testing ? (UserDefaults(suiteName: testName) ?? .standard) : .standard
        let upgrading = testing || FileManager.default.fileExists(atPath: base.appendingPathComponent("data.json").path)
            || defaults.bool(forKey: "experience.onboarding.mac.v1.completed")
            || defaults.object(forKey: "features.billing-planning.enabled.v1") != nil
        return ModuleLibrary(root: base.appendingPathComponent("Modules-v1"), defaults: defaults, upgrading: upgrading)
    }()

    private let defaults: UserDefaults
    // Closing the welcome window and coming back later still counts as first setup.
    // An existing installation with all modules intentionally off must keep its choices.
    private static let pendingKey = "welcome.first-tool.pending.v1"
    var startsWithOneTool: Bool { !needsQuotas && defaults.bool(forKey: Self.pendingKey) }
    private let repository: ModuleRepository?
    private static let key = FillStorage.current.enabledModulesKey
    private(set) var enabled: Set<String> = []
    private(set) var features: Set<String> = []
    private(set) var cards: [DashboardExtension] = []
    var issue: String?
    @ObservationIgnored var runtimeChanged: (() -> Void)?
    @ObservationIgnored private var installed: [String: Set<String>] = [:]
    var entries: [ModuleEntry] { repository?.entries ?? [] }
    var needsAgents: Bool { features.contains("tasks") || features.contains("cards") || features.contains("calendar") }
    var needsQuotas: Bool { needsAgents || features.contains("usage.meter") }
    var activity: Bool { features.contains("tasks") }
    var spending: Bool { features.contains("usage.meter") }
    var sharing: Bool { features.contains("cards") }
    var accounts: Bool { features.contains("accounts") }

    init(root: URL, defaults: UserDefaults, upgrading: Bool) {
        self.defaults = defaults
        if !upgrading, defaults.object(forKey: Self.key) == nil,
           !defaults.bool(forKey: "experience.welcome.completed.v1") {
            defaults.set(true, forKey: Self.pendingKey)
        }
        do { repository = try ModuleRepository(directory: root) }
        catch { repository = nil; issue = error.localizedDescription; return }
        guard let repository else { return }
        let requested: Set<String>
        if let stored = defaults.stringArray(forKey: Self.key) {
            requested = Set(stored)
        } else if upgrading {
            var migrated = Set(repository.entries.map(\.id)).subtracting(["cache"])
            if defaults.object(forKey: "features.billing-planning.enabled.v1") as? Bool == false { migrated.remove("ledger") }
            if defaults.object(forKey: "features.pro-workspace.enabled.v1") as? Bool == false { migrated.remove("calendar") }
            requested = migrated
        } else {
            requested = []
        }
        for id in requested where repository.entries.contains(where: { $0.id == id }) {
            do { installed[id] = try repository.enable(id) }
            catch { issue = error.localizedDescription }
        }
        if let cards = try? repository.customCards() { self.cards = cards }
        publish()
    }

    func set(_ id: String, enabled: Bool) {
        guard let repository, self.enabled.contains(id) != enabled else { return }
        do {
            if enabled {
                installed[id] = try repository.enable(id)
            } else {
                try repository.disable(id)
                installed[id] = nil
            }
            issue = nil
            publish()
            runtimeChanged?()
        } catch { issue = error.localizedDescription }
    }

    func install(_ card: DashboardExtension) {
        guard let repository else { return }
        do {
            try repository.install(card)
            cards = try repository.customCards()
            issue = nil
        } catch { issue = error.localizedDescription }
    }

    func remove(_ card: DashboardExtension) {
        guard let repository else { return }
        do {
            try repository.remove(card)
            cards.removeAll { $0.id == card.id }
            issue = nil
        } catch { issue = error.localizedDescription }
    }

    private func publish() {
        enabled = Set(installed.keys)
        features = installed.values.reduce(into: Set<String>()) { $0.formUnion($1) }
        if needsQuotas, defaults.bool(forKey: Self.pendingKey) {
            defaults.removeObject(forKey: Self.pendingKey)
        }
        defaults.set(enabled.sorted(), forKey: Self.key)
        defaults.set(features.contains("ledger"), forKey: "features.billing-planning.enabled.v1")
        defaults.set(features.contains("calendar"), forKey: "features.pro-workspace.enabled.v1")
    }
}
/// Keep the two independent LaunchAgents in sync with their consumers.
/// On a disabled → enabled transition, do not replay requests that were
/// accepted in a previous configuration.
private struct HelperSelection: Codable, Equatable {
    let version: Int
    let accounts: Bool
    let activity: Bool
    let accountsSince: Double
    let activitySince: Double
}

extension ModuleLibrary {
    func updateHelpers(in directory: URL, accountAccess: Bool, now: Date = Date()) {
        let file = directory.appendingPathComponent("module-runtime.json")
        let previous = try? JSONDecoder().decode(HelperSelection.self, from: Data(contentsOf: file))
        let useAccounts = accounts && accountAccess
        let current = HelperSelection(
            version: 1, accounts: useAccounts, activity: activity,
            accountsSince: previous?.accounts == false && useAccounts ? now.timeIntervalSince1970 : previous?.accountsSince ?? 0,
            activitySince: previous?.activity == false && activity ? now.timeIntervalSince1970 : previous?.activitySince ?? 0
        )
        guard current != previous else { return }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            try JSONEncoder().encode(current).write(to: file, options: .atomic)
        } catch { issue = "后台助手未收到功能变更，请检查本地应用目录的写入权限。" }
    }
}

#endif
