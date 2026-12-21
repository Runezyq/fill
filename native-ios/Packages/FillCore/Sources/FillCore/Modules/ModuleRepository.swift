import Compression
import CryptoKit
import Foundation

/// The ZIP and its byte ranges are build products embedded in the signed
/// resource bundle. The runtime never extracts paths supplied by a ZIP.
public struct ModuleEntry: Decodable, Identifiable, Equatable, Sendable {
    public let id: String
    public let title: String
    public let detail: String
    public let symbol: String
    public let size: Int
    let offset: Int
    let length: Int
    let checksum: String
}

public enum ModuleIssue: LocalizedError {
    case invalidPack, unsafePath, invalidCard, duplicate, missing, tooLarge
    public var errorDescription: String? {
        switch self {
        case .invalidPack: "模块包校验失败，请使用配套的应用版本。"
        case .unsafePath: "文件位置不安全，已停止操作。"
        case .invalidCard: "扩展格式不匹配。请使用模块库提供的提示词。"
        case .duplicate: "已存在同名扩展，请更换标识或先移除原扩展。"
        case .missing: "此版本不包含该模块。"
        case .tooLarge: "扩展仅支持 16 KB 以内的 JSON。"
        }
    }
}

/// Version 1 is deliberately data-only. A module cannot ask for shell,
/// network, file access, secrets, native actions or another module's data.
public struct DashboardExtension: Codable, Identifiable, Equatable, Sendable {
    public enum Metric: String, Codable, CaseIterable, Sendable {
        case todayTokens, periodTokens, activeDays, topAgent, agentCount, apiCost, alerts
    }
    public let version: Int
    public let id: String
    public let title: String
    public let metrics: [Metric]

