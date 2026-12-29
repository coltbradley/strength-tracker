import Foundation
import Testing
@testable import StrengthReads

@Suite("PostgREST race reads")
struct PostgRESTRaceReadsTests {
    static let event = #"{"id":"e1","name":"Hill 50","event_on":"2027-06-05","priority":"A","distance_km":50.000,"ascent_m":2400,"descent_m":null,"terrain":"trail","notes":null,"activity_id":null}"#

    @Test("races are the live ones, with the confirmed debrief and the run that counts for the one linked")
    func races() async throws {
        let server = StubServer()
        server.route("events", 200, #"[{"id":"e0","name":"Old 10","event_on":"2026-05-02","priority":"B","distance_km":"10.000","ascent_m":80,"descent_m":80,"terrain":"road","notes":"x","goal_time_s":2700,"activity_id":"copy"},\#(Self.event)]"#)
        server.route("v_race_debriefs", 200, #"[{"event_id":"e0","outcome":"finished","finish_s":2951,"place_overall":12,"place_category":null,"category":null,"stopped_at_km":null,"splits":[{"label":"Halfway","at_km":5,"elapsed_s":1480}],"conditions":"Dry","temperature_c":9.5,"problems":null,"lessons":"Start slower"}]"#)
        server.route("activities", 200, #"[{"id":"copy","duplicate_of":"best"}]"#)
        server.route("v_live_activities", 200, #"[{"id":"best","sport":"run","name":null,"started_at":"2026-05-02T08:00:00+00:00","elapsed_s":2960,"moving_s":2955,"distance_m":10050,"ascent_m":78,"descent_m":null,"avg_hr":168,"source":"garmin","origin":"garmin_api"}]"#)
        let got = try #require(await makeReads(server).races())
        #expect(got.stale == nil && got.value.map(\.id) == ["e0", "e1"])
        let old = got.value[0], next = got.value[1]
        #expect(old.event.distanceKm == 10 && old.debrief?.finishS == 2951 && old.debrief?.splits.first?.atKm == 5 && old.debrief?.temperatureC == 9.5)
        #expect(old.event.goalTimeS == 2_700 && next.event.goalTimeS == nil && server.query("events")["select"]?.first?.contains("goal_time_s") == true)
        #expect(old.run?.id == "best" && old.run?.elapsedS == 2960)
        #expect(next.debrief == nil && next.run == nil && next.event.ascentM == 2400 && next.event.descentM == nil)
        #expect(server.query("events")["kind"] == ["eq.race"] && server.query("events")["discarded_at"] == ["is.null"])
        #expect(server.query("v_live_activities")["id"] == [#"in.("best")"#])
    }

    @Test("no fuelling is asked for, and without a linked run no run is looked for")
    func little() async throws {
        let server = StubServer()
        server.route("events", 200, "[\(Self.event)]")
        #expect(try #require(await makeReads(server).races()).value.count == 1)
        #expect(!server.tables.contains("activities") && !server.tables.contains("v_live_activities"))
        _ = await makeReads(server).raceRecord(id: "e1")
        let asked = server.requests.compactMap { $0.url?.query }.joined()
        #expect(!["fuel", "carbs", "sodium", "fluid"].contains(where: asked.contains))
    }

    @Test("a race's record is its live plan and its laps, and an unreadable part keeps the saved whole")
    func record() async throws {
        let server = StubServer(), cache = InMemoryReadCache()
        server.route("race_plans", 200, #"[{"pacing":[{"from_km":0,"to_km":10,"hr_low":140,"hr_high":150,"note":"Easy"},{"from_km":10,"to_km":50,"rpe_low":5,"rpe_high":6}],"notes":null}]"#)
        server.route("v_race_lap_splits", 200, #"[{"lap_index":0,"lap_elapsed_s":360,"lap_distance_m":1000,"lap_ascent_m":null,"lap_descent_m":12,"lap_avg_hr":144,"cumulative_elapsed_s":360,"cumulative_distance_m":"1000"}]"#)
        let got = try #require(await makeReads(server, cache: cache).raceRecord(id: "e1")).value
        #expect(got.plan?.pacing.count == 2 && got.plan?.pacing[1].hrLow == nil && got.plan?.pacing[1].rpeHigh == 6)
        #expect(got.laps == [RaceLap(lapIndex: 0, elapsedS: 360, distanceM: 1000, descentM: 12, avgHr: 144, endS: 360, endM: 1000)])
        #expect(server.query("race_plans")["superseded_at"] == ["is.null"] && server.query("race_plans")["event_id"] == ["eq.e1"])
        server.route("v_race_lap_splits", 500, #"{"message":"busy"}"#)
        let old = try #require(await makeReads(server, cache: cache).raceRecord(id: "e1"))
        #expect(old.value == got && old.stale == .refused("busy"))
    }

    @Test("a run in question brings the 12 weeks of runs before it")
    func builds() async throws {
        let server = StubServer()
        func row(_ id: String, _ at: String) -> String { #"{"id":"\#(id)","sport":"run","started_at":"\#(at)","source":"garmin"}"# }
        server.route("v_live_activities", 200, "[\(row("me", "2026-12-08T08:00:00+00:00")),\(row("late", "2026-12-08T18:00:00+00:00")),\(row("early", "2026-12-01T08:00:00+00:00"))]")
        let answer = try #require(await makeReads(server).raceRunInQuestion(id: "me"))
        let asked = try #require(answer.value)
        #expect(asked.run?.id == "me" && asked.before.map(\.id) == ["early"])
        #expect(server.query("v_live_activities")["started_at"]?.first == "gte.2026-09-15T00:00:00Z")
        #expect(server.query("v_live_activities")["sport"] == ["in.(run,trail_run,treadmill_run,track)"])
        server.route("v_live_activities", 200, "[]")
        let gone = try #require(await makeReads(server).raceRunInQuestion(id: "gone"))
        #expect(gone.value == nil)
        _ = await makeReads(server).longestRuns()
        #expect(server.query("v_live_activities")["order"] == ["distance_m.desc,id.asc"] && server.query("v_live_activities")["limit"] == ["3"])
        _ = await makeReads(server).raceRuns(from: "2026-12-08", to: "2027-06-05")
        #expect(server.query("v_external_plan_sessions")["planned_on"] == ["gte.2026-12-08", "lte.2027-06-05"])
    }

    static let race = RaceEvent(id: "00000000-0000-4000-8000-0000000000e1", name: "Hill 50", eventOn: "2027-06-05", priority: "A", distanceKm: 50.7,
                                ascentM: 2_400, terrain: "trail", notes: "Goal: just finish")

    private func sent(_ server: StubServer, _ method: String) throws -> [String: Any] {
        let body = try #require(server.requests.last { $0.httpMethod == method }?.httpBody)
        return try #require(try JSONSerialization.jsonObject(with: body) as? [String: Any])
    }

    @Test("a new race is one insert that can be sent twice, with every column and no owner of its own choosing")
    func add() async throws {
        let server = StubServer()
        server.route("events", 201, #"[{"id":"x"}]"#)
        try await makeReads(server).saveRace(Self.race, isNew: true)
        #expect(server.requests.map(\.httpMethod) == ["POST"])
        #expect(server.requests[0].value(forHTTPHeaderField: "Prefer") == "resolution=ignore-duplicates,return=representation")
        let row = try sent(server, "POST")
        #expect(Set(row.keys) == ["id", "kind", "name", "event_on", "priority", "distance_km", "ascent_m", "descent_m", "terrain", "notes", "goal_time_s", "activity_id"])
        #expect(row["kind"] as? String == "race" && row["descent_m"] is NSNull && row["ascent_m"] as? Int == 2400)
        // There already: an earlier try landed. What was typed since goes on top.
        server.route("events", 200, "[]")
        await #expect(throws: RaceWriteError("This race was taken away somewhere else.")) { try await makeReads(server).saveRace(Self.race, isNew: true) }
        #expect(server.requests.map(\.httpMethod) == ["POST", "POST", "PATCH"])
        #expect(server.query("events")["discarded_at"] == ["is.null"] && server.query("events")["kind"] == ["eq.race"])
        #expect(try sent(server, "PATCH")["activity_id"] is NSNull)
    }

    @Test("a change sends only what was changed, so what the agent set meanwhile stays")
    func onlyChanged() async throws {
        let server = StubServer()
        server.route("events", 200, #"[{"id":"x"}]"#)
        var race = Self.race
        race.ascentM = nil
        race.eventOn = "2027-06-12"
        try await makeReads(server).saveRace(race, was: Self.race, isNew: false)
        let body = try sent(server, "PATCH")
        #expect(Set(body.keys) == ["event_on", "ascent_m"] && body["ascent_m"] is NSNull)
        // Nothing changed is nothing to send.
        try await makeReads(server).saveRace(race, was: race, isNew: false)
        #expect(server.requests.count == 1)
    }

    @Test("a race is taken away by its stamp alone, and done already is done; a refusal and no connection are said")
    func remove() async throws {
        let server = StubServer()
        try await makeReads(server).removeRace(id: "e1")
        #expect(try Set(sent(server, "PATCH").keys) == ["discarded_at"] && server.query("events")["id"] == ["eq.e1"])
        server.route("events", 400, #"{"code":"23514","message":"violates check constraint"}"#)
        await #expect(throws: RaceWriteError("The server does not take one of these values.")) { try await makeReads(server).saveRace(Self.race, isNew: false) }
        server.offline = true
        await #expect(throws: RaceWriteError.self) { try await makeReads(server).removeRace(id: "e1") }
    }

    /// native/fixtures/race-writes.json is what scripts/race-write-replay.test.mjs
    /// sends to the real schema, so it must be what the app sends.
    @Test("the bodies are the ones replayed against the schema")
    func fixture() async throws {
        struct Step: Decodable { var insert: RaceEvent?; var update: RaceEvent? }
        struct File: Decodable { var steps: [Step] }
        var url = URL(fileURLWithPath: #filePath)
        for _ in 0..<4 { url.deleteLastPathComponent() }
        let data = try Data(contentsOf: url.appendingPathComponent("fixtures/race-writes.json"))
        let steps = try JSONDecoder().decode(File.self, from: data).steps
        let raw = try #require((JSONSerialization.jsonObject(with: data) as? [String: Any])?["steps"] as? [[String: Any]])
        #expect(steps.count == 3)
        for (step, was) in zip(steps, raw) {
            let race = try #require(step.insert ?? step.update), isNew = step.insert != nil
            let server = StubServer()
            server.route("events", 200, #"[{"id":"x"}]"#)
            try await makeReads(server).saveRace(race, isNew: isNew)
            let body = try sent(server, isNew ? "POST" : "PATCH"), file = try #require(was[isNew ? "insert" : "update"] as? [String: Any])
            #expect(body as NSDictionary == file as NSDictionary)
        }
    }
}
