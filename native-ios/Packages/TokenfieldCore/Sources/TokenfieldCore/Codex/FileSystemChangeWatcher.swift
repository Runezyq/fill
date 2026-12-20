import Darwin
import Foundation

/// Lightweight kqueue (`DispatchSourceFileSystemObject`) file/directory watcher with built-in debouncing.
/// Replaces high-frequency timer polling so idle CPU approaches 0% while active writes surface in ~120ms.
public final class FileSystemChangeWatcher: @unchecked Sendable {
    private struct Entry {
        let path: String
        let source: DispatchSourceFileSystemObject
        var invalidated: Bool
    }

    private let queue = DispatchQueue(label: "app.fill.quota.fs-watcher", qos: .utility)
    private let debounceInterval: TimeInterval
    private let onChange: @Sendable () -> Void
    private var entries: [String: Entry] = [:]
    private var pendingDispatch: DispatchWorkItem?
    private var isStopped = false

    public init(debounceInterval: TimeInterval = 0.12, onChange: @escaping @Sendable () -> Void) {
        self.debounceInterval = max(0.02, debounceInterval)
        self.onChange = onChange
    }

    /// Updates the watched file/directory set. Unchanged healthy descriptors are kept open.
    public func updatePaths(_ urls: [URL]) {
        let normalized = Array(Set(urls.map { $0.standardizedFileURL.path })).sorted()
        queue.async { [weak self] in
            guard let self, !self.isStopped else { return }
            let targetSet = Set(normalized)

            // Close removed or invalidated watchers
            for (path, entry) in self.entries where !targetSet.contains(path) || entry.invalidated {
                entry.source.cancel()
                self.entries.removeValue(forKey: path)
            }

            // Open watchers for new paths (cap at 16 descriptors to stay ultra-lightweight)
            for path in normalized.prefix(16) {
                guard self.entries[path] == nil else { continue }
                let fd = open(path, O_EVTONLY)
                guard fd >= 0 else { continue }

                let mask: DispatchSource.FileSystemEvent = [.write, .extend, .rename, .delete, .attrib, .link]
                let source = DispatchSource.makeFileSystemObjectSource(
                    fileDescriptor: fd,
                    eventMask: mask,
                    queue: self.queue
                )
                source.setEventHandler { [weak self] in
                    guard let self, !self.isStopped else { return }
                    let flags = source.data
                    if flags.contains(.delete) || flags.contains(.rename) {
                        if var existing = self.entries[path] {
                            existing.invalidated = true
                            self.entries[path] = existing
                        }
                    }
                    self.scheduleNotificationLocked()
                }
                source.setCancelHandler {
                    close(fd)
                }
                self.entries[path] = Entry(path: path, source: source, invalidated: false)
                source.resume()
            }
        }
    }

    public func stop() {
        queue.async { [weak self] in
            guard let self else { return }
            self.isStopped = true
            self.pendingDispatch?.cancel()
            self.pendingDispatch = nil
            for entry in self.entries.values {
                entry.source.cancel()
            }
            self.entries.removeAll()
        }
    }

    private func scheduleNotificationLocked() {
        pendingDispatch?.cancel()
        let callback = onChange
        let item = DispatchWorkItem { [weak self] in
            guard let self, !self.isStopped else { return }
            callback()
        }
        pendingDispatch = item
        queue.asyncAfter(deadline: .now() + debounceInterval, execute: item)
    }

    deinit {
        pendingDispatch?.cancel()
        for entry in entries.values {
            entry.source.cancel()
        }
        entries.removeAll()
    }
}
