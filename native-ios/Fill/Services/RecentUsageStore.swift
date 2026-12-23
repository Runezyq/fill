#if os(macOS)
import Foundation
import Observation
import FillCore

/// Sample the existing monitor pipeline. No timer, separate log reader, sync
/// folder or GitHub publication task is involved.
@MainActor @Observable
final class RecentUsageStore {
    static let shared = RecentUsageStore()
    private(set) var windows: RecentUsage.Pair?
    @ObservationIgnored private let history = History()
    @ObservationIgnored private var working = false
    @ObservationIgnored private var pending: (GitHubCardAggregationInput, Date)?
    @ObservationIgnored private var lastCapture: Date?
    @ObservationIgnored private var visible: [String] = []

    func observe(_ input: GitHubCardAggregationInput, at now: Date, refresh: Bool = false) {
        let sources = [input.codexSnapshot != nil ? "codex" : nil,
                       input.antigravitySnapshot != nil ? "agy" : nil,
                       input.claudeCodeSnapshot != nil ? "claude" : nil,
                       input.geminiCLISnapshot != nil ? "gemini" : nil,
                       input.cursorSnapshot != nil ? "cursor" : nil].compactMap { $0 } + input.thirdPartyReports.map(\.id).sorted()
        guard !sources.isEmpty else {
            windows = nil
            visible = []
            pending = nil
            lastCapture = nil
            return
        }
        if sources != visible {
            windows = nil
            visible = sources
        } else if !refresh, let lastCapture, (0..<60).contains(now.timeIntervalSince(lastCapture)) {
            return
        }
        lastCapture = now
        pending = (input, now)
        guard !working else { return }
        working = true
        Task { [weak self] in
            guard let self else { return }
            defer { working = false }
            while let (input, date) = pending {
                pending = nil
                let result = await history.record(input, at: date)
                guard pending == nil, !visible.isEmpty else { continue }
                windows = result
            }
        }
    }

    func purgeTransient() {
        pending = nil
        Task { await history.releaseInMemory() }
    }

    /// Atomic, expendable, device-only aggregate cache. Missing or stale
    /// caches simply give less coverage. Keep QA and release data separate.
    private actor History {
        private var history: RecentUsage?
        private var lastWrite: Date?
        private let file: URL? = {
            guard ProcessInfo.processInfo.environment["FILL_ISOLATED_QA"] != "1",
                  !ProcessInfo.processInfo.arguments.contains("--quota-layout-fixture"),
                  let root = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first,
                  let id = Bundle.main.bundleIdentifier else { return nil }
            return root.appendingPathComponent(id).appendingPathComponent("recent-usage-v1.plist")
        }()

        func releaseInMemory() {
            history = nil
        }

        func record(_ input: GitHubCardAggregationInput, at now: Date) -> RecentUsage.Pair {
            if history == nil {
                if let file, let data = try? Data(contentsOf: file, options: .mappedIfSafe), data.count < 8_000_000 {
                    history = try? PropertyListDecoder().decode(RecentUsage.self, from: data)
                }
                if history == nil { history = RecentUsage() }
            }
            var state = history ?? RecentUsage()
            history = nil
            let result = state.observe(input, at: now)
            history = state
            if let file, lastWrite.map({ !(0..<60).contains(now.timeIntervalSince($0)) }) ?? true {
                lastWrite = now
                if let data = try? PropertyListEncoder().encode(state), data.count < 8_000_000 {
                    try? FileManager.default.createDirectory(at: file.deletingLastPathComponent(),
                                                             withIntermediateDirectories: true)
                    try? data.write(to: file, options: .atomic)
                }
            }
            return result
        }
    }
}
#endif
