import CoreBridge
import Foundation
import StrengthStore
import SyncedStore
import Testing
@testable import StrengthSync

// When the pull runs and what it proves (LocalSync), and the log laid over the
// rows (LocalAnswers). Every phone here keeps real files; `relaunch` opens them
// again with nothing closed or flushed, as after a kill.

private let monday = "2026-12-07", sunday = "2026-12-13"

/// Runs `body` once the first time it is called.
private final class Once: @unchecked Sendable {
    private let lock = NSLock()
    private var spent = false
    func callAsFunction(_ body: () async throws -> Void) async rethrows {
        let first = lock.withLock { defer { spent = true }; return !spent }
        if first { try await body() }
    }
}

@Suite struct LocalOverlayTests {
    let world = LocalWorld()
    init() { world.plan() }

    @Test func nothingIsAnsweredBeforeTheFirstPullAndAllOfItOfflineAfter() async throws {
        world.write("sessions", "old", ["started_at": "2026-12-01T09:00:00+00:00", "ended_at": "2026-12-01T10:00:00+00:00",
                                        "planned_workout_id": "mon", "session_rpe": 8])
        world.write("sets", "x", ["session_id": "old", "exercise_id": "squat", "set_index": 0, "set_type": "working", "load_kg": 90,
                                  "reps": 5, "performed_at": "2026-12-01T09:10:00+00:00", "entered_load": 90, "entered_unit": "kg"])
        let phone = try LocalPhone(world)
        #expect(await phone.sync.record() == nil)
        #expect(await phone.sync.week(from: monday, to: sunday) == nil)
        await phone.settle()

        world.offline = true
        try phone.relaunch()
        // Nothing has been asked yet, so nothing is known to have failed.
        #expect(await phone.sync.record()?.stale == nil)
        await phone.sync.pull()
        let record = try #require(await phone.sync.record())
        #expect(record.stale == .offline && record.fetchedAt == ISOTime.date("2026-12-08T10:00:00Z"))
        #expect(record.value.sessions == [SessionSummary(id: "old", plannedWorkoutId: "mon", startedAt: "2026-12-01T09:00:00+00:00",
                                                         endedAt: "2026-12-01T10:00:00+00:00", sessionRpe: 8)])
        #expect(record.value.labels == ["mon": "Day mon"] && record.value.names == ["squat": "Squat"])
        let week = try #require(await phone.sync.week(from: monday, to: sunday)?.value)
        #expect(week.plan.workouts.map(\.id) == ["mon"] && week.plan.doneWorkoutIds == ["mon"] && week.plan.programNames == ["p": "Base"])
        #expect(week.prescriptions["mon"]?.map(\.exerciseName) == ["Squat", "Press"])
        #expect(week.prescriptions["mon"]?.first?.resolvedLoadKg == 100)
        let session = try #require(await phone.sync.session("old", identityMatches: true)?.value)
        #expect(session.sets.map(\.row.loadKg) == [90] && session.sets.map(\.receipt) == [.saved])
        // Not a session this store knows: not "a session with no sets".
        #expect(await phone.sync.session("nope", identityMatches: true) == nil)
    }

    /// On the phone, sent, pulled, and long after: always once, and its receipt
    /// only ever says what is proven.
    @Test func aSetShowsAtOnceAndStaysOnce() async throws {
        let phone = try LocalPhone(world)
        await phone.settle()
        try phone.start("s", day: "mon")
        try phone.set("a", in: "s")
        func look() async throws -> (SetReceipt, Bool) {
            let sets = try #require(await phone.sets("s")), record = try #require(await phone.sync.record()?.value)
            #expect(sets.map(\.id) == ["a"])
            #expect(record.sessions.map(\.id) == ["s"])
            let lift = try #require(record.index(e1rms: []).entries.first { $0.exerciseId == "squat" })
            #expect(lift.sessions == [.init(id: "s", sets: 1, at: lift.lastAt)])
            return (sets[0].receipt, lift.onPhone)
        }
        #expect(try await look() == (.onThisPhone, true))
        await phone.worker.flush()
        #expect(try await look() == (.saved, false))
        await phone.sync.pull()
        #expect(try await look() == (.saved, false))
        await phone.sync.pull()
        try phone.relaunch()
        #expect(try await look() == (.saved, false))
    }

    /// Voided on another device after it left here. The log still holds the set
    /// for ever, and must not bring it back.
    @Test func whatAnotherDeviceTookAwayStaysAway() async throws {
        let phone = try LocalPhone(world)
        try phone.start("s")
        try phone.set("a", in: "s")
        try phone.set("b", in: "s", index: 1)
        try phone.start("t", at: "2026-12-08T12:00:00.000Z")
        await phone.settle()
        world.write("set_voids", "a", ["set_id": "a"])
        world.write("sessions", "t", ["discarded_at": "2026-12-08T13:00:00+00:00"])
        await phone.sync.pull()
        #expect(await phone.sets("s")?.map(\.id) == ["b"])
        let record = try #require(await phone.sync.record()?.value)
        #expect(record.sessions.map(\.id) == ["s"])
        #expect(record.index(e1rms: []).entries.first?.sessions.first?.sets == 1)
    }

    /// The same, when the void arrives in the very pull that first brings the
    /// set, whose upload is still unanswered here.
    @Test func aVoidThatComesWithTheSetWins() async throws {
        let phone = try LocalPhone(world)
        try phone.start("s")
        try phone.set("a", in: "s")
        world.losesAnswers = true
        await phone.worker.flush() // The session lands; its answer is lost.
        await phone.worker.flush()
        for m in try phone.log.all() { world.land(m) }
        world.write("set_voids", "a", ["set_id": "a"])
        await phone.sync.pull()
        #expect(try phone.log.unsent().count == 2)
        #expect(await phone.sets("s")?.isEmpty == true)
        #expect(await phone.sync.record()?.value.index(e1rms: []).entries.isEmpty == true)
    }

    /// The replacement is sent, its void is not. One set shows at every point,
    /// and the server's two live rows are never both shown.
    @Test func aCorrectionInFlightShowsOnlyTheReplacement() async throws {
        let phone = try LocalPhone(world)
        try phone.start("s")
        let first = try phone.set("a", in: "s")
        await phone.settle()
        let next = try phone.correct(first, kg: 110)
        func look() async throws -> SetReceipt {
            let sets = try #require(await phone.sets("s"))
            #expect(sets.map(\.id) == [next.id] && sets.map(\.row.loadKg) == [110])
            #expect(sets[0].row.setIndex == first.setIndex && sets[0].row.performedAt == first.performedAt)
            let entry = try #require(await phone.sync.record()?.value.index(e1rms: []).entries.first)
            #expect(entry.sessions.map(\.sets) == [1])
            return sets[0].receipt
        }
        #expect(try await look() == .onThisPhone)
        // Only the replacement gets through.
        let insert = try #require(try phone.log.unsent().first { $0.name == .logSet })
        world.land(insert)
        try phone.log.markAcked(insert.mutationId)
        #expect(try await look() == .correctionWaiting)
        await phone.sync.pull()
        #expect(world.live["s"] == ["a", next.id])
        #expect(try await look() == .correctionWaiting)
        try phone.relaunch()
        #expect(try await look() == .correctionWaiting)
        await phone.settle()
        #expect(world.live["s"] == [next.id])
        #expect(try await look() == .saved)
    }

    /// The answer to an upload is lost, the pull brings the row, and the write
    /// is sent again.
    @Test func aRowDeliveredTwiceIsOneSet() async throws {
        let phone = try LocalPhone(world)
        await phone.settle()
        try phone.start("s")
        try phone.set("a", in: "s")
        world.losesAnswers = true
        for m in try phone.log.all() { world.land(m) }
        await phone.sync.pull()
        #expect(await phone.sets("s")?.map(\.receipt) == [.saved], "the server has this exact UUID")
        #expect(await phone.sync.record()?.value.index(e1rms: []).entries.map(\.onPhone) == [false])
        world.losesAnswers = false
        await phone.settle()
        world.rebase() // And every row once more.
        await phone.sync.pull()
        #expect(await phone.sets("s")?.map(\.id) == ["a"])
        #expect(await phone.sync.record()?.value.sessions.map(\.id) == ["s"])
    }

    @Test func finishingSkippingAndNotesShowBeforeTheyAreSent() async throws {
        let phone = try LocalPhone(world)
        await phone.settle()
        try phone.start("s", day: "mon")
        try phone.set("a", in: "s")
        try SessionWrites.setNote(phone.log, sessionId: "s", setId: "a", note: "Slow")
        try SessionWrites.finish(phone.log, sessionId: "s", endedAt: ISOTime.date("2026-12-08T10:00:00Z")!, sessionRpe: 7,
                                 skips: [SessionSkipInsert(id: "k", sessionId: "s", prescriptionId: nil, exerciseId: "press",
                                                           scope: .exercise, reason: "Sore")])
        for sent in [false, true] {
            if sent { await phone.settle() }
            let s = try #require(await phone.sync.session("s", identityMatches: true)?.value)
            #expect(s.notes == ["a": "Slow"] && s.skips.map(\.id) == ["k"] && s.names == ["squat": "Squat", "press": "Press"])
            let row = try #require(await phone.sync.record()?.value.sessions.first)
            #expect(row.endedAt != nil && row.sessionRpe == 7)
        }
        #expect(await phone.sync.week(from: monday, to: sunday)?.value.plan.doneWorkoutIds == ["mon"])
        // Changed since on another device: the log's old note is not laid over it.
        world.write("set_notes", "a", ["note": "Fast"])
        await phone.sync.pull()
        #expect(await phone.sync.session("s", identityMatches: true)?.value.notes == ["a": "Fast"])
    }

    /// Postgres refuses to discard a session with sets: it stays in the history.
    @Test func aRefusedDiscardHidesNothing() async throws {
        let phone = try LocalPhone(world)
        try phone.start("s")
        try phone.set("a", in: "s")
        await phone.settle()
        let m = try SessionWrites.discard(phone.log, sessionId: "s")
        #expect(await phone.sync.record()?.value.sessions.isEmpty == true)
        #expect(await phone.sync.record()?.value.index(e1rms: []).entries.isEmpty == true)
        try phone.log.markDead(m.mutationId, error: MutationError(message: "has sets", code: "23514", status: 400))
        #expect(await phone.sync.record()?.value.sessions.map(\.id) == ["s"])
        #expect(await phone.sync.record()?.value.index(e1rms: []).entries.count == 1)
    }

    @Test func theServersE1rmsAreKeptOnlyForSessionsThatStillCount() async throws {
        let phone = try LocalPhone(world)
        try phone.start("s")
        try phone.set("a", in: "s")
        await phone.settle()
        let e1rms = [SessionE1rm(exerciseId: "squat", sessionId: "gone", performedAt: "2026-12-09T00:00:00+00:00", bestE1rmKg: 200),
                     SessionE1rm(exerciseId: "squat", sessionId: "s", performedAt: "2026-12-08T00:00:00+00:00", bestE1rmKg: 116)]
        #expect(await phone.sync.record()?.value.index(e1rms: e1rms).entries.first?.e1rmKg == 116)
        #expect(await phone.sync.record()?.value.index(e1rms: []).entries.first?.e1rmKg == nil)
    }
}

