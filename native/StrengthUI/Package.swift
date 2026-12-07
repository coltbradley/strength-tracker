// swift-tools-version:6.0
// StrengthUI: what the Mac app (and later the iPhone app) shows, split so the
// parts that decide anything build and test on Linux:
//
//   StrengthReads         the read contract (`AnalysisReads`, `Cached`,
//                         `StaleReason`), its row types, a PostgREST
//                         implementation and fixtures. Foundation only.
//   StrengthPresentation  pure view models: history, lift trends, the season
//                         timeline, day state. Loads print through StrengthCore.
//   GarminDelivery        the seam for sending a run workout to a Garmin over
//                         USB. Defines the contract; does not implement it.
//   StrengthUI            SwiftUI screens. Compiled only where SwiftUI exists.
//
// See ../README.md ("StrengthUI and the Mac app").

import PackageDescription

let package = Package(
    name: "StrengthUI",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "StrengthReads", targets: ["StrengthReads"]),
        .library(name: "StrengthPresentation", targets: ["StrengthPresentation"]),
        .library(name: "GarminDelivery", targets: ["GarminDelivery"]),
        .library(name: "StrengthUI", targets: ["StrengthUI"]),
    ],
    dependencies: [
        .package(path: "../StrengthCore"),
    ],
    targets: [
        .target(name: "StrengthReads"),
        .target(
            name: "StrengthPresentation",
            dependencies: ["StrengthReads", .product(name: "StrengthCore", package: "StrengthCore")]
        ),
        .target(name: "GarminDelivery"),
        .target(
            name: "StrengthUI",
            dependencies: [
                "StrengthReads", "StrengthPresentation", "GarminDelivery",
                .product(name: "StrengthCore", package: "StrengthCore"),
            ]
        ),
        .testTarget(name: "StrengthReadsTests", dependencies: ["StrengthReads"]),
        .testTarget(
            name: "StrengthPresentationTests",
            dependencies: ["StrengthPresentation", "StrengthReads", .product(name: "StrengthCore", package: "StrengthCore")]
        ),
        .testTarget(name: "GarminDeliveryTests", dependencies: ["GarminDelivery"]),
    ]
)
