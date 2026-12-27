import Foundation
import GRDB
import Testing
@testable import SyncedStore

@Suite struct SchemaTests {
    let folder = Folder()

    /// v1 is what devices have. A failure here means it was edited: put it back
    /// and add a migration instead.
    @Test func versionOneIsFrozen() throws {
        let db = try DatabaseQueue()
        try LocalStore.migrator.migrate(db, upTo: "v1")
        let columns = try db.read { db in
            try Row.fetchAll(db, sql: """
                SELECT m.name || '.' || c.name || ' ' || c.type || iif(c."notnull", '!', '') || iif(c.pk, ' key' || c.pk, '')
                       || coalesce(' = ' || c.dflt_value, '') AS line
                  FROM sqlite_master m JOIN pragma_table_info(m.name) c
                 WHERE m.type = 'table' AND m.name NOT LIKE 'grdb%' ORDER BY m.name, c.cid
                """).map { $0["line"] as String }
        }
        #expect(columns == [
            "meta.key TEXT! key1", "meta.value TEXT!",
            "stream_groups.name TEXT! key1", "stream_groups.streams TEXT!", "stream_groups.cursor TEXT! = '{}'",
            "stream_groups.mid_round INTEGER! = 0", "stream_groups.rereading INTEGER! = 1",
            "stream_groups.pass INTEGER! = 1", "stream_groups.revision INTEGER! = 0", "stream_groups.synced_at TEXT",
            "synced_rows.tbl TEXT! key1", "synced_rows.k TEXT! key2", "synced_rows.r TEXT!",
            "synced_rows.grp TEXT!", "synced_rows.pass INTEGER!",
        ])
    }

    /// v2 adds one index and nothing else.
    @Test func versionTwoIsFrozen() throws {
        let db = try DatabaseQueue()
        func schema() throws -> [String] { try db.read { try String.fetchAll($0, sql: "SELECT sql FROM sqlite_master WHERE sql IS NOT NULL ORDER BY name") } }
        try LocalStore.migrator.migrate(db, upTo: "v1")
        let one = try schema()
        try LocalStore.migrator.migrate(db, upTo: "v2")
        #expect(try schema().filter { !one.contains($0) } == [
            "CREATE INDEX prescriptions_by_day ON synced_rows (json_extract(r, '$.planned_workout_id')) WHERE tbl = 'prescriptions'",
        ])
    }

    /// v3 adds what the device knows of its own writes, and nothing else.
    @Test func versionThreeIsFrozen() throws {
        let db = try DatabaseQueue()
        func schema() throws -> [String] { try db.read { try String.fetchAll($0, sql: "SELECT sql FROM sqlite_master WHERE sql IS NOT NULL ORDER BY name") } }
        try LocalStore.migrator.migrate(db, upTo: "v2")
        let two = try schema()
        try LocalStore.migrator.migrate(db, upTo: "v3")
        #expect(try schema().filter { !two.contains($0) } == [
            "CREATE TABLE behind (grp TEXT NOT NULL PRIMARY KEY, marks INTEGER NOT NULL)",
            "CREATE TABLE settled (mutation_id TEXT NOT NULL PRIMARY KEY)",
        ])
    }

    /// An index the planner passes over is only a cost. What reads by session or
    /// by day must not read every set or prescription there is.
    @Test func theIndexesAreUsed() throws {
        let store = try folder.open()
        func plan(_ sql: String) throws -> String {
            try store.db.read { db in
                try Row.fetchAll(db, sql: "EXPLAIN QUERY PLAN " + sql.replacingOccurrences(of: ":today", with: "'2026-12-08'")).map { $0["detail"] as String }.joined(separator: "\n")
            }
        }
        #expect(try plan(LocalView.liveSets.sql(and: "json_extract(s.r, '$.session_id') = 'x'")).contains("sets_by_session"))
        #expect(try plan(LocalView.sessionSetCounts.sql(and: "json_extract(s.r, '$.session_id') = 'x'")).contains("sets_by_session"))
        #expect(try plan(LocalView.planWorkouts.sql).contains("prescriptions_by_day"))
        #expect(try plan(LocalView.resolvedPrescriptions.sql(and: "json_extract(p.r, '$.planned_workout_id') = 'x'")).contains("prescriptions_by_day"))
    }

    /// The migrations run on a store that holds data, in order, and every row
    /// and cursor is still there. Also what an older build sees of a newer file.
    @Test func aLaterVersionKeepsWhatIsThereAndAnOlderBuildStillOpensIt() async throws {
        let store = try folder.open()
        try await store.take(page([change("sets", "s", #"{"later": 1.50}"#)], cursor: #"{"w":"5"}"#, done: true))
        let before = try store.everything()
        var next = LocalStore.migrator
        next.registerMigration("test: later") { try $0.execute(sql: "CREATE TABLE extra (x); CREATE INDEX extra_index ON synced_rows (json_extract(r, '$.later'))") }
        try next.migrate(store.db)
        #expect(try store.everything() == before)
        try store.close()
        let older = try folder.open()
        #expect(try older.everything() == before)
        try await older.take(page([change("sets", "t", "{}")], cursor: #"{"w":"6"}"#, done: true))
        #expect(try older.keys("sets") == ["s", "t"])
    }
}
