import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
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
        server.route("v_weekly_session_load", 200, #"[{"week_start":"2026-11-30","modality":"running","load_au":null,"load_au_est":"90"}]"#)
        server.route("v_load_trend", 200, #"[{"local_date":"2026-12-01","au42_per_day":101.5,"au7_per_day":"88","sessions_7d":4,"withheld_sessions_7d":0,"coverage_42d_met":true,"coverage_7d_met":false}]"#)
        let got = try #require(await makeReads(server).loadTrend(window))
        #expect(got.stale == nil && got.value.window == window)
        #expect(got.value.weeks.first?.loadAu == 900 && got.value.weeks.first?.loadAuEst == nil)
        #expect(got.value.sides.first?.loadAu == nil && got.value.sides.first?.loadAuEst == 90)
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
        server.route("v_primary_lift_trend", 200, #"[{"exercise_id":"b","week_start":"2026-12-07","best_e1rm_kg":101.0,"e1rm_sets":3,"sessions":2,"rep_prs":0,"median_e1rm_kg":101.0,"median_points":1,"band_low_kg":null,"band_high_kg":null,"compare_week_start":null,"status":"not_enough_data"}]"#)
        server.route("v_session_best_e1rm", 200, #"[{"exercise_id":"b","session_id":"s9","performed_at":"2026-12-08T17:00:00+00:00","best_e1rm_kg":99.5}]"#)
        let got = try #require(await makeReads(server).strengthPanel(window))
        // Only the newest week's sessions, a day early for every time zone.
        #expect(got.value.newest?.map(\.bestE1rmKg) == [99.5] && server.query("v_session_best_e1rm")["performed_at"] == ["gte.2026-12-06T00:00:00Z"])
        #expect(got.value.fixed.first?.loadKg == 48 && got.value.names.map(\.name) == ["A"])
        #expect(server.query("v_primary_lift_trend")["week_start"] == ["gte.2026-06-15"])
        let points = server.requests.filter { $0.url!.lastPathComponent == "v_strength_benchmark_points" }.map { $0.url!.absoluteString.removingPercentEncoding! }
        #expect(points.contains { $0.contains("kind=in.(hold_time,unilateral,hop_test)") && $0.contains("local_date=gte.2026-09-16") })
        #expect(points.contains { $0.contains(#"exercise_id=in.("a")"#) && $0.contains("local_date=gte.2026-06-15") })
        #expect(Set(server.tables) == ["v_primary_lifts", "v_primary_lift_trend", "v_strength_benchmark_points", "exercises", "v_session_best_e1rm"])
    }

    /// Answers a row for each id asked for, and `lifts` benchmark exercises.
    final class LiftsServer: @unchecked Sendable {
        let lifts: Int
        var failFrom: Int?
        private let lock = NSLock()
        private(set) var asked: [String: [[String]]] = [:]
        init(_ lifts: Int) { self.lifts = lifts }

        static func id(_ n: Int) -> String { String(format: "Lift_%03d", n) }
        static func point(_ id: String) -> String {
            #"{"exercise_id":"\#(id)","kind":"unilateral","load_kg":48,"measure":"reps","session_id":"s","local_date":"2026-12-01","best_value":12}"#
        }

        func answer(_ req: URLRequest) throws -> (Data, Int) {
            lock.lock(); defer { lock.unlock() }
            let table = req.url!.lastPathComponent
            let items = URLComponents(url: req.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
            let filter = items.first { ["id", "exercise_id"].contains($0.name) }?.value
            let ids = filter?.split(whereSeparator: { "(),\"".contains($0) }).map(String.init).filter { $0 != "in." }
            let first = (items.first { $0.name == "offset" }?.value ?? "0") == "0"
            if let ids, first { asked[table, default: []].append(ids) }
            if let ids, let failFrom, ids.contains(Self.id(failFrom)) { return (Data(#"{"message":"boom"}"#.utf8), 500) }
            let all = (0..<lifts).map(Self.id)
            guard first else { return (Data("[]".utf8), 200) }
            let rows: [String] = switch table {
            case "v_primary_lifts": all.map { #"{"exercise_id":"\#($0)","exercise_name":"\#($0)","slot":null,"pinned":true,"chart":"fixed_load","fixed_kind":"unilateral","fixed_load_kg":48}"# }
            case "v_strength_benchmark_points": (ids ?? all).map(Self.point)
            case "exercises": ids!.map { #"{"id":"\#($0)","name":"\#($0)"}"# }
            default: []
            }
            return (Data("[\(rows.joined(separator: ","))]".utf8), 200)
        }

        func reads() -> PostgRESTAnalysisReads {
            PostgRESTAnalysisReads(config: PostgRESTConfig(url: URL(string: "https://example.invalid")!, anonKey: "anon-placeholder"),
                                   accessToken: { "t" }, cache: InMemoryReadCache(), send: { try self.answer($0) })
        }
    }

    @Test("lifts are asked for 50 at a time, and every one is answered", arguments: [
        (0, []), (1, [1]), (50, [50]), (51, [50, 1]), (120, [50, 50, 20]),
    ] as [(Int, [Int])])
    func batches(lifts: Int, sizes: [Int]) async throws {
        let server = LiftsServer(lifts)
        let got = try #require(await server.reads().strengthPanel(window))
        let all = (0..<lifts).map(LiftsServer.id)
        #expect(got.stale == nil)
        #expect(got.value.fixed.map(\.exerciseId) == all && got.value.names.map(\.id) == all)
        for table in ["v_strength_benchmark_points", "exercises"] {
            let asked = (server.asked[table] ?? []).sorted { $0[0] < $1[0] }
            #expect(asked.map(\.count) == sizes && asked.flatMap { $0 } == all, "\(table)")
        }
    }

    @Test("one batch refused is the whole card refused, never part of it")
    func aBatchFails() async throws {
        let server = LiftsServer(120)
        server.failFrom = 60
        #expect(await server.reads().strengthPanel(window) == nil)
    }

    @Test("legs reads its week rows; an unknown descent stays unknown")
    func legs() async throws {
        let server = StubServer()
        server.route("v_legs_weekly", 200, #"[{"week_start":"2026-11-30","in_progress":false,"runs":1,"event_runs":0,"run_moving_min":60,"run_km":10.5,"runs_without_distance":0,"long_run_elapsed_min":61.2,"long_run_elapsed_min_cap":70,"ascent_m":35,"runs_without_ascent":0,"ascent_usual_min":null,"ascent_usual_max":null,"ascent_usual_weeks":0,"descent_m":null,"runs_without_descent":1,"descent_usual_min":null,"descent_usual_max":null,"descent_usual_weeks":0,"quadriceps_sets":0,"glutes_sets":0,"hamstrings_sets":0,"calves_sets":0,"adductors_sets":0,"min_dose_sets":4}]"#)
        let got = try #require(await makeReads(server).legsTrend(window))
        #expect(got.value.weeks.first?.descentM == nil && got.value.weeks.first?.runsWithoutDescent == 1)
        #expect(server.query("v_legs_weekly")["week_start"] == ["gte.2026-06-15"])
    }

    @Test("the runs are asked for from the year before on, of the four kinds of run only, and keep the day they were asked on")
    func runHistory() async throws {
        let server = StubServer()
        server.route("v_live_activities", 200, #"[{"id":"a","sport":"track","started_at":"2026-12-05T07:00:00+00:00","moving_s":null,"elapsed_s":2400,"distance_m":"7100.5","ascent_m":null}]"#)
        let reads = makeReads(server), got = try #require(await reads.runHistory(today: "2026-12-08"))
        #expect(got.value == RunHistory(today: "2026-12-08", runs: [RunRecord(id: "a", sport: "track", startedAt: "2026-12-05T07:00:00+00:00", movingS: nil, elapsedS: 2_400, distanceM: 7_100.5)]))
        #expect(server.query("v_live_activities")["started_at"] == ["gte.2024-12-31T00:00:00Z"])
        #expect(server.query("v_live_activities")["sport"] == ["in.(run,trail_run,treadmill_run,track)"])
        server.offline = true
        let old = try #require(await reads.runHistory(today: "2026-12-14"))
        #expect(old.stale == .offline && old.value.today == "2026-12-08")
    }

    @Test("running intensity reads runs and live anchors")
    func intensity() async throws {
        let server = StubServer()
        server.route("v_run_domain_time_zones", 200, #"[{"zones_of":"day","activity_id":"a","started_at":"2026-12-05T07:00:00+00:00","sport":"run","moderate_s":0,"heavy_s":0,"severe_s":0,"not_evaluable_s":null,"lower_basis":null,"upper_basis":null},{"zones_of":"now","activity_id":"a","started_at":"2026-12-05T07:00:00+00:00","sport":"run","moderate_s":60,"heavy_s":0,"severe_s":0,"not_evaluable_s":null,"lower_basis":null,"upper_basis":null}]"#)
        server.route("v_zone_sets", 200, #"[{"anchor":"lthr","method":"tt_30min","confidence":"high","value":168.000,"power_source":null,"in_use":true,"measured_on":"2026-11-01","stale":false,"stale_reason":null}]"#)
        let got = try #require(await makeReads(server).runIntensity(window))
        #expect(got.value.runs.count == 1 && got.value.runs.first?.notEvaluableS == nil && got.value.runs.first?.moderateS == 0)
        #expect(got.value.inTodays?.map(\.moderateS) == [60])
        #expect(got.value.anchors.first?.value == 168)
    }

    @Test("noticing asks for recent flags and this week's records, then their names")
    func noticing() async throws {
        let server = StubServer()
        server.route("v_strength_fatigue_flags", 200, #"[{"exercise_id":"sq","flag":"e1rm_down","latest_performed_at":"2026-12-07T10:00:00+00:00"}]"#)
        server.route("v_primary_lift_trend", 200, #"[{"exercise_id":"rdl","week_start":"2026-12-07","rep_prs":1}]"#)
        server.route("exercises", 200, #"[{"id":"sq","name":"Squat"},{"id":"rdl","name":"Romanian Deadlift"}]"#)
        let got = try #require(await makeReads(server).noticing(window))
        #expect(got.value.flags.map(\.flag) == ["e1rm_down"] && got.value.records.map(\.repPrs) == [1] && got.value.names.count == 2)
        #expect(server.query("v_strength_fatigue_flags")["latest_performed_at"] == ["gte.2026-06-15T00:00:00Z"])
        #expect(server.query("v_primary_lift_trend")["week_start"] == ["gte.2026-12-02"])
        #expect(server.query("exercises")["id"] == [#"in.("rdl","sq")"#])
    }

    @Test("sets per muscle and what was lifted read from the window's start")
    func musclesAndLifting() async throws {
        let server = StubServer()
        server.route("v_weekly_fractional_sets", 200, #"[{"week_start":"2026-11-30","muscle":"calves","fractional_sets":"3.5","below_minimum_dose":true}]"#)
        server.route("v_weekly_summary", 200, #"[{"week_start":"2026-11-30","working_sets":54,"tonnage_kg":18400.0}]"#)
        let muscles = try #require(await makeReads(server).muscleSets(window))
        #expect(muscles.value.weeks.first?.sets == 3.5 && muscles.value.weeks.first?.belowMinimum == true)
        #expect(server.query("v_weekly_fractional_sets")["week_start"] == ["gte.2026-06-15"])
        let lifting = try #require(await makeReads(server).lifting(window))
        #expect(lifting.value.weeks == [LiftingWeek(weekStart: "2026-11-30", workingSets: 54, tonnageKg: 18_400)])
    }

    @Test("body reads energy, the watch's signals with their place, and 28 days of each")
    func body() async throws {
        let server = StubServer()
        server.route("v_wellbeing_signals", 200, #"[{"item":"energy_morning","recent_mean":3.60,"recent_n":5,"baseline_n":9,"lower":null}]"#)
        server.route("v_wellness_signals", 200, #"[{"item":"sleep_h","source":"garmin","origin":"garmin_api","attribution":"Garmin","today":"2026-12-08","recent_mean":7.2,"recent_n":7,"baseline_n":27,"band_low":6.7,"band_high":7.5,"history_days":90,"evaluable":true,"position":"within"}]"#)
        server.route("v_checkins_local", 200, #"[{"local_date":"2026-12-08","bucket":"morning","energy":4}]"#)
        let got = try #require(await makeReads(server).body(window))
        #expect(got.value.energy.first?.recentMean == 3.6 && got.value.energy.first?.lower == nil)
        #expect(got.value.signals.first?.position == "within" && got.value.checkIns.first?.energy == 4)
        #expect(server.query("wellness_daily")["day"] == ["gte.2026-11-10"])
        #expect(server.query("v_bodyweight")["measured_at"] == ["gte.2026-11-10T00:00:00Z"])
        #expect(server.query("v_checkins_local")["energy"] == ["not.is.null"])
    }
}
