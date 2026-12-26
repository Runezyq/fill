#if os(macOS)
import Foundation
import AVFoundation
import FillCore
import Observation

/// Plays short public-domain water and glass recordings on key Agent milestones.
/// Strictly silent when the display is asleep, in headless/snapshot runs, or when disabled in Settings.
@MainActor @Observable
final class VesselSoundService {
    enum Cue: String, CaseIterable, Identifiable {
        case taskCompleted = "vessel-drop"
        case needsAttention = "vessel-chime"
        case quotaRefilled = "vessel-pour"

        var id: String { rawValue }

        var title: String {
            switch self {
            case .taskCompleted: "落滴 · 任务完成"
            case .needsAttention: "轻叩 · 等待审批"
            case .quotaRefilled: "注茶 · 额度回满"
            }
        }

        var englishTitle: String {
            switch self {
            case .taskCompleted: "Drop · Task done"
            case .needsAttention: "Chime · Needs approval"
            case .quotaRefilled: "Pour · Quota refilled"
            }
        }

        var volume: Float {
            switch self {
            case .taskCompleted: 0.48
            case .needsAttention: 0.46
            case .quotaRefilled: 0.42
            }
        }
    }

    /// Compare like-for-like windows. A different active agent or a newly
    /// connected account starting at 100% is not a refill.
    struct Events {
        struct Reading {
            let remaining: Double
            let observedAt: Date
            let resetsAt: Date?
        }

        private var lastPhase: CodexStatusSummary.ActiveTaskState.Phase?
        private var hasSample = false
        private var windows: [String: Reading] = [:]

        mutating func next(phase: CodexStatusSummary.ActiveTaskState.Phase?, completed: Bool,
                           readings: [String: Reading], now: Date) -> Cue? {
            var refilled = false
            windows = windows.filter { ($0.value.resetsAt ?? .distantPast).addingTimeInterval(180) > now }
            for (id, sample) in readings {
                if let prior = windows[id], prior.remaining < 100, sample.remaining == 100,
                   let reset = prior.resetsAt, sample.observedAt >= reset, sample.observedAt <= now {
                    refilled = true
                }
                windows[id] = sample
            }
            defer { lastPhase = phase; hasSample = true }
            guard hasSample else { return nil }
            if phase == .waitingForApproval && lastPhase != phase { return .needsAttention }
            if phase == nil && lastPhase != nil && completed { return .taskCompleted }
            return refilled ? .quotaRefilled : nil
        }

        mutating func update(progress: DevLiveProgressSnapshot, report: AntigravityQuotaReport?,
                             usingAPI: Bool, now: Date) -> Cue? {
            var readings: [String: Reading] = [:]
            let summary = progress.statusSummary
            if !usingAPI {
                for item in [summary.fiveHour, summary.weekly].compactMap({ $0 }) where item.isCurrent && item.validUntil > now {
                    let value = item.observation
                    readings["codex.\(item.durationMinutes)"] = Reading(remaining: value.remaining,
                        observedAt: value.observedAt, resetsAt: value.resetsAt)
                }
            }
            for pool in report?.at(now).pools ?? [] {
                for window in AntigravityQuotaReport.Window.allCases {
                    if let value = pool[window].current {
                        readings[pool.id + "." + window.rawValue] = Reading(remaining: value.remaining,
                            observedAt: value.observedAt, resetsAt: value.resetsAt)
                    }
                }
            }
            return next(phase: progress.activeTaskState?.phase, completed: summary.phase == .completed,
                        readings: readings, now: now)
        }
    }

    private let isDisplayAwake: () -> Bool

    private static let enabledKey = "experience.vessel-sounds.enabled.v1"
    private let defaults: UserDefaults
    private var player: AVAudioPlayer?
    private var lastPlayedAt: [Cue: Date] = [:]

    var isEnabled: Bool {
        didSet {
            guard oldValue != isEnabled else { return }
            defaults.set(isEnabled, forKey: Self.enabledKey)
            if !isEnabled { player?.stop() }
        }
    }

    init(defaults: UserDefaults = .standard, isDisplayAwake: @escaping () -> Bool) {
        self.isDisplayAwake = isDisplayAwake
        self.defaults = defaults
        if defaults.object(forKey: Self.enabledKey) == nil {
            self.isEnabled = true
        } else {
            self.isEnabled = defaults.bool(forKey: Self.enabledKey)
        }
    }

    /// Plays a sound cue if enabled, screen is awake, and debounce window has passed.
    func play(_ cue: Cue, preview: Bool = false) {
        guard preview || isEnabled else { return }
        guard !Self.isHeadlessOrSnapshot, isDisplayAwake() else { return }
        guard preview || !ProcessInfo.processInfo.arguments.contains("--local-review") else { return }

        let now = Date()
        if !preview, let last = lastPlayedAt[cue], now.timeIntervalSince(last) < 12 {
            return
        }
        guard let url = Self.resourceURL(for: cue) else { return }
        do {
            let next = try AVAudioPlayer(contentsOf: url)
            next.volume = cue.volume
            next.prepareToPlay()
            guard next.play() else { return }
            player = next
            if !preview {
                lastPlayedAt[cue] = now
            }
        } catch {
            // Silently ignore audio device errors so sound never interrupts monitoring.
        }
    }

    private static func resourceURL(for cue: Cue) -> URL? {
        if let url = Bundle.main.url(forResource: cue.rawValue, withExtension: "m4a", subdirectory: "Sounds") {
            return url
        }
        return Bundle.main.url(forResource: cue.rawValue, withExtension: "m4a")
    }

    private static var isHeadlessOrSnapshot: Bool {
        let env = ProcessInfo.processInfo.environment
        if env["FILL_SNAPSHOT_FILE"] != nil || env["FILL_ISOLATED_QA"] == "1" { return true }
        let args = ProcessInfo.processInfo.arguments
        if args.contains("--ui-testing") || args.contains("--verify-github-cards") { return true }
        return false
    }

}
#endif
