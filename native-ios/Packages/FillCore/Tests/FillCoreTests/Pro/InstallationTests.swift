import Foundation
import XCTest
@testable import FillCore

final class InstallationTests: XCTestCase {
    func testEarlierSwitchSourceSurvivesRestoreAndExport() throws {
        let json = Data(#""priorapp""#.utf8)
        let previous = try JSONDecoder().decode(AccountSwitchEvent.Origin.self, from: json)
        XCTAssertEqual(try JSONEncoder().encode(previous), json)
        XCTAssertNotEqual(previous, .external)
    }
}

extension InstallationTests {
    func testDefaultIsFillAndUntrustedNamesNeverBecomePaths() {
        let base = FileManager.default.temporaryDirectory
        for name in ["", ".", "..", "a/b", "Old_App", "app.name", "old\u{0}app", "🟩", String(repeating: "a", count: 41)] {
            let actual = FillStorage.resolve(configured: name, preferences: [:], base: base)
            XCTAssertEqual(actual.name, "Fill")
            XCTAssertEqual(actual.syncDeviceKey, "fill-sync-device")
            XCTAssertEqual(actual.enabledModulesKey, "fill.enabled-modules.v1")
            XCTAssertEqual(actual.syncFolderKey, "fill-folder-sync-v1")
        }
    }

    func testExplicitExistingStoreRetainsAllLocalPreferenceKeys() {
        let old = FillStorage.resolve(configured: "Prior", preferences: [:], base: FileManager.default.temporaryDirectory)
        XCTAssertEqual(old.name, "Prior")
        XCTAssertEqual(old.syncDeviceKey, "prior-sync-device")
        XCTAssertEqual(old.enabledModulesKey, "prior.enabled-modules.v1")
        XCTAssertEqual(old.syncFolderKey, "prior-folder-sync-v1")
        XCTAssertEqual(old.directory.lastPathComponent, "Prior")
    }

    func testOldWriterAndOwnedLedgerRequiredWithoutOverride() throws {
        let fm = FileManager.default
        let root = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: root) }
        let domain = ["prior-sync-device": UUID().uuidString]
        func selected(_ keys: [String: String]) -> String {
            FillStorage.resolve(configured: nil, preferences: keys, base: root).name
        }
        func add(_ name: String) throws {
            let folder = root.appendingPathComponent(name, isDirectory: true)
            try fm.createDirectory(at: folder, withIntermediateDirectories: true)
            try Data("{}".utf8).write(to: folder.appendingPathComponent("data.json"))
        }
        XCTAssertEqual(selected(domain), "Fill")
        try add("Prior")
        XCTAssertEqual(selected([:]), "Fill")
        XCTAssertEqual(selected(["prior-sync-device": "invalid"]), "Fill")
        XCTAssertEqual(selected(domain), "Prior")
        try add("Other")
        XCTAssertEqual(selected(domain.merging(["other-sync-device": UUID().uuidString]) { $1 }), "Fill")
        try add("Fill")
        XCTAssertEqual(selected(domain), "Fill")
    }

    func testNoRedirectThroughLinkedStore() throws {
        let fm = FileManager.default
        let base = fm.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? fm.removeItem(at: base) }
        let other = base.appendingPathComponent("Elsewhere", isDirectory: true)
        try fm.createDirectory(at: other, withIntermediateDirectories: true)
        try Data("{}".utf8).write(to: other.appendingPathComponent("data.json"))
        try fm.createSymbolicLink(at: base.appendingPathComponent("Test"), withDestinationURL: other)
        XCTAssertEqual(FillStorage.resolve(configured: nil, preferences: ["test-sync-device": UUID().uuidString], base: base).name, "Fill")
    }
}

#if SWIFT_PACKAGE
extension InstallationTests {
    func testCommandLineDefaultsUsePublicNamespace() {
        XCTAssertEqual(FillStorage.current.name, "Fill")
        XCTAssertEqual(FillStorage.current.key, "fill")
        XCTAssertEqual(FillStorage.service, "fill")
        XCTAssertEqual(FillStorage.bridge, ".fill/agent-bridge")
    }
}
#endif
