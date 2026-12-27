import Foundation
import GRDB
import StrengthReads
import Testing
@testable import SyncPull
@testable import SyncedStore
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif

@Suite struct InterruptionTests {
    let folder = Folder()

    /// Where a pull is cut, relative to its nth request.
    enum Cut: CaseIterable, Sendable {
        /// The request never reaches the server.
        case request
        /// The server answered; the answer never came.
        case answer
        /// The app is stopped with the answer in hand, before saving it.
        case beforeSaving
        /// Saving the page fails at its cursor, after its rows were written.
        case saving
        /// The page is saved, then the app is stopped.
        case afterSaving
    }

    static func filled(_ server: FakeServer = FakeServer()) -> FakeServer {
        var server = server
        for i in 0..<7 {
            server.write(("sets", "s\(i)", 1), ("client_mutations", "m\(i)", 1))
            server.write(("programs", "p\(i)", 1))
            server.write(("activities", "a\(i)", 1), ("exercises", "e\(i)", 1))
        }
        return server
    }

    /// A device with a full store, then changes of every kind it must follow.
    static func changed(_ server: inout FakeServer) {
        for i in 0..<4 { server.write(("sets", "s\(i)", i == 0 ? nil : 2), ("client_mutations", "n\(i)", 1)) }
        for i in 0..<4 { server.write(("programs", "q\(i)", 1)) }
        server.write(("exercises", "e1", nil))
        server.bump("my_endurance")
        server.write(("activities", "a3", nil))
    }

