import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import StrengthReads
import Testing
@testable import StrengthAuth

// Everything here runs against a fake server and a fake Keychain. No request
// leaves the process.

/// A fake project: Supabase Auth and PostgREST for made-up accounts.
final class FakeProject: @unchecked Sendable {
    enum Refresh { case works, offline, answers(Int, String) }

    private let lock = NSLock()
    private var log: [URLRequest] = []
    private var issued = 0
    var refresh: Refresh = .works
    var refreshTakes: Duration = .zero
    var offline = false
    var verifyAnswer: (Int, String)?
    var otpAnswer: (Int, String) = (200, "{}")
    var tableAnswers: [(Int, String)] = []
    /// email -> user id
    var accounts = ["a@example.com": "user-a", "b@example.com": "user-b"]

    var requests: [URLRequest] { lock.withLock { log } }
    func count(_ path: String) -> Int { requests.filter { $0.url!.path.hasSuffix(path) }.count }
    func last(_ path: String) -> URLRequest? { requests.last { $0.url!.path.hasSuffix(path) } }
    static func body(_ r: URLRequest?) -> [String: Any] {
        (r?.httpBody.flatMap { try? JSONSerialization.jsonObject(with: $0) } as? [String: Any]) ?? [:]
    }

    private func session(_ user: String, _ email: String) -> (Data, Int) {
        lock.withLock { issued += 1 }
        let n = lock.withLock { issued }
        return (Data(#"{"access_token":"access-\#(user)-\#(n)","token_type":"bearer","expires_in":3600,"expires_at":1,"refresh_token":"refresh-\#(user)-\#(n)","user":{"id":"\#(user.uppercased())","email":"\#(email)"}}"#.utf8), 200)
    }

    var send: HTTPSend {
        { [self] req in
            lock.withLock { log.append(req) }
            if offline { throw URLError(.notConnectedToInternet) }
            let body = Self.body(req)
            switch req.url!.path {
            case "/auth/v1/otp":
                return (Data(otpAnswer.1.utf8), otpAnswer.0)
            case "/auth/v1/verify":
                if let v = verifyAnswer { return (Data(v.1.utf8), v.0) }
                let email = body["email"] as! String
                return session(accounts[email]!, email)
            case "/auth/v1/token":
                if refreshTakes > .zero { try? await Task.sleep(for: refreshTakes) }
                switch refresh {
                case .offline: throw URLError(.timedOut)
                case .answers(let status, let text): return (Data(text.utf8), status)
                case .works:
                    let user = (body["refresh_token"] as! String).contains("user-a") ? "user-a" : "user-b"
                    return session(user, "\(user.last!)@example.com")
                }
            case "/auth/v1/logout":
                return (Data(), 204)
            default:
                let next = lock.withLock { tableAnswers.isEmpty ? nil : tableAnswers.removeFirst() }
                return (Data((next?.1 ?? "[]").utf8), next?.0 ?? 200)
            }
        }
    }
}

final class FakeSecrets: SecretStore, @unchecked Sendable {
    private let lock = NSLock()
    private var kept: Data?
    var failRead = false, failWrite = false, failDelete = false
    var isEmpty: Bool { lock.withLock { kept == nil } }
    var text: String { lock.withLock { String(decoding: kept ?? Data(), as: UTF8.self) } }
    func set(_ data: Data?) { lock.withLock { kept = data } }
    func read() throws -> Data? {
        if failRead { throw SecretStoreError(message: "locked") }
        return lock.withLock { kept }
    }
    func write(_ data: Data) throws {
        if failWrite { throw SecretStoreError(message: "denied") }
        lock.withLock { kept = data }
    }
    func delete() throws {
        if failDelete { throw SecretStoreError(message: "denied") }
        lock.withLock { kept = nil }
    }
}

final class TestClock: @unchecked Sendable {
    private let lock = NSLock()
    private var value = Date(timeIntervalSince1970: 1_796_000_000)
    var now: Date { lock.withLock { value } }
    func advance(_ s: TimeInterval) { lock.withLock { value += s } }
}

/// One Mac: its folder, Keychain and clock outlive each launch of the app.
final class Mac: @unchecked Sendable {
    let project = FakeProject()
    let secrets = FakeSecrets()
    let clock = TestClock()
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("strength-auth-\(UUID().uuidString)", isDirectory: true)
    deinit { try? FileManager.default.removeItem(at: folder) }

    func launch() -> AccountSession {
        AccountSession(config: PostgRESTConfig(url: URL(string: "https://example.invalid")!, anonKey: "publishable-placeholder"),
                       secrets: secrets, cache: AccountCache(directory: folder, now: { self.clock.now }),
                       send: project.send, now: { self.clock.now })
    }

    func signedIn(_ email: String = "a@example.com") async throws -> AccountSession {
        let s = launch()
        try await s.verify(email: email, code: "123456")
        return s
    }

    var savedFiles: [String] { (try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? [] }
}

/// The next `n` states.
private func take(_ n: Int, _ s: AccountSession) async -> [SessionState] {
    var out: [SessionState] = []
    for await state in s.states {
        out.append(state)
        if out.count == n { break }
    }
    return out
}

private let a = SignedInAccount(id: "user-a", email: "a@example.com")

@Suite("Signing in")
struct SignInTests {
    @Test("a code is asked for without creating an account, with only the publishable key")
    func otpRequest() async throws {
        let mac = Mac()
        try await mac.launch().sendCode(email: "a@example.com")
        let r = try #require(mac.project.requests.first)
        #expect(r.url?.absoluteString == "https://example.invalid/auth/v1/otp")
        #expect(r.httpMethod == "POST")
        #expect(r.value(forHTTPHeaderField: "apikey") == "publishable-placeholder")
        #expect(r.value(forHTTPHeaderField: "Authorization") == nil)
        let body = FakeProject.body(r)
        #expect(body["create_user"] as? Bool == false)
        #expect(body["email"] as? String == "a@example.com")
        #expect(body.count == 2)
    }

    @Test("an uninvited email and an unaccepted invite are answers, by code and never by message")
    func invited() async {
        let mac = Mac()
        let s = mac.launch()
        mac.project.otpAnswer = (422, #"{"code":422,"error_code":"otp_disabled","msg":"Signups not allowed for otp"}"#)
        await #expect(throws: AuthFailure.noAccount(.unknown)) { try await s.sendCode(email: "x@example.com") }
        mac.project.otpAnswer = (422, #"{"code":"signup_disabled","message":"Signups not allowed for this instance"}"#)
        await #expect(throws: AuthFailure.noAccount(.unaccepted)) { try await s.sendCode(email: "x@example.com") }
        mac.project.otpAnswer = (422, #"{"code":422,"error_code":"other","msg":"Signups not allowed for otp"}"#)
        await #expect(throws: AuthFailure.refused("Signups not allowed for otp")) { try await s.sendCode(email: "x@example.com") }
        #expect(AuthFailure.noAccount(.unknown).message(email: "x@example.com").contains("ask whoever runs the app for an invite"))
    }

    @Test("rate limits, no network and a captive portal's page are not 'sent'")
    func notSent() async {
        let mac = Mac()
        let s = mac.launch()
        mac.project.otpAnswer = (429, #"{"code":429,"error_code":"over_email_send_rate_limit","msg":"wait"}"#)
        await #expect(throws: AuthFailure.tooManyRequests) { try await s.sendCode(email: "a@example.com") }
        mac.project.otpAnswer = (200, "<html>Log in to this network</html>")
        await #expect(throws: AuthAPI.unreadable) { try await s.sendCode(email: "a@example.com") }
        mac.project.offline = true
        await #expect(throws: AuthFailure.noAnswer) { try await s.sendCode(email: "a@example.com") }
    }

    @Test("a wrong or an expired code signs nobody in and keeps nothing",
          arguments: [#"{"code":403,"error_code":"otp_expired","msg":"Token has expired or is invalid"}"#,
                      #"{"code":"otp_expired","message":"Token has expired or is invalid"}"#])
    func badCode(answer: String) async {
        let mac = Mac()
        mac.project.verifyAnswer = (403, answer)
        let s = mac.launch()
        await #expect(throws: AuthFailure.badCode) { try await s.verify(email: "a@example.com", code: "000000") }
        #expect(mac.secrets.isEmpty)
        #expect(await s.reads(for: "user-a") == nil)
        // The next, right code works.
        mac.project.verifyAnswer = nil
        try? await s.verify(email: "a@example.com", code: "123456")
        #expect(await s.reads(for: "user-a") != nil)
    }

    @Test("a right code signs in, keeps the session and says who; the next launch picks it up")
    func rightCode() async throws {
        let mac = Mac()
        let s = try await mac.signedIn()
        #expect(await take(1, s) == [.signedIn(a)])
        let body = FakeProject.body(mac.project.last("/verify"))
        #expect(body["type"] as? String == "email" && body["token"] as? String == "123456")
        #expect(mac.secrets.text.contains("refresh-user-a-1"))

        let again = mac.launch()
        await again.restore()
        #expect(await take(1, again) == [.signedIn(a)])
        #expect(try await again.accessToken(for: "user-a") == "access-user-a-1")
    }

    @Test("a Keychain that will not keep the session is said, not hidden")
    func notSaved() async {
        let mac = Mac()
        mac.secrets.failWrite = true
        let s = mac.launch()
        await #expect(throws: AuthFailure.notSaved("denied")) { try await s.verify(email: "a@example.com", code: "123456") }
        #expect(await s.reads(for: "user-a") == nil)
    }

    @Test("nobody signed in, and a Keychain that cannot be read, are different answers")
    func restoring() async throws {
        let mac = Mac()
        let empty = mac.launch()
        await empty.restore()
        #expect(await take(1, empty) == [.signedOut])

        _ = await (try await mac.signedIn()).reads(for: "user-a")?.season()
        mac.secrets.failRead = true
        let locked = mac.launch()
        await locked.restore()
        #expect(await take(1, locked) == [.unreadable("locked")])
        #expect(mac.savedFiles.count == 2) // the marker and the season, untouched
        mac.secrets.failRead = false
        await locked.restore()
        #expect(await take(1, locked) == [.signedIn(a)])
    }
}

@Suite("Refreshing")
struct RefreshTests {
    @Test("concurrent reads with an expired token make one refresh, and all use its token")
    func single() async throws {
        let mac = Mac()
        let s = try await mac.signedIn()
        let reads = try #require(await s.reads(for: "user-a"))
        mac.clock.advance(4_000)
        mac.project.refreshTakes = .milliseconds(50)
        await withTaskGroup(of: Bool.self) { group in
            for _ in 0..<8 { group.addTask { await reads.history(limit: nil)?.stale == nil } }
            for _ in 0..<8 { group.addTask { await reads.wellness(since: "2026-11-11", weighedSince: "2026-11-10T00:00:00Z")?.stale == nil } }
            for await ok in group { #expect(ok) }
        }
        #expect(mac.project.count("/token") == 1)
        let r = mac.project.last("/token")
        #expect(r?.url?.query == "grant_type=refresh_token")
        #expect(FakeProject.body(r)["refresh_token"] as? String == "refresh-user-a-1")
        let tokens = Set(mac.project.requests.filter { $0.url!.path.hasPrefix("/rest/") }.compactMap { $0.value(forHTTPHeaderField: "Authorization") })
        #expect(tokens == ["Bearer access-user-a-2"])
        // The replacement is what the next launch and the next refresh use.
        #expect(mac.secrets.text.contains("refresh-user-a-2"))
        mac.clock.advance(4_000)
        _ = await reads.season()
        #expect(FakeProject.body(mac.project.last("/token"))["refresh_token"] as? String == "refresh-user-a-2")
    }

    @Test("a cancelled reader does not cancel the refresh others wait for")
    func cancelled() async throws {
        let mac = Mac()
        let s = try await mac.signedIn()
        mac.clock.advance(4_000)
        mac.project.refreshTakes = .milliseconds(80)
        let first = Task { try await s.accessToken(for: "user-a") }
        try await Task.sleep(for: .milliseconds(20))
        async let second = s.accessToken(for: "user-a")
        first.cancel()
        #expect(try await second == "access-user-a-2")
        #expect(mac.project.count("/token") == 1)
    }

    @Test("a fresh token is not refreshed; one about to expire is")
    func margin() async throws {
        let mac = Mac()
        let s = try await mac.signedIn()
        mac.clock.advance(3_500)
        _ = try await s.accessToken(for: "user-a")
        #expect(mac.project.count("/token") == 0)
        mac.clock.advance(50)
        #expect(try await s.accessToken(for: "user-a") == "access-user-a-2")
    }

    @Test("a refresh that finds no network is not a sign-out: saved reads are served as offline")
    func offline() async throws {
        let mac = Mac()
        let first = try await mac.signedIn()
        _ = await first.reads(for: "user-a")?.season()
        mac.clock.advance(4_000)

        // A launch with an expired token and no network.
        mac.project.offline = true
        let s = mac.launch()
        await s.restore()
        #expect(await take(1, s) == [.signedIn(a)])
        let reads = try #require(await s.reads(for: "user-a"))
        #expect(await reads.season()?.stale == .offline)
        #expect(!mac.secrets.isEmpty)

        mac.project.offline = false
        #expect(await reads.season()?.stale == nil)
    }

    @Test("a server fault, a rate limit or an unknown answer is not a sign-out either, and is not called offline",
          arguments: [(502, "<html>Bad gateway</html>"), (500, #"{"code":500,"error_code":"unexpected_failure","msg":"boom"}"#),
                      (429, #"{"code":429,"error_code":"over_request_rate_limit","msg":"slow down"}"#),
                      (401, #"{"message":"Invalid API key"}"#), (200, "<html>Log in to this network</html>")])
    func fault(status: Int, body: String) async throws {
        let mac = Mac()
        let s = try await mac.signedIn()
        let reads = try #require(await s.reads(for: "user-a"))
        _ = await reads.season()
        mac.clock.advance(4_000)
        mac.project.refresh = .answers(status, body)
        let served = try #require(await reads.season())
        guard case .refused(let why) = served.stale else { Issue.record("expected refused, got \(String(describing: served.stale))"); return }
        #expect(why != "not signed in")
        #expect(!mac.secrets.isEmpty)
        #expect(await s.reads(for: "user-a") != nil)
        mac.project.refresh = .works
        #expect(await reads.season()?.stale == nil)
    }

    @Test("a refused refresh token is a sign-out, and that account's saved reads go",
          arguments: [#"{"code":400,"error_code":"refresh_token_not_found","msg":"Invalid Refresh Token: Refresh Token Not Found"}"#,
                      #"{"code":"session_not_found","message":"Session not found"}"#,
                      #"{"error":"invalid_grant","error_description":"Invalid Refresh Token"}"#])
    func refused(body: String) async throws {
        let mac = Mac()
        let s = try await mac.signedIn()
        let reads = try #require(await s.reads(for: "user-a"))
        _ = await reads.season()
        #expect(mac.savedFiles.count == 2)
        mac.clock.advance(4_000)
        mac.project.refresh = .answers(400, body)
        #expect(await reads.season() == nil)
        #expect(await take(2, s) == [.signedIn(a), .signedOut])
        #expect(mac.secrets.isEmpty && mac.savedFiles.isEmpty)
    }

    @Test("a token with seconds left is used when the early refresh fails")
    func earlyRefreshFails() async throws {
        let mac = Mac()
        let s = try await mac.signedIn()
        mac.clock.advance(3_570)
        mac.project.refresh = .offline
        #expect(try await s.accessToken(for: "user-a") == "access-user-a-1")
        mac.clock.advance(60)
        await #expect(throws: TokenUnavailable.noAnswer) { try await s.accessToken(for: "user-a") }
    }

    @Test("a refreshed session the Keychain refused is kept in use and saved with the next read")
    func saveLater() async throws {
        let mac = Mac()
        let s = try await mac.signedIn()
        mac.clock.advance(4_000)
        mac.secrets.failWrite = true
        #expect(try await s.accessToken(for: "user-a") == "access-user-a-2")
        #expect(mac.secrets.text.contains("refresh-user-a-1"))
        mac.secrets.failWrite = false
        _ = try await s.accessToken(for: "user-a")
        #expect(mac.secrets.text.contains("refresh-user-a-2"))
    }

    @Test("a clock-skew 401 waits and tries once more; it neither refreshes nor signs out")
    func clockSkew() async throws {
        let mac = Mac()
        let skew = (401, #"{"code":"PGRST303","message":"JWT issued at future"}"#)
        func reads() -> PostgRESTAnalysisReads {
            PostgRESTAnalysisReads(config: PostgRESTConfig(url: URL(string: "https://example.invalid")!, anonKey: "k"),
                                   accessToken: { "t" }, cache: InMemoryReadCache(), send: mac.project.send, skewDelay: .zero)
        }
        mac.project.tableAnswers = [skew]
        #expect(await reads().season()?.stale == nil)
        #expect(mac.project.requests.count == 2)
        mac.project.tableAnswers = [skew, skew]
        #expect(await reads().season() == nil)
        #expect(mac.project.requests.count == 4)
        #expect(mac.project.count("/token") == 0)
    }
}

@Suite("Signing out and changing account")
struct SignOutTests {
    @Test("signing out deletes the session and the saved reads, then tells the server, this session only")
    func signOut() async throws {
        let mac = Mac()
        let s = try await mac.signedIn()
        let reads = try #require(await s.reads(for: "user-a"))
        _ = await reads.season()
        try await s.signOut()
        #expect(mac.secrets.isEmpty && mac.savedFiles.isEmpty)
        let r = mac.project.last("/logout")
        #expect(r?.url?.query == "scope=local")
        #expect(r?.value(forHTTPHeaderField: "Authorization") == "Bearer access-user-a-1")
        #expect(await take(2, s) == [.signedIn(a), .signedOut])
        // A screen that still holds the old reads gets nothing and sends nothing.
        let sent = mac.project.requests.count
        #expect(await reads.season() == nil)
        #expect(mac.project.requests.count == sent)
    }

    @Test("signing out with an expired token still ends the session on the server")
    func expired() async throws {
        let mac = Mac()
        let s = try await mac.signedIn()
        mac.clock.advance(4_000)
        try await s.signOut()
        #expect(mac.project.last("/logout")?.value(forHTTPHeaderField: "Authorization") == "Bearer access-user-a-2")
        #expect(mac.secrets.isEmpty)
    }

    @Test("signing out works offline")
    func offline() async throws {
        let mac = Mac()
        let s = try await mac.signedIn()
        mac.project.offline = true
        try await s.signOut()
        #expect(mac.secrets.isEmpty)
        let next = mac.launch()
        await next.restore()
        #expect(await take(1, next) == [.signedOut])
    }

    @Test("a Keychain item that will not go is reported; the rest is still removed")
    func incomplete() async throws {
        let mac = Mac()
        let s = try await mac.signedIn()
        _ = await s.reads(for: "user-a")?.season()
        mac.secrets.failDelete = true
        await #expect(throws: SignOutIncomplete(message: "denied")) { try await s.signOut() }
        #expect(mac.savedFiles.isEmpty)
        #expect(mac.project.count("/logout") == 1)
        #expect(await s.reads(for: "user-a") == nil)
    }

    @Test("a second account on the same Mac sees none of the first's saved reads")
    func secondAccount() async throws {
        let mac = Mac()
        let s = try await mac.signedIn("a@example.com")
        let old = try #require(await s.reads(for: "user-a"))
        _ = await old.season()
        _ = await old.activities(limit: 200)
        // Not even when the first never signed out.
        try await s.verify(email: "b@example.com", code: "123456")
        #expect(mac.savedFiles == ["owner"])
        mac.project.offline = true
        let new = try #require(await s.reads(for: "user-b"))
        #expect(await new.season() == nil)
        #expect(await new.activities(limit: 200) == nil)
        // The first account's reads get neither the second's token nor its cache.
        #expect(await old.season() == nil)
        await #expect(throws: TokenUnavailable.signedOut) { try await s.accessToken(for: "user-a") }
        #expect(await s.reads(for: "user-a") == nil)
    }

    @Test("signing out during a refresh stays signed out, and the token it brought is ended")
    func duringRefresh() async throws {
        let mac = Mac()
        let s = try await mac.signedIn()
        mac.clock.advance(4_000)
        mac.project.refreshTakes = .milliseconds(80)
        let read = Task { try await s.accessToken(for: "user-a") }
        try await Task.sleep(for: .milliseconds(20))
        try await s.signOut()
        await #expect(throws: TokenUnavailable.signedOut) { try await read.value }
        #expect(mac.secrets.isEmpty)
        // The refresh in flight and the one sign-out makes: every token issued is ended.
        let ended = Set(mac.project.requests.filter { $0.url!.path.hasSuffix("/logout") }.compactMap { $0.value(forHTTPHeaderField: "Authorization") })
        #expect(ended == ["Bearer access-user-a-2", "Bearer access-user-a-3"])
    }
}
