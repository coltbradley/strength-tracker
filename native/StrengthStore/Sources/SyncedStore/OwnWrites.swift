// What the synced rows hold of this device's own writes. The writes themselves
// are in the app's upload log, never here; this file only remembers which of
// them the rows already include, and which rows a write made elsewhere has
// overtaken. Both live beside the rows, so they are gone when the rows are.

import Foundation
import GRDB

extension LocalStore {
    /// Groups the server changed by a write that is in no log (a plan edit sent
    /// online), with how many times each was marked. Their rows are too old to
    /// show until a pull that began after the mark has finished the group.
    public func behind() throws -> [String: Int64] { try read { try $0.behind() } }

    public func markBehind(_ groups: [String]) throws {
        try db.write { db in
            for group in groups {
                try db.execute(sql: """
                    INSERT INTO behind (grp, marks) VALUES (?, 1) ON CONFLICT (grp) DO UPDATE SET marks = marks + 1
                    """, arguments: [group])
            }
        }
    }

    /// The end of a pass. `settled`: mutations acknowledged before a WHOLE pass
    /// began, so the rows hold them (contract section 3). `caughtUp`: groups the
    /// pass finished, with the marks they had when it began; one marked again
    /// since stays behind.
    public func finishPass(settled: [String], caughtUp: [String: Int64]) throws {
        try db.write { db in
            let settle = try db.cachedStatement(sql: "INSERT OR IGNORE INTO settled (mutation_id) VALUES (?)")
            for id in settled { try settle.execute(arguments: [id]) }
            for (group, marks) in caughtUp {
                try db.execute(sql: "DELETE FROM behind WHERE grp = ? AND marks = ?", arguments: [group, marks])
            }
        }
    }
}

extension LocalReads {
    public func behind() throws -> [String: Int64] {
        let rows = try Row.fetchAll(db, sql: "SELECT grp, marks FROM behind")
        return Dictionary(uniqueKeysWithValues: rows.map { ($0["grp"], $0["marks"]) })
    }

    /// Mutations whose effect these rows hold: laying one over them again could
    /// bring back what another device has changed since.
    public func settled() throws -> Set<String> {
        try String.fetchSet(db, sql: "SELECT mutation_id FROM settled")
    }

    /// Every group asked for at least once.
    public func groups() throws -> [String: GroupState] {
        let rows = try Row.fetchAll(db, sql: "SELECT * FROM stream_groups")
        return Dictionary(uniqueKeysWithValues: rows.map { ($0["name"], GroupState($0)) })
    }
}

extension GroupState {
    init(_ row: Row) {
        self.init(syncedAt: row["synced_at"], rereading: row["rereading"], midRound: row["mid_round"])
    }
}
