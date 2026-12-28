import Foundation
import Testing
@testable import StrengthReads

@Suite("PostgREST record reads")
struct PostgRESTRecordReadsTests {
    @Test("a lift is its estimates, records, sets, weeks and goal, each asked for by its id")
    func lift() async throws {
        let server = StubServer()
        server.route("v_session_best_e1rm", 200, #"[{"exercise_id":"sq","session_id":"s1","performed_at":"2026-12-01T17:00:00+00:00","best_e1rm_kg":"131.5"}]"#)
        server.route("v_strength_benchmark_points", 200, """
        [{"kind":"rep_capacity","load_kg":100,"measure":"reps","session_id":"s1","performed_at":"2026-12-01T17:00:00+00:00","best_value":5},
         {"kind":"rep_capacity","load_kg":100,"measure":"reps","session_id":"s0","performed_at":"2025-12-01T17:00:00+00:00","best_value":5}]
        """)
        server.route("v_live_sets", 200, #"[{"id":"a","session_id":"s1","exercise_id":"sq","set_type":"working","load_kg":100,"reps":5,"performed_at":"2026-12-01T17:00:00+00:00","load_entry":null,"entered_load":null,"entered_unit":null,"rpe":null,"duration_seconds":null}]"#)
        server.route("v_weekly_volume", 200, #"[{"week_start":"2026-11-30","working_sets":9}]"#)
        server.route("v_goal_progress", 200, #"[{"goal_id":"g","exercise_id":"sq","exercise_name":"Squat","target_e1rm_kg":140,"target_date":null,"recent_best_e1rm_kg":131.5,"alltime_best_e1rm_kg":131.5,"pct_of_target":93.9}]"#)
        server.route("exercises", 200, #"[{"id":"sq","name":"Squat"}]"#)

        let got = try #require(await makeReads(server).lift(id: "sq", chartedFrom: "2026-06-08", weeksFrom: "2026-09-21")).value
        #expect(got.name == "Squat" && got.best?.bestE1rmKg == 131.5 && got.recent.count == 1)
        #expect(got.points.map(\.sessionId) == ["s1"], "the older one is off the chart")
        #expect(got.records.map(\.sessionId) == ["s0"], "but holds the record it set first")
        #expect(got.sets.count == 1 && got.sets[0].rpe == nil && !got.hasOlderSets && got.weeks == ["2026-11-30": 9] && got.goal?.targetE1rmKg == 140)
        for table in ["v_session_best_e1rm", "v_strength_benchmark_points", "v_live_sets", "v_weekly_volume", "v_goal_progress"] {
            #expect(server.query(table)["exercise_id"] == ["eq.sq"], "\(table)")
        }
    }

    @Test("a part that fails is no lift, unless one was saved")
    func partial() async throws {
        let server = StubServer(), cache = InMemoryReadCache()
        server.route("v_live_sets", 500, #"{"message":"no"}"#)
        #expect(await makeReads(server, cache: cache).lift(id: "sq", chartedFrom: "2026-06-08", weeksFrom: "2026-09-21") == nil)
        server.route("v_live_sets", 200, "[]")
        _ = await makeReads(server, cache: cache).lift(id: "sq", chartedFrom: "2026-06-08", weeksFrom: "2026-09-21")
        server.offline = true
        let held = try #require(await makeReads(server, cache: cache).lift(id: "sq", chartedFrom: "2026-06-08", weeksFrom: "2026-09-21"))
        #expect(held.stale == .offline)
        #expect(await makeReads(server, cache: cache).lift(id: "bp", chartedFrom: "2026-06-08", weeksFrom: "2026-09-21") == nil, "never another lift's")
    }

    @Test("a session with its day, notes, skips and plan")
    func session() async throws {
        let server = StubServer()
        server.route("sessions", 200, #"[{"id":"s1","planned_workout_id":"d1","started_at":"2026-12-01T17:00:00+00:00","ended_at":null,"session_rpe":7.5,"notes":"Good"}]"#)
        server.route("v_live_sets", 200, #"[{"id":"a","session_id":"s1","exercise_id":"sq","set_type":"working","load_kg":100,"reps":5,"performed_at":"2026-12-01T17:00:00+00:00","load_entry":"total","entered_load":null,"entered_unit":null,"rpe":8,"duration_seconds":null}]"#)
        server.route("set_notes", 200, #"[{"set_id":"a","note":"Fast"}]"#)
        server.route("session_skips", 200, #"[{"id":"k","exercise_id":"bp","scope":"exercise","reason":null}]"#)
        server.route("v_adherence", 200, #"[{"prescription_id":"rx","exercise_id":"sq","reps_min":3,"reps_max":5,"prescribed_load_kg":100,"prescribed_load_entry":null,"prescribed_entered_load":null,"prescribed_entered_unit":null,"actual_load_entry":"total"}]"#)
        server.route("prescriptions", 200, #"[{"id":"rx","sets":3,"tracking":"reps"}]"#)
        server.route("v_plan_workouts", 200, #"[{"id":"d1","program_id":"p","day_index":0,"label":"Lower","scheduled_date":"2026-12-01","skipped_at":null,"exercise_count":4}]"#)
        server.route("exercises", 200, #"[{"id":"sq","name":"Squat"},{"id":"bp","name":"Bench"}]"#)

        let got = try #require(await makeReads(server).session(id: "s1")).value
        #expect(got.session?.notes == "Good" && got.day?.label == "Lower" && got.sets.map(\.id) == ["a"])
        #expect(got.notes.map(\.note) == ["Fast"] && got.skips.map(\.exerciseId) == ["bp"] && got.exercises.count == 2)
        #expect(got.planned.map(\.sets) == [3] && got.planned[0].tracking == "reps")
        #expect(server.query("sessions")["discarded_at"] == ["is.null"] && server.query("set_notes")["set_id"] == [#"in.("a")"#])
        #expect(server.query("exercises")["id"] == [#"in.("bp","sq")"#])
    }

    @Test("a session that is gone asks for nothing else")
    func gone() async throws {
        let server = StubServer()
        let got = try #require(await makeReads(server).session(id: "s1"))
        #expect(got.value.session == nil)
        #expect(server.tables == ["sessions"])
    }

    @Test("each session's lifts, in the order they were finished")
    func lifts() async throws {
        let server = StubServer()
        server.route("v_live_sets", 200, #"[{"session_id":"s1","exercise_id":"bp"},{"session_id":"s1","exercise_id":"sq"},{"session_id":"s1","exercise_id":"bp"},{"session_id":"s0","exercise_id":"sq"}]"#)
        let got = try #require(await makeReads(server).sessionLifts()).value
        #expect(got.lifts == ["s1": ["sq", "bp"], "s0": ["sq"]])
    }
}
