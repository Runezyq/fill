import Foundation

enum AppLocalization {
    static func isEnglish() -> Bool { false }
}

enum CodexMonitorStore {
    nonisolated static func userHomeDirectory() -> URL? {
        FileManager.default.homeDirectoryForCurrentUser
    }
}

struct DiscoveredThirdPartyAgent: Codable, Equatable, Hashable, Identifiable, Sendable {
    let id: String
    let displayName: String?
}
