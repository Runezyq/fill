import Foundation

/// Fill 2.8 Open Read-Only Telemetry Plugin Specification.
/// Allows extending monitoring to Windsurf, Cline, OpenCode, Ollama, or any local AI tool
/// via a portable JSON descriptor that inspects ONLY file modification times & basenames (zero content access).
public struct CustomAgentPluginSpec: Codable, Equatable, Identifiable, Sendable {
    public var id: String
    public var name: String
    public var symbol: String
    /// Relative to user's home directory (e.g. ".codeium/windsurf") or absolute path.
    public var directoryPath: String
    /// File extensions to watch for activity timestamps (empty = any regular file).
    public var fileExtensions: [String]
    /// Seconds after latest modification during which the tool is considered live/active.
    public var activeWindowSeconds: TimeInterval
    public var enabled: Bool

    public init(
        id: String = UUID().uuidString,
        name: String,
        symbol: String = "puzzlepiece.extension",
        directoryPath: String,
        fileExtensions: [String] = ["json", "jsonl", "log"],
        activeWindowSeconds: TimeInterval = 60,
        enabled: Bool = true
    ) {
        self.id = id
        self.name = name
        self.symbol = symbol
        self.directoryPath = directoryPath
        self.fileExtensions = fileExtensions
        self.activeWindowSeconds = activeWindowSeconds
        self.enabled = enabled
    }

    public static let communityPresets: [CustomAgentPluginSpec] = [
        CustomAgentPluginSpec(
            id: "preset-windsurf",
            name: "Windsurf",
            symbol: "wind",
            directoryPath: ".codeium/windsurf",
            fileExtensions: ["json", "jsonl", "pb", "log"],
            activeWindowSeconds: 60,
            enabled: true
        ),
        CustomAgentPluginSpec(
            id: "preset-cline",
            name: "Cline (VS Code)",
            symbol: "chevron.left.forwardslash.chevron.right",
            directoryPath: "Library/Application Support/Code/User/globalStorage/saoudrizwan.claude-dev/tasks",
            fileExtensions: ["json"],
            activeWindowSeconds: 60,
            enabled: true
        ),
        CustomAgentPluginSpec(
            id: "preset-opencode",
            name: "OpenCode",
            symbol: "terminal.fill",
            directoryPath: ".local/share/opencode",
            fileExtensions: ["json", "jsonl", "db", "db-wal"],
            activeWindowSeconds: 60,
            enabled: true
        ),
        CustomAgentPluginSpec(
            id: "preset-ollama",
            name: "Ollama 本地模型",
            symbol: "cpu",
            directoryPath: ".ollama/logs",
            fileExtensions: ["log"],
            activeWindowSeconds: 45,
            enabled: true
        )
    ]

    public static func exportJSON(_ specs: [CustomAgentPluginSpec]) -> String? {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        guard let data = try? encoder.encode(specs) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    public static func importJSON(_ raw: String) -> [CustomAgentPluginSpec]? {
        guard let data = raw.data(using: .utf8) else { return nil }
        if let array = try? JSONDecoder().decode([CustomAgentPluginSpec].self, from: data) {
            return array.filter { !$0.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !$0.directoryPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
        }
        if let single = try? JSONDecoder().decode(CustomAgentPluginSpec.self, from: data),
           !single.name.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
           !single.directoryPath.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return [single]
        }
        return nil
    }
}

public struct CustomAgentPluginStatus: Identifiable, Equatable, Sendable {
    public var id: String { specID }
    public let specID: String
    public let exists: Bool
    public let isLive: Bool
    public let matchedFilesCount: Int
    public let lastActivityAt: Date?
    public let statusText: String

    public init(specID: String, exists: Bool, isLive: Bool, matchedFilesCount: Int, lastActivityAt: Date?, statusText: String) {
        self.specID = specID
        self.exists = exists
        self.isLive = isLive
        self.matchedFilesCount = matchedFilesCount
        self.lastActivityAt = lastActivityAt
        self.statusText = statusText
    }
}

/// Strictly metadata-only scanner (never opens or reads file contents).
public enum CustomAgentPluginScanner {
    public static func scan(spec: CustomAgentPluginSpec, homeDirectory: URL, now: Date = Date()) -> CustomAgentPluginStatus {
        let resolvedURL: URL
        if spec.directoryPath.hasPrefix("/") {
            resolvedURL = URL(fileURLWithPath: spec.directoryPath, isDirectory: true)
        } else if spec.directoryPath.hasPrefix("~/") {
            resolvedURL = homeDirectory.appendingPathComponent(String(spec.directoryPath.dropFirst(2)), isDirectory: true)
        } else {
            resolvedURL = homeDirectory.appendingPathComponent(spec.directoryPath, isDirectory: true)
        }

        let fm = FileManager.default
        var isDir: ObjCBool = false
        guard fm.fileExists(atPath: resolvedURL.path, isDirectory: &isDir), isDir.boolValue else {
            return CustomAgentPluginStatus(
                specID: spec.id,
                exists: false,
                isLive: false,
                matchedFilesCount: 0,
                lastActivityAt: nil,
                statusText: "未检测到目录"
            )
        }

        let allowedExts = Set(spec.fileExtensions.map { $0.lowercased().trimmingCharacters(in: CharacterSet(charactersIn: ". ")) }.filter { !$0.isEmpty })
        var latestDate: Date?
        var count = 0

        if let enumerator = fm.enumerator(
            at: resolvedURL,
            includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles]
        ) {
            var visited = 0
            for case let fileURL as URL in enumerator {
                visited += 1
                if visited > 400 { break }
                guard let vals = try? fileURL.resourceValues(forKeys: [.isRegularFileKey, .contentModificationDateKey]),
                      vals.isRegularFile == true,
                      let mtime = vals.contentModificationDate else { continue }
                if !allowedExts.isEmpty {
                    let ext = fileURL.pathExtension.lowercased()
                    guard allowedExts.contains(ext) else { continue }
                }
                count += 1
                if latestDate == nil || mtime > latestDate! {
                    latestDate = mtime
                }
            }
        }

        let isLive = latestDate.map { now.timeIntervalSince($0) <= max(15, spec.activeWindowSeconds) } ?? false
        let statusText: String
        if isLive {
            statusText = "活跃中 · 监测到 \(count) 个文件"
        } else if count > 0 {
            statusText = "已就绪 · 待命（\(count) 个记录）"
        } else {
            statusText = "目录已接入 · 暂无记录"
        }

        return CustomAgentPluginStatus(
            specID: spec.id,
            exists: true,
            isLive: isLive,
            matchedFilesCount: count,
            lastActivityAt: latestDate,
            statusText: statusText
        )
    }
}
