// swift-tools-version:6.0
// StrengthCore: the pure domain rules of Strength Tracker, ported from
// pwa/src/lib and held to the shared vectors in /vectors (see ../README.md).
// Foundation only: no UIKit, no SwiftUI, no I/O, so it builds and tests on
// Linux as well as Apple platforms.

import PackageDescription

let package = Package(
    name: "StrengthCore",
    platforms: [.iOS(.v17), .macOS(.v14), .watchOS(.v10)],
    products: [
        .library(name: "StrengthCore", targets: ["StrengthCore"]),
    ],
    targets: [
        .target(name: "StrengthCore"),
        .testTarget(name: "StrengthCoreTests", dependencies: ["StrengthCore"]),
    ]
)
