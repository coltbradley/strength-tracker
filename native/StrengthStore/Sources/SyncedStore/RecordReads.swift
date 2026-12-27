// Plain rows a history or a week needs beside the views: which ids are here,
// names, notes, skips. No view of the server's has a rule in any of these.

import Foundation
import GRDB

public struct StoredSetRef: Equatable, Sendable {
    public var id: String
    public var exercise_id: String
    public var session_id: String
    public var performed_at: String
}

public struct StoredExercise: Codable, Equatable, Sendable {
    public var id: String
    public var name: String?
    public var equipment: String?
}

/// A planned day's name, whatever became of the day or its program.
public struct StoredDay: Codable, Equatable, Sendable {
    public var id: String
    public var label: String?
    public var day_index: Int?
}

public struct StoredSkip: Codable, Equatable, Sendable {
    public var id: String
    public var session_id: String
    public var prescription_id: String?
    public var exercise_id: String
    public var scope: String
    public var reason: String?
}

extension LocalReads {
    /// Every live set (`v_live_sets`), by its ids.
    public func liveSetRefs() throws -> [StoredSetRef] {
        try Row.fetchAll(db, sql: LocalView.liveSetRefs).map {
            StoredSetRef(id: $0["id"], exercise_id: $0["exercise_id"], session_id: $0["session_id"], performed_at: $0["performed_at"])
        }
    }

    /// Which of `keys` the server has in `table`, whatever state the row is in.
    public func present(_ table: String, among keys: [String]) throws -> Set<String> {
        guard !keys.isEmpty else { return [] }
        return try String.fetchSet(db, sql: "SELECT k FROM synced_rows WHERE tbl = ? AND k IN (SELECT value FROM json_each(?))",
                                   arguments: [table, Self.list(keys)])
    }

    /// The note on each of these sets that has one.
    public func setNotes(_ sets: [String]) throws -> [String: String] {
        let rows = try Row.fetchAll(db, sql: """
            SELECT k, json_extract(r, '$.note') note FROM synced_rows
             WHERE tbl = 'set_notes' AND k IN (SELECT value FROM json_each(?)) AND note IS NOT NULL
            """, arguments: [Self.list(sets)])
        return Dictionary(uniqueKeysWithValues: rows.map { ($0["k"], $0["note"]) })
    }

    /// What was skipped in a session, in the order it was written.
    public func skips(session: String) throws -> [StoredSkip] {
        try decode("""
            SELECT r FROM synced_rows WHERE tbl = 'session_skips' AND json_extract(r, '$.session_id') = :session
             ORDER BY json_extract(r, '$.created_at'), k
            """, ["session": session])
    }

    public func exercises(_ ids: [String]) throws -> [StoredExercise] { try rows("exercises", ids) }

    public func days(_ ids: [String]) throws -> [StoredDay] { try rows("planned_workouts", ids) }

    /// Which of these planned days are done: a session of theirs has ended and
    /// was not discarded.
    public func doneDays(among days: [String]) throws -> Set<String> {
        try String.fetchSet(db, sql: """
            SELECT json_extract(r, '$.planned_workout_id') FROM synced_rows
             WHERE tbl = 'sessions' AND json_extract(r, '$.ended_at') IS NOT NULL AND json_extract(r, '$.discarded_at') IS NULL
               AND json_extract(r, '$.planned_workout_id') IN (SELECT value FROM json_each(?))
            """, arguments: [Self.list(days)])
    }

    /// The lifter's confirmed programs, by id.
    public func programNames() throws -> [String: String] {
        let rows = try Row.fetchAll(db, sql: """
            SELECT k, json_extract(r, '$.name') name FROM synced_rows
             WHERE tbl = 'programs' AND json_extract(r, '$.confirmed_at') IS NOT NULL
               AND json_extract(r, '$.discarded_at') IS NULL AND name IS NOT NULL
            """)
        return Dictionary(uniqueKeysWithValues: rows.map { ($0["k"], $0["name"]) })
    }

    private func rows<T: Decodable>(_ table: String, _ ids: [String]) throws -> [T] {
        guard !ids.isEmpty else { return [] }
        return try decode("SELECT r FROM synced_rows WHERE tbl = :table AND k IN (SELECT value FROM json_each(:ids))",
                          ["table": table, "ids": Self.list(ids)])
    }
}
