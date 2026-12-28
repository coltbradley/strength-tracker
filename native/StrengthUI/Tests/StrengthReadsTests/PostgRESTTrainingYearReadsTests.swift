import Foundation
import Testing
@testable import StrengthReads

@Suite("PostgREST reads for the year")
struct PostgRESTTrainingYearReadsTests {
    static func filled() -> StubServer {
        let server = StubServer()
        server.route("sessions", 200, #"[{"id":"s1","planned_workout_id":"pw","started_at":"2025-03-03T17:00:00+00:00","ended_at":"2025-03-03T18:00:00+00:00","session_rpe":null},{"id":"empty","planned_workout_id":null,"started_at":"2025-03-04T17:00:00+00:00","ended_at":null,"session_rpe":null}]"#)
        server.route("v_live_activities", 200, #"[{"id":"a1","sport":"run","sport_raw":null,"name":null,"started_at":"2025-02-02T07:00:00+00:00","elapsed_s":3600,"moving_s":3500,"distance_m":"9000.5","ascent_m":null,"descent_m":null,"avg_hr":null,"max_hr":null,"avg_power_w":null,"power_source":null,"perceived_rpe":null,"rpe_recorded_at":null,"source":"garmin","origin":null,"source_device":null}]"#)
        server.route("v_session_set_counts", 200, #"[{"session_id":"s1","total_sets":9,"working_sets":6}]"#)
        server.route("v_plan_workouts", 200, #"[{"id":"pw","program_id":"p1","day_index":0,"label":"Lower","scheduled_date":"2025-03-03","skipped_at":null,"exercise_count":4}]"#)
        server.route("v_strength_benchmark_points", 200, #"[{"session_id":"s1","exercise_id":"sq","load_kg":"100.00","best_value":5,"total_value":15},{"session_id":"s1","exercise_id":"sq","load_kg":"110.00","best_value":3,"total_value":3},{"session_id":"s1","exercise_id":"pull","load_kg":0,"best_value":12,"total_value":24}]"#)
        server.route("v_session_best_e1rm", 200, #"[{"exercise_id":"sq","session_id":"s1","performed_at":"2025-03-03T17:20:00+00:00","best_e1rm_kg":"121.0"}]"#)
        server.route("v_primary_lifts", 200, #"[{"exercise_id":"sq"}]"#)
        server.route("exercises", 200, #"[{"id":"sq","name":"Squat"}]"#)
        return server
    }

    /// Reads whose clock stands at `at`.
    static func reads(_ server: StubServer, _ cache: ReadCacheStore, at: String) -> PostgRESTAnalysisReads {
        let now = ISO8601DateFormatter().date(from: at)!
        return PostgRESTAnalysisReads(config: PostgRESTConfig(url: URL(string: "https://example.invalid")!, anonKey: "anon-placeholder"),
                                      accessToken: { "user-token" }, cache: cache, send: server.send, now: { now })
    }

    @Test("one year's rows, with a day either side, and sets only for its own workouts") func year() async throws {
        let server = Self.filled(), got = try #require(await makeReads(server).trainingYear(2025, finished: true, again: false)).value
        #expect(got.sessions == [YearSession(id: "s1", label: "Lower", startedAt: "2025-03-03T17:00:00+00:00", endedAt: "2025-03-03T18:00:00+00:00", workingSets: 6, tonnageKg: 1_830)],
                "a workout with no set is not one")
        #expect(got.lifts == [YearLift(sessionId: "s1", exerciseId: "sq", e1rmKg: 121, topKg: 110, topReps: 3)])
        #expect(got.activities.map(\.distanceM) == [9_000.5] && got.exercises.map(\.name) == ["Squat"] && got.mainLifts == ["sq"])
        #expect(got.earliest == "2025-02-02T07:00:00+00:00")
        #expect(server.query("v_strength_benchmark_points")["session_id"] == [#"in.("s1","empty")"#])
        let ranged = server.requests.compactMap { URLComponents(url: $0.url!, resolvingAgainstBaseURL: false)?.queryItems?.filter { $0.name == "started_at" }.compactMap(\.value) }.filter { !$0.isEmpty }
        // Two lists, two pages each.
        #expect(ranged.count == 4 && ranged.allSatisfy { $0 == ["gte.2024-12-31T00:00:00Z", "lt.2026-01-02T00:00:00Z"] })
        #expect(!server.tables.contains("sets") && !server.tables.contains("v_live_sets"))
    }

    @Test("a finished year answers from its copy for a day, not longer, and not when asked again") func finished() async throws {
        let server = Self.filled(), cache = InMemoryReadCache()
        _ = await Self.reads(server, cache, at: "2026-12-08T10:00:00Z").trainingYear(2025, finished: true, again: false)
        let asked = server.requests.count
        let soon = Self.reads(server, cache, at: "2026-12-08T20:00:00Z")
        let copy = try #require(await soon.trainingYear(2025, finished: true, again: false))
        #expect(server.requests.count == asked && copy.stale == nil && copy.value.sessions.count == 1)
        _ = await soon.trainingYear(2025, finished: true, again: true)
        #expect(server.requests.count > asked)
        let then = server.requests.count
        _ = await Self.reads(server, cache, at: "2026-12-10T10:00:00Z").trainingYear(2025, finished: true, again: false)
        #expect(server.requests.count > then)
    }

    @Test("a copy from before the year was over does not stand for all of it; the current year always asks") func unfinished() async throws {
        let server = Self.filled(), cache = InMemoryReadCache()
        _ = await Self.reads(server, cache, at: "2025-12-31T20:00:00Z").trainingYear(2025, finished: false, again: false)
        var asked = server.requests.count
        _ = await Self.reads(server, cache, at: "2026-01-01T09:00:00Z").trainingYear(2025, finished: true, again: false)
        #expect(server.requests.count > asked)
        asked = server.requests.count
        _ = await Self.reads(server, cache, at: "2026-01-01T09:01:00Z").trainingYear(2025, finished: false, again: false)
        #expect(server.requests.count > asked)
    }

    @Test("offline is the saved copy, said to be old; a part refused is no half year") func failures() async throws {
        let server = Self.filled(), cache = InMemoryReadCache(), reads = makeReads(server, cache: cache)
        #expect(await SavedCopy.of { await reads.trainingYear(2025, finished: true, again: false) } == nil)
        _ = await reads.trainingYear(2025, finished: true, again: false)
        #expect(await SavedCopy.of { await reads.trainingYear(2025, finished: true, again: false) }?.value.sessions.count == 1)
        server.route("v_strength_benchmark_points", 500, #"{"message":"boom"}"#)
        #expect(await reads.trainingYear(2025, finished: true, again: true)?.stale == .refused("boom"))
        #expect(await reads.trainingYear(2024, finished: true, again: true) == nil)
        server.offline = true
        #expect(await reads.trainingYear(2025, finished: true, again: true)?.stale == .offline)
    }
}
