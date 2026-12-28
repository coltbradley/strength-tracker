import Foundation
import Testing
@testable import StrengthReads

@Suite("PostgREST reads for On track")
struct PostgRESTOnTrackReadsTests {
    private func server(races: Int = 200) -> StubServer {
        let s = StubServer()
        s.route("v_live_activities", 200, #"[{"id":"r1","sport":"trail_run","started_at":"2026-12-01T07:00:00+00:00","elapsed_s":5400,"moving_s":"5000","distance_m":"14000.5","ascent_m":null,"descent_m":400}]"#)
        s.route("events", races, #"[{"id":"e1","name":"Pine 50","event_on":"2027-02-01","priority":"A","distance_km":"50.0","ascent_m":2100,"descent_m":null,"activity_id":null}]"#)
        s.route("sessions", 200, #"[{"started_at":"2026-12-02T17:00:00+00:00"}]"#)
        s.route("v_external_plan_sessions", 200, "[]")
        s.route("external_plans", 200, #"[{"unreadable":[{"item":"cut off","on":"2026-12-12"},{"item":"a note"}]}]"#)
        s.route("v_fuel_history", 200, #"[{"local_date":"2026-12-01","race":false,"carbs_g_per_h":"45.5"}]"#)
        s.route("training_plans", 200, #"[{"id":"p1"}]"#)
        s.route("plan_phases", 200, #"[{"id":"ph1","position":0,"name":"Base","modality":"running","starts_on":"2026-10-05","ends_on":"2027-01-03"}]"#)
        return s
    }

    @Test("everything there is, unknown kept as unknown, and only what counts")
    func reads() async throws {
        let s = server()
        let got = try #require(await makeReads(s, cache: InMemoryReadCache(), token: { subToken }).buildUp(today: "2026-12-08"))
        #expect(got.stale == nil)
        let d = got.value
        #expect(d.runs.first?.distanceM == 14_000.5 && d.runs.first?.ascentM == nil && d.runs.first?.movingS == 5_000)
        #expect(d.races.first?.distanceKm == 50 && d.races.first?.descentM == nil)
        #expect(d.lifts == ["2026-12-02T17:00:00+00:00"] && d.planUnread == ["2026-12-12", ""] && d.phases.map(\.id) == ["ph1"])
        #expect(d.fuel.first?.carbsGPerH == 45.5)
        #expect(s.query("events")["discarded_at"] == ["is.null"] && s.query("events")["kind"] == ["eq.race"])
        #expect(s.query("sessions")["discarded_at"] == ["is.null"] && s.query("sessions")["ended_at"] == ["not.is.null"])
        #expect(s.query("v_external_plan_sessions")["planned_on"] == ["gte.2026-10-27", "lte.2027-03-30"])
        #expect(s.query("training_plans")["confirmed_at"] == ["not.is.null"])
    }

    @Test("one refused part is a refusal, and the last whole answer stays")
    func refused() async throws {
        let cache = InMemoryReadCache()
        _ = await makeReads(server(), cache: cache, token: { subToken }).buildUp(today: "2026-12-08")
        let got = await makeReads(server(races: 500), cache: cache, token: { subToken }).buildUp(today: "2026-12-08")
        #expect(got?.value.races.count == 1 && got?.stale != nil)
    }
}
