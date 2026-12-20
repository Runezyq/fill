// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MacGitHubCardPublisherHarness",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(path: "../../Packages/TokenfieldCore")
    ],
    targets: [
        .target(
            name: "MacGitHubCardPublisherHarness",
            dependencies: [
                .product(name: "TokenfieldCore", package: "TokenfieldCore")
            ],
            path: "Sources"
        ),
        .testTarget(
            name: "MacGitHubCardPublisherTests",
            dependencies: ["MacGitHubCardPublisherHarness"],
            path: "Tests"
        )
    ]
)
