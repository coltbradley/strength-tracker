import Foundation
import Testing
@testable import StrengthReads

@Suite("PostgREST endurance reads")
struct PostgRESTEnduranceReadsTests {
    static let run = #"{"id":"a1","sport":"run","name":null,"started_at":"2026-12-01T18:05:00+00:00","elapsed_s":3735,"moving_s":3648,"distance_m":"10300.0","ascent_m":35,"descent_m":null,"avg_hr":null,"max_hr":null,"avg_power_w":null,"power_source":null,"perceived_rpe":null,"rpe_recorded_at":null,"source":"fit_upload","origin":"athlete_file","source_device":null}"#

    @Test("the list reads counted activities, their other copies and the server's weeks; null stays unknown")
    func list() async throws {
        let server = StubServer()
        server.route("v_live_activities", 200, "[\(Self.run)]")
        server.route("activities", 200, #"[{"id":"a2","duplicate_of":"a1","source":"garmin","origin":"garmin_api"}]"#)
        server.route("v_weekly_endurance", 200, #"[{"week_start":"2026-11-30","activities":1,"runs":1,"moving_s":3648,"distance_m":10300.0,"ascent_m":35.0,"descent_m":null,"activities_without_distance":0,"activities_without_ascent":0,"activities_without_descent":1}]"#)
        let got = try #require(await makeReads(server).activities(limit: 50))
        #expect(got.stale == nil)
        #expect(got.value.activities.first?.distanceM == 10_300)
        #expect(got.value.activities.first?.descentM == nil)
        #expect(got.value.copies.map(\.duplicateOf) == ["a1"])
        #expect(got.value.weeks.first?.withoutDescent == 1)
        #expect(server.query("activities")["duplicate_of"] == [#"in.("a1")"#])
        #expect(server.query("activities")["discarded_at"] == ["is.null"])
    }

    @Test("one more than asked for says there are older ones")
    func older() async throws {
        let server = StubServer()
        let two = Self.run.replacingOccurrences(of: #""a1""#, with: #""a2""#)
        server.route("v_live_activities", 200, "[\(Self.run),\(two)]")
        let cut = try #require(await makeReads(server).activities(limit: 1)).value
        #expect(cut.activities.map(\.id) == ["a1"] && cut.hasOlder == true)
        #expect(server.query("v_live_activities")["limit"] == ["2"])
        #expect(try #require(await makeReads(server).activities(limit: 2)).value.hasOlder == false)
    }

    @Test("no activities: one request and an empty page")
    func empty() async throws {
        let server = StubServer()
        let got = try #require(await makeReads(server).activities(limit: 50))
        #expect(got.value.activities.isEmpty)
        #expect(server.tables == ["v_live_activities"])
    }

    @Test("detail reads every part for that one activity; gear only when the note names it")
    func detail() async throws {
        let server = StubServer()
        server.route("v_live_activities", 200, "[\(Self.run)]")
        server.route("activity_streams", 200, #"[{"channel":"time","samples":[0,1,2],"power_source":null},{"channel":"heart_rate","samples":[120,null,122],"power_source":null}]"#)
        server.route("v_activity_annotations", 200, #"[{"carbs_g":60,"carbs_g_per_h":59.2,"sodium_mg":null,"fluid_ml":null,"gi_symptoms":0,"gear_id":"g1","gear_name":"Shoes","hr_source":"wrist","note":null}]"#)
        server.route("activity_hr_zone_time", 200, #"[{"outcome":"ok","total_s":3735,"uncovered_s":12,"zones":[{"zone":1,"low":0,"high":126,"seconds":3000},{"zone":2,"low":126,"high":140,"seconds":723},{"zone":3,"low":140,"high":null,"seconds":0}],"boundary_estimated":false,"aet_bpm":140,"aet_method":"lab","aet_measured_on":"2026-11-21","lthr_bpm":null,"lthr_measured_on":null}]"#)
        server.route("v_gear_mileage", 200, #"[{"distance_km":412.3,"activities_without_distance":0}]"#)
        server.route("activity_routes", 200, #"[{"segments":["_p~iF~ps|U_ulLnnqC"],"km_markers":[[1,38.5,-120.2]],"trim_radius_m":200}]"#)
        let got = try #require(await makeReads(server).activity(id: "a1"))
        #expect(got.value.streams.last?.samples == [120, nil, 122])
        #expect(got.value.gear?.distanceKm == 412.3)
        #expect(got.value.route?.trimRadiusM == 200)
        #expect(got.value.domains == nil)
        #expect(got.value.hrZones?.zones.last == HRZone(zone: 3, low: 140, high: nil, seconds: 0))
        #expect(got.value.hrZones?.uncoveredS == 12 && got.value.hrZones?.lthrBpm == nil)
        #expect(server.query("activity_hr_zone_time")["p_activity"] == ["a1"])
        #expect(server.requests.contains { $0.url!.path == "/rest/v1/rpc/activity_hr_zone_time" })
        for table in ["activity_laps", "activity_streams", "v_activity_descent", "v_run_domain_time", "v_activity_annotations", "activity_routes"] {
            #expect(server.query(table)["activity_id"] == ["eq.a1"], "\(table)")
        }
        #expect(server.query("v_gear_mileage")["gear_id"] == ["eq.g1"])
    }

    @Test("an activity that no longer counts is an answer, not a failure")
    func gone() async throws {
        let server = StubServer()
        let got = try #require(await makeReads(server).activity(id: "a1"))
        #expect(got.stale == nil && got.value.activity == nil)
        #expect(server.tables == ["v_live_activities"])
    }

    @Test("a copy saved before zones or ski legs existed still opens")
    func savedBeforeZones() throws {
        let old = #"{"copies":[],"laps":[],"streams":[]}"#
        let got = try JSONDecoder().decode(ActivityDetail.self, from: Data(old.utf8))
        #expect(got.hrZones == nil && got.skiLegs == nil)
    }

    static let ski = run.replacingOccurrences(of: #""sport":"run""#, with: #""sport":"ski","sport_raw":"alpineSkiing:resort""#)

    @Test("a ski day reads its runs and lifts in order; no other sport asks for them")
    func skiLegs() async throws {
        let server = StubServer()
        server.route("v_live_activities", 200, "[\(Self.ski)]")
        server.route("v_ski_legs", 200, #"[{"leg_index":0,"kind":"lift","started_at":"2026-12-01T18:05:00+00:00","ended_at":"2026-12-01T18:12:00+00:00","vertical_m":"440.0","distance_m":1669,"max_speed_mps":null,"start_fraction":0,"end_fraction":0.0839}]"#)
        let got = try #require(await makeReads(server).activity(id: "a1")).value
        #expect(got.skiLegs == [SkiLeg(legIndex: 0, kind: "lift", startedAt: "2026-12-01T18:05:00+00:00", endedAt: "2026-12-01T18:12:00+00:00",
                                       verticalM: 440, distanceM: 1_669, startFraction: 0, endFraction: 0.0839)])
        #expect(got.activity?.sportRaw == "alpineSkiing:resort")
        #expect(server.query("v_ski_legs")["activity_id"] == ["eq.a1"] && server.query("v_ski_legs")["order"] == ["leg_index.asc"])
        let other = StubServer()
        other.route("v_live_activities", 200, "[\(Self.run)]")
        #expect(try #require(await makeReads(other).activity(id: "a1")).value.skiLegs == nil)
        #expect(!other.tables.contains("v_ski_legs"))
    }

    @Test("a server without the view has no legs, and the rest of the day is fresh; any other refusal is one", arguments: ["PGRST205", "42P01"])
    func noSkiView(code: String) async throws {
        let server = StubServer()
        server.route("v_live_activities", 200, "[\(Self.ski)]")
        server.route("activity_routes", 200, #"[{"segments":["_p~iF~ps|U_ulLnnqC"],"km_markers":[],"trim_radius_m":200}]"#)
        server.route("v_ski_legs", 404, #"{"code":"\#(code)","message":"Could not find the table 'public.v_ski_legs' in the schema cache"}"#)
        let reads = makeReads(server)
        let got = try #require(await reads.activity(id: "a1"))
        #expect(got.stale == nil && got.value.skiLegs == nil && got.value.route != nil)
        server.route("v_ski_legs", 403, #"{"code":"42501","message":"permission denied"}"#)
        #expect(try #require(await reads.activity(id: "a1")).stale == .refused("permission denied"))
    }

    @Test("a ski day carries the server's own figures in the list and on its page, unknown ones as nil; nothing else asks for them")
    func skiDays() async throws {
        let server = StubServer()
        server.route("v_live_activities", 200, "[\(Self.ski)]")
        server.route("v_ski_days", 200, #"[{"activity_id":"a1","descent_m":"3214.0","descent_source":"runs","ascent_m":null,"ascent_source":null,"runs":9,"lifts":8,"climbs":0,"ski_s":4100,"lift_s":3900,"climb_s":null,"max_speed_mps":"17.40"}]"#)
        let want = SkiTotals(activityId: "a1", descentM: 3_214, descentSource: "runs", runs: 9, lifts: 8, climbs: 0, skiS: 4_100, liftS: 3_900, maxSpeedMps: 17.4)
        let reads = makeReads(server)
        #expect(try #require(await reads.activity(id: "a1")).value.activity?.ski == want)
        let page = try #require(await reads.activities(limit: 5)).value
        #expect(page.activities.first?.ski == want)
        #expect(server.query("v_ski_days")["activity_id"]?.first?.contains("a1") == true)
        // As the saved copy keeps it.
        #expect(try JSONDecoder().decode(ActivityPage.self, from: JSONEncoder().encode(page)) == page)

        let other = StubServer()
        other.route("v_live_activities", 200, "[\(Self.run)]")
        #expect(try #require(await makeReads(other).activities(limit: 5)).value.activities.first?.ski == nil)
        #expect(!other.tables.contains("v_ski_days"))
    }

    @Test("an older server without the day's figures: the activity keeps its own, fresh; any other refusal is one", arguments: ["PGRST205", "42P01"])
    func noSkiDays(code: String) async throws {
        let server = StubServer()
        server.route("v_live_activities", 200, "[\(Self.ski)]")
        server.route("v_ski_days", 404, #"{"code":"\#(code)","message":"Could not find the table 'public.v_ski_days' in the schema cache"}"#)
        let reads = makeReads(server)
        #expect(try #require(await reads.activity(id: "a1")).stale == nil)
        let page = try #require(await reads.activities(limit: 5))
        #expect(page.stale == nil && page.value.activities.map(\.ski) == [nil])
        server.route("v_ski_days", 403, #"{"code":"42501","message":"permission denied"}"#)
        #expect(try #require(await reads.activities(limit: 5)).stale == .refused("permission denied"))
    }

    @Test("the season reads every counted ski day, and keeps the side of the equator but no place")
    func season() async throws {
        let server = StubServer(), cache = InMemoryReadCache()
        server.route("v_live_activities", 200, "[\(Self.ski),\(Self.ski.replacingOccurrences(of: #""a1""#, with: #""a2""#))]")
        server.route("v_ski_days", 200, #"[{"activity_id":"a1","descent_m":"3214.0","runs":9,"lifts":8,"climbs":0}]"#)
        server.route("activity_routes", 200, #"[{"activity_id":"a1","km_markers":[[1,-45.02345,168.7],[2,-45.03,168.7]]}]"#)
        let reads = makeReads(server, cache: cache)
        let got = try #require(await reads.skiDays())
        #expect(got.stale == nil && got.value.map(\.isSouthern) == [true, nil] && got.value[0].activity.ski?.runs == 9 && got.value[1].activity.ski == nil)
        #expect(server.query("v_live_activities")["sport"] == ["eq.ski"])
        let saved = try #require(try cache.get("mac:ski-days"))
        #expect(!String(decoding: saved.0, as: UTF8.self).contains("45.0"))
        server.offline = true
        #expect(try #require(await reads.skiDays()).stale == .offline)
    }

    @Test("no ski day asks for nothing more")
    func noSeason() async throws {
        let server = StubServer()
        #expect(try #require(await makeReads(server).skiDays()).value.isEmpty)
        #expect(Set(server.tables) == ["v_live_activities"])
    }

    @Test("a season's lines come with their own runs and lifts only, and from an older server with none")
    func skiLines() async throws {
        let server = StubServer()
        server.route("activity_routes", 200, #"[{"activity_id":"a1","derived_at":"x","segments":["_p~iF~ps|U_ulLnnqC"]},{"activity_id":"a2","derived_at":"x","segments":["_p~iF~ps|U"]}]"#)
        server.route("v_ski_legs", 200, #"[{"activity_id":"a1","leg_index":1,"kind":"run","started_at":"x","ended_at":"y","vertical_m":"440.0","distance_m":null,"max_speed_mps":null,"start_fraction":"0.1","end_fraction":"0.2"}]"#)
        let reads = makeReads(server)
        let got = try #require(await reads.skiLines(season: "north-2026", days: ["a1", "a2", "a3"])).value
        #expect(got.map(\.activityId) == ["a1", "a2"] && got.map(\.legs.count) == [1, 0] && got[0].legs[0].startFraction == 0.1)
        #expect(server.query("v_ski_legs")["kind"] == ["in.(run,lift)"])
        // Again: what is saved is not fetched, until the server made a line anew.
        let before = server.requests.count
        #expect(await reads.skiLines(season: "north-2026", days: ["a1", "a2", "a3"])?.value == got)
        #expect(!server.requests.dropFirst(before).contains { $0.url!.query!.contains("segments") })
        server.route("activity_routes", 200, #"[{"activity_id":"a1","derived_at":"y","segments":["_p~iF~ps|U"]},{"activity_id":"a2","derived_at":"x","segments":["_p~iF~ps|U"]}]"#)
        #expect(await reads.skiLines(season: "north-2026", days: ["a1", "a2"])?.value.map(\.segments) == [["_p~iF~ps|U"], ["_p~iF~ps|U"]])
        #expect(server.query("activity_routes")["activity_id"] == [#"in.("a1")"#])
        // Another season's saved copy never answers for this one.
        server.offline = true
        #expect(await reads.skiLines(season: "south-2026", days: ["a9"]) == nil)

        server.offline = false
        server.route("v_ski_legs", 404, #"{"code":"PGRST205","message":"no view"}"#)
        let older = try #require(await reads.skiLines(season: "north-2026", days: ["a1"]))
        #expect(older.stale == nil && older.value.allSatisfy(\.legs.isEmpty))
        server.route("v_ski_legs", 403, #"{"code":"42501","message":"permission denied"}"#)
        #expect(try #require(await reads.skiLines(season: "north-2026", days: ["a1"])).stale == .refused("permission denied"))
    }

    @Test("one refused part serves the whole saved activity, never half of a new one")
    func partRefused() async throws {
        let server = StubServer()
        let reads = makeReads(server)
        server.route("v_live_activities", 200, "[\(Self.run)]")
        _ = await reads.activity(id: "a1")
        server.route("activity_laps", 500, #"{"message":"boom","code":"XX000"}"#)
        let got = try #require(await reads.activity(id: "a1"))
        #expect(got.stale == .refused("boom"))
        #expect(got.value.activity?.id == "a1")
    }

    @Test("wellness reads signals, nights and weigh-ins from their own dates")
    func wellness() async throws {
        let server = StubServer()
        server.route("v_wellness_signals", 200, #"[{"item":"sleep_h","source":"garmin","origin":"garmin_api","attribution":"Garmin","today":"2026-12-08","recent_mean":"7.20","recent_n":7,"baseline_n":27,"band_low":6.68,"band_high":7.48,"history_days":210,"evaluable":true}]"#)
        server.route("wellness_daily", 200, #"[{"day":"2026-12-08","source":"garmin","origin":"garmin_api","resting_hr":52,"hrv_overnight_ms":null,"sleep_s":25900}]"#)
        server.route("v_bodyweight", 200, #"[{"measured_at":"2026-12-07T07:00:00+00:00","weight_kg":78.40,"origin":"manual"}]"#)
        let got = try #require(await makeReads(server).wellness(since: "2026-11-11", weighedSince: "2026-11-10T00:00:00Z"))
        #expect(got.value.signals.first?.recentMean == 7.2)
        #expect(got.value.nights.first?.hrvOvernightMs == nil)
        #expect(got.value.weighIns.first?.weightKg == 78.4)
        #expect(server.query("wellness_daily")["day"] == ["gte.2026-11-11"])
        #expect(server.query("v_bodyweight")["measured_at"] == ["gte.2026-11-10T00:00:00Z"])
    }

    @Test("the body's context reads tags and each day's load from the same day on")
    func bodyContext() async throws {
        let server = StubServer()
        server.route("v_checkins_local", 200, #"[{"local_date":"2026-12-05","tags":["slept_badly"]}]"#)
        server.route("v_daily_session_load", 200, #"[{"local_date":"2026-12-05","sessions":2,"rated_sessions":1,"estimated_sessions":1,"withheld_sessions":0,"load_au":"300","load_au_est":120}]"#)
        let got = try #require(await makeReads(server).bodyContext(since: "2026-11-03"))
        #expect(got.value.checkIns == [DayTags(localDate: "2026-12-05", tags: ["slept_badly"])])
        #expect(got.value.load.first?.whole == 420)
        #expect(server.query("v_checkins_local")["local_date"] == ["gte.2026-11-03"])
        #expect(server.query("v_daily_session_load")["local_date"] == ["gte.2026-11-03"])
    }
}
