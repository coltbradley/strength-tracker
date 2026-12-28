// swift-tools-version:6.0
// StrengthUI: what the Mac app (and later the iPhone app) shows, split so the
// parts that decide anything build and test on Linux:
//
//   StrengthReads         the read contract (`AnalysisReads`, `Cached`,
//                         `StaleReason`), its row types, a PostgREST
//                         implementation and fixtures, and the plan writes the
//                         Mac sends (payloads from StrengthCore).
//   StrengthAuth          email-code sign-in, the kept session, its refresh and
//                         sign-out, over raw HTTP. Foundation only; the
//                         Keychain store compiles where Security exists.
//   StrengthPresentation  pure view models: history, lift trends, the season
//                         timeline, day state. Loads print through StrengthCore.
//   GarminDelivery        the seam for sending a run workout to a Garmin over
//                         USB. Defines the contract; does not implement it.
//   GarminPull            the iPhone's own Garmin pull: the Swift port of
//                         endurance-sync's runGarmin, its schedule and what
//                         Settings says about it. Foundation only.
//   StrengthStyle         the one look: colours, type, cards, buttons. Compiled
//                         only where SwiftUI exists.
//   StrengthUI            SwiftUI screens. Compiled only where SwiftUI exists.
//
// See ../README.md ("StrengthUI and the Mac app").

import PackageDescription

let package = Package(
    name: "StrengthUI",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "StrengthReads", targets: ["StrengthReads"]),
        .library(name: "StrengthAuth", targets: ["StrengthAuth"]),
        .library(name: "StrengthPresentation", targets: ["StrengthPresentation"]),
        .library(name: "GarminDelivery", targets: ["GarminDelivery"]),
        .library(name: "GarminPull", targets: ["GarminPull"]),
        .library(name: "StrengthStyle", targets: ["StrengthStyle"]),
        .library(name: "StrengthUI", targets: ["StrengthUI"]),
        .library(name: "ErrorReports", targets: ["ErrorReports"]),
    ],
    dependencies: [
        .package(path: "../StrengthCore"),
    ],
    targets: [
        // What an error report may carry off the device (ST-159). Foundation
        // only: the apps bind it to Sentry (native/CrashReporting).
        .target(name: "ErrorReports"),
        .target(name: "StrengthReads", dependencies: ["ErrorReports", .product(name: "StrengthCore", package: "StrengthCore")]),
        .target(name: "StrengthAuth", dependencies: ["StrengthReads", "ErrorReports"]),
        .target(
            name: "StrengthPresentation",
            dependencies: ["StrengthReads", .product(name: "StrengthCore", package: "StrengthCore")],
            // Optimised in Debug too, as it ships: it draws maps pixel by pixel, and
            // unoptimised one ski map held every core of CI's Mac for most of a
            // minute. The whole app cannot be: Xcode 26.6 crashes on a dependency.
            swiftSettings: [.unsafeFlags(["-O"], .when(configuration: .debug))]
        ),
        .target(name: "GarminDelivery"),
        .target(name: "GarminPull", dependencies: ["StrengthAuth"]),
        .target(name: "StrengthStyle"),
        .target(
            name: "StrengthUI",
            dependencies: [
                "StrengthStyle",
                "StrengthReads", "StrengthPresentation", "GarminDelivery",
                .product(name: "StrengthCore", package: "StrengthCore"),
            ]
        ),
        .testTarget(name: "StrengthReadsTests", dependencies: ["StrengthReads"]),
        .testTarget(name: "StrengthAuthTests", dependencies: ["StrengthAuth", "StrengthReads"]),
        .testTarget(
            name: "StrengthPresentationTests",
            dependencies: ["StrengthPresentation", "StrengthReads", .product(name: "StrengthCore", package: "StrengthCore")]
        ),
        .testTarget(name: "GarminDeliveryTests", dependencies: ["GarminDelivery"]),
        .testTarget(name: "GarminPullTests", dependencies: ["GarminPull", "StrengthAuth"]),
        .testTarget(name: "ErrorReportsTests", dependencies: ["ErrorReports"]),
    ]
)
