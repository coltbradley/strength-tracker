// swift-tools-version: 6.0
//
// The native app's local packages (spec 2026-12-06-native-local-first-design
// §3): StrengthStore (the durable mutation log and read cache, GRDB) and
// StrengthSync (the upload worker, its MutationTransport and the fetch-and-cache
// reads). StrengthCoreShim is TEMPORARY: the handful of pure load rules the
// first TestFlight build needs, held to the shared vectors, until
// `native/StrengthCore` (feat/strengthcore-swift) lands. It is not a second
// port: when StrengthCore merges, every call site moves to it and this target
// is deleted (docs/decisions.md 2026-12-07).

import PackageDescription

let package = Package(
    name: "StrengthPackages",
    platforms: [.iOS(.v18), .macOS(.v15)],
    products: [
        .library(name: "StrengthCoreShim", targets: ["StrengthCoreShim"]),
        .library(name: "StrengthStore", targets: ["StrengthStore"]),
        .library(name: "StrengthSync", targets: ["StrengthSync"]),
    ],
    dependencies: [
        .package(url: "https://github.com/groue/GRDB.swift.git", from: "7.0.0"),
        .package(url: "https://github.com/supabase/supabase-swift.git", from: "2.0.0"),
    ],
    targets: [
        .target(name: "StrengthCoreShim"),
        .target(
            name: "StrengthStore",
            dependencies: ["StrengthCoreShim", .product(name: "GRDB", package: "GRDB.swift")]
        ),
        .target(
            name: "StrengthSync",
            dependencies: [
                "StrengthStore", "StrengthCoreShim",
                .product(name: "Supabase", package: "supabase-swift"),
            ]
        ),
        .testTarget(
            name: "StrengthCoreShimTests",
            dependencies: ["StrengthCoreShim"]
        ),
        .testTarget(name: "StrengthStoreTests", dependencies: ["StrengthStore"]),
        .testTarget(name: "StrengthSyncTests", dependencies: ["StrengthSync", "StrengthStore"]),
    ],
    swiftLanguageModes: [.v5]
)
