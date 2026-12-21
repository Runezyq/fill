// swift-tools-version: 5.9
import PackageDescription

let package = Package(
    name: "MacGitHubCardPublisherHarness",
    platforms: [.macOS(.v14)],
    dependencies: [
        .package(path: "../../Packages/FillCore")
    ],
    targets: [
        .target(
            name: "MacGitHubCardPublisherHarness",
            dependencies: [
                .product(name: "FillCore", package: "FillCore")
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
