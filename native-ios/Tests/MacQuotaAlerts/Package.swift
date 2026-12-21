// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "MacQuotaAlertsHarness", platforms: [.macOS(.v14)],
    dependencies: [.package(path: "../../Packages/FillCore")], targets: [
        .target(name: "MacQuotaAlertsHarness", dependencies: [.product(name: "FillCore", package: "FillCore")], path: "Sources"),
        .testTarget(name: "MacQuotaAlertsTests", dependencies: ["MacQuotaAlertsHarness"], path: "Tests")
    ])
