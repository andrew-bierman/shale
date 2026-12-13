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
    dependencies: [
        .package(url: "https://github.com/appstefan/HighlightSwift.git", exact: "1.2.0"),
        .package(url: "https://github.com/swiftlang/swift-markdown.git", exact: "0.6.0")
    ],
    targets: [
        .target(
            name: "VellumCore",
            dependencies: [
                .product(name: "HighlightSwift", package: "HighlightSwift"),
                .product(name: "Markdown", package: "swift-markdown")
            ]
        ),
        .testTarget(
            name: "VellumCoreTests",
            dependencies: ["VellumCore"]
        )
    ]
)