@Suite struct LocalPullTests {
    let world = LocalWorld()
    init() { world.plan() }

    /// A write acknowledged while a pass runs may have landed behind it: only
    /// the next pass proves the rows hold it.
    @Test func aReceiptDuringAPassProvesNothing() async throws {
        let phone = try LocalPhone(world), once = Once()
        await phone.settle()
        try phone.start("s")
        try phone.set("a", in: "s")
        let first = world.requests
        world.beforePull = { n in
            // The training group's rows have just been read.
            if n == first + 4 { await once { await phone.worker.flush() } }
        }
        await phone.sync.pull()
        #expect(try phone.log.unsent().isEmpty)
        #expect(await phone.sets("s")?.map(\.id) == ["a"], "acknowledged, and not in the rows")
        await phone.sync.pull()
        world.write("set_voids", "a", ["set_id": "a"])
        await phone.sync.pull()
        #expect(await phone.sets("s")?.isEmpty == true)
    }

    /// One group refused: the pass is not whole, so no overlay goes, and the
    /// strength screens answer as long as it is not one of theirs.
    @Test func aRefusalElsewhereDropsNoOverlay() async throws {
        let phone = try LocalPhone(world)
        await phone.settle()
        try phone.start("s")
        try phone.set("a", in: "s")
        world.refuses = ["my_endurance"]
        await phone.settle()
        #expect(try await phone.sync.store.read { try $0.settled() }.isEmpty)
        #expect(await phone.sets("s")?.map(\.id) == ["a"])
        world.refuses = ["library"]
        await phone.sync.pull()
        #expect(await phone.sync.record() == nil)
        world.refuses = []
        await phone.sync.pull()
        #expect(await phone.sync.record() != nil)
        #expect(try await phone.sync.store.read { try $0.settled() }.count == 2)
    }

