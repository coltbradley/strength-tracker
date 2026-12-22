// The rows of the training record, a group's freshness, one row as sent, and
// single reads that need no snapshot (ST-167). A screen reads through
// LocalReads.swift.
//
// A column the server stopped sending, or this build expects and the server
// does not have yet, reads as nil (contract section 2: never require one).

import Foundation
import GRDB

public struct StoredSession: Codable, Equatable, Sendable {
    public var id: String
    public var planned_workout_id: String?
    public var started_at: String?
    public var ended_at: String?
    public var notes: String?
}

/// A logged set (`v_live_sets`). `load_kg` is the total system load, as everywhere.
public struct StoredSet: Codable, Equatable, Sendable {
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
    public var rest_seconds_actual: Int?
    public var duration_seconds: Int?
    public var rpe: Double?
    public var performed_at: String?
    public var created_at: String?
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

    /// `LocalReads.sessions(limit:)`, on its own.
    public func sessions(limit: Int) throws -> [StoredSession] { try read { try $0.sessions(limit: limit) } }

    /// `LocalReads.liveSets(session:)`, on its own.
    public func liveSets(session: String) throws -> [StoredSet] { try read { try $0.liveSets(session: session) } }

    /// `LocalReads.exerciseName(_:)`, on its own.
    public func exerciseName(_ id: String) throws -> String? { try read { try $0.exerciseName(id) } }
}
