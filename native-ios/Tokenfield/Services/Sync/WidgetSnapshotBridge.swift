import Foundation
import TokenfieldCore
#if os(macOS)
import WidgetKit
#endif

/// Privacy-safe bridge writing a tiny JSON digest into a shared sandbox preference domain
/// so macOS Desktop Widget reads live Codex 5h/7d quota & heatmap synchronously in < 1 ms.
enum WidgetSnapshotBridge {
    static let suiteName = "app.fill.quota.widget-shared"
    static let payloadKey = "widget-snapshot-v1"

    private static var snapshotURL: URL {
        URL.applicationSupportDirectory
            .appendingPathComponent("Tokenfield", isDirectory: true)
            .appendingPathComponent("widget-snapshot.json")
    }

    static func write(
        codex: SharedUsageSummary.Codex? = nil,
        codexWeekly: SharedUsageSummary.Codex? = nil,
        clearCodex: Bool = false,
        budget: SharedUsageSummary.BudgetSummary? = nil,
        heatmap: SharedUsageSummary.HeatmapSnapshot? = nil
    ) {
        #if os(macOS)
        let existing: SharedUsageSummary? = {
            guard let defaults = UserDefaults(suiteName: suiteName),
                  let data = defaults.data(forKey: payloadKey) else { return nil }
            return try? JSONDecoder().decode(SharedUsageSummary.self, from: data)
        }()
        let payload = SharedUsageSummary(
            codex: clearCodex ? nil : (codex ?? existing?.codex),
            codexWeekly: clearCodex ? nil : (codexWeekly ?? existing?.codexWeekly),
            budget: budget ?? existing?.budget,
            heatmap: heatmap ?? existing?.heatmap
        )
        guard let data = try? JSONEncoder().encode(payload) else { return }

        if let defaults = UserDefaults(suiteName: suiteName) {
            defaults.set(data, forKey: payloadKey)
            defaults.synchronize()
        }

        let url = snapshotURL
        Task.detached(priority: .utility) {
            do {
                let dir = url.deletingLastPathComponent()
                try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
                try data.write(to: url, options: .atomic)
            } catch {
                // Best-effort secondary cache write
            }
            WidgetCenter.shared.reloadAllTimelines()
        }
        #endif
    }
}