    /// Rows from a while ago still answer a page, but a set is not fixed from them.
    @Test func setsAreCaughtUpForAMinuteAfterTheyWereRead() async throws {
        let world = self.world, clock = HandClock()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("local-clock-\(UUID().uuidString)")
        defer { try? FileManager.default.removeItem(at: folder) }
        let sync = try LocalSync(directory: folder, log: try MutationLog.inMemory(ownerId: ann),
                                 config: SupabaseConfig(url: URL(string: "https://db.example.test")!, anonKey: "anon"), live: false,
                                 accessToken: { bearer(ann) }, send: { try await world.send($0) }, retryDelays: [],
                                 now: { clock.now }, onChange: {})
        #expect(await sync.isCaughtUp == false)
        // Another part refused says nothing about the sets.
        world.refuses = ["my_endurance"]
        await sync.pull()
        #expect(await sync.isCaughtUp)
        clock.pass(61)
        #expect(await sync.record() != nil)
        #expect(await sync.isCaughtUp == false)
        world.refuses = ["my_training"]
        await sync.pull()
        #expect(await sync.isCaughtUp == false)
        world.refuses = []
        await sync.pull()
        #expect(await sync.isCaughtUp)
    }

    /// No request while a workout is open; what was wanted runs when it ends.
    @Test func aWorkoutHoldsThePullBack() async throws {
        let phone = try LocalPhone(world, live: true)
        await phone.sync.pull()
        #expect(world.requests == 0)
        phone.sync.setLive(false)
        try await until { await phone.sync.record() != nil }

        // One that starts between two pages stops the pass there.
        let before = world.requests
        world.day("tue", "2026-12-08", ["squat"])
        world.beforePull = { n in if n == before + 1 { phone.sync.setLive(true) } }
        await phone.sync.pull()
        #expect(world.requests == before + 1)
        #expect(await phone.sync.week(from: monday, to: sunday)?.value.plan.workouts.map(\.id) == ["mon"], "as it was, and not an error")
        phone.sync.setLive(false)
        try await until { await phone.sync.week(from: monday, to: sunday)?.value.plan.workouts.count == 2 }
    }

