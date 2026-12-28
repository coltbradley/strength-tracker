import Foundation
import Testing
@testable import StrengthReads

@Suite("Reads for how a long run went")
struct RunStoryReadsTests {
    static func row(_ id: String, _ seconds: Int) -> String {
        #"{"id":"\#(id)","sport":"trail_run","name":"Long run","started_at":"2026-11-15T07:05:00+00:00","elapsed_s":\#(seconds),"moving_s":\#(seconds),"distance_m":"30000.0"}"#
    }

    @Test("a long run comes with its samples, what was said of it, and the signs of a strap")
    func long() async throws {
        let server = StubServer()
        server.route("v_live_activities", 200, "[\(Self.row("a1", 12_000))]")
        server.route("v_activity_annotations", 200, #"[{"activity_id":"a1","hr_source":"chest_strap","carbs_g":"120.0","carbs_g_per_h":36}]"#)
        server.route("activity_streams", 200, #"[{"channel":"rr","samples":[1],"sample_count":17000,"power_source":null}]"#)
        let run = try #require(await makeReads(server).longRun(id: "a1")).value
        #expect(run.isLong && !run.isRace && run.distanceM == 30_000)
        #expect(run.hrSource == "chest_strap" && run.carbsG == 120 && run.beats == 17_000 && !run.hasBalance)
        #expect(run.streams.count == 1)
        for request in server.requests where request.url!.path.hasSuffix("/activity_streams") {
            // The beats themselves are as many as all the rest: only their number is asked for.
            let text = request.url!.absoluteString.removingPercentEncoding!
            #expect(!text.contains("rr") || !text.contains("samples"))
        }
    }

    @Test("a short run costs two small reads, unless it was a race")
    func short() async throws {
        let server = StubServer()
        server.route("v_live_activities", 200, "[\(Self.row("a1", 2_400))]")
        let run = try #require(await makeReads(server).longRun(id: "a1")).value
        #expect(!run.isLong && Set(server.tables) == ["v_live_activities", "events"])
        let race = StubServer()
        race.route("v_live_activities", 200, "[\(Self.row("a1", 2_400))]")
        race.route("events", 200, #"[{"id":"e1"}]"#)
        #expect(try #require(await makeReads(race).longRun(id: "a1")).value.isLong)
        #expect(race.query("events")["kind"] == ["eq.race"] && race.query("events")["discarded_at"] == ["is.null"])
    }

    @Test("the ones before it are asked for without samples, and the plus of a time zone survives")
    func before() async throws {
        let server = StubServer()
        server.route("v_live_activities", 200, "[\(Self.row("a1", 12_000)),\(Self.row("a2", 9_000))]")
        server.route("v_activity_annotations", 200, #"[{"activity_id":"a2","hr_source":"wrist","carbs_g":null,"carbs_g_per_h":null}]"#)
        let runs = try #require(await makeReads(server).longRuns(before: "2026-12-01T07:00:00+00:00", limit: 8)).value
        #expect(runs.map(\.hrSource) == [nil, "wrist"])
        #expect(server.query("v_live_activities")["started_at"] == ["lt.2026-12-01T07:00:00+00:00"])
        #expect(server.requests[0].url!.absoluteString.contains("%2B00"))
        #expect(!server.tables.contains("activity_streams"))
    }

    @Test("what was worked out is kept")
    func kept() async throws {
        let reads = makeReads(StubServer())
        #expect(await reads.keptStory("1:a1") == nil)
        await reads.keepStory("1:a1", Data("{}".utf8))
        #expect(await reads.keptStory("1:a1") == Data("{}".utf8))
    }
}
