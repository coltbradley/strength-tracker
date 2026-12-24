// Who is signed in on this Mac, and everything that follows from it: the token
// each read uses, the one refresh, and the account's saved reads.
//
// The rules (docs/rules/offline.md):
// - A refresh that got no answer, or a server fault, is not a sign-out. The
//   session stays, saved reads are served, and the next read tries again.
// - The kept session says whose data this Mac holds. It is identity, never
//   authorization: every request still carries the real token.
// - A token is only ever handed to the account it belongs to.
// - Signing out, or being signed out by the server, deletes that account's
//   saved reads.

import ErrorReports
import Foundation
import StrengthReads

public struct SignedInAccount: Equatable, Sendable {
    public var id: String
    public var email: String?
}

public enum SessionState: Equatable, Sendable {
    case signedOut
    case signedIn(SignedInAccount)
    /// The Keychain would not answer (locked, or access denied), so whether
    /// anyone is signed in is not known. Nothing is deleted.
    case unreadable(String)
}

/// Signed out here, but something could not be removed from this Mac.
public struct SignOutIncomplete: Error, Equatable, Sendable {
    public var message: String
}

public actor AccountSession {
    /// Every change of who is signed in, in order. One consumer.
    public nonisolated let states: AsyncStream<SessionState>

    /// Refresh this long before the token expires.
    static let margin: TimeInterval = 60

    private let publish: AsyncStream<SessionState>.Continuation
    private let config: PostgRESTConfig
    private let api: AuthAPI
    private let secrets: SecretStore
    private let cache: AccountCache
    private let send: HTTPSend
    private let now: @Sendable () -> Date

    private var session: StoredSession?
    private var saved: ReadCacheStore = InMemoryReadCache()
    private var refreshing: Task<StoredSession, Error>?
    /// Bumped on every sign-in and sign-out, so an answer to a question asked
    /// before it is recognised and dropped.
    private var epoch = 0
    /// The Keychain refused a refreshed session; try again with the next read.
    private var unsaved = false

    public init(config: PostgRESTConfig, secrets: SecretStore, cache: AccountCache,
                send: @escaping HTTPSend = PostgRESTAnalysisReads.urlSessionSend,
                now: @escaping @Sendable () -> Date = { Date() }) {
        (states, publish) = AsyncStream.makeStream()
        self.config = config
        self.secrets = secrets
        self.cache = cache
        self.send = send
        self.now = now
        api = AuthAPI(config: config, send: send, now: now)
    }

    // MARK: Signing in and out

    /// Picks up the session kept from the last launch. An expired token is
    /// still a session: the first read refreshes it.
    public func restore() {
        guard session == nil else { return }
        let data: Data?
        do {
            data = try secrets.read()
        } catch {
            publish.yield(.unreadable(describe(error)))
            return
        }
        guard let data, let kept = try? JSONDecoder().decode(StoredSession.self, from: data) else {
            // Nobody is signed in, so nobody's training stays on this Mac.
            forget()
            return
        }
        install(kept)
    }

    public func sendCode(email: String) async throws {
        try await api.sendCode(email: email)
    }

    public func verify(email: String, code: String) async throws {
        let asked = epoch
        let fresh = try await api.verify(email: email, code: code)
        guard epoch == asked else { throw AuthFailure.sessionEnded }
        do {
            try secrets.write(JSONEncoder().encode(fresh))
        } catch {
            throw AuthFailure.notSaved(describe(error))
        }
        install(fresh)
    }

    /// Signs out here first, so it works offline, then tells the server.
    public func signOut() async throws {
        let ended = session
        let problem = forget()
        if let ended {
            // The server wants a live token to end a session, so one that has
            // expired is refreshed for that alone. Best effort: nobody holds
            // the session any more either way.
            let live = ended.expiresAt > now() ? ended : try? await api.refresh(ended.refreshToken)
            if let live { try? await api.logout(live.accessToken) }
        }
        if let problem { throw SignOutIncomplete(message: describe(problem)) }
    }

    // MARK: Reading

    /// The reads of the signed-in account, or nil when `owner` is not it.
    public func reads(for owner: String, reporter: ErrorReporter = NoErrorReporter()) -> PostgRESTAnalysisReads? {
        guard session?.userId == owner else { return nil }
        return PostgRESTAnalysisReads(config: config, accessToken: { try await self.accessToken(for: owner) },
                                      cache: saved, send: send, now: now, reporter: reporter)
    }

    /// A token that has not expired, refreshing it first when it is about to.
    /// Every caller that arrives during a refresh waits for that one: a
    /// refresh token works once.
    func accessToken(for owner: String) async throws -> String {
        guard let current = session, current.userId == owner else { throw TokenUnavailable.signedOut }
        if unsaved { save(current) }
        guard current.expiresAt.timeIntervalSince(now()) <= Self.margin else { return current.accessToken }

        let task: Task<StoredSession, Error>
        if let refreshing {
            task = refreshing
        } else {
            // Its own task: the read that started it may be cancelled (its
            // screen closed) while others wait.
            let asked = epoch
            task = Task { try await self.refresh(current, asked) }
            refreshing = task
        }
        do {
            let fresh = try await task.value
            guard session?.userId == owner else { throw TokenUnavailable.signedOut }
            return fresh.accessToken
        } catch TokenUnavailable.signedOut {
            throw TokenUnavailable.signedOut
        } catch {
            guard session?.userId == owner else { throw TokenUnavailable.signedOut }
            // The refresh is early, so the old token may still have a minute.
            if current.expiresAt > now() { return current.accessToken }
            throw error
        }
    }

    private func refresh(_ current: StoredSession, _ asked: Int) async throws -> StoredSession {
        let answer: Result<StoredSession, Error>
        do {
            answer = .success(try await api.refresh(current.refreshToken))
        } catch {
            answer = .failure(error)
        }
        guard epoch == asked else {
            // Signed out meanwhile. The server has just issued a new token for
            // that session: end it.
            if case .success(let orphan) = answer { try? await api.logout(orphan.accessToken) }
            throw TokenUnavailable.signedOut
        }
        refreshing = nil
        switch answer {
        case .success(let fresh):
            guard fresh.userId == current.userId else { throw TokenUnavailable.refused("the sign-in server answered for another account") }
            session = fresh
            save(fresh)
            return fresh
        case .failure(AuthFailure.sessionEnded):
            forget()
            throw TokenUnavailable.signedOut
        case .failure(AuthFailure.noAnswer):
            throw TokenUnavailable.noAnswer
        case .failure(AuthFailure.refused(let message)):
            throw TokenUnavailable.refused(message)
        case .failure(let error):
            throw TokenUnavailable.refused((error as? AuthFailure)?.message(email: "") ?? describe(error))
        }
    }

    // MARK: State

    private func install(_ fresh: StoredSession) {
        epoch += 1
        refreshing = nil
        unsaved = false
        session = fresh
        // No folder to keep reads in, or one still holding another account's
        // that could not be deleted: keep them in memory for this run.
        saved = (try? cache.open(owner: fresh.userId)) ?? InMemoryReadCache()
        publish.yield(.signedIn(SignedInAccount(id: fresh.userId, email: fresh.email)))
    }

    /// Ends the session on this Mac: memory, Keychain and saved reads. Both
    /// removals are tried; the first failure is answered.
    @discardableResult
    private func forget() -> Error? {
        epoch += 1
        refreshing = nil
        unsaved = false
        session = nil
        saved = InMemoryReadCache()
        var problem: Error?
        do { try secrets.delete() } catch { problem = error }
        do { try cache.clear() } catch { problem = problem ?? error }
        publish.yield(.signedOut)
        return problem
    }

    /// Keeps a refreshed session. A failure does not sign anyone out: this run
    /// goes on, and the next read tries to keep it again.
    private func save(_ session: StoredSession) {
        do {
            try secrets.write(JSONEncoder().encode(session))
            unsaved = false
        } catch {
            unsaved = true
        }
    }

    private func describe(_ error: Error) -> String {
        (error as? SecretStoreError)?.message ?? error.localizedDescription
    }
}