    @Test func aDrainedUploadPullsOnce() async throws {
        let phone = try LocalPhone(world)
        let at = Date()
        func status(_ s: UploadStatus.State, _ t: Date?) -> UploadStatus { UploadStatus(state: s, known: true, lastError: nil, lastSyncedAt: t) }
        await phone.sync.uploads(status(.idle, nil))
        await phone.sync.uploads(status(.sending, at))
        await phone.sync.uploads(status(.waitingToRetry, at))
        #expect(world.requests == 0)
        await phone.sync.uploads(status(.idle, at))
        #expect(world.requests == 6)
        await phone.sync.uploads(status(.idle, at))
        #expect(world.requests == 6)
        await phone.sync.pull(ifOlderThan: 60)
        #expect(world.requests == 6)
        await phone.sync.pull(ifOlderThan: 0)
        #expect(world.requests == 12)
    }

    /// What a screen is told before it reads.
    @Test func aScreenIsAnsweredFromTheRowsWhenTheyAreAsGoodAsTheServer() async throws {
        let phone = try LocalPhone(world)
        // The first pull does not hold a pulled-down screen up.
        #expect(await phone.sync.canAnswer(refreshing: true, online: true))
        #expect(await phone.sync.record() == nil)
        try await until { await phone.sync.record() != nil }
        await phone.sync.pull()
        world.day("tue", "2026-12-08", ["squat"])
        #expect(await phone.sync.canAnswer(refreshing: true, online: true))
        #expect(await phone.sync.week(from: monday, to: sunday)?.value.plan.workouts.count == 2)
        // Asked again at once: nothing more is sent.
        let asked = world.requests
        #expect(await phone.sync.canAnswer(refreshing: false, online: true))
        #expect(world.requests == asked)
        // Known to be offline: said without waiting for a request to fail.
        #expect(await phone.sync.canAnswer(refreshing: false, online: false))
        #expect(await phone.sync.record()?.stale == .offline)
        // A workout holds the pull back: the server is asked, if there is one.
        phone.sync.setLive(true)
        #expect(await phone.sync.canAnswer(refreshing: true, online: true) == false)
        #expect(await phone.sync.canAnswer(refreshing: true, online: false))
        #expect(world.requests == asked)
        await phone.sync.close()
        #expect(await phone.sync.canAnswer(refreshing: false, online: true) == false)
    }

