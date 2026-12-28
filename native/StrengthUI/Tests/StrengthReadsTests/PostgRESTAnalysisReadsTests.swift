import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import StrengthReads

/// A stubbed PostgREST: answers by table name and records every request.
final class StubServer: @unchecked Sendable {
    private let lock = NSLock()
    private var routes: [String: (Int, String)] = [:]
    private(set) var requests: [URLRequest] = []
    var offline = false
    /// A column this server's database does not have yet.
    var lacks: String?

    func route(_ table: String, _ status: Int = 200, _ body: String) {
        lock.lock(); defer { lock.unlock() }
        routes[table] = (status, body)
    }

    var tables: [String] {
        lock.lock(); defer { lock.unlock() }
        return requests.map { $0.url!.lastPathComponent }
    }

    func query(_ table: String) -> [String: [String]] {
        lock.lock(); defer { lock.unlock() }
        guard let r = requests.last(where: { $0.url!.lastPathComponent == table }),
              let items = URLComponents(url: r.url!, resolvingAgainstBaseURL: false)?.queryItems
        else { return [:] }
        return Dictionary(grouping: items, by: \.name).mapValues { $0.compactMap(\.value) }
    }

    var send: HTTPSend {
        { [self] req in try self.answer(req) }
    }

    private func answer(_ req: URLRequest) throws -> (Data, Int) {
        lock.lock(); defer { lock.unlock() }
        requests.append(req)
        if offline { throw URLError(.notConnectedToInternet) }
        let table = req.url!.lastPathComponent
        // A routed body is the whole result: any page past the first is empty.
        let offset = URLComponents(url: req.url!, resolvingAgainstBaseURL: false)?
            .queryItems?.first { $0.name == "offset" }?.value.flatMap(Int.init) ?? 0
        if let lacks, req.url!.query!.contains(lacks) { return (Data(#"{"code":"42703","message":"column does not exist"}"#.utf8), 400) }
        if offset > 0 { return (Data("[]".utf8), 200) }
        guard let (status, body) = routes[table] else { return (Data("[]".utf8), 200) }
        return (Data(body.utf8), status)
    }
}

func makeReads(_ server: StubServer, cache: ReadCacheStore = InMemoryReadCache(),
               token: @escaping @Sendable () async throws -> String = { "user-token" }) -> PostgRESTAnalysisReads {
    PostgRESTAnalysisReads(
        config: PostgRESTConfig(url: URL(string: "https://example.invalid")!, anonKey: "anon-placeholder"),
        accessToken: token, cache: cache, send: server.send,
        now: { Date(timeIntervalSince1970: 1_000) }
    )
}

@Suite("PostgREST analysis reads")
struct PostgRESTAnalysisReadsTests {
    @Test("in.() quotes every value so commas and quotes stay inside one id")
    func inListQuoting() {
        #expect(PostgRESTAnalysisReads.inList(["a", "b,c", "d\"e"]) == #"in.("a","b,c","d\"e")"#)
    }

    @Test("history reads sessions, then counts and day labels for exactly those sessions")
    func historyReads() async throws {
        let server = StubServer()
        server.route("sessions", 200, #"[{"id":"s1","planned_workout_id":"pw1","started_at":"2026-12-03T17:00:00+00:00","ended_at":null,"session_rpe":"7.5"}]"#)
        server.route("v_session_set_counts", 200, #"[{"session_id":"s1","total_sets":9,"working_sets":6}]"#)
        server.route("v_plan_workouts", 200, #"[{"id":"pw1","program_id":"p1","day_index":0,"label":"Lower","scheduled_date":"2026-12-03","skipped_at":null,"exercise_count":4}]"#)

        let got = try #require(await makeReads(server).history(limit: 20))
        #expect(got.stale == nil)
        #expect(got.value.sessions.first?.sessionRpe == 7.5)
        #expect(got.value.setCounts == [SessionSetCount(sessionId: "s1", totalSets: 9, workingSets: 6)])
        #expect(got.value.days.first?.label == "Lower")
        #expect(server.tables == ["sessions", "v_session_set_counts", "v_plan_workouts"])
        #expect(server.query("sessions")["discarded_at"] == ["is.null"])
        #expect(server.query("sessions")["limit"] == ["20"])
        #expect(server.query("v_session_set_counts")["session_id"] == [#"in.("s1")"#])
        #expect(server.requests.allSatisfy { $0.value(forHTTPHeaderField: "Authorization") == "Bearer user-token" })
    }

    @Test("no sessions: one request, an empty page, not an error")
    func historyEmpty() async throws {
        let server = StubServer()
        server.route("sessions", 200, "[]")
        let got = try #require(await makeReads(server).history(limit: 5))
        #expect(got.value == HistoryPage(sessions: [], setCounts: [], days: []))
        #expect(server.tables == ["sessions"])
    }

    @Test("no answer and nothing cached is nil; with a cache it is served as offline")
    func offline() async throws {
        let server = StubServer()
        let cache = InMemoryReadCache()
        let reads = makeReads(server, cache: cache)
        server.offline = true
        #expect(await reads.season() == nil)

        server.offline = false
        server.route("training_plans", 200, "[]")
        let fresh = try #require(await reads.season())
        #expect(fresh.stale == nil && fresh.value.plan == nil)

        server.offline = true
        let served = try #require(await reads.season())
        #expect(served.stale == .offline)
        #expect(served.fetchedAt == Date(timeIntervalSince1970: 1_000))
    }

    /// Every suite's reads raise the one count, so only its rising can be told here.
    @Test("a read with no fresh answer, and a write, unsettle what was read before")
    func unsettled() async throws {
        let server = StubServer(), reads = makeReads(server)
        server.offline = true
        var before = Unsettled.count
        _ = await reads.season()
        #expect(Unsettled.count > before)
        server.offline = false
        server.route("adaptation_proposals", 200, #"[{"id":"a1"}]"#)
        before = Unsettled.count
        try await reads.decideAdaptation(id: "a1", accept: false)
        #expect(Unsettled.count >= before + 2, "before it was sent, and after its answer")
    }

    @Test("the saved copy is read without asking the server, and is nil when nothing was saved")
    func savedCopy() async throws {
        let server = StubServer(), cache = InMemoryReadCache()
        let reads = makeReads(server, cache: cache)
        server.route("training_plans", 200, "[]")
        #expect(await SavedCopy.of { await reads.season() } == nil, "it did not ask")
        _ = await reads.season()
        server.route("training_plans", 401, #"{"message":"JWT expired"}"#)
        let saved = try #require(await SavedCopy.of { await reads.season() })
        #expect(saved.stale == nil && saved.value.plan == nil)
        #expect(await reads.season()?.stale == .refused("JWT expired"), "the next read asks again")
    }

    @Test("an answered error is 'refused' with the server's message, never 'offline'")
    func refused() async throws {
        let server = StubServer()
        let cache = InMemoryReadCache()
        let reads = makeReads(server, cache: cache)
        server.route("training_plans", 200, "[]")
        _ = await reads.season()
        server.route("training_plans", 401, #"{"message":"JWT expired"}"#)
        let got = try #require(await reads.season())
        #expect(got.stale == .refused("JWT expired"))
    }

    @Test("a body that does not decode is refused, not offline")
    func unreadable() async throws {
        let server = StubServer()
        let cache = InMemoryReadCache()
        let reads = makeReads(server, cache: cache)
        server.route("v_session_best_e1rm", 200, "[]")
        _ = await reads.liftTrends(weeks: 26)
        server.route("v_session_best_e1rm", 200, #"{"not":"a list"}"#)
        let got = try #require(await reads.liftTrends(weeks: 26))
        #expect(got.stale == .refused("unreadable response from v_session_best_e1rm"))
    }

    @Test("no session token is refused as 'not signed in'; a network failure fetching it is offline")
    func tokenFailures() async throws {
        struct NoSession: Error {}
        let server = StubServer()
        let cache = InMemoryReadCache()
        server.route("training_plans", 200, "[]")
        _ = await makeReads(server, cache: cache).season()

        let signedOut = try #require(await makeReads(server, cache: cache, token: { throw NoSession() }).season())
        #expect(signedOut.stale == .refused("not signed in"))
        let noNetwork = try #require(await makeReads(server, cache: cache, token: { throw URLError(.timedOut) }).season())
        #expect(noNetwork.stale == .offline)
    }

    @Test("lift trends: numeric e1RM as a string decodes; names fetched for the points' exercises only")
    func trends() async throws {
        let server = StubServer()
        server.route("v_session_best_e1rm", 200, #"""
        [{"exercise_id":"Squat","session_id":"s1","performed_at":"2026-11-01T10:00:00+00:00","best_e1rm_kg":"142.5"},
         {"exercise_id":"Bench","session_id":"s1","performed_at":"2026-11-01T10:00:00+00:00","best_e1rm_kg":100}]
        """#)
        server.route("exercises", 200, #"[{"id":"Squat","name":"Squat"},{"id":"Bench","name":"Bench"}]"#)
        let got = try #require(await makeReads(server).liftTrends(weeks: 26))
        #expect(got.value.points.map(\.bestE1rmKg) == [142.5, 100])
        #expect(server.query("exercises")["id"] == [#"in.("Bench","Squat")"#])
        #expect(server.query("v_session_best_e1rm")["performed_at"] == ["gte.1969-07-03T00:16:40Z"])
    }

    @Test("season: the live plan, its phases by position and the server's phase state")
    func season() async throws {
        let server = StubServer()
        server.route("training_plans", 200, #"[{"id":"tp","objective":"Get strong","starts_on":"2026-10-01","ends_on":"2027-03-01","confirmed_at":null,"lead":"strength"}]"#)
        server.route("plan_phases", 200, #"[{"id":"ph","position":0,"name":"Base","kind":"base","modality":"running","starts_on":"2026-10-01","ends_on":"2026-12-31","focus":null,"sessions_per_week":3}]"#)
        server.route("v_phase_state", 200, #"[{"track":"running","phase_id":"ph","phase_name":"Base","phase_started_on":"2026-10-01","current_ends_on":"2026-12-31","days_in_phase":60}]"#)
        let got = try #require(await makeReads(server).season())
        #expect(got.value.plan?.id == "tp")
        #expect(got.value.phases.count == 1)
        #expect(got.value.state.first?.daysInPhase == 60)
        #expect(server.query("training_plans")["superseded_at"] == ["is.null"])
        #expect(server.query("plan_phases")["plan_id"] == ["eq.tp"])
        #expect(server.query("v_phase_state")["plan_id"] == ["eq.tp"])
    }

    @Test("calendar: confirmed live programs only, the date range, and done = an ended session")
    func calendar() async throws {
        let server = StubServer()
        server.route("programs", 200, #"[{"id":"p1"}]"#)
        server.route("v_plan_workouts", 200, #"[{"id":"pw1","program_id":"p1","day_index":0,"label":null,"scheduled_date":"2026-12-02","skipped_at":null,"exercise_count":3}]"#)
        server.route("sessions", 200, #"[{"planned_workout_id":"pw1"},{"planned_workout_id":"pw1"}]"#)
        let got = try #require(await makeReads(server).calendar(from: "2026-12-01", to: "2026-12-14"))
        #expect(got.value.doneDayIds == ["pw1"])
        #expect(server.query("programs")["confirmed_at"] == ["not.is.null"])
        #expect(server.query("v_plan_workouts")["scheduled_date"] == ["gte.2026-12-01", "lte.2026-12-14"])
        #expect(server.query("sessions")["ended_at"] == ["not.is.null"])
    }
}

extension Cached: Equatable where T: Equatable {
    public static func == (a: Cached<T>, b: Cached<T>) -> Bool {
        a.value == b.value && a.fetchedAt == b.fetchedAt && a.stale == b.stale
    }
}

@Suite("Lift trend paging")
struct LiftTrendPagingTests {
    /// Answers v_session_best_e1rm from `total` rows, honouring limit/offset.
    final class PagedServer: @unchecked Sendable {
        let total: Int
        let failAtOffset: Int?
        /// The server's max-rows: never returns more than this per page.
        var cap = Int.max
        private let lock = NSLock()
        private(set) var offsets: [Int] = []
        init(total: Int, failAtOffset: Int? = nil) { self.total = total; self.failAtOffset = failAtOffset }

        func answer(_ req: URLRequest) throws -> (Data, Int) {
            lock.lock(); defer { lock.unlock() }
            let items = URLComponents(url: req.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
            guard req.url!.lastPathComponent == "v_session_best_e1rm" else { return (Data("[]".utf8), 200) }
            let limit = Int(items.first { $0.name == "limit" }?.value ?? "") ?? 0
            let offset = Int(items.first { $0.name == "offset" }?.value ?? "") ?? 0
            offsets.append(offset)
            if offset == failAtOffset { throw URLError(.networkConnectionLost) }
            let rows = (min(total, offset)..<min(total, offset + min(limit, cap))).map {
                #"{"exercise_id":"x","session_id":"s\#($0)","performed_at":"2026-11-01T10:00:00+00:00","best_e1rm_kg":\#($0)}"#
            }
            return (Data(("[" + rows.joined(separator: ",") + "]").utf8), 200)
        }
    }

    @Test("every page of the window is read, past one page")
    func readsAllPages() async throws {
        let server = PagedServer(total: 2_500)
        let reads = PostgRESTAnalysisReads(
            config: PostgRESTConfig(url: URL(string: "https://example.invalid")!, anonKey: "anon-placeholder"),
            accessToken: { "t" }, cache: InMemoryReadCache(), send: { try server.answer($0) }
        )
        let got = try #require(await reads.liftTrends(weeks: 26))
        #expect(got.stale == nil)
        #expect(got.value.points.count == 2_500)
        #expect(server.offsets == [0, 1_000, 2_000, 2_500])
    }

    @Test("a server row cap below the page size does not end the window early")
    func cappedServer() async throws {
        let server = PagedServer(total: 700)
        server.cap = 300
        let reads = PostgRESTAnalysisReads(
            config: PostgRESTConfig(url: URL(string: "https://example.invalid")!, anonKey: "anon-placeholder"),
            accessToken: { "t" }, cache: InMemoryReadCache(), send: { try server.answer($0) }
        )
        let got = try #require(await reads.liftTrends(weeks: 26))
        #expect(got.value.points.count == 700)
        #expect(server.offsets == [0, 300, 600, 700])
    }

    @Test("a failed page serves the previous cache, never a partial window")
    func failedPage() async throws {
        let cache = InMemoryReadCache()
        let good = PagedServer(total: 10)
        let config = PostgRESTConfig(url: URL(string: "https://example.invalid")!, anonKey: "anon-placeholder")
        _ = await PostgRESTAnalysisReads(config: config, accessToken: { "t" }, cache: cache, send: { try good.answer($0) })
            .liftTrends(weeks: 26)
        let bad = PagedServer(total: 1_500, failAtOffset: 1_000)
        let got = try #require(await PostgRESTAnalysisReads(config: config, accessToken: { "t" }, cache: cache, send: { try bad.answer($0) })
            .liftTrends(weeks: 26))
        #expect(got.stale == .offline)
        #expect(got.value.points.count == 10)
    }
}
