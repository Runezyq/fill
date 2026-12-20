// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "MacBackupCenterHarness", platforms: [.macOS(.v14)],
    dependencies: [.package(path: "../../Packages/TokenfieldCore")], targets: [
        .target(name: "MacBackupCenterHarness", dependencies: [.product(name: "TokenfieldCore", package: "TokenfieldCore")], path: "Sources"),
        .testTarget(name: "MacBackupCenterTests", dependencies: ["MacBackupCenterHarness"], path: "Tests")
    ])
