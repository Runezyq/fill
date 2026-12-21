#if os(macOS)
import Foundation

/// A user-selected Chromium GPUCache in Application Support. Nothing is
/// enumerated outside this one directory. No persistent grant is created.
public struct AgentCachePlan: Equatable, Sendable {
    public enum Problem: LocalizedError {
        case unrecognized, running, changed
        public var errorDescription: String? {
            switch self {
            case .unrecognized: "仅支持指定应用的 GPUCache 文件夹。发现其他内容时会跳过整个文件夹。"
            case .running: "请先退出对应的应用，再重新检查。"
            case .changed: "缓存已变动。请重新检查后再操作。"
            }
        }
    }

    public static let supported = ["Codex", "ChatGPT", "Claude", "Antigravity", "Cursor"]
    public let url: URL
    public let agent: String
    public let size: Int64
    public var count: Int { files.count }

    private struct Entry: Equatable, Sendable {
        let inode: UInt64
        let date: Date
        let bytes: Int64
    }
    private let base: URL
    private let directory: Entry
    private let files: [String: Entry]

    public init(selected: URL, applicationSupport: URL) throws {
        let root = applicationSupport.standardizedFileURL
        let agent = selected.deletingLastPathComponent().lastPathComponent
        let folder = selected.standardizedFileURL
        guard selected.isFileURL, Self.supported.contains(agent),
              selected.lastPathComponent == "GPUCache",
              root.appendingPathComponent(agent).appendingPathComponent("GPUCache").path == folder.path,
              folder.resolvingSymlinksInPath().path == root.resolvingSymlinksInPath()
                .appendingPathComponent(agent).appendingPathComponent("GPUCache").path else {
            throw Problem.unrecognized
        }
        let original = try Self.entry(folder, type: .typeDirectory)
        let contents = try FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)
        guard !contents.isEmpty, contents.count <= 4096 else { throw Problem.unrecognized }
        var entries: [String: Entry] = [:]
        var bytes: Int64 = 0
        for item in contents {
            let name = item.lastPathComponent
            guard name.wholeMatch(of: #/index|data_[0-3]|f_[0-9a-fA-F]{6,8}|[0-9a-fA-F]{16}_[0-2]/#) != nil else {
                throw Problem.unrecognized
            }
            let entry = try Self.entry(item, type: .typeRegular)
            guard entry.bytes >= 0, Int64.max - bytes >= entry.bytes else { throw Problem.unrecognized }
            bytes += entry.bytes
            entries[name] = entry
        }
        guard entries["index"] != nil, entries.count == contents.count,
              try Self.entry(folder, type: .typeDirectory) == original else { throw Problem.unrecognized }
        self.url = folder
        self.agent = agent
        self.base = root
        self.files = entries
        self.directory = original
        self.size = bytes
    }

    private static func entry(_ file: URL, type: FileAttributeType) throws -> Entry {
        let attrs = try FileManager.default.attributesOfItem(atPath: file.path)
        guard attrs[.type] as? FileAttributeType == type,
              let date = attrs[.modificationDate] as? Date,
              let number = attrs[.systemFileNumber] as? NSNumber,
              let bytes = attrs[.size] as? NSNumber,
              type != .typeRegular || (attrs[.referenceCount] as? NSNumber)?.intValue == 1 else {
            throw Problem.unrecognized
        }
        return Entry(inode: number.uint64Value, date: date, bytes: bytes.int64Value)
    }

    public func moveToTrash(isRunning: () -> Bool) throws {
        try revalidate(isRunning: isRunning) { try FileManager.default.trashItem(at: $0, resultingItemURL: nil) }
    }

    func revalidate(isRunning: () -> Bool, move: (URL) throws -> Void) throws {
        guard !isRunning() else { throw Problem.running }
        guard let current = try? Self(selected: url, applicationSupport: base), self == current else {
            throw Problem.changed
        }
        guard !isRunning() else { throw Problem.running }
        try move(url)
    }
}
#endif
