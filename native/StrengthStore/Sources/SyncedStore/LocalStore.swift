// The signed-in account's synced rows on this device (ST-167, first stage).
//
//  - One SQLite file per account, named by the account's id, with that id
//    written inside. A store opened for one account has no way to name another
//    file, and a file that says it is someone else's does not open.
//  - A page and the cursor that follows it commit together or not at all, so
//    a device killed at any moment resumes where its rows really are.
//  - Rows are kept whole, as the server sent them, keyed by the table and key
//    it gave. Columns and tables this build does not know are kept too: a later
//    build reads them without asking the server again.
//  - Everything here is a copy. The lifter's own writes never go in this file.
//
// Contract: docs/superpowers/specs/2026-12-08-sync-pull-contract.md.

import Foundation
import GRDB

public enum LocalStoreError: Error, Equatable, Sendable {
    /// The owner is not an account id, so it cannot name a file.
    case notAnAccount
    /// The file belongs to another account.
    case otherAccount
    /// Another page was applied since this one was asked for.
    case superseded
    /// The page holds a row of another account. Nothing of it was kept.
    case foreignRow(table: String)
    /// The account's time zone is one this device does not know, so neither is
    /// its day.
    case unknownTimeZone(String)
}

public final class LocalStore: Sendable {
    /// The account's id, lower case as Postgres prints it.
    public let owner: String
    let db: DatabasePool
    private let file: URL

    // MARK: Opening and erasing

