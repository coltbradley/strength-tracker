import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import Testing
import Supabase
import StrengthStore
@testable import StrengthSync

private let config = SupabaseConfig(url: URL(string: "https://example.supabase.co")!, anonKey: "anon")

/// Scripted HTTP answers, in order. Requests made together are taken one at a
/// time, in whichever order they come; `byView` answers those by what they ask.
final class Script: @unchecked Sendable {
    private let lock = NSLock()
    var byView: [String: (Int, String)] = [:]
    var answers: [(Int, String)]
    var requests: [URLRequest] = []
    var waits: [Duration] = []
    init(_ answers: [(Int, String)]) { self.answers = answers }
    func load(_ r: URLRequest) async throws -> (Data, URLResponse) {
        let (status, body) = lock.withLock {
            requests.append(r)
            return byView[r.url!.lastPathComponent] ?? (answers.isEmpty ? (201, "") : answers.removeFirst())
        }
        if status == -1 { throw URLError(.notConnectedToInternet) }
        return (Data(body.utf8), HTTPURLResponse(url: r.url!, statusCode: status, httpVersion: nil, headerFields: nil)!)
    }
}

private let skew = #"{"code":"PGRST303","message":"JWT issued at future"}"#

private func setMutation() throws -> Mutation {
    let log = try MutationLog.inMemory(ownerId: "o")
    return try log.append([NewMutation(name: .voidSet, payload: SetVoidInsert(setId: "x"), sessionId: "s", entityId: "x")])[0]
}

private func transport(_ s: Script, token: @escaping HTTPClient.Token = { "t" },
                       refresh: @escaping @Sendable () async throws -> Void = {}) -> PostgRESTTransport {
    PostgRESTTransport(config: config, token: token, refresh: refresh, load: { try await s.load($0) },
                       wait: { d in s.waits.append(d) })
}

/// The count every page asks before it trusts what it read a moment ago. The
/// suites run side by side and share it, so only its rising can be told.
@Suite struct UnsettledTests {
    @Test func aWriteAndAFailedReadRaiseIt() async {
        let client = HTTPClient(anonKey: "anon", token: { "t" }, load: { try await Script([(-1, "")]).load($0) }, wait: { _ in })
        var write = URLRequest(url: config.url)
        write.httpMethod = "POST"
        var before = Unsettled.count
        _ = await client.send(write)
        #expect(Unsettled.count >= before + 2)
        before = Unsettled.count
        _ = await client.send(URLRequest(url: config.url))
        #expect(Unsettled.count > before)
    }
}

@Suite struct ClockSkewTests {
    @Test func recognisesOnlyTheIssuedAtFutureRefusal() {
        #expect(isClockSkew(message: "JWT issued at future", status: 401))
        #expect(isClockSkew(message: "token used before issued", status: nil))
        #expect(!isClockSkew(message: "JWT expired", status: 401))
        #expect(!isClockSkew(message: "JWT issued at future", status: 500))
    }

    @Test func aSkew401IsRetriedOnceAfterAWaitAndThenSucceeds() async throws {
        let s = Script([(401, skew), (201, "")])
        let err = await transport(s).send(try setMutation())
        #expect(err == nil)
        #expect(s.requests.count == 2)
        #expect(s.waits == [clockSkewRetryDelay])
    }

    @Test func aSecondSkewIsRetryableNeverAuth() async throws {
        let s = Script([(401, skew), (401, skew)])
        let m = try setMutation()
        let err = try #require(await transport(s).send(m))
        #expect(classify(m, err) == .retry)
        #expect(s.requests.count == 2)
    }

    @Test func aSkewNeverTriggersARefreshInTheWorker() async throws {
        let log = try MutationLog.inMemory(ownerId: "o")
        try SessionWrites.startSession(log, SessionInsert(id: "s1", plannedWorkoutId: nil, startedAt: "2026-12-06T09:00:00.000Z"))
        let refreshed = Script([])
        let s = Script([(401, skew), (401, skew)])
        let t = PostgRESTTransport(config: config, token: { "t" }, refresh: { refreshed.requests.append(URLRequest(url: config.url)) },
                                   load: { try await s.load($0) }, wait: { _ in })
        await UploadWorker(log: log, transport: t, currentUserId: { "o" }, retryDelays: [.seconds(3600)]).flush()
        #expect(try log.all()[0].state == .pending)
        #expect(refreshed.requests.isEmpty)
    }