    /// While the server has it read everything again there is no local answer,
    /// and none of it is lost: what was uploaded, and what never was.
    @Test func aResetFallsBackUntilItIsRead() async throws {
        let phone = try LocalPhone(world, page: 2)
        try phone.start("s")
        try phone.set("a", in: "s")
        await phone.settle()
        try phone.set("b", in: "s", index: 1)
        world.rebase()
        let start = world.requests
        world.beforePull = { n in
            // Three for the ledger; then the plan's reset, its pages, and the
            // training's reset. Between two groups both are whole.
            if [5, 6, 7, 9].contains(n - start) { #expect(await phone.sync.record() == nil) }
            if n == start + 9 { throw URLError(.networkConnectionLost) }
        }
        await phone.sync.pull()
        #expect(await phone.sync.record() == nil)
        world.beforePull = nil
        try phone.relaunch()
        #expect(await phone.sync.record() == nil, "still part way through")
        await phone.sync.pull()
        #expect(await phone.sets("s")?.map(\.id) == ["a", "b"])
    }

    /// Cut between two pages of one round, what one change wrote may be here in
    /// part: a plan with half of an edit is not a plan.
    @Test func halfARoundIsNotAnswered() async throws {
        let phone = try LocalPhone(world, page: 2)
        await phone.settle()
        world.day("mon", "2026-12-07", ["press", "squat"])
        let start = world.requests
        world.beforePull = { n in if n == start + 3 { throw URLError(.networkConnectionLost) } }
        await phone.sync.pull()
        world.beforePull = nil
        #expect(await phone.sync.week(from: monday, to: sunday) == nil)
        await phone.sync.pull()
        #expect(await phone.sync.week(from: monday, to: sunday)?.value.prescriptions["mon"]?.map(\.exerciseId) == ["press", "squat"])
    }

    /// A day whose exercise has not arrived is not shown a lift short.
    @Test func aDayThatDoesNotAddUpIsNotAnswered() async throws {
        let phone = try LocalPhone(world)
        await phone.settle()
        world.refuses = ["library"]
        world.write("exercises", "row", ["name": "Row"])
        world.day("tue", "2026-12-08", ["squat", "row"])
        await phone.sync.pull()
        try phone.relaunch() // What was refused is not remembered; the rows are.
        #expect(await phone.sync.week(from: monday, to: sunday) == nil)
        #expect(await phone.sync.week(from: monday, to: monday) != nil)
    }

    @Test func theWeekLeavesThePlanForAWorkoutOffline() async throws {
        let phone = try LocalPhone(world), cache = try ReadCache.inMemory()
        await phone.settle()
        let asOf = ISOTime.date("2026-12-08T10:00:00Z")!
        // A newer copy, fetched since the pull, is left alone.
        try cache.put("rx:mon", Data("[]".utf8), at: asOf + 1)
        _ = await phone.sync.week(from: monday, to: sunday, saving: cache)
        #expect(try cache.get("rx:mon")?.0 == Data("[]".utf8))
        try cache.put("rx:mon", Data("[]".utf8), at: asOf - 1)
        let week = await phone.sync.week(from: monday, to: sunday, saving: cache)
        // Read back the way the workout does, with no network.
        let reads = SupabaseReads(config: SupabaseConfig(url: URL(string: "https://x.test")!, anonKey: "k"), cache: cache, token: { "t" },
                                  load: { _ in throw URLError(.notConnectedToInternet) }, wait: { _ in })
        let rx = await reads.prescriptions(plannedWorkoutId: "mon")
        #expect(rx?.value == week?.value.prescriptions["mon"] && rx?.fetchedAt == asOf && rx?.stale == .offline)
        #expect(await reads.week(from: monday, to: sunday)?.value == week?.value.plan)
        #expect(await reads.exercises(ids: ["squat", "press"])?.value.map(\.equipment) == ["dumbbell", "barbell"])
    }
}

@Suite struct LocalAccountTests {
    let world = LocalWorld()
    init() { world.plan() }

    @Test func closingLeavesNoFileAndNoAnswer() async throws {
        let phone = try LocalPhone(world)
        await phone.settle()
        await phone.sync.close()
        #expect(await phone.sync.record() == nil)
        #expect(try FileManager.default.contentsOfDirectory(atPath: phone.synced.path).isEmpty)
        let asked = world.requests
        await phone.sync.pull()
        #expect(world.requests == asked)
        await phone.sync.close()
    }

    /// Signed out while a page is on its way: it is not saved.
    @Test func closingDuringAPullSavesNothing() async throws {
        let phone = try LocalPhone(world, page: 1), once = Once()
        world.beforePull = { n in
            if n == 3 { await once { Task { await phone.sync.close() }; try? await Task.sleep(for: .milliseconds(50)) } }
        }
        await phone.sync.pull()
        await phone.sync.close()
        #expect(world.requests == 3)
        try await until { try FileManager.default.contentsOfDirectory(atPath: phone.synced.path).isEmpty }
    }

