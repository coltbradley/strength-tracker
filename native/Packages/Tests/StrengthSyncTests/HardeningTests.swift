import Foundation
import Testing
@testable import StrengthStore
@testable import StrengthSync

// ST-160, iPhone daily-use hardening: the parts of A-7 and A-12 that are logic.

// MARK: - A-7: a write is never sent with another account's token

/// A JWT with this `sub` (unsigned: only the client decodes it here).
private func jwt(sub: String) -> String {
    func b64url(_ s: String) -> String {
        Data(s.utf8).base64EncodedString()
            .replacingOccurrences(of: "+", with: "-").replacingOccurrences(of: "/", with: "_")
            .replacingOccurrences(of: "=", with: "")
    }
    return "\(b64url(#"{"alg":"HS256","typ":"JWT"}"#)).\(b64url(#"{"sub":"\#(sub)","role":"authenticated"}"#)).sig"
}

private let hardeningConfig = SupabaseConfig(url: URL(string: "https://example.supabase.co")!, anonKey: "anon")

private func ownedSet(owner: String) throws -> Mutation {
    let log = try MutationLog.inMemory(ownerId: owner)
    return try log.append([NewMutation(name: .voidSet, payload: SetVoidInsert(setId: "x"), sessionId: "s", entityId: "x")])[0]
}

@Suite struct TokenOwnerTests {
    @Test func readsTheSubjectOfAJWT() {
        #expect(jwtSubject(jwt(sub: "aaaa-bbbb")) == "aaaa-bbbb")
        // base64url without padding, as Supabase issues them
        #expect(jwtSubject(jwt(sub: "0b9d6a4e-2f7c-4f0e-9c1b-8a7d6e5f4c3b")) == "0b9d6a4e-2f7c-4f0e-9c1b-8a7d6e5f4c3b")
        #expect(jwtSubject("t") == nil)
        #expect(jwtSubject("a.b.c") == nil)
        #expect(jwtSubject("") == nil)
    }

    @Test func aWriteIsNotSentWithAnotherAccountsToken() async throws {
        let s = Script([(201, "")])
        let transport = PostgRESTTransport(config: hardeningConfig, token: { jwt(sub: "owner-b") }, refresh: {},
                                           load: { try await s.load($0) })
        let m = try ownedSet(owner: "owner-a")
        let err = try #require(await transport.send(m))
        #expect(s.requests.isEmpty)
        #expect(err.code == otherAccountCode)
        // Retryable, never dead: the worker's next pass holds it for its owner.
        #expect(classify(m, err) == .retry)
    }

    @Test func theOwnersOwnTokenIsSentWhateverItsCase() async throws {
        let s = Script([(201, "")])
        let transport = PostgRESTTransport(config: hardeningConfig, token: { jwt(sub: "OWNER-A") }, refresh: {},
                                           load: { try await s.load($0) })
        #expect(await transport.send(try ownedSet(owner: "owner-a")) == nil)
        #expect(s.requests.count == 1)
    }

    @Test func theMutationContractChecksTheTokenToo() async throws {
        let s = Script([(200, "")])
        let log = try MutationLog.inMemory(ownerId: "owner-a")
        let m = try log.append([NewMutation(name: .voidSet, payload: SetVoidInsert(setId: "x"), sessionId: "s", entityId: "x")])[0]
        let direct = PostgRESTTransport(config: hardeningConfig, token: { jwt(sub: "owner-b") }, refresh: {},
                                        load: { try await s.load($0) })
        let contract = MutationContractTransport(direct: direct, log: log, build: "test", enabled: { true },
                                                 currentUserId: { "owner-a" })
        let err = try #require(await contract.send(m))
        #expect(err.code == otherAccountCode)
        #expect(s.requests.isEmpty)
    }
}

// MARK: - A-12: the upload's background task ends exactly once

@MainActor final class FakeBackgroundTasks {
    var begun: [String] = []
    var ended: [Int] = []
    var expire: (@MainActor @Sendable () -> Void)?
    var grant = true
    var workRan = false

    func grace() -> BackgroundGrace {
        BackgroundGrace(
            begin: { [self] name, expired in
                begun.append(name)
                expire = expired
                return grant ? 7 : nil
            },
            end: { [self] token in ended.append(token) })
    }
}

@Suite @MainActor struct BackgroundGraceTests {
    @Test func theTaskEndsOnceTheWorkFinishes() async {
        let os = FakeBackgroundTasks()
        await os.grace().run("upload") { @MainActor in os.workRan = true }
        #expect(os.workRan)
        #expect(os.begun == ["upload"])
        #expect(os.ended == [7])
    }

    @Test func timeRunningOutEndsItOnceAndTheWorkStillReturns() async {
        let os = FakeBackgroundTasks()
        await os.grace().run("upload") { @MainActor in
            // The OS says time is up while the flush is still sending.
            os.expire?()
            #expect(os.ended == [7])
        }
        #expect(os.ended == [7])
    }

    @Test func noBackgroundTimeStillRunsTheWorkAndEndsNothing() async {
        let os = FakeBackgroundTasks()
        os.grant = false
        await os.grace().run("upload") { @MainActor in os.workRan = true }
        #expect(os.workRan)
        #expect(os.ended.isEmpty)
    }
}
