import Foundation
import Testing
@testable import StrengthReads

/// Every number here is made up.
@Suite("The read of both sides")
struct PostgRESTBothSidesReadsTests {
    static let window = TrendWindow(weeks: 26, since: "2026-06-15", today: "2026-12-08")

    static func server() -> StubServer {
        let s = StubServer()
        s.route("sessions", 200, #"[{"id":"s1","planned_workout_id":null,"started_at":"2026-12-01T18:00:00+00:00","ended_at":"2026-12-01T19:00:00+00:00","session_rpe":null}]"#)
        s.route("v_live_sets", 200, #"[{"session_id":"s1","exercise_id":"squat"},{"session_id":"s1","exercise_id":"squat"},{"session_id":"s1","exercise_id":"bench"}]"#)
        s.route("exercises", 200, #"[{"id":"squat","primary_muscles":["quadriceps"]},{"id":"bench","primary_muscles":null}]"#)
        s.route("v_session_best_e1rm", 200, #"[{"exercise_id":"squat","session_id":"s1","performed_at":"2026-12-01T18:10:00+00:00","best_e1rm_kg":"120.5"}]"#)
        s.route("v_live_activities", 200, #"[{"id":"a1","sport":"run","started_at":"2026-12-02T18:00:00+00:00","moving_s":2700,"distance_m":8000,"ascent_m":null,"avg_hr":null,"perceived_rpe":null,"source":"garmin","origin":"garmin_api"}]"#)
        s.route("wellness_daily", 200, #"[{"day":"2026-12-02","source":"garmin","origin":"garmin_api","resting_hr":51,"hrv_overnight_ms":"60.5","sleep_s":null}]"#)
        s.route("v_checkins_local", 200, #"[{"recorded_at":"2026-12-02T07:00:00+00:00","bucket":"morning","energy":4}]"#)
        return s
    }

    @Test("working sets are counted, and what is unknown stays unknown")
    func rows() async throws {
        let s = Self.server(), got = try #require(await makeReads(s).bothSides(Self.window))
        #expect(got.value.sets == [LiftedSets(sessionId: "s1", exerciseId: "bench", sets: 1), LiftedSets(sessionId: "s1", exerciseId: "squat", sets: 2)])
        #expect(got.value.muscles.map(\.primary) == [["quadriceps"], nil])
        #expect(got.value.bests.map(\.bestE1rmKg) == [120.5])
        let run = try #require(got.value.activities.first), night = try #require(got.value.nights.first)
        #expect(run.avgHr == nil && run.ascentM == nil && run.perceivedRpe == nil && night.sleepS == nil && night.hrvOvernightMs == 60.5)
        #expect(got.value.energy.map(\.energy) == [4])
    }

    @Test("only finished, kept sessions and working sets, and nights from four weeks earlier")
    func asked() async {
        let s = Self.server()
        _ = await makeReads(s).bothSides(Self.window)
        #expect(s.query("sessions")["discarded_at"] == ["is.null"] && s.query("sessions")["ended_at"] == ["not.is.null"])
        #expect(s.query("sessions")["started_at"] == ["gte.2026-06-14T00:00:00Z"])
        #expect(s.query("v_live_sets")["set_type"] == ["eq.working"])
        #expect(s.query("wellness_daily")["day"] == ["gte.2026-05-18"])
        #expect(s.query("v_checkins_local")["local_date"] == ["gte.2026-05-18"])
        #expect(!s.tables.contains("sets"))
    }

    @Test("offline shows the last answer, said to be old; refused with nothing saved shows nothing")
    func cached() async throws {
        let s = Self.server(), reads = makeReads(s)
        let first = try #require(await reads.bothSides(Self.window))
        s.offline = true
        let again = try #require(await reads.bothSides(Self.window))
        #expect(again.stale == .offline && again.value == first.value)
        let refused = Self.server()
        refused.route("wellness_daily", 403, "{}")
        #expect(await makeReads(refused).bothSides(Self.window) == nil)
    }
}
