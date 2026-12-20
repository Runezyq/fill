#if os(macOS)
import Foundation
import Observation
import TokenfieldCore

/// Manages user-installed open read-only telemetry plugins (Windsurf / Cline / OpenCode / Ollama / custom JSON).
@MainActor
@Observable
final class CustomAgentPluginStore {
    private static let storageKey = "pro.custom-agent-plugins.v1"

    private let defaults: UserDefaults

    var plugins: [CustomAgentPluginSpec] {
        didSet { persist() }
    }

    private(set) var statuses: [String: CustomAgentPluginStatus] = [:]
    private(set) var isScanning = false

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let data = defaults.data(forKey: Self.storageKey),
           let decoded = try? JSONDecoder().decode([CustomAgentPluginSpec].self, from: data) {
            self.plugins = decoded
        } else {
            self.plugins = []
        }
    }

    func addPreset(_ preset: CustomAgentPluginSpec) {
        guard !plugins.contains(where: { $0.id == preset.id || $0.name == preset.name }) else { return }
        plugins.append(preset)
        Task { await refreshStatuses() }
    }

    func remove(id: String) {
        plugins.removeAll { $0.id == id }
        statuses.removeValue(forKey: id)
    }

    func importFromJSON(_ raw: String) -> Int {
        guard let imported = CustomAgentPluginSpec.importJSON(raw), !imported.isEmpty else { return 0 }
        var added = 0
        for spec in imported {
            if let idx = plugins.firstIndex(where: { $0.id == spec.id || $0.name == spec.name }) {
                plugins[idx] = spec
            } else {
                plugins.append(spec)
                added += 1
            }
        }
        Task { await refreshStatuses() }
        return max(added, imported.count)
    }

    func exportJSON() -> String {
        CustomAgentPluginSpec.exportJSON(plugins) ?? "[]"
    }

    func refreshStatuses() async {
        guard !plugins.isEmpty else {
            statuses = [:]
            return
        }
        isScanning = true
        defer { isScanning = false }
        let snapshotPlugins = plugins
        let home = CodexMonitorStore.userHomeDirectory() ?? FileManager.default.homeDirectoryForCurrentUser
        let results = await Task.detached(priority: .utility) {
            var map: [String: CustomAgentPluginStatus] = [:]
            let now = Date()
            for spec in snapshotPlugins where spec.enabled {
                map[spec.id] = CustomAgentPluginScanner.scan(spec: spec, homeDirectory: home, now: now)
            }
            return map
        }.value
        statuses = results
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(plugins) {
            defaults.set(data, forKey: Self.storageKey)
        }
    }
}
#endif
