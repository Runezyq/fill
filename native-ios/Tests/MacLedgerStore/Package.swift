// swift-tools-version: 5.9
import PackageDescription
let package = Package(name: "MacLedgerStoreHarness", platforms: [.macOS(.v14)],
    dependencies: [.package(path: "../../Packages/FillCore")], targets: [
        .target(name: "MacLedgerStoreHarness", dependencies: [.product(name: "FillCore", package: "FillCore")], path: "Sources"),
        .testTarget(name: "MacLedgerStoreTests", dependencies: ["MacLedgerStoreHarness"], path: "Tests")
    ])