    /// The session flips to another account under an open store: nothing is
    /// asked for with its token, and the screens go back to the server.
    @Test func anotherAccountsTokenPullsNothing() async throws {
        let phone = try LocalPhone(world)
        await phone.settle()
        phone.tokenOf = ben
        try phone.relaunch()
        let asked = world.requests
        await phone.sync.pull()
        #expect(world.requests == asked)
        #expect(await phone.sync.record() == nil)
    }

    /// The app was killed between signing out and deleting the file.
    @Test func aFileLeftBehindGoesAtTheNextLaunch() async throws {
        let phone = try LocalPhone(world)
        await phone.settle()
        try LocalSync.forget(directory: phone.synced, except: ben)
        #expect(try FileManager.default.contentsOfDirectory(atPath: phone.synced.path).isEmpty)
    }

    /// The file is only a copy: one that does not open is read again.
    @Test func aBrokenFileStartsAgain() async throws {
        let phone = try LocalPhone(world)
        await phone.settle()
        try phone.start("s")
        try phone.set("a", in: "s")
        let file = phone.synced.appendingPathComponent("synced-\(ann).sqlite")
        for suffix in ["-wal", "-shm"] { try? FileManager.default.removeItem(atPath: file.path + suffix) }
        try Data("not a database, and long enough to be read as one".utf8).write(to: file)
        try phone.relaunch()
        #expect(await phone.sync.record() == nil)
        await phone.sync.pull()
        #expect(await phone.sets("s")?.map(\.id) == ["a"], "never in the broken file")
    }
}

@MainActor @Suite struct KeeperTests {
    let world = LocalWorld()
    let folder = FileManager.default.temporaryDirectory.appendingPathComponent("keeper-\(UUID().uuidString)")
    let keeper: LocalKeeper
    typealias Held = (link: LocalLink, log: MutationLog)

    init() {
        world.plan()
        let world = self.world
        keeper = LocalKeeper(directory: folder, config: SupabaseConfig(url: URL(string: "https://db.example.test")!, anonKey: "anon"),
                             token: { bearer($0) }, send: { try await world.send($0) }, onChange: {})
    }

    func account(_ owner: String) throws -> Held { (LocalLink(), try MutationLog.inMemory(ownerId: owner)) }
    var files: Set<String> {
        Set(((try? FileManager.default.contentsOfDirectory(atPath: folder.path)) ?? []).filter { $0.hasSuffix(".sqlite") })
    }

    @Test func eachAccountHasItsOwnRowsAndLeavesNone() async throws {
        let first = try account(ann), second = try account(ben)
        keeper.keep(first)
        await keeper.settled()
        let sync = try #require(first.link.sync)
        try await until { await sync.record() != nil }
        #expect(files == ["synced-\(ann).sqlite"])
        // Asked twice (a token refreshed): the same store.
        keeper.keep(first)
        await keeper.settled()
        #expect(first.link.sync === sync)

        keeper.keep(nil)
        #expect(first.link.sync == nil, "at once, not when the file is gone")
        keeper.keep(second)
        await keeper.settled()
        #expect(await sync.record() == nil)
        #expect(files == ["synced-\(ben).sqlite"] && second.link.sync != nil && first.link.sync == nil)
        keeper.keep(nil)
        await keeper.settled()
        #expect(files.isEmpty)
    }

    /// Off and on, out and in, faster than a store opens.
    @Test func onlyTheLastAnswerCounts() async throws {
        let first = try account(ann), second = try account(ben)
        for order in [[first, nil, second], [first, second, first], [nil, first, nil], [first, nil, first]] as [[Held?]] {
            for (i, held) in order.enumerated() {
                keeper.keep(held)
                if i == 0 { await Task.yield() } // The first is on its way.
            }
            await keeper.settled()
            for held in [first, second] { #expect((held.link.sync != nil) == (order.last!?.link === held.link)) }
            #expect(files == Set(order.last!.map { ["synced-\($0.log.ownerId).sqlite"] } ?? []))
        }
    }

    /// A workout already open when the store opens holds the first pull back.
    @Test func aWorkoutOpenAtLaunchIsNotSlowed() async throws {
        let held = try account(ann)
        keeper.live = true
        keeper.keep(held)
        await keeper.settled()
        let sync = try #require(held.link.sync)
        await sync.pull()
        #expect(world.requests == 0)
        keeper.live = false
        try await until { await sync.record() != nil }
    }
}

@Suite struct DirectWriteTests {
    let world = LocalWorld(), link = LocalLink()
    init() { world.plan() }
    struct Lost: Error {}

