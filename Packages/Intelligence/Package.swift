// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "Intelligence",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "Intelligence", targets: ["Intelligence"]),
    ],
    dependencies: [
        .package(path: "../Storage"),
    ],
    targets: [
        .target(name: "Intelligence", dependencies: ["Storage"]),
        .testTarget(name: "IntelligenceTests", dependencies: ["Intelligence"]),
    ]
)
