import Foundation
import Testing
@testable import StrengthReads

@Suite("PostgREST zone changes")
struct ZoneWritesTests {
    private let edit = ZoneEdit(id: "00000000-0000-4000-8000-000000000001", anchor: "aet_hr", method: "by_hand", input: ["bpm": 146, "zone_floor": 131])

    @Test("an edit is one call with the sender's own ids and the day")
    func edits() async throws {
        let server = StubServer()
        server.route("set_zone_sets", 200, "{}")
        try await makeReads(server).setZones([edit], from: "2026-12-01")
        let sent = try #require(server.requests.last)
        #expect(sent.httpMethod == "POST" && sent.url!.path == "/rest/v1/rpc/set_zone_sets")
        let body = try #require(JSONSerialization.jsonObject(with: sent.httpBody!) as? [String: Any]), set = try #require((body["p_sets"] as? [[String: Any]])?.first)
        #expect(body["p_starts_on"] as? String == "2026-12-01")
        #expect(set["id"] as? String == edit.id && set["method"] as? String == "by_hand" && (set["input"] as? [String: Double]) == edit.input)
    }

    @Test("a proposal is answered by the server's own check, and its reason is passed on")
    func answers() async throws {
        let server = StubServer()
        server.route("answer_zone_proposal", 204, "")
        for takes in [true, false] {
            try await makeReads(server).answerZoneProposal(id: "z", takes: takes)
            let sent = try #require(server.requests.last), body = try #require(JSONSerialization.jsonObject(with: sent.httpBody!) as? [String: Any])
            #expect(sent.httpMethod == "POST" && sent.url!.path == "/rest/v1/rpc/answer_zone_proposal")
            #expect(body["p_id"] as? String == "z" && body["p_takes"] as? Bool == takes && body.count == 2)
        }
        let why = "Zone 2 ends at 154 bpm. With a threshold heart rate of 160 bpm, zone 4 starts at 152 bpm, so nothing is left for zone 3."
        server.route("answer_zone_proposal", 400, #"{"code":"23514","message":"\#(why)"}"#)
        await #expect(throws: ZoneWriteError(why)) { try await makeReads(server).answerZoneProposal(id: "z", takes: true) }
        server.offline = true
        await #expect(throws: ZoneWriteError("No connection. Your zones are as they were: try again when you are online.")) { try await makeReads(server).answerZoneProposal(id: "z", takes: false) }
    }

    @Test("the server's reason is passed on; anything else is not")
    func refused() async {
        let server = StubServer()
        server.route("set_zone_sets", 400, #"{"code":"23514","message":"There is no zone 3 left: zone 2 ends at 159 bpm, and zone 4 starts at 157 bpm."}"#)
        await #expect(throws: ZoneWriteError("There is no zone 3 left: zone 2 ends at 159 bpm, and zone 4 starts at 157 bpm.")) { try await makeReads(server).setZones([edit], from: "2026-12-01") }
        server.route("set_zone_sets", 500, #"{"message":"boom"}"#)
        await #expect(throws: ZoneWriteError("The server could not do that just now. Try again in a moment.")) { try await makeReads(server).setZones([edit], from: "2026-12-01") }
        server.offline = true
        await #expect(throws: ZoneWriteError("No connection. Your zones are as they were: try again when you are online.")) { try await makeReads(server).setZones([edit], from: "2026-12-01") }
    }
}
