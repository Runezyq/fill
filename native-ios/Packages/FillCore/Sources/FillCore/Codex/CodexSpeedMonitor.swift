import Foundation
import Darwin

/// Read-only companion to the existing activity reader. No directory walks,
/// network requests, persistent identifiers, separate watcher or timer.
public actor CodexSpeedMonitor {
    private struct Stamp: Equatable {
        let modified: Date
        let size: Int
        let inode: UInt64
    }
    private struct Seen {
        let stamp: Stamp
        let model: String?
        let tier: CodexSpeedCatalog.Evidence?
    }

    private let home: URL
    private let sessions: URL
    private var stamp: Stamp?
    private var catalog = CodexSpeedCatalog(nil)
    private var previous: [String: Seen] = [:]

    public init(root: URL) {
        let authorized = root.standardizedFileURL.resolvingSymlinksInPath()
        home = authorized
        sessions = authorized.lastPathComponent == "sessions" ? authorized : authorized.appendingPathComponent("sessions")
    }

    public func readings(for snapshot: CodexMonitorSnapshot, targets: [URL]) -> [String: CodexSpeed] {
        guard !snapshot.sessions.isEmpty, !Task.isCancelled else { previous.removeAll(); return [:] }
        // A sessions-only bookmark grants no access to its parent.
        var preference: String?
        if home != sessions {
            let config = home.appendingPathComponent("config.toml")
            if let size = safeStamp(config), size.size <= 512 * 1024 {
                preference = CodexSpeedCatalog.preference(read(config, expected: size))
            }
            let menu = home.appendingPathComponent("models_cache.json")
            let latest = safeStamp(menu)
            if latest != stamp {
                stamp = nil
                catalog = CodexSpeedCatalog(nil)
                if let latest, latest.size <= 4 * 1024 * 1024, let data = read(menu, expected: latest) {
                    catalog = CodexSpeedCatalog(data)
                    stamp = latest
                }
            }
        }
        var byID = [String: URL]()
        for url in targets where url.pathExtension == "jsonl" && url.lastPathComponent.hasPrefix("rollout-") {
            let key = String(url.deletingPathExtension().lastPathComponent.suffix(36))
            guard UUID(uuidString: key) != nil, url.path.hasPrefix(sessions.path + "/"),
                  url.pathComponents.count == sessions.pathComponents.count + 4 else { continue }
            byID[key.lowercased()] = url
        }
        var observed = [String: Seen]()
        var result = [String: CodexSpeed]()
        for session in snapshot.sessions.prefix(24) {
            let id = session.id
            if let url = byID[id.lowercased()], let file = safeStamp(url) {
                if let old = previous[id], file == old.stamp, session.model == old.model {
                    observed[id] = old
                } else if let data = read(url, expected: file, tail: 192 * 1024) {
                    let tier = CodexSpeedCatalog.evidence(in: data, thread: id, model: session.model)
                    observed[id] = Seen(stamp: file, model: session.model, tier: tier)
                }
            }
            let phase = session.phase(at: snapshot.scannedAt)
            let active = [.running, .waitingForInput, .waitingForApproval].contains(phase)
            result[id] = catalog.resolve(model: session.model, provider: session.modelProvider,
                                         observed: observed[id]?.tier, preference: active ? preference : nil)
        }
        previous = observed
        return result
    }

    private func safeStamp(_ url: URL) -> Stamp? {
        guard url.path.hasPrefix(home.path + "/"), url.standardizedFileURL.path == url.path,
              url.resolvingSymlinksInPath().path == url.path,
              let info = try? FileManager.default.attributesOfItem(atPath: url.path),
              info[.type] as? FileAttributeType == .typeRegular,
              let modified = info[.modificationDate] as? Date,
              let size = info[.size] as? NSNumber, let inode = info[.systemFileNumber] as? NSNumber,
              size.intValue > 0 else { return nil }
        return Stamp(modified: modified, size: size.intValue, inode: inode.uint64Value)
    }

    private func read(_ url: URL, expected: Stamp, tail: Int? = nil) -> Data? {
        let fd = open(url.path, O_RDONLY | O_CLOEXEC | O_NOFOLLOW | O_NONBLOCK)
        guard fd >= 0 else { return nil }
        let handle = FileHandle(fileDescriptor: fd, closeOnDealloc: true)
        defer { try? handle.close() }
        var info = stat()
        guard fstat(fd, &info) == 0, info.st_ino == expected.inode, info.st_size == expected.size,
              (info.st_mode & S_IFMT) == S_IFREG else { return nil }
        let count = min(tail ?? expected.size, expected.size)
        do {
            try handle.seek(toOffset: UInt64(expected.size - count))
            guard let data = try handle.read(upToCount: count), data.count == count else { return nil }
            if expected.size == count { return data }
            // A fragment must never be interpreted as a complete event.
            guard let end = data.firstIndex(of: 10) else { return nil }
            return data.suffix(from: end + 1)
        } catch { return nil }
    }
}
