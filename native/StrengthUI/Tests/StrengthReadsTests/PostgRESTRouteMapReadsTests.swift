import ErrorReports
import Foundation
import Testing
@testable import StrengthReads

@Suite("PostgREST reads for the map of every run and a planned run")
struct PostgRESTRouteMapReadsTests {
    static func routes(_ rows: String) -> String { "[\(rows)]" }
    static let a1 = #"{"activity_id":"a1","derived_at":"2026-12-01T00:00:00+00:00","segments":["_p~iF~ps|U_ulLnnqC"]}"#
    static let live = #"[{"id":"a2","sport":"trail_run","name":"Hills","started_at":"2026-12-02T07:00:00+00:00","distance_m":"9000.5"},{"id":"a1","sport":"run","name":null,"started_at":"2026-12-01T07:00:00+00:00","distance_m":null},{"id":"a0","sport":"treadmill_run","name":null,"started_at":"2026-11-01T07:00:00+00:00","distance_m":5000}]"#

    @Test("only counted activities with a route, each with its line; unknown distance stays unknown")
    func reads() async throws {
        let server = StubServer()
        server.route("activity_routes", 200, Self.routes(Self.a1 + #",{"activity_id":"gone","derived_at":"x","segments":["a"]}"#))
        server.route("v_live_activities", 200, Self.live)
        let got = try #require(await makeReads(server).recordedRoutes())
        #expect(got.stale == nil && got.value.map(\.id) == ["a1"])
        #expect(got.value[0].segments == ["_p~iF~ps|U_ulLnnqC"] && got.value[0].distanceM == nil)
        #expect(server.query("activity_routes")["activity_id"] == [#"in.("a1")"#], "a line nobody will draw is not fetched")
    }

    @Test("a refresh fetches only new and remade lines, and drops what is gone")
    func refresh() async throws {
        let server = StubServer(), cache = InMemoryReadCache()
        let reads = makeReads(server, cache: cache)
        server.route("activity_routes", 200, Self.routes(Self.a1))
        server.route("v_live_activities", 200, Self.live)
        _ = await reads.recordedRoutes()
        let first = server.requests.count
        _ = await reads.recordedRoutes()
        // Two pages of each list, and no lines.
        #expect(server.requests.count - first == 4)
        #expect(!server.requests.dropFirst(first).contains { $0.url!.query!.contains("segments") })

        // A larger privacy radius made the line again.
        server.route("activity_routes", 200, Self.routes(#"{"activity_id":"a1","derived_at":"2026-12-09T00:00:00+00:00","segments":["_p~iF~ps|U"]}"#))
        let remade = try #require(await reads.recordedRoutes())
        #expect(remade.value.map(\.segments) == [["_p~iF~ps|U"]])

        server.route("activity_routes", 200, "[]")
        #expect(await reads.recordedRoutes()?.value.isEmpty == true)
    }

    @Test("the light line is read, and the whole one only where there is no light one, or the server is older")
    func light() async throws {
        let server = StubServer()
        server.route("v_live_activities", 200, Self.live)
        server.route("activity_routes", 200, Self.routes(#"{"activity_id":"a1","derived_at":"x","light_segments":["_p~iF~ps|U"],"segments":["_p~iF~ps|U_ulLnnqC"]}"#))
        #expect(await makeReads(server).recordedRoutes()?.value.map(\.segments) == [["_p~iF~ps|U"]])
        #expect(!server.requests.contains { $0.url!.query!.contains(",segments") })

        server.route("activity_routes", 200, Self.routes(#"{"activity_id":"a1","derived_at":"x","light_segments":null,"segments":["_p~iF~ps|U_ulLnnqC"]}"#))
        #expect(await makeReads(server).recordedRoutes()?.value.map(\.segments) == [["_p~iF~ps|U_ulLnnqC"]])

        server.lacks = "light_segments"
        let older = try #require(await makeReads(server).recordedRoutes())
        #expect(older.stale == nil && older.value.map(\.segments) == [["_p~iF~ps|U_ulLnnqC"]])
    }

    @Test("offline serves the last whole answer; refused with nothing saved is no answer")
    func offline() async throws {
        let server = StubServer()
        let reads = makeReads(server)
        server.route("activity_routes", 500, #"{"message":"boom"}"#)
        #expect(await reads.recordedRoutes() == nil)
        server.route("activity_routes", 200, Self.routes(Self.a1))
        server.route("v_live_activities", 200, Self.live)
        _ = await reads.recordedRoutes()
        server.offline = true
        let got = try #require(await reads.recordedRoutes())
        #expect(got.stale == .offline && got.value.map(\.id) == ["a1"])
    }

    @Test("sign-out takes the saved lines with it")
    func signOut() async throws {
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("routes-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let account = AccountCache(directory: folder), server = StubServer()
        server.route("activity_routes", 200, Self.routes(Self.a1))
        server.route("v_live_activities", 200, Self.live)
        let reads = makeReads(server, cache: try account.open(owner: "one"))
        _ = await reads.recordedRoutes()
        try account.clear()
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        server.offline = true
        #expect(await reads.recordedRoutes() == nil)
    }

    @Test("a planned run asks for its own match, then for that activity")
    func match() async throws {
        let server = StubServer()
        server.route("v_planned_run_matches", 200, #"[{"activity_id":"a1","matched_by":"day"}]"#)
        server.route("v_live_activities", 200, "[\(PostgRESTEnduranceReadsTests.run)]")
        let got = try #require(await makeReads(server).finishedRun(for: "p1"))
        #expect(got.value.activity?.id == "a1" && got.value.matchedBy == "day" && got.value.zones == nil && got.value.hasBeats == false)
        #expect(server.query("activity_hr_zone_time") == ["p_activity": ["a1"]])
        #expect(server.query("v_planned_run_matches")["planned_effort_id"] == ["eq.p1"])
        #expect(server.query("v_live_activities")["id"] == ["eq.a1"])
        #expect(server.requests.allSatisfy { ($0.httpMethod ?? "GET") == "GET" })
    }

    @Test("no match is an answer")
    func noMatch() async throws {
        let server = StubServer()
        let got = try #require(await makeReads(server).finishedRun(for: "p1"))
        #expect(got.stale == nil && got.value.activity == nil)
        #expect(server.tables == ["v_planned_run_matches"])
    }
}
