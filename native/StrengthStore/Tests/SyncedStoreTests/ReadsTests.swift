import Foundation
import GRDB
import Testing
@testable import SyncedStore

@Suite struct ReadsTests {
    let folder = Folder()

    private func filled() async throws -> LocalStore {
        let store = try folder.open()
        let u = #""user_id": "\#(alice)""#
        try await store.take(page([
            change("sessions", "old", #"{"id": "old", \#(u), "started_at": "2026-12-01T07:00:00+00:00", "ended_at": "2026-12-01T08:00:00+00:00", "discarded_at": null}"#),
            change("sessions", "new", #"{"id": "new", \#(u), "started_at": "2026-12-02T07:00:00.5+00:00"}"#),
            change("sessions", "bin", #"{"id": "bin", \#(u), "started_at": "2026-12-03T07:00:00+00:00", "discarded_at": "2026-12-03T07:01:00+00:00"}"#),
            change("sets", "s2", #"{"id": "s2", \#(u), "session_id": "old", "set_index": 1, "load_kg": 102.50, "reps": 5, "rpe": 8.5, "performed_at": "2026-12-01T07:20:00+00:00"}"#),
            change("sets", "s1", #"{"id": "s1", \#(u), "session_id": "old", "set_index": 0, "load_kg": 100, "performed_at": "2026-12-01T07:10:00.25+00:00", "column_of_2028": true}"#),
            change("sets", "s3", #"{"id": "s3", \#(u), "session_id": "old", "set_index": 2, "performed_at": "2026-12-01T07:30:00+00:00"}"#),
            change("sets", "x1", #"{"id": "x1", \#(u), "session_id": "bin", "set_index": 0}"#),
            change("sets", "orphan", #"{"id": "orphan", \#(u), "session_id": "not here yet", "set_index": 0}"#),
            change("set_voids", "s3", #"{"set_id": "s3", \#(u)}"#),
            change("table_of_2028", "z", #"{"id": "z"}"#),
        ], cursor: #"{"w":"1"}"#, done: true))
        return store
    }

    @Test func sessionsNewestFirstWithoutTheDiscarded() async throws {
        let store = try await filled()
        #expect(try store.sessions(limit: 10).map(\.id) == ["new", "old"])
        #expect(try store.sessions(limit: 1).map(\.id) == ["new"])
        #expect(try store.sessions(limit: 10)[0].ended_at == nil)
    }

    @Test func liveSetsLeaveOutVoidsAndDiscardedSessions() async throws {
        let store = try await filled()
        let sets = try store.liveSets(session: "old")
        #expect(sets.map(\.id) == ["s1", "s2"])
        #expect(sets.map(\.load_kg) == [100, 102.5] && sets.map(\.rpe) == [nil, 8.5])
        #expect(try store.liveSets(session: "bin") == [] && store.liveSets(session: "not here yet") == [])
    }

    @Test func aRowOfAnUnknownTableIsKept() async throws {
        #expect(try await filled().row("table_of_2028", "z") == #"{"id":"z"}"#)
    }

    @Test func aNameIsNilWhenTheExerciseIsNotHere() async throws {
        let store = try await filled()
        try await store.take(page([change("exercises", "Squat", #"{"id": "Squat", "name": "Back Squat"}"#)], cursor: #"{"w":"1"}"#, done: true),
                             StreamGroup("library", ["library"]))
        #expect(try store.exerciseName("Squat") == "Back Squat" && store.exerciseName("Bench") == nil)
    }

    /// The per-session read must not walk every set ever logged.
    @Test func aSessionsSetsAreFoundByIndex() async throws {
        let store = try await filled()
        let plan = try await store.db.read { db in
            try Row.fetchAll(db, sql: """
                EXPLAIN QUERY PLAN SELECT s.r FROM synced_rows s
                 WHERE s.tbl = 'sets' AND json_extract(s.r, '$.session_id') = 'old'
                """).map { $0["detail"] as String }
        }
        #expect(plan.contains { $0.contains("sets_by_session") }, "\(plan)")
    }
}
