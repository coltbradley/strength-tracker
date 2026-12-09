// Fetch-and-cache reads (accelerated M4): each read's last good answer, kept
// with the time it was fetched, so a basement still shows the plan "as of"
// when it was last seen. Its own file per account; downloads never touch the
// mutation log.

import Foundation
import GRDB

// `Cached` and `StaleReason` are StrengthReads' (shared with the Mac app);
// this GRDB file is the iPhone's `ReadCacheStore`.
@_exported import StrengthReads

public final class ReadCache: ReadCacheStore, @unchecked Sendable {
    let db: DatabaseQueue

    public convenience init(directory: URL, ownerId: String) throws {
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        MutationLog.excludeFromBackup(directory)
        let url = directory.appendingPathComponent("cache-\(ownerId).sqlite")
        try self.init(queue: DatabaseQueue(path: url.path))
        for suffix in ["", "-wal", "-shm"] { MutationLog.protect(URL(fileURLWithPath: url.path + suffix)) }
    }

    public static func inMemory() throws -> ReadCache { try ReadCache(queue: DatabaseQueue()) }

    init(queue: DatabaseQueue) throws {
        db = queue
        var m = DatabaseMigrator()
        m.registerMigration("v1") { db in
            try db.create(table: "cache") { t in
                t.primaryKey("key", .text)
                t.column("value", .blob).notNull()
                t.column("fetched_at", .double).notNull()
            }
        }
        try m.migrate(queue)
    }

    public func put(_ key: String, _ data: Data, at: Date = Date()) throws {
        try db.write {
            try $0.execute(sql: "INSERT OR REPLACE INTO cache (key, value, fetched_at) VALUES (?, ?, ?)",
                           arguments: [key, data, at.timeIntervalSince1970])
        }
    }

    public func get(_ key: String) throws -> (Data, Date)? {
        try db.read { db in
            guard let row = try Row.fetchOne(db, sql: "SELECT value, fetched_at FROM cache WHERE key = ?", arguments: [key])
            else { return nil }
            return (row["value"], Date(timeIntervalSince1970: row["fetched_at"]))
        }
    }

    public func clear() throws {
        try db.write { try $0.execute(sql: "DELETE FROM cache") }
    }
}
