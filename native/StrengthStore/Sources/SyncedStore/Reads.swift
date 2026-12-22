// The first local reads: enough to prove the store (ST-167, first stage). The
// screens' full set of local views comes with the overlay.
//
// A column the server stopped sending, or this build expects and the server
// does not have yet, reads as nil (contract section 2: never require one).

import Foundation
import GRDB

public struct StoredSession: Decodable, Equatable, Sendable {
    public var id: String
    public var planned_workout_id: String?
    public var started_at: String?
    public var ended_at: String?
    public var notes: String?
}

/// A logged set. `load_kg` is the total system load, as everywhere.
public struct StoredSet: Decodable, Equatable, Sendable {
    public var id: String
    public var session_id: String?
    public var exercise_id: String?
    public var prescription_id: String?
    public var set_index: Int?
    public var set_type: String?
    public var load_kg: Double?
    public var load_entry: String?
    public var entered_load: Double?
    public var entered_unit: String?
    public var reps: Int?
    public var duration_seconds: Int?
    public var rpe: Double?
    public var performed_at: String?
}

extension LocalStore {
    /// What the group's rows can claim; nil before its first request.
    public func state(of group: StreamGroup) throws -> GroupState? {
        try db.read { db in
            try Row.fetchOne(db, sql: "SELECT synced_at, rereading FROM stream_groups WHERE name = ?", arguments: [group.name])
                .map { GroupState(syncedAt: $0["synced_at"], rereading: $0["rereading"]) }
        }
    }

    /// One row as the server sent it, under the server's own table name and key.
    public func row(_ table: String, _ key: String) throws -> String? {
        try db.read { db in
            try String.fetchOne(db, sql: "SELECT r FROM synced_rows WHERE tbl = ? AND k = ?", arguments: [table, key])
        }
    }

    /// Sessions that were not discarded, newest first.
    public func sessions(limit: Int) throws -> [StoredSession] {
        try decode("""
            SELECT r FROM synced_rows
             WHERE tbl = 'sessions' AND json_extract(r, '$.discarded_at') IS NULL
             ORDER BY json_extract(r, '$.started_at') DESC, k DESC LIMIT ?
            """, [limit])
    }

    /// A session's sets as `v_live_sets` answers them: not voided, and none of
    /// a discarded session. In the order they were performed.
    public func liveSets(session: String) throws -> [StoredSet] {
        try decode("""
            SELECT s.r FROM synced_rows s
              JOIN synced_rows ss ON ss.tbl = 'sessions' AND ss.k = json_extract(s.r, '$.session_id')
             WHERE s.tbl = 'sets' AND json_extract(s.r, '$.session_id') = ?
               AND json_extract(ss.r, '$.discarded_at') IS NULL
               AND NOT EXISTS (SELECT 1 FROM synced_rows v
                                WHERE v.tbl = 'set_voids' AND v.k = s.k
                                  AND json_extract(v.r, '$.user_id') = json_extract(s.r, '$.user_id'))
             ORDER BY json_extract(s.r, '$.performed_at'), json_extract(s.r, '$.set_index'), s.k
            """, [session])
    }

    /// The exercise's name, or nil when this account cannot see it.
    public func exerciseName(_ id: String) throws -> String? {
        try db.read { db in
            try String.fetchOne(db, sql: "SELECT json_extract(r, '$.name') FROM synced_rows WHERE tbl = 'exercises' AND k = ?",
                                arguments: [id])
        }
    }

    private func decode<T: Decodable>(_ sql: String, _ arguments: StatementArguments) throws -> [T] {
        let rows = try db.read { try String.fetchAll($0, sql: sql, arguments: arguments) }
        let decoder = JSONDecoder()
        return try rows.map { try decoder.decode(T.self, from: Data($0.utf8)) }
    }
}
