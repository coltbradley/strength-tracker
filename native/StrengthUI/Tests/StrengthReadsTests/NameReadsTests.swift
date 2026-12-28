import Foundation
import Testing
@testable import StrengthReads

@Suite("PostgREST reads for given names")
struct NameReadsTests {
    @Test("the workouts with a name of their own, and offline the last answer")
    func sessions() async throws {
        let server = StubServer()
        server.route("sessions", 200, #"[{"id":"s1","name":"Heavy day"}]"#)
        let reads = makeReads(server)
        #expect(await reads.sessionNames()?.value == ["s1": "Heavy day"])
        #expect(server.query("sessions")["name"] == ["not.is.null"])
        server.offline = true
        let kept = try #require(await reads.sessionNames())
        #expect(kept.stale == .offline && kept.value == ["s1": "Heavy day"])
    }

    @Test("what the watch called it; an activity without a title is not one that is not known")
    func source() async throws {
        let server = StubServer()
        server.route("v_live_activities", 200, #"[{"source_name":"Morning Run"}]"#)
        #expect(await makeReads(server).sourceName(activity: "a")?.value == "Morning Run")
        server.route("v_live_activities", 200, #"[{"source_name":null}]"#)
        let none = try #require(await makeReads(server).sourceName(activity: "a"))
        #expect(none.value == nil)
        server.route("v_live_activities", 400, #"{"code":"42703","message":"column does not exist"}"#)
        #expect(await makeReads(server).sourceName(activity: "a") == nil)
    }
}
