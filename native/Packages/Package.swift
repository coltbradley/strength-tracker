// swift-tools-version: 6.0
//
// The native app's local packages (spec 2026-12-06-native-local-first-design
// §3): StrengthStore (the durable mutation log and read cache, GRDB) and
// StrengthSync (the upload worker, its MutationTransport and the fetch-and-cache
// reads, and LocalSync: the app's side of the local store). The pure rules come from ../StrengthCore; CoreBridge only forwards to
// it under the app's call-site names (the temporary shim it replaced is gone),
// and feeds SessionFocus the session screen's superset runs (SupersetRounds).

import PackageDescription

let package = Package(
    name: "StrengthPackages",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "CoreBridge", targets: ["CoreBridge"]),
        .library(name: "StrengthStore", targets: ["StrengthStore"]),
        .library(name: "StrengthSync", targets: ["StrengthSync"]),
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.0.0"),
        .package(url: "https://github.com/supabase/supabase-swift.git", from: "2.0.0"),
        .package(path: "../StrengthCore"),
        .package(path: "../StrengthUI"),
        // The synced rows (SyncedStore) and the pull (SyncPull). Their packages
        // have this one's module names; their modules do not.
        .package(path: "../StrengthStore"),
        .package(path: "../StrengthSync"),
    ],
    targets: [
        .target(name: "CoreBridge", dependencies: [.product(name: "StrengthCore", package: "StrengthCore")]),
        .target(
            name: "StrengthStore",
            dependencies: [
                "CoreBridge", .product(name: "GRDB", package: "GRDB.swift"),
                .product(name: "StrengthReads", package: "StrengthUI"),
            ]
        ),
        .target(
            name: "StrengthSync",
            dependencies: [
                "StrengthStore", "CoreBridge",
                .product(name: "Supabase", package: "supabase-swift"),
                .product(name: "ErrorReports", package: "StrengthUI"),
                .product(name: "StrengthPresentation", package: "StrengthUI"),
                .product(name: "StrengthReads", package: "StrengthUI"),
                .product(name: "SyncedStore", package: "StrengthStore"),
                .product(name: "SyncPull", package: "StrengthSync"),
            ]
        ),
        .testTarget(name: "CoreBridgeTests", dependencies: ["CoreBridge"]),
        .testTarget(name: "StrengthStoreTests", dependencies: ["StrengthStore"]),
        .testTarget(name: "StrengthSyncTests", dependencies: ["StrengthSync", "StrengthStore", .product(name: "StrengthPresentation", package: "StrengthUI")]),
    ],
    swiftLanguageModes: [.v5]
)
