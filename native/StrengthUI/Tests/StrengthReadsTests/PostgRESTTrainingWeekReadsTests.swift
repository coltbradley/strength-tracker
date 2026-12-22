import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import StrengthReads

/// An unsigned token whose `sub` is `user-1`.
let subToken = "e30.eyJzdWIiOiJ1c2VyLTEifQ.x"

/// `training_picture_today` as Postgres answers it, cut to the keys read here
/// and a few that are not (the today line, `evidence`, `today_version`).
func pictureJSON(season: String = "null", loadLine: String? = nil) -> String {
    let load = loadLine ?? #"{"line":"load","missing":"No sessions yet","evidence":[],"sessions":0,"week_start":"2026-12-07","rated_sessions":0,"withheld_sessions":0,"estimated_sessions":0}"#
    return #"""
    {"today_version":1,"as_of":"2026-12-08","tz":"America/Denver","unknown":["planned_runs","deliveries"],"season":\#(season),
     "verdict":{"row":9,"key":"on_plan","also":0,"rows":[],"rule":null,"side":null,"params":{},"evidence":null,"sentence":"On plan. Nothing flagged.","points_at":null},
     "lines":[{"line":"today","run":null,"lift":[],"run_state":"unknown","delivery":null,"missing":"Nothing planned"},\#(load),
      {"line":"legs","runs":0,"missing":"no runs this week","week_start":"2026-12-07","attribution":[],"baseline_runs":0,"next_allowed_min":10,"baseline_max_min":null},
      {"line":"strength","missing":"no primary lift yet"},
      {"line":"feel","bucket":"midday","energy":null,"missing":"not enough check-ins","episodes":[]}]}
    """#
}

@Suite("PostgREST Today and Week reads")
struct PostgRESTTrainingWeekReadsTests {
    func reads(_ server: StubServer, cache: ReadCacheStore = InMemoryReadCache()) -> PostgRESTAnalysisReads {
        makeReads(server, cache: cache, token: { subToken })
    }

    func planned(_ server: StubServer) {
        server.route("programs", 200, #"[{"id":"p1"}]"#)
        server.route("v_plan_workouts", 200, #"[{"id":"d1","program_id":"p1","day_index":0,"label":"Lower","scheduled_date":"2026-12-08","skipped_at":null,"exercise_count":3},{"id":"d2","program_id":"p1","day_index":1,"label":"Upper","scheduled_date":"2026-12-10","skipped_at":null,"exercise_count":3}]"#)
    }

    @Test("an expired token that could not be refreshed keeps the saved Today, with the reason the other reads give",
          arguments: [(TokenUnavailable.noAnswer, StaleReason.offline), (.refused("HTTP 503"), .refused("HTTP 503"))])
    func tokenUnavailable(why: TokenUnavailable, reason: StaleReason) async throws {
        let server = StubServer(), cache = InMemoryReadCache()
        server.route("training_picture_today", 200, pictureJSON())
        #expect(await reads(server, cache: cache).today() != nil)
        let later = makeReads(server, cache: cache, token: { throw why })
        let got = try #require(await later.today())
        #expect(got.stale == reason)
    }

    @Test("Today asks the server for the signed-in user's picture, once, and takes the week from its answer")
    func today() async throws {
        let server = StubServer()
        server.route("training_picture_today", 200, pictureJSON())
        planned(server)
        server.route("prescriptions", 200, #"[{"planned_workout_id":"d1","exercise_id":"Squat","position":0}]"#)
        server.route("exercises", 200, #"[{"id":"Squat","name":"Barbell Squat"}]"#)
        server.route("v_weekly_continuity", 200, #"[{"lifts":1,"runs":0,"walks_hikes":0,"min_lifts":3,"min_runs":null,"disruption_kinds":null}]"#)
        let got = try #require(await reads(server).today())
        #expect(got.stale == nil)
        #expect(got.value.picture.asOf == "2026-12-08" && got.value.picture.tz == "America/Denver")
        #expect(got.value.weekStart == "2026-12-07")
        #expect(got.value.counts?.minLifts == 3 && got.value.counts?.minRuns == nil)
        #expect(got.value.totals == nil)
        #expect(server.tables.filter { $0 == "training_picture_today" }.count == 1)
        #expect(server.query("training_picture_today") == ["p_user": ["user-1"]])
        #expect(server.query("v_weekly_continuity")["week_start"] == ["eq.2026-12-07"])
        #expect(server.query("v_endurance_session_load")["local_date"] == ["gte.2026-12-07", "lte.2026-12-13"])
        // Only today's day is opened, not the week's.
        #expect(server.query("prescriptions")["planned_workout_id"] == [#"in.("d1")"#])
        // The expensive weekly totals belong to Week.
        #expect(!server.tables.contains("v_weekly_summary") && !server.tables.contains("v_legs_weekly"))
        #expect(!server.tables.contains("training_plans"))
    }

    @Test("the window covers the local week in every zone, and the plan is confirmed programs only")
    func window() async throws {
        let server = StubServer()
        server.route("training_picture_today", 200, pictureJSON())
        planned(server)
        _ = await reads(server).today()
        #expect(server.query("v_live_activities")["started_at"] == ["gte.2026-12-06T00:00:00Z", "lt.2026-12-15T00:00:00Z"])
        #expect(server.query("programs")["confirmed_at"] == ["not.is.null"])
        #expect(server.query("programs")["discarded_at"] == ["is.null"])
        #expect(server.query("v_plan_workouts")["program_id"] == [#"in.("p1")"#])
        #expect(server.query("v_plan_workouts")["scheduled_date"] == ["gte.2026-12-07", "lte.2026-12-13"])
        // A planned day done on another date still finds its session.
        #expect(server.query("sessions")["planned_workout_id"] == [#"in.("d1","d2")"#])
        #expect(server.query("sessions")["discarded_at"] == ["is.null"])
    }

    @Test("Week counts back from the server's week, across a year's end, and reads its totals", arguments: [
        (0, "2026-12-07"), (-1, "2026-11-30"), (4, "2027-01-04"),
    ])
    func week(offset: Int, monday: String) async throws {
        let server = StubServer()
        server.route("training_picture_today", 200, pictureJSON())
        planned(server)
        server.route("v_weekly_summary", 200, #"[{"planned_days":4,"planned_days_done":1}]"#)
        server.route("v_weekly_load_vs_usual", 200, #"[{"week_start":"2026-12-07","load_au":null,"load_au_est":210,"sessions":2,"rated_sessions":0,"estimated_sessions":1,"withheld_sessions":1,"coverage_met":false,"usual_min_au":1000,"usual_max_au":1450,"usual_weeks":6}]"#)
        let got = try #require(await reads(server).week(offset: offset))
        #expect(got.value.weekStart == monday)
        for view in ["v_weekly_summary", "v_weekly_load_vs_usual", "v_legs_weekly", "v_weekly_continuity"] {
            #expect(server.query(view)["week_start"] == ["eq.\(monday)"], "\(view)")
        }
        #expect(got.value.totals?.plan == WeekPlan(plannedDays: 4, plannedDaysDone: 1))
        #expect(got.value.totals?.legs == nil)
        let load = try #require(got.value.totals?.load?.line)
        #expect(load.loadAu == nil && load.loadAuEst == 210)
        // The server sent a range, but the week's coverage does not allow it.
        #expect(load.usual == nil && load.usualMissing == "vs usual: not enough rated sessions")
        #expect(!server.tables.contains("prescriptions"))
    }

    @Test("a season is confirmed only when its plan row says so")
    func season() async throws {
        let season = #"{"plan_id":"tp","lead":"endurance","phases":[{"phase":"Base","track":"running","week":2,"of_weeks":null,"kind":null}],"goal":null}"#
        for (body, confirmed) in [(#"[{"confirmed_at":null}]"#, false), (#"[{"confirmed_at":"2026-10-04T12:00:00+00:00"}]"#, true)] {
            let server = StubServer()
            server.route("training_picture_today", 200, pictureJSON(season: season))
            server.route("training_plans", 200, body)
            let got = try #require(await reads(server).today())
            #expect(got.value.seasonConfirmed == confirmed)
            #expect(got.value.picture.season?.lead == "endurance")
            #expect(server.query("training_plans")["id"] == ["eq.tp"])
        }
    }

    @Test("one refused part serves the whole saved day; offline says offline; both survive the cache")
    func stale() async throws {
        let server = StubServer()
        let r = reads(server)
        server.route("training_picture_today", 200, pictureJSON())
        planned(server)
        let fresh = try #require(await r.today())
        server.route("v_live_activities", 500, #"{"message":"boom","code":"XX000"}"#)
        let refused = try #require(await r.today())
        #expect(refused.stale == .refused("boom"))
        #expect(refused.value == fresh.value)
        server.offline = true
        #expect(await r.today()?.stale == .offline)
    }

    @Test("a picture with a line missing is refused, never shown with a blank")
    func lineMissing() async throws {
        let server = StubServer()
        server.route("training_picture_today", 200, pictureJSON(loadLine: #"{"line":"other"}"#))
        #expect(await reads(server).today() == nil)
    }

    @Test("a token with no user in it asks for nothing")
    func noUser() async throws {
        let server = StubServer()
        #expect(await makeReads(server).today() == nil)
        #expect(server.tables.isEmpty)
        #expect(PostgRESTAnalysisReads.subject(ofToken: subToken) == "user-1")
        #expect(PostgRESTAnalysisReads.subject(ofToken: "a.b") == nil)
    }
}
