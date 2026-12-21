// swift-tools-version: 5.9
import PackageDescription
let package = Package(
    name: "FillCore",
    platforms: [.macOS(.v13), .iOS(.v17)],
    products: [.library(name: "FillCore", targets: ["FillCore"])],
    targets: [
        .target(name: "FillCore", resources: [.process("Resources")]),
        .testTarget(name: "FillCoreTests", dependencies: ["FillCore"])
    ],
    swiftLanguageVersions: [.v5]
)
