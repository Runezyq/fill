import Foundation

/// Version and checksums for the currently published download.
public struct RemoteReleaseManifest: Codable, Equatable, Sendable {
    public var version: String
    public var build: Int
    public var releasedAt: String
    public var downloadURL: String
    public var sha256: String
    public var notes: [String]

    public init(
        version: String,
        build: Int,
        releasedAt: String,
        downloadURL: String,
        sha256: String,
        notes: [String]
    ) {
        self.version = version
        self.build = build
        self.releasedAt = releasedAt
        self.downloadURL = downloadURL
        self.sha256 = sha256
        self.notes = notes
    }
}

public enum AppUpdateComparison: Equatable, Sendable {
    case upToDate
    case updateAvailable(RemoteReleaseManifest)
}

public enum AppUpdateEvaluator {
    /// The public version restarted at 1.0.0 (17). Old channels can still
    /// advertise 2.x with a larger build. Keep the existing manifest format.
    public static func evaluateSinceReset(currentVersion: String, currentBuild: Int,
                                          manifest: RemoteReleaseManifest) -> AppUpdateComparison {
        let day = String(manifest.releasedAt.prefix(10))
        guard day.wholeMatch(of: #/[0-9]{4}-[0-9]{2}-[0-9]{2}/#) != nil,
              day >= "2026-12-20", manifest.build > currentBuild else { return .upToDate }
        return evaluate(currentVersion: currentVersion, currentBuild: currentBuild, manifest: manifest)
    }

    public static func evaluate(
        currentVersion: String,
        currentBuild: Int,
        manifest: RemoteReleaseManifest
    ) -> AppUpdateComparison {
        guard let remote = Version(manifest.version), let current = Version(currentVersion) else { return .upToDate }
        let cmp = compare(remote, current)
        return cmp > 0 || (cmp == 0 && manifest.build > currentBuild) ? .updateAvailable(manifest) : .upToDate
    }

    /// Fill release tags use both 1.1.2beta3 and 1.1.2-beta.3.
    /// Keep the prerelease sequence separate from the numeric patch.
    private struct Version {
        let components: [Int]
        let stage: Int
        let sequence: Int

        init?(_ raw: String) {
            guard raw.utf8.count <= 96 else { return nil }
            let text = raw.lowercased().split(separator: "+", maxSplits: 1, omittingEmptySubsequences: false).first ?? ""
            let version = text.hasPrefix("v") ? text.dropFirst() : text
            let numeric = version.prefix { $0.isNumber || $0 == "." }
            let pieces = numeric.split(separator: ".", omittingEmptySubsequences: false)
            let numbers = pieces.compactMap { Int($0) }
            guard !numbers.isEmpty, numbers.count == pieces.count else { return nil }
            components = numbers
            var suffix = version.dropFirst(numeric.count)
            if suffix.isEmpty { stage = 3; sequence = 0; return }
            if suffix.first == "-" { suffix = suffix.dropFirst() }
            let qualifier = suffix.prefix { $0.isLetter }
            guard let rank = ["alpha", "beta", "rc"].firstIndex(of: String(qualifier)) else { return nil }
            stage = rank
            suffix = suffix.dropFirst(qualifier.count)
            if suffix.isEmpty { sequence = 0; return }
            if suffix.first == "." || suffix.first == "-" { suffix = suffix.dropFirst() }
            guard suffix.allSatisfy(\.isNumber), let number = Int(suffix) else { return nil }
            sequence = number
        }
    }

    public static func compareSemver(_ lhs: String, _ rhs: String) -> Int {
        guard let a = Version(lhs), let b = Version(rhs) else { return 0 }
        return compare(a, b)
    }

    private static func compare(_ lhs: Version, _ rhs: Version) -> Int {
        for idx in 0..<max(lhs.components.count, rhs.components.count) {
            let l = idx < lhs.components.count ? lhs.components[idx] : 0
            let r = idx < rhs.components.count ? rhs.components[idx] : 0
            if l != r { return l > r ? 1 : -1 }
        }
        if lhs.stage != rhs.stage { return lhs.stage > rhs.stage ? 1 : -1 }
        if lhs.sequence != rhs.sequence { return lhs.sequence > rhs.sequence ? 1 : -1 }
        return 0
    }
}
