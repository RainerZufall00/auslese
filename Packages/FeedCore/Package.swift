// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "FeedCore",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "FeedCore", targets: ["FeedCore"]),
    ],
    dependencies: [
        .package(path: "../Storage"),
        .package(url: "https://github.com/nmdias/FeedKit.git", from: "10.9.0"),
    ],
    targets: [
        .target(
            name: "FeedCore",
            dependencies: ["Storage", .product(name: "FeedKit", package: "FeedKit")]
        ),
        .testTarget(name: "FeedCoreTests", dependencies: ["FeedCore"]),
    ]
)
