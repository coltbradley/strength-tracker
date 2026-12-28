import Foundation
import Testing
@testable import StrengthReads

@Suite("PostgREST check-in reads")
struct PostgRESTCheckinReadsTests {
    @Test("one owner's rows from the day asked, without the note")
    func rows() async throws {
        let server = StubServer()
        server.route("v_checkins_local", 200, #"[{"id":"c1","recorded_at":"2026-12-27T07:40:00.123+00:00","energy":2,"tags":["slept_badly"]},{"id":"c2","recorded_at":"2026-12-27T12:00:00+00:00","energy":null,"tags":[]}]"#)
        let reads = makeReads(server)
        let got = try #require(await reads.checkins(ownerId: "u1", since: "2026-12-15"))
        #expect(got.stale == nil && got.value.map(\.energy) == [2, nil] && got.value.first?.tags == ["slept_badly"])
        let q = server.query("v_checkins_local")
        #expect(q["user_id"] == ["eq.u1"] && q["local_date"] == ["gte.2026-12-15"])
        #expect(q["select"] == ["id,recorded_at,energy,tags"])
        server.offline = true
        #expect(await reads.checkins(ownerId: "u1", since: "2026-12-15")?.stale == .offline)
    }
}
