// swift-tools-version: 6.2

import PackageDescription

let package = Package(
    name: "CloudBackup",
    platforms: [.iOS(.v26), .macOS(.v26)],
    products: [
        .library(name: "CloudBackup", targets: ["CloudBackup"]),
    ],
    dependencies: [
        .package(path: "../Storage"),
    ],
    targets: [
        .target(name: "CloudBackup", dependencies: ["Storage"]),
        .testTarget(name: "CloudBackupTests", dependencies: ["CloudBackup"]),
    ]
)
