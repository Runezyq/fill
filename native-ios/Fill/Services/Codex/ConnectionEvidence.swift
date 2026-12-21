import Foundation

/// A granted folder, a completed scan and a usable record are three different facts.
/// This presentation value carries no file paths, account names or raw errors.
struct ConnectionEvidence: Equatable {
    enum State: Equatable {
        case idle, checking, noFolder, access, empty, partial, ready
    }

    let state: State
    let records: Int
    let observedAt: Date?
    let checkedAt: Date?
    let warning: Bool

    init(at now: Date, attempted: Bool, checking: Bool = false, folder: Bool = false,
         failed: Bool = false, records: Int = 0, observedAt: Date? = nil, checkedAt: Date? = nil,
         warning: Bool = false) {
        self.records = max(0, records)
        self.observedAt = observedAt.flatMap { $0 <= now && $0.timeIntervalSince1970.isFinite ? $0 : nil }
        self.checkedAt = checkedAt.flatMap { $0 <= now && $0.timeIntervalSince1970.isFinite ? $0 : nil }
        self.warning = warning
        if checking { state = .checking }
        else if failed { state = .access }
        else if !folder { state = attempted ? .noFolder : .idle }
        else if self.records == 0 { state = warning ? .partial : .empty }
        else { state = warning ? .partial : .ready }
    }
}

#if os(macOS)
/// The log reader caches its file list for five seconds. A newly created rollout
/// in an empty folder can miss an immediate refresh. Recheck once, only on demand,
/// without replacing the reader, its bookmark, or the user's selected directory.
extension CodexMonitorStore {
    func checkForFirstSession() async {
        let path = directory
        let last = snapshot?.scannedAt
        await refresh()
        guard let path, let last, directory == path, issue == nil,
              snapshot?.usageSessions.isEmpty == true, snapshot?.sessions.isEmpty == true else { return }
        let delay = min(5.1, 5.1 + last.timeIntervalSinceNow)
        guard delay > 0 else { return }
        do { try await Task.sleep(for: .seconds(delay)) } catch { return }
        guard directory == path, issue == nil, !isConnecting, !Task.isCancelled,
              snapshot?.usageSessions.isEmpty == true, snapshot?.sessions.isEmpty == true else { return }
        await refresh()
    }
}
#endif
