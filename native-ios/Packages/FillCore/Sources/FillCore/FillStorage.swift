import Foundation

/// Display names, project targets and a user's on-disk store have different lifetimes.
/// Installed builds may explicitly retain a single component of a prior container.
/// No home-folder search, preference copying, or data moves happen at launch.
public struct FillStorage: Equatable, Sendable {
    public static let current: FillStorage = {
        let bundle = Bundle.main
        let configured = bundle.object(forInfoDictionaryKey: "FillExistingStore") as? String
        if let existing = explicit(configured) { return existing }
        // CLI tools, previews and package tests must never inherit another
        // process's preferences or look up its ledger.
        guard ["app", "appex"].contains(bundle.bundleURL.pathExtension),
              let identifier = bundle.bundleIdentifier,
              let preferences = UserDefaults.standard.persistentDomain(forName: identifier) else {
            return Self(name: "Fill")
        }
        return resolve(configured: nil, preferences: preferences, base: .applicationSupportDirectory)
    }()

    public let name: String
    public var key: String { name.lowercased() }
    public var directory: URL { URL.applicationSupportDirectory.appendingPathComponent(name, isDirectory: true) }
    public var syncDeviceKey: String { key + "-sync-device" }
    public var enabledModulesKey: String { key + ".enabled-modules.v1" }
    public var syncFolderKey: String { key + "-folder-sync-v1" }

    // Only the local signed compatibility package can select a different bridge.
    // A folder discovered from preferences never changes external access paths.
    public static let service = explicit(Bundle.main.object(forInfoDictionaryKey: "FillExistingStore") as? String)?.key ?? "fill"
    public static var bridge: String { ".\(service)/agent-bridge" }
    public static var quotaPlugin: String { service + "-quota" }

    private static func explicit(_ value: String?) -> Self? {
        guard let value, (1...40).contains(value.utf8.count),
              value.first?.isLetter == true,
              value.utf8.allSatisfy({ (65...90).contains($0) || (97...122).contains($0) || (48...57).contains($0) }) else {
            return nil
        }
        return Self(name: value)
    }

    static func resolve(configured: String?, preferences: [String: Any], base: URL) -> Self {
        if let value = explicit(configured) { return value }
        let standard = Self(name: "Fill")
        let fm = FileManager.default
        let preferred = base.appendingPathComponent(standard.name, isDirectory: true)
        guard !fm.fileExists(atPath: preferred.appendingPathComponent("data.json").path),
              preferences[standard.syncDeviceKey] == nil else { return standard }

        // Old installations already have a writer UUID. Inspect only a directory
        // identified by this application's own domain and a matching ledger.
        let suffix = "-sync-device"
        let matches = preferences.compactMap { field, value -> Self? in
            guard field.hasSuffix(suffix), let writer = value as? String,
                  UUID(uuidString: writer) != nil else { return nil }
            let stem = String(field.dropLast(suffix.count))
            guard let candidate = explicit(stem.capitalized),
                  candidate.key == stem else { return nil }
            let folder = base.appendingPathComponent(candidate.name, isDirectory: true)
            let ledger = folder.appendingPathComponent("data.json")
            guard ledger.resolvingSymlinksInPath().standardizedFileURL ==
                    base.resolvingSymlinksInPath().appendingPathComponent(candidate.name, isDirectory: true)
                        .appendingPathComponent("data.json").standardizedFileURL,
                  (try? ledger.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile) == true else { return nil }
            return candidate
        }
        return matches.count == 1 ? matches[0] : standard
    }
}
