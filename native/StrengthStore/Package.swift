// swift-tools-version:6.0
// StrengthStore: the account's training record on this device.
//
//   SyncedStore   one SQLite file per account holding the rows the server's
//                 pull delivered, the cursor of each stream group, and the
//                 local reads over them. Never the network, never a write of
//                 the lifter's own.
//
// The module is SyncedStore, not StrengthStore, because the iPhone branch
// (PR #240) already has a StrengthStore module (the mutation log), and one app
// cannot link two modules with one name. See ../README.md ("StrengthStore and
// StrengthSync").

import PackageDescription

let package = Package(
    name: "StrengthStore",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "SyncedStore", targets: ["SyncedStore"]),
    ],
    dependencies: [
        // Exact: the store's file format is SQLite's, but what a migration or a
        // transaction does is GRDB's. Bump it on purpose, with the tests.
        .package(url: "https://github.com/groue/GRDB.swift.git", exact: "7.12.1"),
    ],
    targets: [
        .target(name: "SyncedStore", dependencies: [.product(name: "GRDB", package: "GRDB.swift")]),
        .testTarget(name: "SyncedStoreTests", dependencies: ["SyncedStore"]),
    ]
)
