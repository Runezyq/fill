import Foundation

public enum FolderSyncIssue: LocalizedError {
    case inaccessible, waitingForDownload, invalidFile, oversized, newerFormat

    public var errorDescription: String? {
        switch self {
        case .inaccessible: "同步文件夹暂不可访问。请检查所选位置，必要时重新选择。"
        case .waitingForDownload: "正在等待文件服务下载其他设备的数据。"
        case .invalidFile: "同步文件格式不符。本机数据已保留。"
        case .oversized: "同步文件太大。本机数据已保留。"
        case .newerFormat: "同步文件来自更新版本，请先更新 Fill。"
        }
    }
}

public struct FolderSyncExchange: Sendable {
    private struct Replica: Codable {
        let version: Int
        let writer: UUID
        let operations: [SyncOperation]
        let usage: SharedUsageSummary?
    }

    private struct Header: Decodable { let version: Int }

    public struct Remote: Sendable {
        public let operations: [SyncOperation]
        public let peerCount: Int
        public let usage: SharedUsageSummary
    }

    private static let prefix = FillStorage.current.key + "-journal-v1-"
    private static let maxBytes = 32 * 1024 * 1024
    private let folder: URL
    private let writer: UUID

    public init(folder: URL, writer: UUID) { self.folder = folder; self.writer = writer }

    public func read() throws -> Remote {
        let files = try coordinated(folder) { url in
            try FileManager.default.contentsOfDirectory(at: url, includingPropertiesForKeys: nil)
        }
        var operations: [String: SyncOperation] = [:]
        var peers = 0
        var summary = SharedUsageSummary()
        var receivedBytes = 0
        for file in files {
            let name = file.lastPathComponent
            if name.hasPrefix("." + Self.prefix), name.hasSuffix(".json.icloud") {
                let original = folder.appendingPathComponent(String(name.dropFirst().dropLast(".icloud".count)))
                try? FileManager.default.startDownloadingUbiquitousItem(at: original)
                throw FolderSyncIssue.waitingForDownload
            }
            guard name.hasPrefix(Self.prefix), file.pathExtension == "json",
                  let sender = UUID(uuidString: String(file.deletingPathExtension().lastPathComponent.dropFirst(Self.prefix.count))) else { continue }
            let data = try coordinated(file) { try Self.readFile($0) }
            receivedBytes += data.count
            guard receivedBytes <= Self.maxBytes * 4, peers < 80 else { throw FolderSyncIssue.oversized }
            let record: Replica
            let decoder = JSONDecoder()
            if let header = try? decoder.decode(Header.self, from: data), header.version != 1 { throw FolderSyncIssue.newerFormat }
            do { record = try decoder.decode(Replica.self, from: data) }
            catch { throw FolderSyncIssue.invalidFile }
            guard record.writer == sender else { throw FolderSyncIssue.invalidFile }
            if sender != writer { peers += 1 }
            if let usage = record.usage { summary = summary.merging(usage) }
            for event in record.operations {
                if let prior = operations[event.id], prior != event { throw SyncError.conflictingOperation }
                operations[event.id] = event
            }
        }
        return Remote(operations: Array(operations.values), peerCount: peers, usage: summary)
    }

    public func publish(_ operations: [SyncOperation], usage: SharedUsageSummary? = nil) throws {
        // Local devices share only the aggregate Gateway/Codex summary, never credentials or full usage logs.
        let replica = Replica(version: 1, writer: writer, operations: operations.sorted { $0.id < $1.id }, usage: usage)
        let encoder = JSONEncoder()
        encoder.outputFormatting = .sortedKeys
        let data = try encoder.encode(replica)
        guard data.count <= Self.maxBytes else { throw FolderSyncIssue.oversized }
        let file = folder.appendingPathComponent(Self.prefix + writer.uuidString.lowercased() + ".json")
        try coordinated(file, writing: true) { url in
            let prior: Data?
            do { prior = try Self.readFile(url) }
            catch let error as CocoaError where error.code == .fileReadNoSuchFile { prior = nil }
            if let prior {
                guard let saved = try? JSONDecoder().decode(Replica.self, from: prior), saved.writer == writer,
                      saved.version == 1 else { throw FolderSyncIssue.invalidFile }
                let provided = Dictionary(replica.operations.map { ($0.id, $0) }, uniquingKeysWith: { old, _ in old })
                // Never erase an event written after the read pass by another process or a restored device.
                guard saved.operations.allSatisfy({ provided[$0.id] == $0 }) else { throw FolderSyncIssue.invalidFile }
            }
            if prior != data { try data.write(to: url, options: .atomic) }
        }
    }

    private static func readFile(_ url: URL) throws -> Data {
        let values = try url.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey, .fileSizeKey,
                                                     .isUbiquitousItemKey, .ubiquitousItemDownloadingStatusKey])
        if values.isUbiquitousItem == true && values.ubiquitousItemDownloadingStatus == .notDownloaded {
            try? FileManager.default.startDownloadingUbiquitousItem(at: url)
            throw FolderSyncIssue.waitingForDownload
        }
        guard values.isRegularFile == true, values.isSymbolicLink != true else { throw FolderSyncIssue.invalidFile }
        guard let size = values.fileSize, size <= maxBytes else { throw FolderSyncIssue.oversized }
        let data = try Data(contentsOf: url)
        guard data.count <= maxBytes else { throw FolderSyncIssue.oversized }
        return data
    }

    private func coordinated<Value>(_ url: URL, writing: Bool = false, _ access: (URL) throws -> Value) throws -> Value {
        var error: NSError?
        var result: Result<Value, Error>?
        let coordinator = NSFileCoordinator(filePresenter: nil)
        if writing {
            coordinator.coordinate(writingItemAt: url, options: .forReplacing, error: &error) { item in
                result = Result { try access(item) }
            }
        } else {
            coordinator.coordinate(readingItemAt: url, options: .withoutChanges, error: &error) { item in
                result = Result { try access(item) }
            }
        }
        if let error { throw error }
        guard let result else { throw FolderSyncIssue.inaccessible }
        return try result.get()
    }
}
