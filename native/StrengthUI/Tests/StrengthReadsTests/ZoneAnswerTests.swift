import Foundation
import Testing
@testable import StrengthReads

@Suite("Answering a proposed threshold")
struct ZoneAnswerTests {
    @Test("a yes and a no are one stamp each, on a row that still waits")
    func answers() async throws {
        let s = StubServer()
        s.route("zone_sets", 200, #"[{"id":"z1"}]"#)
        for (yes, key) in [(true, "confirmed_at"), (false, "dismissed_at")] {
            try await makeReads(s).answerZoneProposal(id: "z1", isConfirmed: yes)
            let sent = try #require(s.requests.last), body = try JSONDecoder().decode([String: String].self, from: #require(sent.httpBody))
            #expect(sent.httpMethod == "PATCH" && Array(body.keys) == [key])
            #expect(s.query("zone_sets")["id"] == ["eq.z1"] && s.query("zone_sets")["confirmed_at"] == ["is.null"] && s.query("zone_sets")["dismissed_at"] == ["is.null"])
        }
    }

    @Test("answered before, refused and offline are each said")
    func refused() async {
        let s = StubServer()
        s.route("zone_sets", 200, "[]")
        await #expect(throws: ZoneAnswerError("This proposal was already answered, or taken back.")) { try await makeReads(s).answerZoneProposal(id: "z1", isConfirmed: true) }
        s.route("zone_sets", 403, #"{"code":"42501"}"#)
        await #expect(throws: ZoneAnswerError.self) { try await makeReads(s).answerZoneProposal(id: "z1", isConfirmed: true) }
        s.offline = true
        await #expect(throws: ZoneAnswerError("No connection. Try again when you are online.")) { try await makeReads(s).answerZoneProposal(id: "z1", isConfirmed: true) }
    }

    @Test("a run is read with its power, whose it is and which watch; what waits is read by name")
    func power() async throws {
        let s = StubServer()
        s.route("v_live_activities", 200, #"[{"id":"a1","sport":"run","name":null,"started_at":"2026-12-01T18:05:00+00:00","elapsed_s":3600,"moving_s":null,"distance_m":"10300.0","source_device":"A watch"}]"#)
        s.route("activity_streams", 200, #"[{"activity_id":"a1","channel":"time","sample_count":2,"samples":[0,1]},{"activity_id":"a1","channel":"power","sample_count":2,"samples":[0,210],"power_source":"native"}]"#)
        s.route("v_zone_set_proposals", 200, #"[{"anchor":"critical_power"}]"#)
        let reads = makeReads(s), runs = try #require(await reads.fitnessRuns(since: nil)).value
        #expect(runs.map(\.device) == ["A watch"])
        let got = await reads.fitnessDigests(of: runs, digest: { run, _ in
            var d = FitnessDigest(id: run.id)
            d.power = .init(source: run.streams.first { $0.channel == "power" }?.powerSource, hearts: [], bests: [])
            return d
        }) { _, _ in }
        #expect(got.digests.first?.power?.source == "native")
        #expect(s.query("activity_streams")["channel"]?.first?.contains("power") == true)
        #expect(await reads.fitnessWaiting()?.value == ["critical_power"])
    }
}