    func days(_ phone: LocalPhone) async -> [String]? { await phone.sync.week(from: monday, to: sunday)?.value.plan.workouts.map(\.id) }

    /// The lifter's own edit is never missing: the rows do not answer until a
    /// pull has brought it.
    @Test func anEditIsNeverMissing() async throws {
        let phone = try LocalPhone(world)
        await phone.settle()
        await link.attach(phone.sync)
        await link.write([.plan]) {
            #expect(await days(phone) == nil)
            // A pull that runs, and ends, while the write is out.
            await phone.sync.pull()
            #expect(await days(phone) == nil)
            world.day("tue", "2026-12-08", ["squat"])
        }
        // The answer, whenever it comes, has the edit.
        try await until { await days(phone) != nil }
        #expect(await days(phone) == ["mon", "tue"])
    }

    /// Killed with the write out, or its answer lost: the next launch, offline,
    /// still knows its rows are behind.
    @Test func aKillInTheMiddleIsRemembered() async throws {
        let phone = try LocalPhone(world)
        await phone.settle()
        await link.attach(phone.sync)
        world.offline = true
        await #expect(throws: Lost.self) {
            try await link.write([.plan]) {
                world.day("tue", "2026-12-08", ["squat"])
                try phone.relaunch()
                #expect(await days(phone) == nil)
                throw Lost()
            }
        }
        #expect(await days(phone) == nil)
        await phone.sync.pull()
        #expect(await days(phone) == nil)
        world.offline = false
        await phone.sync.pull()
        #expect(await days(phone) == ["mon", "tue"])
    }

    /// The store opens after the account does.
    @Test(arguments: [false, true])
    func anEditBeforeTheStoreOpenedIsKnownToIt(_ opensDuringIt: Bool) async throws {
        let phone = try LocalPhone(world)
        await phone.settle()
        world.offline = true
        await link.write([.plan]) { if opensDuringIt { await link.attach(phone.sync) } }
        if !opensDuringIt { await link.attach(phone.sync) }
        #expect(link.sync === phone.sync)
        #expect(await days(phone) == nil)
        world.offline = false
        await phone.sync.pull()
        #expect(await days(phone) == ["mon"])
        #expect(link.detach() === phone.sync && link.sync == nil)
    }

    /// A plan edit that could not be sent does not take the history away.
    @Test func anEditLeavesTheHistory() async throws {
        let phone = try LocalPhone(world)
        await phone.settle()
        await link.attach(phone.sync)
        world.offline = true
        await link.write([.plan]) {}
        await phone.sync.pull()
        #expect(await days(phone) == nil)
        #expect(await phone.sync.record() != nil)
    }
}

@Suite struct PhoneLifeTests {
    /// The app is killed at every request of a pull, with a set unsent, one
    /// sent and one corrected. Each launch reads the truth or nothing.
    @Test(arguments: [1, 3, 1000])
    func aKillAtAnyRequestLosesAndDoublesNothing(_ page: Int) async throws {
        var n = 1, reached = true
        while reached {
            let world = LocalWorld()
            world.plan()
            let phone = try LocalPhone(world, page: page)
            try phone.start("s")
            let a = try phone.set("a", in: "s")
            await phone.settle()
            try phone.set("b", in: "s", index: 1)
            let c = try phone.correct(a, kg: 105)
            await phone.worker.flush()
            try phone.set("d", in: "s", index: 2)
            world.day("tue", "2026-12-08", ["press"])
            let truth: Set = ["b", c.id, "d"]
            let from = world.requests, cut = n
            reached = false
            let hit = Flag()
            world.beforePull = { k in
                guard k == from + cut else { return }
                hit.raise()
                throw URLError(.networkConnectionLost)
            }
            await phone.sync.pull()
            reached = hit.isUp
            world.beforePull = nil
            world.offline = true
            try phone.relaunch()
            func check(_ when: String) async {
                if let sets = await phone.sets("s") {
                    #expect(sets.count == 3 && Set(sets.map(\.id)) == truth, "page \(page), cut \(cut), \(when)")
                }
                if let record = await phone.sync.record()?.value {
                    #expect(record.index(e1rms: []).entries.map { $0.sessions.map(\.sets) } == [[3]], "page \(page), cut \(cut), \(when)")
                }
            }
            await check("after the kill")
            world.offline = false
            await phone.settle()
            #expect(await phone.sets("s") != nil)
            await check("at the end")
            #expect(world.live["s"] == truth)
            n += 1
        }
        #expect(n > 6)
    }