    /// Every request of a first sync, and of an incremental pass with a reset in
    /// it, cut in every way; a write and a delete land while the device is off;
    /// it restarts from its files and must reach the server's exact state.
    @Test(arguments: Cut.allCases, [false, true])
    func aPullCutAnywhereResumes(_ cut: Cut, _ firstSync: Bool) async throws {
        var n = 0
        while true {
            let folder = Folder()
            let server = Box(Self.filled())
            var store = try folder.open()
            if !firstSync {
                #expect(await engine(store, limit: 2) { r in server.with { $0.answer(r) } }.pull().isWhole)
                server.with { Self.changed(&$0) }
            }

            let made = Box(0), reached = Box(false), target = Box<PullEngine?>(nil)
            let at = n, cutStore = store
            let first = engine(store, limit: 2) { request in
                let i = made.with { $0 += 1; return $0 - 1 }
                if i == at {
                    reached.with { $0 = true }
                    switch cut {
                    case .request: throw URLError(.notConnectedToInternet)
                    case .answer:
                        _ = server.with { $0.answer(request) }
                        throw URLError(.timedOut)
                    case .beforeSaving:
                        let engine = target.now!
                        Task { await engine.stop() }
                        while !Task.isCancelled { await Task.yield() }
                    case .saving:
                        try await cutStore.db.write {
                            try $0.execute(sql: "CREATE TRIGGER boom BEFORE UPDATE OF cursor ON stream_groups BEGIN SELECT RAISE(ABORT, 'disk full'); END")
                        }
                    case .afterSaving: break
                    }
                }
                if cut == .afterSaving, i == at + 1 {
                    let engine = target.now!
                    Task { await engine.stop() }
                    while !Task.isCancelled { await Task.yield() }
                }
                return server.with { $0.answer(request) }
            }
            target.with { $0 = first }
            let result = await first.pull()
            let last = !reached.now
            if !last, cut != .afterSaving { #expect(!result.isWhole, "request \(n) was cut") }
            target.with { $0 = nil }

            server.with {
                $0.write(("sets", "s5", nil))
                $0.write(("sets", "s6", 9), ("client_mutations", "while-off", 1))
            }
            if cut == .saving { try? await store.db.write { try $0.execute(sql: "DROP TRIGGER IF EXISTS boom") } }
            try store.close()
            store = try folder.open()
            let resumed = await engine(store, limit: 2) { r in server.with { $0.answer(r) } }.pull()
            #expect(resumed.isWhole)
            expectSame(try store.contents(), server.now.contents, "\(cut) at request \(n)")
            if last { break }
            n += 1
        }
        #expect(n > 12, "the pull had \(n) requests")
    }

    /// Random writes, late commits, deletes, prunes, bumps, rebases and cuts
    /// between requests. Whenever a pass is whole and nothing was written during
    /// it, the device equals the server.
    @Test(arguments: 0..<60)
    func aLongLifeEndsAsTheServerHasIt(_ seed: Int) async throws {
        var rng = SplitMix(state: UInt64(seed) &* 7919 &+ 1)
        let folder = Folder()
        let world = Box((server: Self.filled(), rng: SplitMix(state: rng.next()), late: [Int]()))
        let tables = FakeServer.tables.keys.sorted()
        @Sendable func live(_ w: inout (server: FakeServer, rng: SplitMix, late: [Int])) {
            func some() -> (String, String, Int?) {
                (tables.randomElement(using: &w.rng)!, "r\(Int.random(in: 0..<12, using: &w.rng))",
                 Int.random(in: 0..<3, using: &w.rng) == 0 ? nil : Int.random(in: 0..<1000, using: &w.rng))
            }
            switch Int.random(in: 0..<20, using: &w.rng) {
            case 0..<8: w.server.write(some())
            case 8..<11: w.late.append(w.server.begin())
            case 11..<15 where !w.late.isEmpty:
                let tx = w.late.remove(at: Int.random(in: 0..<w.late.count, using: &w.rng))
                w.server.commit(tx, [some(), some()])
            case 15: w.server.prune()
            case 16: w.server.bump(["my_training", "my_plan", "my_endurance"].randomElement(using: &w.rng)!)
            case 17: w.server.rebase()
            default: break
            }
        }
        for _ in 0..<12 {
            let store = try folder.open()
            let limit = Int.random(in: 1...5, using: &rng)
            _ = await engine(store, limit: limit) { request in
                try world.with { w in
                    live(&w)
                    if Int.random(in: 0..<12, using: &w.rng) == 0 { throw URLError(.timedOut) }
                    let answer = w.server.answer(request)
                    if Int.random(in: 0..<12, using: &w.rng) == 0 { throw URLError(.networkConnectionLost) }
                    return answer
                }
            }.pull()
            try store.close()
        }
        world.with { w in for tx in w.late { w.server.commit(tx, [("sets", "late\(tx)", 1)]) } }
        let store = try folder.open()
        #expect(await engine(store, limit: 3) { r in world.with { $0.server.answer(r) } }.pull().isWhole)
        expectSame(try store.contents(), world.now.server.contents, "seed \(seed)")
    }

    /// Contract section 3: a ledger row held when the data rounds BEGIN has its
    /// data at the end of a whole pass. A data round resumed from an earlier
    /// pass began too early for that, so another follows it.
    @Test func aResumedRoundIsFollowedByOneThatBeganInThisPass() async throws {
        let store = try folder.open()
        // A transaction that took its number before every row here.
        let server = Box(FakeServer())
        let early = server.with { $0.begin() }
        server.with { $0 = Self.filled($0) }
        let made = Box(0)
        // Dies inside `training`, past where the late transaction will land.
        let first = await engine(store, limit: 2) { request in
            let streams = String(decoding: request.httpBody!, as: UTF8.self)
            if streams.contains("my_training"), made.with({ $0 += 1; return $0 }) == 3 { throw URLError(.timedOut) }
            return server.with { $0.answer(request) }
        }.pull()
        #expect(first.failures == ["training": .noAnswer] && first.finished == ["ledger", "plan"])
        server.with {
            $0.write(("sets", "after", 1))
            // It commits last, behind the page the resumed round goes on from.
            $0.commit(early, [("sets", "late", 1), ("client_mutations", "late", 1)])
        }
        let second = await engine(store, limit: 2) { r in server.with { $0.answer(r) } }.pull()
        #expect(second.isWhole)
        #expect(try store.row("client_mutations", "late") != nil && store.row("sets", "late") != nil)
    }

    /// The app opens a workout in the middle of a pass: no further page is asked
    /// for, the saved ones stay, and the next pull goes on from there.
    @Test func aPassStopsBetweenPagesWhenToldAndGoesOnLater() async throws {
        let server = Box(Self.filled()), asked = Box(0), free = Box(true)
        let store = try folder.open()
        let engine = PullEngine(store: store, config: config, accessToken: { token(for: alice) }, send: { r in
            asked.with { $0 += 1 }
            if asked.now == 3 { free.with { $0 = false } }
            return server.with { $0.answer(r) }
        }, pageLimit: 2, retryDelays: [], mayContinue: { free.now })
        let result = await engine.pull()
        #expect(asked.now == 3)
        #expect(!result.isWhole && Array(result.failures.values) == [.paused])
        let kept = try store.contents()
        #expect(!kept.isEmpty)
        #expect(await engine.pull().failures.values.first == .paused)
        #expect(asked.now == 3)
        free.with { $0 = true }
        #expect(await engine.pull().isWhole)
        expectSame(try store.contents(), server.now.contents, "after the pause")
    }
}
