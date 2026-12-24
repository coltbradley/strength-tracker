import Foundation
import GRDB
@testable import SyncedStore

let alice = "aaaaaaaa-0000-4000-8000-000000000001"
let bob = "bbbbbbbb-0000-4000-8000-000000000002"
let training = StreamGroup("training", ["my_training"])
let body = StreamGroup("body", ["my_body"])

/// A folder of its own, gone when the test is.
final class Folder {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent("synced-store-\(UUID().uuidString)")
    deinit { try? FileManager.default.removeItem(at: url) }
    func open(_ owner: String = alice) throws -> LocalStore { try LocalStore(directory: url, owner: owner) }
    var files: [String] { ((try? FileManager.default.contentsOfDirectory(atPath: url.path)) ?? []).sorted() }
}

/// `r`: a row's JSON, or nil for a tombstone.
func change(_ t: String, _ k: String, _ r: String?) -> String {
    #"{"t": "\#(t)", "k": "\#(k)", "r": \#(r ?? "null")}"#
}

func page(_ changes: [String], cursor: String, done: Bool, at: String = "2026-12-08T10:15:02.123+00:00") throws -> PullPage {
    try PullPage(Data("""
        {"at": "\(at)", "done": \(done), "reset": false, "cursor": \(cursor), "changes": [\(changes.joined(separator: ", "))]}
        """.utf8))
}

func resetPage(_ reason: String = "schema") throws -> PullPage {
    try PullPage(Data("""
        {"at": "2026-12-08T10:15:02+00:00", "done": false, "reset": true, "reset_reason": "\(reason)", "cursor": {}, "changes": []}
        """.utf8))
}

extension LocalStore {
    /// Every synced row and every group's line: what one transaction may change.
    func everything() throws -> [String] {
        try db.read { db in
            try Row.fetchAll(db, sql: "SELECT * FROM synced_rows ORDER BY tbl, k").map(\.description)
                + Row.fetchAll(db, sql: "SELECT * FROM stream_groups ORDER BY name").map(\.description)
        }
    }

    func keys(_ table: String) throws -> [String] {
        try db.read { try String.fetchAll($0, sql: "SELECT k FROM synced_rows WHERE tbl = ? ORDER BY k", arguments: [table]) }
    }

    @discardableResult
    func take(_ page: PullPage, _ group: StreamGroup = training) async throws -> PullPosition {
        try await apply(page, to: group, from: position(of: group))
    }
}
