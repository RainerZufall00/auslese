// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "Storage",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "Storage", targets: ["Storage"]),
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.11.1"),
    ],
    targets: [
        .target(
            name: "Storage",
            dependencies: [.product(name: "GRDB", package: "GRDB.swift")]
        ),
        .testTarget(name: "StorageTests", dependencies: ["Storage"]),
    ]
)
