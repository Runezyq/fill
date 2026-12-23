import XCTest
@testable import InstallerCore

final class AppBundleInstallerTests: XCTestCase {
    private var fixture: URL!
    private var sourceDir: URL!
    private var destDir: URL!
    private let fm = FileManager.default
    private let installer = AppBundleInstaller()

    override func setUpWithError() throws {
        fixture = fm.temporaryDirectory.appendingPathComponent("FillAppInstallerTests-\(UUID().uuidString)")
        sourceDir = fixture.appendingPathComponent("Source")
        destDir = fixture.appendingPathComponent("Applications")
        try fm.createDirectory(at: sourceDir, withIntermediateDirectories: true)
        try fm.createDirectory(at: destDir, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? fm.removeItem(at: fixture)
    }

    @discardableResult
    private func makeBundle(
        in directory: URL,
        name: String = "盏 · Fill.app",
        bundleID: String = "app.fill.quota",
        executable: String = "FillMac",
        version: String = "2.0.0",
        build: String = "42",
        payload: String = "new-binary"
    ) throws -> URL {
        let appURL = directory.appendingPathComponent(name, isDirectory: true)
        let contents = appURL.appendingPathComponent("Contents", isDirectory: true)
        let macOS = contents.appendingPathComponent("MacOS", isDirectory: true)
        try fm.createDirectory(at: macOS, withIntermediateDirectories: true)
        let plist: [String: Any] = [
            "CFBundleIdentifier": bundleID,
            "CFBundlePackageType": "APPL",
            "CFBundleExecutable": executable,
            "CFBundleShortVersionString": version,
            "CFBundleVersion": build
        ]
        let plistData = try PropertyListSerialization.data(fromPropertyList: plist, format: .xml, options: 0)
        try plistData.write(to: contents.appendingPathComponent("Info.plist"))
        let execURL = macOS.appendingPathComponent(executable)
        try Data("#!/bin/sh\necho \(payload)\n".utf8).write(to: execURL)
        try fm.setAttributes([.posixPermissions: 0o755], ofItemAtPath: execURL.path)
        return appURL
    }

    private func stagingEntries(in directory: URL) throws -> [String] {
        try fm.contentsOfDirectory(atPath: directory.path).filter { $0.contains(".staging.") }
    }

    func testFreshInstallPreservesInfoPlistAndExecutable() throws {
        let source = try makeBundle(in: sourceDir, version: "2.1.0", build: "50", payload: "v210")
        let receipt = try installer.install(from: source, to: destDir, verifyCodeSign: false)

        XCTAssertFalse(receipt.replacedPrevious)
        XCTAssertNil(receipt.trashedPreviousURL)
        XCTAssertEqual(receipt.version, "2.1.0")
        XCTAssertEqual(receipt.build, "50")
        XCTAssertEqual(receipt.installedURL.lastPathComponent, "盏 · Fill.app")

        let installedExec = receipt.installedURL.appendingPathComponent("Contents/MacOS/FillMac")
        XCTAssertTrue(fm.isExecutableFile(atPath: installedExec.path))
        XCTAssertTrue(try String(contentsOf: installedExec).contains("v210"))
        XCTAssertEqual(try stagingEntries(in: destDir), [])

        let validated = try InstallBundleValidation.validate(receipt.installedURL, verifyCodeSign: false)
        XCTAssertEqual(validated.version, "2.1.0")
        XCTAssertEqual(validated.build, "50")
    }

    func testUpgradeSwapsAtomicallyAndLeavesNoStagingFiles() throws {
        try makeBundle(in: destDir, version: "1.9.0", build: "30", payload: "old-binary")
        let source = try makeBundle(in: sourceDir, version: "2.0.0", build: "42", payload: "new-binary")

        var quitCalledWith: URL?
        let receipt = try installer.install(
            from: source,
            to: destDir,
            verifyCodeSign: false,
            quitRunningApp: { quitCalledWith = $0 }
        )
        defer {
            if let trashed = receipt.trashedPreviousURL {
                try? fm.removeItem(at: trashed)
            }
        }

        XCTAssertTrue(receipt.replacedPrevious)
        XCTAssertEqual(quitCalledWith?.standardizedFileURL, receipt.installedURL.standardizedFileURL)
        XCTAssertEqual(receipt.version, "2.0.0")
        XCTAssertEqual(receipt.build, "42")
        XCTAssertTrue(try String(contentsOf: receipt.installedURL.appendingPathComponent("Contents/MacOS/FillMac")).contains("new-binary"))
        XCTAssertEqual(try stagingEntries(in: destDir), [])
    }

    func testRefusesInvalidOrNonFillSourceBundle() throws {
        let foreign = try makeBundle(in: sourceDir, bundleID: "com.example.other", executable: "OtherApp")
        XCTAssertThrowsError(try installer.install(from: foreign, to: destDir, verifyCodeSign: false)) { error in
            guard case InstallError.invalidSourceBundle = error else {
                return XCTFail("Expected invalidSourceBundle, got \(error)")
            }
        }

        let missingExec = try makeBundle(in: sourceDir, name: "Missing.app")
        try fm.removeItem(at: missingExec.appendingPathComponent("Contents/MacOS/FillMac"))
        XCTAssertThrowsError(try installer.install(from: missingExec, to: destDir, verifyCodeSign: false)) { error in
            guard case InstallError.invalidSourceBundle = error else {
                return XCTFail("Expected invalidSourceBundle, got \(error)")
            }
        }

        XCTAssertEqual(try stagingEntries(in: destDir), [])
    }

    func testRefusesToOverwriteUnrelatedAppAtDestination() throws {
        let foreignDest = try makeBundle(in: destDir, name: "盏 · Fill.app", bundleID: "com.example.unrelated", executable: "KeepMe", payload: "do-not-overwrite")
        let source = try makeBundle(in: sourceDir, version: "2.0.0", build: "42", payload: "fill-binary")

        XCTAssertThrowsError(try installer.install(from: source, to: destDir, verifyCodeSign: false)) { error in
            guard case InstallError.destinationOccupiedByDifferentApp = error else {
                return XCTFail("Expected destinationOccupiedByDifferentApp, got \(error)")
            }
        }

        let preservedExec = foreignDest.appendingPathComponent("Contents/MacOS/KeepMe")
        XCTAssertTrue(try String(contentsOf: preservedExec).contains("do-not-overwrite"))
        XCTAssertEqual(try stagingEntries(in: destDir), [])
    }

    func testAbortsCleanlyWhenQuitRunningAppThrows() throws {
        let existing = try makeBundle(in: destDir, version: "1.8.0", build: "20", payload: "still-running")
        let source = try makeBundle(in: sourceDir, version: "2.0.0", build: "42", payload: "new-binary")

        XCTAssertThrowsError(
            try installer.install(
                from: source,
                to: destDir,
                verifyCodeSign: false,
                quitRunningApp: { _ in
                    throw InstallError.runningAppFailedToQuit("Still running")
                }
            )
        ) { error in
            guard case InstallError.runningAppFailedToQuit = error else {
                return XCTFail("Expected runningAppFailedToQuit, got \(error)")
            }
        }

        XCTAssertTrue(try String(contentsOf: existing.appendingPathComponent("Contents/MacOS/FillMac")).contains("still-running"))
        XCTAssertEqual(try stagingEntries(in: destDir), [])
    }
}
