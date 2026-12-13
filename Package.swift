// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "ShaleCore",
    platforms: [
        .macOS(.v15),
        .iOS(.v18)
    ],
    products: [
        .library(
            name: "ShaleCore",
            targets: ["ShaleCore"]
        )
    ],
    dependencies: [
        .package(url: "https://github.com/appstefan/HighlightSwift.git", exact: "1.2.0"),
        .package(url: "https://github.com/swiftlang/swift-markdown.git", exact: "0.6.0")
    ],
    targets: [
        .target(
            name: "ShaleCore",
            dependencies: [
                .product(name: "HighlightSwift", package: "HighlightSwift"),
                .product(name: "Markdown", package: "swift-markdown")
            ]
        ),
        .testTarget(
            name: "ShaleCoreTests",
            dependencies: ["ShaleCore"]
        )
    ]
)
