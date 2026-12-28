import Foundation
import Testing
@testable import StrengthReads

@Suite("PostgREST running form reads")
struct PostgRESTRunFormReadsTests {
    static let run = #"{"id":"a1","sport":"run","started_at":"2026-12-01T18:05:00+00:00","distance_m":"10300.0"}"#
    static let digester: RunFormDigester = { run, streams in
        RunFormDigest(id: run.id, sport: run.sport, startedAt: run.startedAt, hasPod: false,
                      cells: [.init(grade: 4, speed: 11, v: 2.9, g: 0, means: ["cadence": .init(s: Double(streams.count), m: 170)])], slopes: [:])
    }

    @Test("a run's samples, whether beats were recorded, and what was said of the heart rate")
    func one() async throws {
        let server = StubServer()
        server.route("v_live_activities", 200, "[\(Self.run)]")
        server.route("activity_streams", 200, #"[{"activity_id":"a1","channel":"cadence","samples":[170,null,172]}]"#)
        server.route("v_activity_annotations", 200, #"[{"hr_source":"wrist"}]"#)
        let got = try #require(await makeReads(server).runForm(id: "a1")).value
        #expect(got.run?.distanceM == 10_300 && got.streams.first?.samples == [170, nil, 172] && got.hasBeats && got.hrSource == "wrist")
        // The beats themselves are never fetched, and no place is.
        #expect(!server.requests.contains { $0.url!.absoluteString.contains("samples") && $0.url!.absoluteString.contains("rr") })
        #expect(!server.tables.contains("activity_routes"))
    }

    @Test("no run has no samples to ask for")
    func notARun() async throws {
        let server = StubServer()
        server.route("v_live_activities", 200, "[\(Self.run.replacingOccurrences(of: #""run""#, with: #""ski""#))]")
        #expect(try #require(await makeReads(server).runForm(id: "a1")).value.run == nil)
        #expect(server.tables == ["v_live_activities"])
    }

    @Test("each earlier run is read once; after that its digest answers, also offline")
    func once() async throws {
        let server = StubServer(), cache = InMemoryReadCache()
        server.route("v_live_activities", 200, "[\(Self.run)]")
        server.route("activity_streams", 200, #"[{"activity_id":"a1","channel":"cadence","samples":[170]}]"#)
        let reads = makeReads(server, cache: cache)
        func ask(_ before: String? = "2026-12-05T00:00:00+00:00") async -> RunFormHistory? {
            await reads.earlierRunForms(sports: ["run", "track"], before: before, limit: 20, digest: Self.digester)
        }
        #expect(await ask()?.digests.map(\.id) == ["a1"])
        let query = server.query("v_live_activities")
        #expect(query["started_at"] == ["lt.2026-12-05T00:00:00+00:00"] && query["sport"] == [#"in.("run","track")"#])
        func samples() -> Int { server.requests.filter { $0.url!.absoluteString.contains("samples") }.count }
        #expect(samples() == 1)
        #expect(await ask() == RunFormHistory(digests: [Self.digester(FormRun(id: "a1", sport: "run", startedAt: "2026-12-01T18:05:00+00:00", distanceM: 1), [ActivityStream(channel: "cadence", samples: [170])])]))
        #expect(samples() == 1)
        server.offline = true
        // Another run was never asked about: what is kept answers, and says it may not be all.
        #expect(await ask("2026-12-06T00:00:00+00:00")?.isPartial == true)
        #expect(await ask("2026-11-01T00:00:00+00:00") == nil)
        #expect(await ask(nil)?.digests.count == 1)
    }

    @Test("a run whose samples do not come is left out and said to be")
    func partial() async throws {
        let server = StubServer()
        server.route("v_live_activities", 200, "[\(Self.run)]")
        // The list of runs with samples answers; the samples do not decode.
        server.route("activity_streams", 200, #"[{"activity_id":"a1"}]"#)
        let got = try #require(await makeReads(server).earlierRunForms(sports: ["run"], before: nil, limit: 20, digest: Self.digester))
        #expect(got.digests.isEmpty && got.isPartial)
    }
}