    public static func parse(_ data: Data) throws -> DashboardExtension {
        guard data.count <= 16_384 else { throw ModuleIssue.tooLarge }
        guard let raw = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              Set(raw.keys) == ["version", "id", "title", "metrics"],
              let value = try? JSONDecoder().decode(Self.self, from: data), value.version == 1,
              value.id.range(of: #"^local-[a-z0-9]+(?:-[a-z0-9]+)*\z"#, options: .regularExpression) != nil,
              value.id.utf8.count <= 48, (1...4).contains(value.metrics.count),
              Set(value.metrics).count == value.metrics.count,
              !value.title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, value.title.count <= 32,
              value.title.rangeOfCharacter(from: .controlCharacters.union(.newlines)) == nil else {
            throw ModuleIssue.invalidCard
        }
        return value
    }

    public static func read(_ url: URL) throws -> DashboardExtension {
        guard url.isFileURL, url.pathExtension.lowercased() == "json" else { throw ModuleIssue.invalidCard }
        let values = try url.resourceValues(forKeys: [.isSymbolicLinkKey, .isRegularFileKey, .fileSizeKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else { throw ModuleIssue.unsafePath }
        guard let size = values.fileSize, size <= 16_384 else { throw ModuleIssue.tooLarge }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        return try parse(file.read(upToCount: 16_385) ?? Data())
    }

    public static var prompt: String {
        """
        请为 Fill 制作一个本地概览扩展。先询问我希望看到哪些指标，再生成一个 UTF-8 的 .json 文件，文件不超过 16 KB。
        只允许四个字段。version 为数字 1。id 以 local- 开头，之后用小写英文字母或数字组成短词，词间可用单个连字符，最长 48 字节。title 使用不超过 32 字的短标题。
        metrics 选 1 到 4 个不重复的指标，按展示顺序排列。
        todayTokens 当日用量、periodTokens 当前查看周期总量、activeDays 活跃天数、topAgent 用量最高的 Agent、agentCount 有用量的工具数、apiCost 今日 API 花费、alerts 未确认的共享用量提醒数。
        示例
        {"version":1,"id":"local-daily","title":"今日用量","metrics":["todayTokens","apiCost","alerts"]}
        数据由 Fill 本地提供。不要写入任何密钥、路径、个人数据、脚本或链接。超出指标范围时直接说明需要新增原生能力。
        完成后提示我去「设置 → 通用 → 功能模块 → 扩展 → 导入扩展」预览并安装。
        """
    }
}

public struct ModuleRepository: Sendable {
    public let entries: [ModuleEntry]
    private let root: URL
    private let pack: URL
    private var manager: FileManager { .default }

    private struct Payload: Decodable {
        let version: Int
        let id: String
        let features: [String]
    }

    public init(directory: URL) throws {
        guard let index = Bundle.module.url(forResource: "FeatureIndex", withExtension: "json"),
              let archive = Bundle.module.url(forResource: "Features", withExtension: "zip") else { throw ModuleIssue.invalidPack }
        try self.init(directory: directory, index: index, pack: archive)
    }

    init(directory: URL, index: URL, pack: URL) throws {
        self.root = directory.standardizedFileURL
        self.pack = pack
        entries = try JSONDecoder().decode([ModuleEntry].self, from: Data(contentsOf: index))
        guard !entries.isEmpty, Set(entries.map(\.id)).count == entries.count,
              entries.allSatisfy({ $0.id.range(of: #"^[a-z][a-z0-9-]{0,47}\z"#, options: .regularExpression) != nil &&
                !$0.id.hasPrefix("local-") && (1...65536).contains($0.size) && (1...65536).contains($0.length) &&
                (30...16_777_216).contains($0.offset) }) else { throw ModuleIssue.invalidPack }
    }

    private func safeRoot() throws {
        guard root.isFileURL, root.path != "/" else { throw ModuleIssue.unsafePath }
        if !manager.fileExists(atPath: root.path) {
            try manager.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.posixPermissions: 0o700])
        }
        // Read fresh attributes on every operation. URL resource values can be cached.
        let attrs = try manager.attributesOfItem(atPath: root.path)
        guard attrs[.type] as? FileAttributeType == .typeDirectory else { throw ModuleIssue.unsafePath }
    }

    private func location(_ id: String) throws -> URL {
        try safeRoot()
        let url = root.appendingPathComponent(id + ".json")
        // Both URLs were constructed from the same lexical root. Re-standardizing
        // after mkdir can change /private/tmp to /tmp for a brand new directory.
        guard url.deletingLastPathComponent().path == root.path,
              (try? manager.destinationOfSymbolicLink(atPath: url.path)) == nil else { throw ModuleIssue.unsafePath }
        if manager.fileExists(atPath: url.path),
           try url.resourceValues(forKeys: [.isRegularFileKey]).isRegularFile != true { throw ModuleIssue.unsafePath }
        return url
    }

    private func verify(_ data: Data, entry: ModuleEntry) throws -> Set<String> {
        guard data.count == entry.size, SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == entry.checksum,
              let module = try? JSONDecoder().decode(Payload.self, from: data),
              module.id == entry.id, module.version == 1, !module.features.isEmpty else { throw ModuleIssue.invalidPack }
        return Set(module.features)
    }

    @discardableResult
    public func enable(_ id: String) throws -> Set<String> {
        guard let entry = entries.first(where: { $0.id == id }) else { throw ModuleIssue.missing }
        let url = try location(entry.id)
        if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size == entry.size,
           let data = try? Data(contentsOf: url), let flags = try? verify(data, entry: entry) { return flags }
        let handle = try FileHandle(forReadingFrom: pack)
        defer { try? handle.close() }
        try handle.seek(toOffset: UInt64(entry.offset))
        guard let compressed = try handle.read(upToCount: entry.length), compressed.count == entry.length else {
            throw ModuleIssue.invalidPack
        }
        var bytes = [UInt8](repeating: 0, count: entry.size + 1)
        let size = compressed.withUnsafeBytes { buffer in
            compression_decode_buffer(&bytes, entry.size + 1, buffer.bindMemory(to: UInt8.self).baseAddress!,
                                      entry.length, nil, COMPRESSION_ZLIB)
        }
        guard size == entry.size else { throw ModuleIssue.invalidPack }
        let data = Data(bytes.prefix(size))
        let features = try verify(data, entry: entry)
        try data.write(to: url, options: .atomic)
        return features
    }

    public func disable(_ id: String) throws {
        guard let item = entries.first(where: { $0.id == id }) else { throw ModuleIssue.missing }
        let url = try location(item.id)
        guard manager.fileExists(atPath: url.path) else { return }
        // A module entry is always a regular file, never a directory tree.
        try manager.removeItem(at: url)
    }

    public func customCards() throws -> [DashboardExtension] {
        try safeRoot()
        return try manager.contentsOfDirectory(at: root, includingPropertiesForKeys: nil, options: .skipsHiddenFiles)
            .filter { $0.lastPathComponent.hasPrefix("local-") && $0.pathExtension == "json" }
            .sorted { $0.lastPathComponent < $1.lastPathComponent }
            .compactMap { url in
                guard let card = try? DashboardExtension.read(url), url.lastPathComponent == card.id + ".json" else { return nil }
                return card
            }
    }

    public func install(_ card: DashboardExtension) throws {
        let data = try JSONEncoder().encode(card)
        _ = try DashboardExtension.parse(data)
        let url = try location(card.id)
        guard !manager.fileExists(atPath: url.path) else { throw ModuleIssue.duplicate }
        try data.write(to: url, options: .withoutOverwriting)
    }

    public func remove(_ card: DashboardExtension) throws {
        _ = try DashboardExtension.parse(JSONEncoder().encode(card))
        let url = try location(card.id)
        guard try DashboardExtension.read(url) == card else { throw ModuleIssue.invalidCard }
        try manager.removeItem(at: url)
    }
}
