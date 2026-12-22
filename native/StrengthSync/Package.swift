// swift-tools-version:6.0
// StrengthSync: how this device's store follows the server.
//
//   SyncPull   the pull engine: asks `sync_pull` for pages and applies them to
//              a SyncedStore, by the contract in
//              docs/superpowers/specs/2026-12-08-sync-pull-contract.md.
//
// The module is SyncPull, not StrengthSync, for the reason given in
// ../StrengthStore/Package.swift. Uploads are not here.

import PackageDescription

let package = Package(
    name: "StrengthSync",
    platforms: [.iOS(.v17), .macOS(.v14)],
    products: [
        .library(name: "SyncPull", targets: ["SyncPull"]),
    ],
    dependencies: [
        .package(path: "../StrengthStore"),
        .package(path: "../StrengthUI"),
    ],
    targets: [
        .target(name: "SyncPull", dependencies: [
            .product(name: "SyncedStore", package: "StrengthStore"),
            // The configuration, the HTTP seam and the token rules every other
            // read uses.
            .product(name: "StrengthReads", package: "StrengthUI"),
            .product(name: "ErrorReports", package: "StrengthUI"),
        ]),
        .testTarget(name: "SyncPullTests", dependencies: [
            "SyncPull",
            .product(name: "SyncedStore", package: "StrengthStore"),
            .product(name: "StrengthReads", package: "StrengthUI"),
            .product(name: "ErrorReports", package: "StrengthUI"),
        ]),
    ]
)
