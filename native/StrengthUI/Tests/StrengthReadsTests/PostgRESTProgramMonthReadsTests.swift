import Foundation
import Testing
@testable import StrengthReads

@Suite("PostgREST: what stands beside a month's lifting")
struct PostgRESTProgramMonthReadsTests {
    private func server() -> StubServer {
        let server = StubServer()
        server.route("v_live_activities", 200, "[\(PostgRESTEnduranceReadsTests.run)]")
        server.route("events", 200, #"[{"id":"e1","name":"Ridge Loop","event_on":"2026-12-27"}]"#)
        server.route("training_plans", 200, #"[{"id":"p1","confirmed_at":"2026-10-04T12:00:00+00:00"}]"#)
        server.route("plan_phases", 200, #"[{"id":"ph","position":0,"name":"Peak","kind":null,"modality":"strength","starts_on":"2026-12-14","ends_on":"2027-01-10","focus":null,"sessions_per_week":null,"block_lead":null,"exit_gates":null}]"#)
        return server
    }

    @Test("a month is one read of each thing, inside its own days")
    func month() async throws {
        let server = server()
        let got = try #require(await makeReads(server).monthBeside(from: "2026-11-30", to: "2027-01-03"))
        #expect(got.stale == nil && got.value.races.map(\.eventOn) == ["2026-12-27"] && got.value.phases.map(\.name) == ["Peak"])
        #expect(got.value.done.map(\.id) == ["a1"])
        // A page more at most, to see that there is none: never one read a week.
        #expect(server.tables.count <= 6 && server.tables.filter { $0 == "v_external_plan_sessions" }.count == 1)
        #expect(server.query("v_external_plan_sessions")["planned_on"] == ["gte.2026-11-30", "lte.2027-01-03"])
        #expect(server.query("events")["event_on"] == ["gte.2026-11-30", "lte.2027-01-03"])
        #expect(server.query("events")["kind"] == ["eq.race"] && server.query("events")["discarded_at"] == ["is.null"])
        // A day wider at both ends: no zone is more than that from UTC.
        #expect(server.query("v_live_activities")["started_at"] == ["gte.2026-11-29T00:00:00Z", "lt.2027-01-05T00:00:00Z"])
    }

    @Test("offline shows that month as it was saved, and no other")
    func offline() async throws {
        let server = server()
        let reads = makeReads(server)
        _ = await reads.monthBeside(from: "2026-11-30", to: "2027-01-03")
        server.offline = true
        let saved = try #require(await reads.monthBeside(from: "2026-11-30", to: "2027-01-03"))
        #expect(saved.stale == .offline && saved.value.races.count == 1)
        #expect(await reads.monthBeside(from: "2027-01-01", to: "2027-01-31") == nil)
    }

    @Test("a part that fails is not half a month")
    func refused() async {
        let server = server()
        server.route("events", 500, "{}")
        #expect(await makeReads(server).monthBeside(from: "2026-11-30", to: "2027-01-03") == nil)
    }
}