    /// Opens, or creates, the store of one account. `directory` holds one file
    /// per account.
    public init(directory: URL, owner: String) throws {
        let (owner, file) = try Self.file(directory, owner)
        self.owner = owner
        self.file = file
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true,
                                                attributes: [.posixPermissions: 0o700])
        Self.protect(directory)
        var config = Configuration()
        config.label = "SyncedStore"
        // A second connection (another process of the app) waits, not fails.
        config.busyMode = .timeout(5)
        db = try DatabasePool(path: file.path, configuration: config)
        try Self.migrator.migrate(db)
        let said = try db.write { db in
            try db.execute(sql: "INSERT OR IGNORE INTO meta (key, value) VALUES ('owner', ?)", arguments: [owner])
            return try String.fetchOne(db, sql: "SELECT value FROM meta WHERE key = 'owner'")
        }
        guard said == owner else {
            try? db.close()
            throw LocalStoreError.otherAccount
        }
    }

    /// Ends this store. A pull still in flight cannot save into it any more.
    public func close() throws {
        try db.close()
    }

    /// Closes the store and deletes the account's file (sign-out).
    public func erase() throws {
        try db.close()
        try Self.delete(file)
    }

    /// Deletes an account's file when no store is open on it.
    public static func erase(directory: URL, owner: String) throws {
        try delete(file(directory, owner).1)
    }

    /// Only a uuid names a file, so no owner can point outside the folder.
    private static func file(_ directory: URL, _ owner: String) throws -> (String, URL) {
        guard let id = UUID(uuidString: owner)?.uuidString.lowercased() else { throw LocalStoreError.notAnAccount }
        return (id, directory.appendingPathComponent("synced-\(id).sqlite"))
    }

    /// Deletes every account's file but `owner`'s: what a sign-out that was cut
    /// short, or a build that was switched off, left behind.
    public static func eraseAll(directory: URL, except owner: String?) throws {
        let kept = try owner.map { try file(directory, $0).1.lastPathComponent }
        guard FileManager.default.fileExists(atPath: directory.path) else { return }
        for name in try FileManager.default.contentsOfDirectory(atPath: directory.path)
        where name.hasPrefix("synced-") && name.contains(".sqlite") && !(kept.map(name.hasPrefix) ?? false) {
            try FileManager.default.removeItem(at: directory.appendingPathComponent(name))
        }
    }

    private static func delete(_ file: URL) throws {
        for path in [file.path, file.path + "-wal", file.path + "-shm"] where FileManager.default.fileExists(atPath: path) {
            try FileManager.default.removeItem(atPath: path)
        }
    }

    /// Not in a backup: it is health data, and a copy of what the server holds
    /// (native spec section 10). On the phone, readable while locked after the
    /// first unlock, as a background pull needs.
    private static func protect(_ directory: URL) {
        #if canImport(Darwin)
        var folder = directory
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        try? folder.setResourceValues(values)
        #endif
        #if os(iOS)
        try? FileManager.default.setAttributes([.protectionKey: FileProtectionType.completeUntilFirstUserAuthentication],
                                               ofItemAtPath: directory.path)
        #endif
    }

    // MARK: Schema

    /// Additive only: a released migration is never edited, renamed or removed,
    /// and none drops a table or a column. SchemaTests pins v1's text.
    static var migrator: DatabaseMigrator {
        var m = DatabaseMigrator()
        m.registerMigration("v1") { db in
            try db.execute(sql: """
                CREATE TABLE meta (key TEXT NOT NULL PRIMARY KEY, value TEXT NOT NULL);
                CREATE TABLE stream_groups (
                  name      TEXT    NOT NULL PRIMARY KEY,
                  streams   TEXT    NOT NULL,            -- the JSON list the cursor was issued for
                  cursor    TEXT    NOT NULL DEFAULT '{}',
                  mid_round INTEGER NOT NULL DEFAULT 0,  -- the last page was not done
                  rereading INTEGER NOT NULL DEFAULT 1,  -- this round began from {}
                  pass      INTEGER NOT NULL DEFAULT 1,  -- counts the rounds begun from {}
                  revision  INTEGER NOT NULL DEFAULT 0,  -- counts every change to this line
                  synced_at TEXT
                );
                CREATE TABLE synced_rows (
                  tbl  TEXT    NOT NULL,
                  k    TEXT    NOT NULL,                 -- the server's key, never re-derived
                  r    TEXT    NOT NULL,                 -- the row, as the server sent it
                  grp  TEXT    NOT NULL,                 -- the group that delivered it last
                  pass INTEGER NOT NULL,                 -- that group's pass when it did
                  PRIMARY KEY (tbl, k)
                );
                CREATE INDEX synced_rows_by_group ON synced_rows (grp, pass);
                CREATE INDEX sets_by_session ON synced_rows (json_extract(r, '$.session_id')) WHERE tbl = 'sets';
                CREATE INDEX sessions_by_start ON synced_rows (json_extract(r, '$.started_at')) WHERE tbl = 'sessions';
                """)
        }
        // A day's exercises, counted and listed: without it each day of a week
        // reads every prescription there is (measured, docs/decisions.md).
        m.registerMigration("v2") { db in
            try db.execute(sql: """
                CREATE INDEX prescriptions_by_day ON synced_rows (json_extract(r, '$.planned_workout_id')) WHERE tbl = 'prescriptions';
                """)
        }
        // What this device knows of its own writes (OwnWrites.swift).
        m.registerMigration("v3") { db in
            try db.execute(sql: """
                CREATE TABLE settled (mutation_id TEXT NOT NULL PRIMARY KEY);
                CREATE TABLE behind (grp TEXT NOT NULL PRIMARY KEY, marks INTEGER NOT NULL);
                """)
        }
        return m
    }

    // MARK: Pulling

    /// Where `group` continues. A group not seen before, or whose stream list
    /// changed, begins from `{}`.
    public func position(of group: StreamGroup) throws -> PullPosition {
        let streams = Self.json(group.streams)
        return try db.write { db in
            try db.execute(sql: "INSERT OR IGNORE INTO stream_groups (name, streams) VALUES (?, ?)",
                           arguments: [group.name, streams])
            if try Self.line(db, group.name)["streams"] != streams {
                try Self.restart(db, group.name)
                try db.execute(sql: "UPDATE stream_groups SET streams = ? WHERE name = ?", arguments: [streams, group.name])
            }
            return Self.position(try Self.line(db, group.name))
        }
    }

    /// Applies one page asked for from `position`, and answers where the group
    /// continues. One transaction: rows, tombstones and cursor, or nothing.
    ///
    /// A reset keeps the old rows readable and re-reads from `{}`; when that
    /// round is done, the group's rows it did not deliver are deleted (contract
    /// section 2, the equivalent form). History is never blank meanwhile.
    public func apply(_ page: PullPage, to group: StreamGroup, from position: PullPosition) async throws -> PullPosition {
        try await db.write { [owner] db in
            let line = try Self.expect(db, group, position)
            if page.reset {
                try Self.restart(db, group.name)
                return Self.position(try Self.line(db, group.name))
            }
            let pass: Int64 = line["pass"]
            try Self.write(db, page, owner: owner, group: group.name, pass: pass)
            try db.execute(sql: """
                UPDATE stream_groups
                   SET cursor = json_extract(?, '$.cursor'), mid_round = ?, revision = revision + 1
                 WHERE name = ?
                """, arguments: [page.text, !page.done, group.name])
            if page.done {
                if line["rereading"] {
                    try db.execute(sql: "DELETE FROM synced_rows WHERE grp = ? AND pass < ?", arguments: [group.name, pass])
                }
                try db.execute(sql: "UPDATE stream_groups SET rereading = 0, synced_at = ? WHERE name = ?",
                               arguments: [page.at, group.name])
            }
            return Self.position(try Self.line(db, group.name))
        }
    }

    /// Drops the group's cursor, which the server would not read (contract
    /// section 7, `22023`), so the next request begins from `{}`.
    public func startOver(_ group: StreamGroup, from position: PullPosition) async throws -> PullPosition {
        try await db.write { db in
            _ = try Self.expect(db, group, position)
            try Self.restart(db, group.name)
            return Self.position(try Self.line(db, group.name))
        }
    }

    /// Deletes what groups that are no longer pulled left behind (an app update
    /// that regroups the streams). Call it once every current group has
    /// finished a round: until then the old rows are the only copy here.
    public func forgetGroups(except groups: [StreamGroup]) async throws {
        let names = Self.json(groups.map(\.name))
        try await db.write { db in
            for table in [("synced_rows", "grp"), ("stream_groups", "name")] {
                try db.execute(sql: "DELETE FROM \(table.0) WHERE \(table.1) NOT IN (SELECT value FROM json_each(?))",
                               arguments: [names])
            }
        }
    }

    private static func write(_ db: Database, _ page: PullPage, owner: String, group: String, pass: Int64) throws {
        let upsert = try db.cachedStatement(sql: """
            INSERT INTO synced_rows (tbl, k, r, grp, pass) VALUES (?, ?, ?, ?, ?)
            ON CONFLICT (tbl, k) DO UPDATE SET r = excluded.r, grp = excluded.grp, pass = excluded.pass
            """)
        let delete = try db.cachedStatement(sql: "DELETE FROM synced_rows WHERE tbl = ? AND k = ?")
        // json_extract answers an object as its own text and null as NULL.
        let changes = try Row.fetchCursor(db, sql: """
            SELECT json_extract(value, '$.t') t, json_extract(value, '$.k') k,
                   json_extract(value, '$.r') r, json_extract(value, '$.r.user_id') u
              FROM json_each(?, '$.changes') ORDER BY key
            """, arguments: [page.text])
        while let change = try changes.next() {
            let table: String = change["t"], key: String = change["k"]
            guard let row: String = change["r"] else {
                try delete.execute(arguments: [table, key])
                continue
            }
            // RLS sends no such row to this account's token. One here means the
            // page answers somebody else's request.
            if let user: String = change["u"], user.lowercased() != owner {
                throw LocalStoreError.foreignRow(table: table)
            }
            try upsert.execute(arguments: [table, key, row, group, pass])
        }
    }

    private static func expect(_ db: Database, _ group: StreamGroup, _ position: PullPosition) throws -> Row {
        guard let line = try Row.fetchOne(db, sql: "SELECT * FROM stream_groups WHERE name = ?", arguments: [group.name]),
              line["revision"] == position.revision, line["streams"] == json(group.streams)
        else { throw LocalStoreError.superseded }
        return line
    }

    private static func restart(_ db: Database, _ name: String) throws {
        try db.execute(sql: """
            UPDATE stream_groups
               SET cursor = '{}', mid_round = 0, rereading = 1, pass = pass + 1, revision = revision + 1
             WHERE name = ?
            """, arguments: [name])
    }

    private static func line(_ db: Database, _ name: String) throws -> Row {
        try Row.fetchOne(db, sql: "SELECT * FROM stream_groups WHERE name = ?", arguments: [name])!
    }

    private static func position(_ line: Row) -> PullPosition {
        PullPosition(cursor: line["cursor"], midRound: line["mid_round"], revision: line["revision"])
    }

    private static func json(_ list: [String]) -> String {
        String(decoding: try! JSONEncoder().encode(list), as: UTF8.self)
    }
}