    @Test func readsRetryASkewToo() async throws {
        let s = Script([(401, skew), (200, "[]")])
        let reads = SupabaseReads(config: config, cache: try ReadCache.inMemory(), token: { "t" },
                                  load: { try await s.load($0) }, wait: { _ in })
        let r = await reads.recentSessions()
        #expect(r?.stale == nil)
        #expect(r?.value == [])
    }
}

@Suite struct AuthAnswerTests {
    @Test func onlyAMissingSessionIsNo() async throws {
        let none = transport(Script([]), refresh: { throw AuthError.sessionMissing })
        #expect(try await none.refreshAuth() == false)
        let gateway = transport(Script([]), refresh: {
            throw AuthError.api(message: "Bad Gateway", errorCode: .unknown, underlyingData: Data(),
                                underlyingResponse: HTTPURLResponse(url: config.url, statusCode: 502, httpVersion: nil, headerFields: nil)!)
        })
        await #expect(throws: (any Error).self) { try await gateway.refreshAuth() }
        let offline = transport(Script([]), refresh: { throw URLError(.timedOut) })
        await #expect(throws: (any Error).self) { try await offline.refreshAuth() }
    }

    @Test func aTokenThatCannotBeFetchedForANonSessionReasonIsRetry() async throws {
        let m = try setMutation()
        let t = transport(Script([]), token: {
            throw AuthError.api(message: "Too Many Requests", errorCode: .unknown, underlyingData: Data(),
                                underlyingResponse: HTTPURLResponse(url: config.url, statusCode: 429, httpVersion: nil, headerFields: nil)!)
        })
        let err = try #require(await t.send(m))
        #expect(err.status == nil)
        #expect(classify(m, err) == .retry)
        let missing = transport(Script([]), token: { throw AuthError.sessionMissing })
        let err2 = try #require(await missing.send(m))
        #expect(err2.status == 401)
    }

    @Test func readsSayCouldNotRefreshForAnAuthErrorNotOffline() async throws {
        let cache = try ReadCache.inMemory()
        try cache.put("recent-sessions", Data("[]".utf8))
        let reads = SupabaseReads(config: config, cache: cache, token: {
            throw AuthError.api(message: "Service Unavailable", errorCode: .unknown, underlyingData: Data(),
                                underlyingResponse: HTTPURLResponse(url: config.url, statusCode: 503, httpVersion: nil, headerFields: nil)!)
        }, load: { _ in throw URLError(.badServerResponse) })
        let r = await reads.recentSessions()
        guard case .refused = r?.stale else { Issue.record("expected refused, got \(String(describing: r?.stale))"); return }
    }
}

/// Identity flips between two sends of one pass.
final class Flip: @unchecked Sendable { var user: String? = "o" }

actor FlipTransport: MutationTransport {
    let flip: Flip
    var sent = 0
    init(_ flip: Flip) { self.flip = flip }
    func send(_ m: Mutation) async -> TransportError? {
        sent += 1
        flip.user = "someone-else" // account switch right after the first send
        return nil
    }
    func refreshAuth() async throws -> Bool { true }
}

@Suite struct IdentityPerSendTests {
    @Test func anAccountSwitchMidPassSendsNothingMore() async throws {
        let log = try MutationLog.inMemory(ownerId: "o")
        try SessionWrites.startSession(log, SessionInsert(id: "s1", plannedWorkoutId: nil, startedAt: "2026-12-06T09:00:00.000Z"))
        try log.append([NewMutation(name: .voidSet, payload: SetVoidInsert(setId: "a"), sessionId: "s1", entityId: "a")])
        let flip = Flip()
        let t = FlipTransport(flip)
        let w = UploadWorker(log: log, transport: t, currentUserId: { flip.user })
        await w.flush()
        #expect(await t.sent == 1)
        #expect(try log.all().map(\.state) == [.acked, .pending])
        #expect(await w.status.state == .held)
    }

    @Test func aStoppedWorkerSendsNothing() async throws {
        let log = try MutationLog.inMemory(ownerId: "o")
        try SessionWrites.startSession(log, SessionInsert(id: "s1", plannedWorkoutId: nil, startedAt: "2026-12-06T09:00:00.000Z"))
        let flip = Flip()
        let t = FlipTransport(flip)
        let w = UploadWorker(log: log, transport: t, currentUserId: { "o" })
        await w.stop()
        await w.flush()
        #expect(await t.sent == 0)
    }
}
