import Foundation
import XCTest
@testable import TokenfieldCore

final class DistributionAndUpdateTests: XCTestCase {
    func testOldVersionFeedAfterRestartCannotOfferLegacyBuild() {
        var entry = RemoteReleaseManifest(version: "2.9.3", build: 54, releasedAt: "2026-11-29",
                                          downloadURL: "", sha256: "", notes: [])
        func value() -> AppUpdateComparison {
            AppUpdateEvaluator.evaluateSinceReset(currentVersion: "1.0.0", currentBuild: 17, manifest: entry)
        }
        XCTAssertEqual(value(), .upToDate)
        entry.releasedAt = "unknown"
        XCTAssertEqual(value(), .upToDate)
        entry.releasedAt = "2026-12-21T09:01:00Z"
        entry.build = 16
        XCTAssertEqual(value(), .upToDate)
        entry.version = "1.0.1"
        entry.build = 18
        XCTAssertEqual(value(), .updateAvailable(entry))
    }

    func testPrereleaseVersionsDoNotInflatePatchOrOutrankStable() {
        let tags = ["1.1.2alpha3", "1.1.2beta2", "1.1.2beta3", "1.1.2-beta.10", "1.1.2-rc1", "1.1.2", "1.1.3", "1.2.0"]
        for (a, b) in zip(tags, tags.dropFirst()) {
            XCTAssertEqual(AppUpdateEvaluator.compareSemver(a, b), -1)
            XCTAssertEqual(AppUpdateEvaluator.compareSemver(b, a), 1)
        }
        XCTAssertEqual(AppUpdateEvaluator.compareSemver("v1.1.2beta3", "1.1.2-beta.3"), 0)
        XCTAssertEqual(AppUpdateEvaluator.compareSemver("1.2", "1.2.0+local"), 0)
        for version in ["1.1.2beta4", "1.1.2oops", "", "1..2"] {
            let bad = RemoteReleaseManifest(version: version, build: 999, releasedAt: "", downloadURL: "", sha256: "", notes: [])
            XCTAssertEqual(AppUpdateEvaluator.evaluate(currentVersion: "1.1.2", currentBuild: 1, manifest: bad), .upToDate)
        }
    }

    func testUpdateEvaluatorDetectsNewerMinorAndNewerBuild() {
        let remoteHigherVersion = RemoteReleaseManifest(
            version: "2.10.0",
            build: 52,
            releasedAt: "2026-12-01",
            downloadURL: "https://example.org/downloads/Tokenfield-2.10.0-macOS-arm64.dmg",
            sha256: "abc",
            notes: ["新功能"]
        )
        XCTAssertEqual(
            AppUpdateEvaluator.evaluate(currentVersion: "2.9.1", currentBuild: 51, manifest: remoteHigherVersion),
            .updateAvailable(remoteHigherVersion)
        )

        let remoteHigherBuild = RemoteReleaseManifest(
            version: "2.9.1",
            build: 52,
            releasedAt: "2026-11-28",
            downloadURL: "https://example.org/downloads/Tokenfield-2.9.1-macOS-arm64.dmg",
            sha256: "def",
            notes: ["热修复"]
        )
        XCTAssertEqual(
            AppUpdateEvaluator.evaluate(currentVersion: "2.9.1", currentBuild: 51, manifest: remoteHigherBuild),
            .updateAvailable(remoteHigherBuild)
        )

        let sameOrOlder = RemoteReleaseManifest(
            version: "2.9.1",
            build: 51,
            releasedAt: "2026-11-27",
            downloadURL: "https://example.org/downloads/Tokenfield-2.9.1-macOS-arm64.dmg",
            sha256: "same",
            notes: []
        )
        XCTAssertEqual(
            AppUpdateEvaluator.evaluate(currentVersion: "2.9.1", currentBuild: 51, manifest: sameOrOlder),
            .upToDate
        )
    }

    func testProLicenseKeyRoundTripAcrossAllPaidTiers() {
        for (tier, payload) in [(ProPlanTier.proMonthly, "A7K9"), (.proYearly, "B2M4"), (.proLifetime2x, "Z8P3")] {
            let key = ProLicenseKeyValidator.generate(tier: tier, payload: payload)
            XCTAssertNotNil(key)
            if let key {
                XCTAssertEqual(ProLicenseKeyValidator.validate(key), .success(tier))
            }
        }
    }
}
