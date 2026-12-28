import Foundation
import Testing
@testable import StrengthReads

@Suite("PostgREST fitness and injury reads")
struct PostgRESTFitnessReadsTests {
    static let digester: FitnessDigester = { run, route in
        FitnessDigest(id: run.id, level: [.init(bpm: Double(run.streams.count), seconds: 1, metres: 1)], clock: [0],
                      line: route.map { .init(ends: [Double($0.kmMarkers.count)], marks: []) })
    }
    private func server() -> StubServer {
        let s = StubServer()
        s.route("v_live_activities", 200, #"[{"id":"a1","sport":"run","name":null,"started_at":"2026-12-01T18:05:00+00:00","elapsed_s":3600,"moving_s":null,"distance_m":"10300.0"},{"id":"a2","sport":"run","name":"By hand","started_at":"2026-11-30T18:05:00+00:00","elapsed_s":3600,"moving_s":null,"distance_m":null}]"#)
        s.route("activity_streams", 200, #"[{"activity_id":"a1","channel":"time","sample_count":3600,"samples":[0,1]},{"activity_id":"a1","channel":"rr","sample_count":9000,"samples":[0,1]}]"#)
        s.route("v_activity_annotations", 200, #"[{"activity_id":"a1","hr_source":"chest_strap"}]"#)
        s.route("activity_routes", 200, #"[{"activity_id":"a1","derived_at":"2026-12-02T00:00:00Z","segments":["_p~iF~ps|U_ulLnnqC"],"km_markers":[[1,38.5,-120.2]],"trim_radius_m":200}]"#)
        return s
    }

    @Test("a list reads which channels there are, never a sample or a place, and leaves out a run without a file")
    func list() async throws {
        let s = server(), got = try #require(await makeReads(s).fitnessRuns(since: "2026-06-10")).value
        #expect(got.map(\.id) == ["a1"] && got[0].hrSource == "chest_strap" && got[0].beats == 9_000 && !got[0].hasBalance && got[0].streams.isEmpty)
        #expect(s.query("v_live_activities")["started_at"] == ["gte.2026-06-09T00:00:00Z"])
        #expect(!s.requests.contains { $0.url!.absoluteString.contains("samples") } && !s.tables.contains("activity_routes"))
    }

    @Test("each run is read once, then its digest answers, until its line is made again")
    func once() async throws {
        let s = server(), reads = makeReads(s, cache: InMemoryReadCache()), runs = try #require(await reads.fitnessRuns(since: nil)).value
        func samples() -> Int { s.requests.filter { $0.url!.absoluteString.contains("samples") }.count }
        func ask() async -> FitnessDigests { await reads.fitnessDigests(of: runs, digest: Self.digester) { _, _ in } }
        let saved = await SavedCopy.$only.withValue(true) { await ask() }
        #expect(saved == FitnessDigests(digests: [], missing: 1))
        let first = await ask()
        #expect(first.missing == 0 && first.digests[0].lineMade == "2026-12-02T00:00:00Z" && samples() == 1)
        let again = await ask()
        #expect(again == first && samples() == 1)
        s.route("activity_routes", 200, #"[{"activity_id":"a1","derived_at":"2026-12-09T00:00:00Z","segments":["_p~iF~ps|U_ulLnnqC"],"km_markers":[],"trim_radius_m":400}]"#)
        let moved = await ask()
        #expect(moved.digests[0].lineMade == "2026-12-09T00:00:00Z" && samples() == 2)
        s.offline = true
        let offline = await ask()
        #expect(offline.digests.count == 1 && samples() == 2)
    }

    @Test("VO2 max: only days with one, and a server without the column answers none")
    func vo2Max() async throws {
        let s = StubServer()
        s.route("wellness_daily", 200, #"[{"day":"2026-12-01","vo2max_running":51.2},{"day":"2026-12-04","vo2max_running":"51.6"}]"#)
        let got = try #require(await makeReads(s).fitnessVO2Max(since: "2026-09-08")).value
        #expect(got == [VO2MaxReading(day: "2026-12-01", value: 51.2), VO2MaxReading(day: "2026-12-04", value: 51.6)])
        let q = s.query("wellness_daily")
        #expect(q["day"] == ["gte.2026-09-08"] && q["vo2max_running"] == ["not.is.null"] && q["source"] == ["eq.garmin"])
        s.route("wellness_daily", 400, #"{"code":"42703","message":"column wellness_daily.vo2max_running does not exist"}"#)
        #expect(try #require(await makeReads(s).fitnessVO2Max(since: nil)).value == [])
        s.route("wellness_daily", 500, "{}")
        #expect(await makeReads(s).fitnessVO2Max(since: nil) == nil)
    }

    @Test("the two heart rates: nights at rest, and the highest of runs with how each was measured")
    func heart() async throws {
        let s = StubServer()
        s.route("wellness_daily", 200, #"[{"resting_hr":48},{"resting_hr":50}]"#)
        s.route("v_live_activities", 200, #"[{"id":"a1","sport":"run","started_at":"2026-10-01T06:00:00Z","max_hr":188},{"id":"a2","sport":"run","started_at":"2026-10-02T06:00:00Z","max_hr":186}]"#)
        s.route("activity_streams", 200, #"[{"activity_id":"a2","channel":"rr","sample_count":900}]"#)
        s.route("v_activity_annotations", 200, #"[{"activity_id":"a1","hr_source":"wrist"}]"#)
        let got = try #require(await makeReads(s).fitnessHeart(today: "2026-12-08")).value
        #expect(got.resting == [48, 50] && got.peaks.map(\.maxHr) == [188, 186] && got.peaks[0].hrSource == "wrist" && got.peaks[1].beats == 900)
        #expect(s.query("wellness_daily")["day"] == ["gte.2026-09-09"] && s.query("v_live_activities")["started_at"] == ["gte.2024-12-08T00:00:00Z"])
        #expect(!s.requests.contains { $0.url!.absoluteString.contains("samples") })
    }

    @Test("a run that does not come is counted as missing")
    func missing() async throws {
        let s = server(), reads = makeReads(s), runs = try #require(await reads.fitnessRuns(since: nil)).value
        s.route("activity_streams", 500, "{}")
        let got = await reads.fitnessDigests(of: runs, digest: Self.digester) { _, _ in }
        #expect(got == FitnessDigests(digests: [], missing: 1))
    }

    @Test("what belongs to an episode the athlete has not confirmed is neither asked for nor kept")
    func injuries() async throws {
        let s = StubServer()
        s.route("v_weekly_load_vs_usual", 200, "[]")
        s.route("v_injury_state", 200, #"[{"episode_id":"e1","body_region":"Calf","side":"left","opened_on":"2026-10-05","closed_on":null}]"#)
        s.route("v_checkins_local", 200, #"[{"episode_id":"e1","local_date":"2026-10-06","training_impact":"modified"}]"#)
        s.route("v_ostrc_severity", 200, #"[{"episode_id":"e1","instrument":"ostrc_o2","recall_end":"2026-10-11","severity":42}]"#)
        s.route("pain_checks", 200, #"[{"episode_id":"e1","phase":"post","nrs_0_10":4,"captured_at":"2026-10-06T18:00:00+00:00"}]"#)
        s.route("red_flags", 200, #"[{"id":"f1","episode_id":"proposed","reported_at":"2026-10-06T18:00:00+00:00","focal_bone_tenderness":true,"night_or_rest_pain":false,"pain_on_single_leg_hop":false,"pain_earlier_in_run":false,"pain_in_daily_activity":false},{"id":"f2","episode_id":null,"reported_at":"2026-10-06T18:00:00+00:00","focal_bone_tenderness":false,"night_or_rest_pain":true,"pain_on_single_leg_hop":false,"pain_earlier_in_run":false,"pain_in_daily_activity":false}]"#)
        let got = try #require(await makeReads(s).injuryTimeline(TrendWindow(weeks: 26, since: "2026-06-15", today: "2026-12-08"))).value
        #expect(got.checkins.count == 1 && got.scores[0].severity == 42 && got.pains[0].pain == 4 && got.flags.map(\.id) == ["f2"])
        for table in ["v_checkins_local", "v_ostrc_severity", "pain_checks"] {
            #expect(s.query(table)["episode_id"]?.first?.contains("e1") == true && s.query(table)["episode_id"]?.count == 1, "\(table)")
        }
    }
}
