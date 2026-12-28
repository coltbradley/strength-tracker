import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
@testable import StrengthReads

func scratchFolder() -> URL {
    FileManager.default.temporaryDirectory.appendingPathComponent("strength-cache-\(UUID().uuidString)", isDirectory: true)
}

private final class Clock: @unchecked Sendable {
    private let lock = NSLock()
    private var value: Date
    init(_ t: TimeInterval) { value = Date(timeIntervalSince1970: t) }
    var now: Date { lock.lock(); defer { lock.unlock() }; return value }
    func advance(_ s: TimeInterval) { lock.lock(); value += s; lock.unlock() }
}

@Suite("Account cache (B-3)")
struct AccountCacheTests {
    @Test("the same account finds its saved reads after a relaunch")
    func survivesRelaunch() throws {
        let folder = scratchFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let at = Date()
        try AccountCache(directory: folder).open(owner: "a").put("mac:season", Data("x".utf8), at: at)
        let got = try #require(try AccountCache(directory: folder).open(owner: "a").get("mac:season"))
        #expect(got.0 == Data("x".utf8) && got.1 == at)
    }

    @Test("freeing the room keeps the account's marker, and its open reads go on saving")
    func freed() throws {
        let folder = scratchFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = AccountCache(directory: folder)
        try cache.removeEntries() // Nothing there yet.
        let store = try cache.open(owner: "a")
        try store.put("mac:season", Data("x".utf8), at: Date())
        try cache.removeEntries()
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["owner"])
        #expect(try store.get("mac:season") == nil)
        try store.put("mac:season", Data("y".utf8), at: Date())
        #expect(try store.get("mac:season")?.0 == Data("y".utf8))
        #expect(try cache.open(owner: "b").get("mac:season") == nil)
    }

    @Test("a second account finds nothing of the first's, and no file of it is left")
    func secondAccount() async throws {
        let folder = scratchFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = AccountCache(directory: folder)
        let server = StubServer()
        server.route("v_live_activities", 200, "[\(PostgRESTEnduranceReadsTests.run)]")
        server.route("activity_routes", 200, #"[{"segments":["_p~iF~ps|U_ulLnnqC"],"km_markers":[],"trim_radius_m":200}]"#)
        server.route("rpc/app_tz", 200, #""UTC""#)

        let first = makeReads(server, cache: try cache.open(owner: "a"))
        _ = await first.history(limit: nil)
        _ = await first.liftTrends(weeks: 26)
        _ = await first.season()
        _ = await first.calendar(from: "2026-12-01", to: "2026-12-14")
        _ = await first.activities(limit: 200)
        _ = await first.activity(id: "a1")
        _ = await first.wellness(since: "2026-11-11", weighedSince: "2026-11-10T00:00:00Z")
        let saved = try FileManager.default.contentsOfDirectory(atPath: folder.path)
        #expect(saved.count == 8) // seven reads and the marker

        server.offline = true
        #expect(await first.activity(id: "a1")?.value.route != nil)

        let second = makeReads(server, cache: try cache.open(owner: "b"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path) == ["owner"])
        #expect(await second.history(limit: nil) == nil)
        #expect(await second.liftTrends(weeks: 26) == nil)
        #expect(await second.season() == nil)
        #expect(await second.calendar(from: "2026-12-01", to: "2026-12-14") == nil)
        #expect(await second.activities(limit: 200) == nil)
        #expect(await second.activity(id: "a1") == nil)
        #expect(await second.wellness(since: "2026-11-11", weighedSince: "2026-11-10T00:00:00Z") == nil)
        // And the first account, coming back, does not find what it once saved.
        #expect(await makeReads(server, cache: try cache.open(owner: "a")).season() == nil)
    }

    @Test("a read still running when the account changes neither saves into nor reads the new cache")
    func lateAnswer() throws {
        let folder = scratchFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let cache = AccountCache(directory: folder)
        let first = try cache.open(owner: "a")
        let second = try cache.open(owner: "b")
        try first.put("mac:season", Data("a's".utf8), at: Date())
        #expect(try second.get("mac:season") == nil)
        try second.put("mac:season", Data("b's".utf8), at: Date())
        #expect(try first.get("mac:season") == nil)
        #expect(try second.get("mac:season")?.0 == Data("b's".utf8))
    }

    @Test("clearing deletes the folder; a late answer does not bring it back")
    func clear() throws {
        let folder = scratchFolder()
        let cache = AccountCache(directory: folder)
        let store = try cache.open(owner: "a")
        try store.put("mac:season", Data("x".utf8), at: Date())
        try cache.clear()
        try store.put("mac:season", Data("x".utf8), at: Date())
        #expect(!FileManager.default.fileExists(atPath: folder.path))
        try cache.clear() // nothing to clear is fine
    }

    @Test("entries with no readable owner are deleted, not adopted")
    func noMarker() throws {
        let folder = scratchFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        try AccountCache(directory: folder).open(owner: "a").put("k", Data("x".utf8), at: Date())
        try FileManager.default.removeItem(at: folder.appendingPathComponent("owner"))
        #expect(try AccountCache(directory: folder).open(owner: "a").get("k") == nil)
    }

    @Test("entries past 90 days, and unreadable ones, go at the next open")
    func pruned() throws {
        let folder = scratchFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let clock = Clock(1_000_000)
        let cache = AccountCache(directory: folder, now: { clock.now })
        try cache.open(owner: "a").put("old", Data("x".utf8), at: clock.now)
        clock.advance(80 * 86_400)
        let store = try cache.open(owner: "a")
        #expect(try store.get("old") != nil)
        try store.put("new", Data("y".utf8), at: clock.now)
        try Data("junk".utf8).write(to: folder.appendingPathComponent("00.entry"))
        clock.advance(20 * 86_400)
        let later = try cache.open(owner: "a")
        #expect(try later.get("old") == nil)
        #expect(try later.get("new") != nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 2)
    }

    @Test("a key cannot name a file outside the folder")
    func hostileKey() throws {
        let folder = scratchFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = try AccountCache(directory: folder).open(owner: "a")
        try store.put("../../x/y", Data("x".utf8), at: Date())
        #expect(try store.get("../../x/y") != nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 2)
    }

    @Test("reads never go through a URL cache or cookie store of their own")
    func noSideCache() {
        let c = PostgRESTAnalysisReads.session.configuration
        #expect(c.urlCache == nil)
        #expect(c.requestCachePolicy == .reloadIgnoringLocalCacheData)
    }
}

@Suite("Read fixes (B-2, B-4, B-5)")
struct ReadFixTests {
    /// Answers `sessions` from `total` rows, honouring limit and offset, and
    /// echoes a row for every id asked for in the other tables.
    final class HistoryServer: @unchecked Sendable {
        let total: Int
        var cap = Int.max
        var failAtOffset: Int?
        /// A session that starts after the first page is read.
        var insertAfterFirstPage = false
        private let lock = NSLock()
        private(set) var offsets: [Int] = []
        private(set) var longestURL = 0
        init(total: Int) { self.total = total }

        static func uuid(_ n: Int) -> String { String(format: "00000000-0000-4000-8000-%012d", n) }

        func answer(_ req: URLRequest) throws -> (Data, Int) {
            lock.lock(); defer { lock.unlock() }
            longestURL = max(longestURL, req.url!.absoluteString.utf8.count)
            let items = URLComponents(url: req.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
            func value(_ n: String) -> String { items.first { $0.name == n }?.value ?? "" }
            func ids(_ n: String) -> [String] {
                value(n).split(whereSeparator: { "(),\"".contains($0) }).map(String.init).filter { $0 != "in." }
            }
            let rows: [String]
            switch req.url!.lastPathComponent {
            case "sessions":
                let offset = Int(value("offset"))!, limit = min(Int(value("limit"))!, cap)
                offsets.append(offset)
                if offset == failAtOffset { throw URLError(.networkConnectionLost) }
                var all = (0..<total).map { total - $0 }
                if insertAfterFirstPage, offset > 0 { all.insert(total + 1, at: 0) }
                rows = all.dropFirst(offset).prefix(limit).map {
                    #"{"id":"\#(Self.uuid($0))","planned_workout_id":"\#(Self.uuid($0))","started_at":"2026-12-03T17:00:00+00:00","ended_at":null,"session_rpe":null}"#
                }
            case "v_session_set_counts":
                rows = ids("session_id").map { #"{"session_id":"\#($0)","total_sets":9,"working_sets":6}"# }
            default:
                rows = ids("id").map { #"{"id":"\#($0)","program_id":"p","day_index":0,"label":"L","scheduled_date":null,"skipped_at":null,"exercise_count":1}"# }
            }
            return (Data("[\(rows.joined(separator: ","))]".utf8), 200)
        }

        func reads(_ cache: ReadCacheStore = InMemoryReadCache()) -> PostgRESTAnalysisReads {
            PostgRESTAnalysisReads(
                config: PostgRESTConfig(url: URL(string: "https://example.invalid")!, anonKey: "anon-placeholder"),
                accessToken: { "t" }, cache: cache, send: { try self.answer($0) })
        }
    }

    @Test("every session is read, with an exact, a partial and no last page", arguments: [
        (0, [0]), (1, [0, 1]), (999, [0, 999]), (1_000, [0, 1_000]), (1_001, [0, 1_000, 1_001]), (2_000, [0, 1_000, 2_000]),
    ])
    func historyPages(total: Int, offsets: [Int]) async throws {
        let server = HistoryServer(total: total)
        let got = try #require(await server.reads().history(limit: nil))
        #expect(got.stale == nil)
        #expect(got.value.sessions.map(\.id) == (0..<total).map { HistoryServer.uuid(total - $0) })
        // Counts and labels for every session, in the sessions' order.
        #expect(got.value.setCounts.map(\.sessionId) == got.value.sessions.map(\.id))
        #expect(Set(got.value.days.map(\.id)) == Set(got.value.sessions.compactMap(\.plannedWorkoutId)))
        #expect(server.offsets == offsets)
        #expect(server.longestURL < 2_600)
    }

    @Test("a server row cap below the page size does not end the history early")
    func historyCapped() async throws {
        let server = HistoryServer(total: 700)
        server.cap = 300
        #expect(await server.reads().history(limit: nil)?.value.sessions.count == 700)
        #expect(server.offsets == [0, 300, 600, 700])
    }

    @Test("a session started while paging does not show another one twice")
    func historyShifts() async throws {
        let server = HistoryServer(total: 1_500)
        server.insertAfterFirstPage = true
        let ids = try #require(await server.reads().history(limit: nil)).value.sessions.map(\.id)
        #expect(ids.count == 1_500 && Set(ids).count == 1_500)
    }

    @Test("a failed page serves the last whole history, never part of a new one")
    func historyFails() async throws {
        let cache = InMemoryReadCache()
        _ = await HistoryServer(total: 10).reads(cache).history(limit: nil)
        let bad = HistoryServer(total: 1_500)
        bad.failAtOffset = 1_000
        let got = try #require(await bad.reads(cache).history(limit: nil))
        #expect(got.stale == .offline)
        #expect(got.value.sessions.count == 10)
    }

    @Test("the trends cache is found again later, and one window is one entry")
    func trendsKey() async throws {
        let folder = scratchFolder()
        defer { try? FileManager.default.removeItem(at: folder) }
        let clock = Clock(1_796_000_000)
        let cache = try AccountCache(directory: folder, now: { clock.now }).open(owner: "a")
        let server = StubServer()
        server.route("v_session_best_e1rm", 200, #"[{"exercise_id":"Squat","session_id":"s1","performed_at":"2026-11-01T10:00:00+00:00","best_e1rm_kg":140}]"#)
        let reads = PostgRESTAnalysisReads(
            config: PostgRESTConfig(url: URL(string: "https://example.invalid")!, anonKey: "anon-placeholder"),
            accessToken: { "t" }, cache: cache, send: server.send, now: { clock.now })
        for _ in 0..<5 {
            #expect(await reads.liftTrends(weeks: 26)?.stale == nil)
            clock.advance(3_607)
        }
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.path).count == 2)
        server.offline = true
        let served = try #require(await reads.liftTrends(weeks: 26))
        #expect(served.stale == .offline && served.value.points.count == 1)
        #expect(await reads.liftTrends(weeks: 12) == nil) // another window is another entry
    }

    @Test("the account's zone comes from app_tz, and the saved one serves offline")
    func zone() async throws {
        let server = StubServer()
        let reads = makeReads(server)
        server.route("app_tz", 200, #""Pacific/Auckland""#)
        #expect(await reads.accountTimeZone()?.value == "Pacific/Auckland")
        let request = try #require(server.requests.first)
        #expect(request.url?.absoluteString == "https://example.invalid/rest/v1/rpc/app_tz")
        #expect(request.httpMethod == "GET")
        server.offline = true
        let served = try #require(await reads.accountTimeZone())
        #expect(served.value == "Pacific/Auckland" && served.stale == .offline)
    }

    @Test("many activities ask for their copies in short requests")
    func copiesInChunks() async throws {
        let server = StubServer()
        _ = try await makeReads(server).copies(of: (0..<200).map(HistoryServer.uuid))
        #expect(server.requests.count == 4)
        #expect(server.requests.allSatisfy { $0.url!.absoluteString.utf8.count < 2_600 })
    }
}
