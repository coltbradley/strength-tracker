import ErrorReports
import Foundation
import StrengthReads
import Testing
@testable import SyncPull
@testable import SyncedStore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

private let one = [StreamGroup("training", ["my_training"])]
private func ok(_ text: String) -> (Data, Int) { (Data(text.utf8), 200) }
private func page(_ cursor: String, _ changes: String = "", done: Bool = true) -> (Data, Int) {
    ok(#"{"changes": [\#(changes)], "cursor": \#(cursor), "done": \#(done), "reset": false, "at": "2026-12-08T10:00:00+00:00"}"#)
}
private let reset = ok(#"{"changes": [], "cursor": {}, "done": false, "reset": true, "reset_reason": "epoch", "at": "x"}"#)
private func problem(_ status: Int, _ code: String, _ message: String = "no") -> (Data, Int) {
    (Data(#"{"code": "\#(code)", "message": "\#(message)", "details": null, "hint": null}"#.utf8), status)
}

@Suite struct AnswerTests {
    let folder = Folder()

    /// Answers the list in turn, keeping each request's body.
    private func script(_ answers: [(Data, Int)?], _ bodies: Box<[String]> = Box([])) -> HTTPSend {
        { request in
            let i = bodies.with { $0.append(String(decoding: request.httpBody!, as: UTF8.self)); return $0.count - 1 }
            guard i < answers.count, let answer = answers[i] else { throw URLError(.notConnectedToInternet) }
            return answer
        }
    }

    private func synced() async throws -> LocalStore {
        let store = try folder.open()
        #expect(await engine(store, groups: one, send: script([page(#"{"w": "5"}"#, #"{"t": "sets", "k": "s", "r": {"id": "s"}}"#)])).pull().isWhole)
        return store
    }

    @Test func theRequestIsTheContracts() async throws {
        let seen = Box<URLRequest?>(nil)
        _ = await engine(try folder.open(), limit: 250, groups: one) { r in seen.with { $0 = r }; return page(#"{"w": "5"}"#) }.pull()
        let r = try #require(seen.now)
        #expect(r.httpMethod == "POST" && r.url?.absoluteString == "https://db.example.test/rest/v1/rpc/sync_pull")
        #expect(r.value(forHTTPHeaderField: "apikey") == "anon")
        #expect(r.value(forHTTPHeaderField: "Authorization") == "Bearer \(token(for: alice))")
        #expect(r.value(forHTTPHeaderField: "Content-Type") == "application/json")
        #expect(String(decoding: r.httpBody!, as: UTF8.self) == #"{"p_cursor":{},"p_limit":250,"p_streams":["my_training"]}"#)
    }

    @Test func theCursorGoesBackAsItCame() async throws {
        let store = try folder.open()
        let bodies = Box<[String]>([])
        let odd = #"{"w":"18446744073709551615","s":9007199254740993,"x":[1.50,null]}"#
        _ = await engine(store, groups: one, send: script([page(odd, done: false), page(#"{"w":"6"}"#)], bodies)).pull()
        #expect(bodies.now[1].contains(#""p_cursor":\#(odd),"#))
    }

    // MARK: No answer, no access, and no

    /// Three states, never one: and in each the rows and the cursor stay.
    @Test func noAnswerA401AndARefusalAreThreeStates() async throws {
        let store = try await synced()
        let cases: [((Data, Int)?, PullFailure)] = [
            (nil, .noAnswer),
            (problem(401, "PGRST301", "JWT expired"), .unauthorized("JWT expired")),
            (problem(403, "28000"), .unauthorized("no")),
            (problem(403, "42501"), .unauthorized("no")),
            (problem(404, "PGRST202"), .refused(.init(message: "no", status: 404, code: "PGRST202"))),
            (problem(500, "57014"), .refused(.init(message: "no", status: 500, code: "57014", isTransient: true))),
            ((Data("Bad gateway".utf8), 502), .refused(.init(message: "HTTP 502", status: 502, isTransient: true))),
        ]
        for (answer, failure) in cases {
            let result = await engine(store, groups: one, send: script([answer])).pull()
            #expect(result == PullResult(finished: [], failures: ["training": failure], isWhole: false))
            #expect(try store.row("sets", "s") != nil && store.position(of: one[0]).cursor == #"{"w":"5"}"#)
        }
    }

    @Test func aHotelLoginPageIsARefusalAndSavesNothing() async throws {
        let store = try await synced()
        let result = await engine(store, groups: one, send: script([ok("<html>Welcome</html>")])).pull()
        guard case .refused(let no)? = result.failures["training"] else { Issue.record("\(result)"); return }
        #expect(no.status == 200 && !no.isTransient)
        #expect(try store.position(of: one[0]).cursor == #"{"w":"5"}"#)
    }

    @Test func whyThereIsNoTokenIsKeptApart() async throws {
        let store = try folder.open()
        let cases: [(any Error & Sendable, PullFailure)] = [
            (TokenUnavailable.noAnswer, .noAnswer), (URLError(.timedOut), .noAnswer),
            (TokenUnavailable.refused("busy"), .refused(.init(message: "busy"))),
            (TokenUnavailable.signedOut, .unauthorized("not signed in")),
        ]
        for (error, failure) in cases {
            let sent = Box(false)
            let result = await engine(store, groups: one, token: { throw error }) { _ in sent.with { $0 = true }; return page("{}") }.pull()
            #expect(result.failures == ["training": failure] && !sent.now)
        }
    }

    @Test func aFaultIsAskedAgainFromTheSameCursorWithAWait() async throws {
        let store = try await synced()
        let bodies = Box<[String]>([]), waits = Box(0)
        let result = await engine(store, groups: one, retries: 2, sleep: { _ in waits.with { $0 += 1 } },
                                  send: script([nil, problem(503, ""), page(#"{"w":"6"}"#)], bodies)).pull()
        #expect(result.isWhole && waits.now == 2)
        #expect(Set(bodies.now).count == 1)
    }

    @Test func itGivesUpAfterTheLastWaitAndNeverRetriesANo() async throws {
        let store = try folder.open()
        let tries = Box<[String]>([])
        #expect(await engine(store, groups: one, retries: 2, send: script([nil, nil, nil, page("{}")], tries)).pull().failures == ["training": .noAnswer])
        #expect(tries.now.count == 3)
        let once = Box<[String]>([])
        _ = await engine(store, groups: one, retries: 2, send: script([problem(400, "PGRST100"), page("{}")], once)).pull()
        #expect(once.now.count == 1)
        let locked = Box<[String]>([])
        _ = await engine(store, groups: one, retries: 2, send: script([problem(401, "PGRST301"), page("{}")], locked)).pull()
        #expect(locked.now.count == 1)
    }

    @Test func aClockSkew401IsWaitedOutOnce() async throws {
        let skew = problem(401, "PGRST303", "JWT issued at future")
        #expect(await engine(try folder.open(), groups: one, send: script([skew, page(#"{"w":"1"}"#)])).pull().isWhole)
        #expect(await engine(try folder.open(), groups: one, send: script([skew, skew, page(#"{"w":"1"}"#)])).pull().failures
            == ["training": .unauthorized("JWT issued at future")])
    }

    @Test func onlyARefusalIsReportedAndOnlyByItsNameStatusAndCode() async throws {
        final class Kept: ErrorReporter {
            let events = Box<[ErrorEvent]>([])
            func report(_ event: ErrorEvent) { events.with { $0.append(event) } }
        }
        let kept = Kept()
        let store = try folder.open()
        for answer in [nil, problem(401, "PGRST301"), problem(500, "42703", "column secret does not exist")] {
            _ = await PullEngine(store: store, config: config, accessToken: { token(for: alice) }, send: script([answer]),
                                 groups: one, retryDelays: [], reporter: kept).pull()
        }
        #expect(kept.events.now.count == 1)
        #expect("\(kept.events.now)".contains("sync_pull") && !"\(kept.events.now)".contains("secret"))
    }

    // MARK: Groups

    /// Strength never waits on endurance, or on anything else refused.
    @Test func oneGroupRefusedDoesNotStopTheOthers() async throws {
        let result = await engine(try folder.open()) { r in
            String(decoding: r.httpBody!, as: UTF8.self).contains("my_config") ? problem(500, "42703") : page(#"{"w":"1"}"#)
        }.pull()
        #expect(result.finished == ["ledger", "training", "library", "body", "endurance"])
        #expect(Array(result.failures.keys) == ["plan"] && !result.isWhole)
    }

    @Test func noAnswerOrNoTokenStopsThePass() async throws {
        for answer in [nil, problem(401, "PGRST301")] {
            let bodies = Box<[String]>([])
            let result = await engine(try folder.open(), send: script([answer], bodies)).pull()
            #expect(bodies.now.count == 1 && Array(result.failures.keys) == ["ledger"] && result.finished == [])
        }
    }

    @Test func aGroupThatIsGoneIsForgottenOnlyAfterAWholePass() async throws {
        let store = try await synced()
        let now = [StreamGroup("everything", ["my_training", "my_body"])]
        _ = await engine(store, groups: now, send: script([nil])).pull()
        #expect(try store.row("sets", "s") != nil)
        #expect(await engine(store, groups: now, send: script([page(#"{"w":"9"}"#)])).pull().isWhole)
        #expect(try store.row("sets", "s") == nil)
    }

    // MARK: A server that repeats, resets, or will not read the cursor

    @Test func aCursorTheServerCannotReadIsDroppedOnce() async throws {
        let store = try await synced()
        let bodies = Box<[String]>([])
        let result = await engine(store, groups: one, send: script([
            problem(400, "22023", "malformed cursor"), page(#"{"w":"9"}"#, #"{"t": "sets", "k": "new", "r": {}}"#),
        ], bodies)).pull()
        #expect(result.isWhole && bodies.now[1].contains(#""p_cursor":{}"#))
        #expect(try store.row("sets", "s") == nil && store.row("sets", "new") != nil)
    }

    /// An unknown stream is 22023 from {} too: a refusal, not a loop, and the
    /// rows stay.
    @Test func aRefusalFromTheStartIsNotALoop() async throws {
        let store = try await synced()
        let bodies = Box<[String]>([])
        let no = problem(400, "22023", "unknown stream")
        let result = await engine(store, groups: one, send: script([no, no, no, no], bodies)).pull()
        #expect(result.failures == ["training": .refused(.init(message: "unknown stream", status: 400, code: "22023"))])
        #expect(bodies.now.count == 2)
        #expect(try store.row("sets", "s") != nil)
    }

    @Test func aServerThatAlwaysResetsIsNotAskedForEver() async throws {
        let store = try await synced()
        let bodies = Box<[String]>([])
        let result = await engine(store, groups: one, send: script(Array(repeating: reset, count: 50), bodies)).pull()
        #expect(!result.isWhole && bodies.now.count == 2)
        // resetting mid-round every time
        let half = page(#"{"w":"0","t":"5"}"#, done: false)
        bodies.with { $0 = [] }
        let again = await engine(store, groups: one, send: script((0..<50).map { $0.isMultiple(of: 2) ? half : reset }, bodies)).pull()
        #expect(!again.isWhole && bodies.now.count < 12)
        #expect(try store.row("sets", "s") != nil, "and what was here is still readable")
    }

    @Test func aServerThatRepeatsAPageIsNotAskedForEver() async throws {
        let bodies = Box<[String]>([])
        let same = page(#"{"w":"0","t":"5"}"#, #"{"t": "sets", "k": "s", "r": {}}"#, done: false)
        let store = try folder.open()
        let result = await engine(store, groups: one, send: script(Array(repeating: same, count: 50), bodies)).pull()
        #expect(!result.isWhole && bodies.now.count == 2)
        #expect(try store.row("sets", "s") != nil)
    }

    /// Two engines on one file; the slower one's answer is the older.
    @Test func anOlderAnswerDoesNotReplaceANewerOne() async throws {
        let store = try folder.open(), other = try folder.open()
        let gate = Box(false)
        let slow = Task {
            await engine(store, groups: one) { _ in
                gate.with { $0 = true }
                while gate.now { await Task.yield() }
                return page(#"{"w":"5"}"#, #"{"t": "sets", "k": "s", "r": {"v": 1}}"#)
            }.pull()
        }
        while !gate.now { await Task.yield() }
        #expect(await engine(other, groups: one, send: script([page(#"{"w":"6"}"#, #"{"t": "sets", "k": "s", "r": {"v": 2}}"#)])).pull().isWhole)
        gate.with { $0 = false }
        #expect(await slow.value.isWhole == false)
        #expect(try store.row("sets", "s") == #"{"v":2}"# && store.position(of: one[0]).cursor == #"{"w":"6"}"#)
    }

    // MARK: Accounts

    @Test func anotherAccountsTokenIsNotSent() async throws {
        let sent = Box(0)
        let store = try folder.open(alice)
        // The session flips to another account between two pages.
        let tokens = Box([token(for: alice.uppercased()), token(for: bob)])
        let result = await engine(store, groups: one, token: { tokens.with { $0.removeFirst() } }) { _ in
            sent.with { $0 += 1 }
            return page(#"{"w":"0","t":"5"}"#, #"{"t": "sets", "k": "s", "r": {}}"#, done: false)
        }.pull()
        #expect(result.failures == ["training": .otherAccount] && sent.now == 1)
        #expect(try store.position(of: one[0]).cursor == #"{"w":"0","t":"5"}"#)
    }

    @Test func anotherAccountsAnswerIsNotSaved() async throws {
        let store = try await synced()
        let result = await engine(store, groups: one, send: script([page(#"{"w":"9"}"#, #"{"t": "sets", "k": "x", "r": {"user_id": "\#(bob)"}}"#)])).pull()
        #expect(result.failures == ["training": .otherAccount])
        #expect(try store.row("sets", "x") == nil && store.position(of: one[0]).cursor == #"{"w":"5"}"#)
    }

    /// Signing out with a page on its way: once `stop()` returns nothing more is
    /// saved, and the erased file does not come back.
    @Test func stoppingLetsNothingInAfterwards() async throws {
        let store = try folder.open()
        let waiting = Box(false)
        let engine = engine(store, groups: one) { _ in
            waiting.with { $0 = true }
            while !Task.isCancelled { await Task.yield() }
            return page(#"{"w":"5"}"#, #"{"t": "sets", "k": "s", "r": {}}"#)
        }
        let pull = Task { await engine.pull() }
        while !waiting.now { await Task.yield() }
        await engine.stop()
        #expect(try store.row("sets", "s") == nil && store.position(of: one[0]).isStart)
        #expect(await pull.value.failures == ["training": .stopped])
        try store.erase()
        #expect(await engine.pull().failures == ["training": .stopped])
        #expect(try FileManager.default.contentsOfDirectory(atPath: folder.url.path) == [])
    }

    // MARK: Pings

    /// Calls during a pass share ONE more pass, begun after them (section 5).
    @Test func callsDuringAPassBecomeOneMorePass() async throws {
        let passes = Box(0), gate = Box(true)
        let engine = engine(try folder.open(), groups: one) { _ in
            passes.with { $0 += 1 }
            while gate.now { await Task.yield() }
            return page(#"{"w":"5"}"#)
        }
        let first = Task { await engine.pull() }
        while passes.now == 0 { await Task.yield() }
        let arrived = Box(0)
        let more = (0..<5).map { _ in Task { arrived.with { $0 += 1 }; return await engine.pull() } }
        while arrived.now < 5 { await Task.yield() }
        try await Task.sleep(for: .milliseconds(50))
        gate.with { $0 = false }
        #expect(await first.value.isWhole)
        for task in more { #expect(await task.value.isWhole) }
        #expect(passes.now == 2)
        #expect(await engine.pull().isWhole)
        #expect(passes.now == 3)
    }
}
