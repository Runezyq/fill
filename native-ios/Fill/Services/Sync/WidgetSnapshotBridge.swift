#if os(macOS)
import Foundation
import FillCore
import WidgetKit

/// Serialize writes so a later account change always wins. A missing window clears its old value.
enum WidgetSnapshotBridge {
    private static let storage = DispatchQueue(label: "fill.widget.snapshot", qos: .utility)
    private static let suiteName = "app.fill.quota.widget-shared"
    private static let payloadKey = "widget-snapshot-v1"

    static func write(_ summary: SharedUsageSummary) {
        let url = FillStorage.current.directory.appendingPathComponent("widget-snapshot.json")
        storage.async {
            guard let data = try? JSONEncoder().encode(summary) else { return }
            let defaults = UserDefaults(suiteName: suiteName)
            let previous = defaults?.data(forKey: payloadKey).flatMap { try? JSONDecoder().decode(SharedUsageSummary.self, from: $0) }
            if previous == summary && FileManager.default.fileExists(atPath: url.path) { return }
            defaults?.set(data, forKey: payloadKey)
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                try data.write(to: url, options: .atomic)
            } catch {
                // Shared preferences are the primary source. The file is a fallback.
            }
            WidgetCenter.shared.reloadAllTimelines()
        }
    }
}
#endif