    /// Months of use in a random order: two devices, lost answers, no signal,
    /// kills, resets, voids from elsewhere. At every step a set shows once if it
    /// should, never if it should not, or the store gives no answer; and when
    /// all is quiet, phone and server agree.
    @Test(arguments: 0..<12)
    func aLongLifeNeverLosesOrDoublesASet(_ seed: Int) async throws {
        var rng = Seeded(state: UInt64(seed) &* 7919 &+ 1)
        let world = LocalWorld()
        world.plan()
        let phone = try LocalPhone(world, page: Int.random(in: 1...4, using: &rng))
        /// Logged here and not corrected here: shown unless voided elsewhere.
        var mine: [String: [String: SetRow]] = [:]
        var corrected = Set<String>(), voided = Set<String>()
        var n = 0, answers = 0
        func check(_ quiet: Bool) async throws {
            let record = await phone.sync.record()?.value
            for (session, rows) in mine {
                guard let shown = await phone.sets(session)?.map(\.id) else { continue }
                answers += 1
                let ids = Set(shown)
                #expect(shown.count == ids.count, "seed \(seed), step \(n): twice")
                #expect(ids.isSuperset(of: Set(rows.keys).subtracting(voided)), "seed \(seed), step \(n): missing")
                #expect(ids.isDisjoint(with: corrected), "seed \(seed), step \(n): the original of a correction")
                if quiet { #expect(ids == world.live[session] ?? [], "seed \(seed), step \(n)") }
                if let record {
                    let counted = record.index(e1rms: []).entries.flatMap(\.sessions).filter { $0.id == session }.map(\.sets).reduce(0, +)
                    #expect(counted == ids.count, "seed \(seed), step \(n): the lifts and the session disagree")
                }
            }
            if let record { #expect(Set(record.sessions.map(\.id)).isSuperset(of: mine.keys) && record.sessions.count == Set(record.sessions.map(\.id)).count) }
        }
        for _ in 0..<60 {
            n += 1
            let session = "s\(Int.random(in: 0..<3, using: &rng))"
            switch Int.random(in: 0..<12, using: &rng) {
            case 0...3:
                if mine[session] == nil { try phone.start(session); mine[session] = [:] }
                mine[session]!["n\(n)"] = try phone.set("n\(n)", in: session, index: n)
            case 4:
                guard let old = mine[session]?.values.filter({ !voided.contains($0.id) }).min(by: { $0.id < $1.id }) else { continue }
                let new = try phone.correct(old, kg: old.loadKg + 5)
                mine[session]![old.id] = nil
                mine[session]![new.id] = new
                corrected.insert(old.id)
            case 5:
                guard let id = mine[session]?.keys.sorted().last, world.has("sets", id) else { continue }
                world.write("set_voids", id, ["set_id": id])
                voided.insert(id)
            case 6: world.offline.toggle()
            case 7: world.losesAnswers.toggle()
            case 8: world.rebase()
            case 9:
                let cut = world.requests + Int.random(in: 1...5, using: &rng)
                world.beforePull = { if $0 == cut { throw URLError(.networkConnectionLost) } }
                await phone.sync.pull()
                world.beforePull = nil
                try phone.relaunch()
            case 10: await phone.worker.flush()
            default: await phone.sync.pull()
            }
            try await check(false)
        }
        world.offline = false
        world.losesAnswers = false
        await phone.settle()
        await phone.sync.pull()
        #expect(try phone.log.unsent().isEmpty)
        answers = 0
        try await check(true)
        #expect(answers == mine.count)
    }
}

private final class HandClock: @unchecked Sendable {
    private let lock = NSLock()
    private var time = Date()
    func pass(_ seconds: TimeInterval) { lock.withLock { time += seconds } }
    var now: Date { lock.withLock { time } }
}

private final class Flag: @unchecked Sendable {
    private let lock = NSLock()
    private var up = false
    func raise() { lock.withLock { up = true } }
    var isUp: Bool { lock.withLock { up } }
}

private struct Seeded: RandomNumberGenerator {
    var state: UInt64
    mutating func next() -> UInt64 {
        state &+= 0x9E37_79B9_7F4A_7C15
        var z = state
        z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
        z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
        return z ^ (z >> 31)
    }
}

/// Waits for work the code under test started by itself.
private func until(_ done: () async throws -> Bool, sourceLocation: SourceLocation = #_sourceLocation) async throws {
    for _ in 0..<500 {
        if try await done() { return }
        try await Task.sleep(for: .milliseconds(10))
    }
    Issue.record("still waiting", sourceLocation: sourceLocation)
}
