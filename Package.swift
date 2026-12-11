// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "VellumCore",
    platforms: [
        .macOS(.v15),
        .iOS(.v18)
    ],
    products: [
        .library(
            name: "VellumCore",
            targets: ["VellumCore"]
        )
    ],
    targets: [
        .target(
            name: "VellumCore"
        ),
        .testTarget(
            name: "VellumCoreTests",
            dependencies: ["VellumCore"]
        )
    ]
)
