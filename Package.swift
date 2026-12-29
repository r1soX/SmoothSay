// swift-tools-version: 6.0

import PackageDescription

let package = Package(
    name: "SmoothSay",
    platforms: [
        .macOS(.v14)
    ],
    products: [
        .library(
            name: "SmoothSayCore",
            targets: ["SmoothSayCore"]
        )
    ],
    targets: [
        .target(
            name: "SmoothSayCore",
            path: "Sources/SmoothSayCore"
        ),
        .testTarget(
            name: "SmoothSayCoreTests",
            dependencies: ["SmoothSayCore"],
            path: "Tests/SmoothSayCoreTests"
        )
    ]
)
