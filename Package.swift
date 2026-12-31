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
        .binaryTarget(
            name: "whisper",
            url: "https://github.com/ggml-org/whisper.cpp/releases/download/v1.9.2/whisper-v1.9.2-xcframework.zip",
            checksum: "af74fed13ea7f2d5ca2a39d9f58ec177713fafd7cab63aef4e27b79f3ceca80b"
        ),
        .binaryTarget(
            name: "tinyasr",
            path: "Vendor/tinyasr.xcframework"
        ),
        .binaryTarget(
            name: "sherpa_onnx",
            path: "Vendor/sherpa_onnx.xcframework"
        ),
        .target(
            name: "SmoothSayCore",
            dependencies: ["whisper", "tinyasr", "sherpa_onnx"],
            path: "Sources/SmoothSayCore",
            linkerSettings: [
                .linkedLibrary("c++")
            ]
        ),
        .testTarget(
            name: "SmoothSayCoreTests",
            dependencies: ["SmoothSayCore"],
            path: "Tests/SmoothSayCoreTests"
        )
    ]
)
