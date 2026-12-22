import Foundation
import Testing
@testable import StrengthReads

@Suite("PostgREST training trends reads")
struct PostgRESTTrainingTrendsReadsTests {
    let window = TrendWindow(weeks: 26, since: "2026-06-15", today: "2026-12-08")
    static let loadWeek = #"{"week_start":"2026-11-30","in_progress":false,"sessions":4,"rated_sessions":3,"estimated_sessions":0,"withheld_sessions":0,"load_au":"900","load_au_est":null,"coverage_met":true,"usual_weeks":2,"usual_min_au":null,"usual_median_au":null,"usual_max_au":null}"#

    @Test("the lead reads the confirmed live season, then the current phases of that season only")
    func lead() async throws {
        let server = StubServer()
        server.route("training_plans", 200, #"[{"id":"p1","lead":"strength"}]"#)
        server.route("v_phase_state", 200, #"[{"phase_id":"ph1"},{"phase_id":"ph1"}]"#)
        server.route("plan_phases", 200, #"[{"id":"ph1","name":"Base","block_lead":null}]"#)
        let got = try #require(await makeReads(server).trendsLead())
        #expect(got.value == LeadSnapshot(seasonLead: "strength", hasSeason: true, current: [PhaseLead(id: "ph1", name: "Base", blockLead: nil)]))
        #expect(server.query("training_plans")["confirmed_at"] == ["not.is.null"])
        #expect(server.query("training_plans")["superseded_at"] == ["is.null"])
        #expect(server.query("v_phase_state")["plan_id"] == ["eq.p1"])
        #expect(server.query("plan_phases")["id"] == [#"in.("ph1")"#])
    }

    @Test("no confirmed season is an answer, from one request")
    func noSeason() async throws {
        let server = StubServer()
        let got = try #require(await makeReads(server).trendsLead())
        #expect(!got.value.hasSeason && server.tables == ["training_plans"])
    }

    @Test("load reads weeks, sides and days from the window's start; null stays unknown, a string number is a number")
    func load() async throws {
        let server = StubServer()
        server.route("v_weekly_load_vs_usual", 200, "[\(Self.loadWeek)]")
        server.route("v_weekly_session_load", 200, #"[{"week_start":"2026-11-30","modality":"running","load_au":null}]"#)
        server.route("v_load_trend", 200, #"[{"local_date":"2026-12-01","au42_per_day":101.5,"au7_per_day":"88","sessions_7d":4,"withheld_sessions_7d":0,"coverage_42d_met":true,"coverage_7d_met":false}]"#)
        let got = try #require(await makeReads(server).loadTrend(window))
        #expect(got.stale == nil && got.value.window == window)
        #expect(got.value.weeks.first?.loadAu == 900 && got.value.weeks.first?.loadAuEst == nil)
        #expect(got.value.sides.first?.loadAu == nil)
        #expect(got.value.days.first?.au7PerDay == 88)
        #expect(server.query("v_weekly_load_vs_usual")["week_start"] == ["gte.2026-06-15"])
        #expect(server.query("v_weekly_session_load")["week_start"] == ["gte.2026-06-15"])
        #expect(server.query("v_load_trend")["local_date"] == ["gte.2026-06-15"])
    }

    @Test("a saved answer comes back offline with the window it covers, on a later day too")
    func offline() async throws {
        let server = StubServer()
        server.route("v_weekly_load_vs_usual", 200, "[\(Self.loadWeek)]")
        let reads = makeReads(server)
        _ = await reads.loadTrend(window)
        server.offline = true
        let got = try #require(await reads.loadTrend(TrendWindow(weeks: 26, since: "2026-06-22", today: "2026-12-15")))
        #expect(got.stale == .offline)
        #expect(got.value.window == window && got.value.weeks.first?.loadAu == 900)
        #expect(await reads.loadTrend(TrendWindow(weeks: 52, since: "2025-12-15", today: "2026-12-08")) == nil)
    }

    @Test("one refused part serves the whole saved card, and other cards are not touched")
    func refused() async throws {
        let server = StubServer()
        let reads = makeReads(server)
        _ = await reads.loadTrend(window)
        server.route("v_load_trend", 500, #"{"message":"boom","code":"XX000"}"#)
        #expect(await reads.loadTrend(window)?.stale == .refused("boom"))
        #expect(try #require(await reads.strengthPanel(window)).stale == nil)
    }

    @Test("the strength card reads no running view")
    func strength() async throws {
        let server = StubServer()
        server.route("v_primary_lifts", 200, #"[{"exercise_id":"a","exercise_name":"A","slot":1,"pinned":false,"chart":"fixed_load","fixed_kind":"unilateral","fixed_load_kg":48},{"exercise_id":"b","exercise_name":"B","slot":null,"pinned":true,"chart":"e1rm","fixed_kind":null,"fixed_load_kg":null}]"#)
        server.route("v_strength_benchmark_points", 200, #"[{"exercise_id":"a","kind":"unilateral","load_kg":48.0,"measure":"reps","session_id":"s1","local_date":"2026-12-01","best_value":12}]"#)
        server.route("exercises", 200, #"[{"id":"a","name":"A"}]"#)
        let got = try #require(await makeReads(server).strengthPanel(window))
        #expect(got.value.fixed.first?.loadKg == 48 && got.value.names.map(\.name) == ["A"])
        #expect(server.query("v_primary_lift_trend")["week_start"] == ["gte.2026-06-15"])
        let points = server.requests.filter { $0.url!.lastPathComponent == "v_strength_benchmark_points" }.map { $0.url!.absoluteString.removingPercentEncoding! }
        #expect(points.contains { $0.contains("kind=in.(hold_time,unilateral,hop_test)") && $0.contains("local_date=gte.2026-09-16") })
        #expect(points.contains { $0.contains(#"exercise_id=in.("a")"#) && $0.contains("local_date=gte.2026-06-15") })
        #expect(Set(server.tables) == ["v_primary_lifts", "v_primary_lift_trend", "v_strength_benchmark_points", "exercises"])
    }

    @Test("legs reads its week rows; an unknown descent stays unknown")
    func legs() async throws {
        let server = StubServer()
        server.route("v_legs_weekly", 200, #"[{"week_start":"2026-11-30","in_progress":false,"runs":1,"event_runs":0,"run_moving_min":60,"run_km":10.5,"runs_without_distance":0,"long_run_elapsed_min":61.2,"long_run_elapsed_min_cap":70,"ascent_m":35,"runs_without_ascent":0,"ascent_usual_min":null,"ascent_usual_max":null,"ascent_usual_weeks":0,"descent_m":null,"runs_without_descent":1,"descent_usual_min":null,"descent_usual_max":null,"descent_usual_weeks":0,"quadriceps_sets":0,"glutes_sets":0,"hamstrings_sets":0,"calves_sets":0,"adductors_sets":0,"min_dose_sets":4}]"#)
        let got = try #require(await makeReads(server).legsTrend(window))
        #expect(got.value.weeks.first?.descentM == nil && got.value.weeks.first?.runsWithoutDescent == 1)
        #expect(server.query("v_legs_weekly")["week_start"] == ["gte.2026-06-15"])
    }

    @Test("running intensity reads runs, efforts with a pace, and live anchors")
    func intensity() async throws {
        let server = StubServer()
        server.route("v_run_domain_time", 200, #"[{"activity_id":"a","started_at":"2026-12-05T07:00:00+00:00","sport":"run","moderate_s":0,"heavy_s":0,"severe_s":0,"not_evaluable_s":null,"lower_basis":null,"upper_basis":null}]"#)
        server.route("v_run_best_efforts", 200, #"[{"activity_id":"a","started_at":"2026-12-05T07:00:00+00:00","sport":"run","duration_s":600,"best_speed_mps":3.912}]"#)
        server.route("v_zone_sets", 200, #"[{"anchor":"lthr","method":"tt_30min","confidence":"high","value":168.000,"power_source":null,"in_use":true,"measured_on":"2026-11-01","stale":false,"stale_reason":null}]"#)
        let got = try #require(await makeReads(server).runIntensity(window))
        #expect(got.value.runs.first?.notEvaluableS == nil)
        #expect(got.value.efforts.first?.bestSpeedMps == 3.912 && got.value.anchors.first?.value == 168)
        #expect(server.query("v_run_best_efforts")["best_speed_mps"] == ["not.is.null"])
    }

    @Test("feel reads energy and the watch's signals")
    func feel() async throws {
        let server = StubServer()
        server.route("v_wellbeing_signals", 200, #"[{"item":"energy_morning","recent_mean":3.60,"recent_n":5,"baseline_n":9,"lower":null}]"#)
        let got = try #require(await makeReads(server).feelSignals(window))
        #expect(got.value.energy.first?.recentMean == 3.6 && got.value.energy.first?.lower == nil)
        #expect(got.value.signals.isEmpty)
    }
}
