import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import StrengthReads

@Suite("PostgREST adaptation proposals")
struct PostgRESTAdaptationReadsTests {
    func reads(_ server: StubServer, cache: ReadCacheStore = InMemoryReadCache()) -> PostgRESTAnalysisReads {
        makeReads(server, cache: cache, token: { subToken })
    }

    let row = #"[{"proposal_id":"a1","kind":"deload","modality":"strength","exercise_id":null,"starts_on":"2026-12-29","ends_on":"2027-01-04","change":{"volume_pct":-40,"intensity":"held"},"explanation":"Two flat weeks.","evidence":{"as_of":"2026-12-27","items":[{"id":"x","n":1},{"id":"y"}],"cited":["x"]},"guardrail":{"status":"not_evaluated"}}]"#

    @Test("what waits is read for the signed-in user, without what is over, and is saved as it came")
    func waiting() async throws {
        let server = StubServer(), cache = InMemoryReadCache()
        server.route("v_adaptation_proposals", 200, row)
        let got = try #require(await reads(server, cache: cache).adaptations())
        #expect(got.stale == nil && got.value.first?.change == .init(volumePct: -40, intensity: "held"))
        #expect(got.value.first?.evidence == .init(asOf: "2026-12-27", count: 2) && got.value.first?.guardrail?.status == "not_evaluated")
        #expect(server.query("v_adaptation_proposals")["user_id"] == ["eq.user-1"] && server.query("v_adaptation_proposals")["stale"] == ["is.false"])
        server.offline = true
        let saved = try #require(await reads(server, cache: cache).adaptations())
        #expect(saved.stale == .offline && saved.value == got.value)
    }

    @Test("a yes and a no each set their one column, only while it still waits")
    func answers() async throws {
        let server = StubServer()
        server.route("adaptation_proposals", 200, #"[{"id":"a1"}]"#)
        for (accept, column) in [(true, "confirmed_at"), (false, "dismissed_at")] {
            try await reads(server).decideAdaptation(id: "a1", accept: accept)
            let sent = try #require(server.requests.last)
            #expect(sent.httpMethod == "PATCH")
            let body = try #require(sent.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: String])
            #expect(Array(body.keys) == [column])
            let q = server.query("adaptation_proposals")
            #expect(q["id"] == ["eq.a1"] && q["confirmed_at"] == ["is.null"] && q["dismissed_at"] == ["is.null"])
        }
    }

    @Test("an answer that did not land is never taken for one that did")
    func refused() async {
        let server = StubServer()
        server.route("adaptation_proposals", 200, "[]")
        await #expect(throws: RunningPlanError.refused("This no longer waits for an answer.")) { try await reads(server).decideAdaptation(id: "a1", accept: true) }
        server.route("adaptation_proposals", 400, #"{"code":"23514","message":"this proposal's window ended on 2026-12-27; it can only be dismissed"}"#)
        await #expect(throws: RunningPlanError.refused("This proposal's window ended on 2026-12-27; it can only be dismissed.")) {
            try await reads(server).decideAdaptation(id: "a1", accept: true)
        }
        server.offline = true
        await #expect(throws: RunningPlanError.offline) { try await reads(server).decideAdaptation(id: "a1", accept: true) }
    }

    @Test("the picture alone is one request, and the facts of a lift to watch are read")
    func picture() async throws {
        let server = StubServer()
        let watch = pictureJSON().replacingOccurrences(of: #""params":{}"#, with: #""params":{"lift":"Barbell Squat","exercise_id":"sq","flag_kind":"e1rm_down","latest_on":"2026-12-07","load_kg":140}"#)
        server.route("training_picture_today", 200, watch)
        let got = try #require(await reads(server).picture())
        #expect(server.tables == ["training_picture_today"])
        #expect(got.value.verdict.params == VerdictFacts(flagKind: "e1rm_down", latestOn: "2026-12-07", lift: "Barbell Squat", exerciseId: "sq"))
    }

    @Test("the demo's proposal waits until it is answered, once")
    func demo() async throws {
        let demo = FixtureAdaptations(today: "2026-12-28")
        let id = try #require(await demo.waiting.first?.id)
        try await demo.decide(id)
        #expect(await demo.waiting.isEmpty)
        await #expect(throws: RunningPlanError.self) { try await demo.decide(id) }
    }
}
