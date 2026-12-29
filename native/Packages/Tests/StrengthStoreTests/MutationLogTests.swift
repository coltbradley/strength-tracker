import Foundation
import Testing
import CoreBridge
@testable import StrengthStore

private let owner = "11111111-1111-1111-1111-111111111111"

func makeSet(_ id: String = UUID().uuidString.lowercased(), session: String = "s1", index: Int = 0,
             typed: Double = 100, unit: LoadUnit = .kg, entry: LoadEntryMode = .total, reps: Int = 5,
             at: String = "2026-12-06T10:00:00.000Z") throws -> SetRow {
    let b = try buildSetLoad(typedValue: typed, typedUnit: unit, loadEntry: entry)
    return SetRow(id: id, sessionId: session, exerciseId: "ex1", prescriptionId: "rx1", setIndex: index,
                  setType: .working, loadKg: b.loadKg, reps: reps, performedAt: at, restSecondsActual: nil,
                  loadEntry: b.loadEntry.rawValue, enteredLoad: b.enteredLoad, enteredUnit: b.enteredUnit?.rawValue,
                  rpe: nil, durationSeconds: nil)
}

@Suite struct MutationLogTests {
    @Test func aSetIsOnThisPhoneTheMomentItCommits() throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        try SessionWrites.startSession(log, SessionInsert(id: "s1", plannedWorkoutId: nil, startedAt: "2026-12-06T09:00:00.000Z"))
        let s = try makeSet()
        try SessionWrites.logSet(log, s)
        let live = try SessionWrites.liveSets(log, sessionId: "s1", serverSets: [], identityMatches: true)
        #expect(live.map(\.row) == [s])
        #expect(live[0].receipt == .onThisPhone)
        // The set waits behind its session's insert.
        let setWrite = try log.all().first { $0.name == .logSet }!
        let sessionWrite = try log.all().first { $0.name == .insertSession }!
        #expect(setWrite.dependencies == [sessionWrite.mutationId])
    }

    @Test func aRemovedSetIsOneVoidBehindItsOwnWrite() throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        let s = try makeSet()
        let write = try SessionWrites.logSet(log, s)
        let void = try SessionWrites.remove(log, s)
        #expect(void.name == .voidSet && void.dependencies == [write.mutationId])
        // Not a correction: the server refuses a set named as its own replacement.
        #expect(MutationEnvelopes.replacementSetId(for: void, in: log) == nil)
        #expect(try SessionWrites.liveSets(log, sessionId: "s1", serverSets: [s], identityMatches: true).isEmpty)
        // A set from another device has no write here to wait behind.
        #expect(try SessionWrites.remove(log, try makeSet()).dependencies.isEmpty)
    }

    @Test func aSetFixedOnAnotherDeviceIsNotShownBesideItsReplacement() throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        let mine = try makeSet(), unsent = try makeSet(index: 1, at: "2026-12-06T10:05:00.000Z"), fixed = try makeSet(reps: 6)
        let sent = try SessionWrites.logSet(log, mine)
        try SessionWrites.logSet(log, unsent)
        let live = try SessionWrites.liveSets(log, sessionId: "s1", serverSets: [fixed], identityMatches: true, settled: [sent.mutationId])
        #expect(live.map(\.id) == [fixed.id, unsent.id])
    }

    @Test func aTimedSetsSecondsCanBeFixed() throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        var s = try makeSet(typed: 24, reps: 0)
        s.durationSeconds = 45
        let built = try buildSetLoad(typedValue: 24, typedUnit: .kg, loadEntry: .total)
        #expect(try SessionWrites.correct(log, original: s, built: built, reps: 0, setType: .working, rpe: nil,
                                          durationSeconds: 45) == nil, "nothing changed")
        let fixed = try SessionWrites.correct(log, original: s, built: built, reps: 0, setType: .working, rpe: nil,
                                              durationSeconds: 60)
        #expect(fixed?.durationSeconds == 60 && fixed?.setIndex == s.setIndex && fixed?.performedAt == s.performedAt)
        // Never on a set that was counted in reps.
        let reps = try SessionWrites.correct(log, original: try makeSet(typed: 24), built: built, reps: 6, setType: .working,
                                             rpe: nil, durationSeconds: 60)
        #expect(reps?.durationSeconds == nil)
    }

    @Test func aNoteOverTheLimitIsRefusedNotCut() throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        #expect(throws: SetWriteRefused.self) {
            try SessionWrites.setNote(log, sessionId: "s1", setId: "a", note: String(repeating: "x", count: 1001))
        }
        let full = String(repeating: "x", count: 1000)
        try SessionWrites.setNote(log, sessionId: "s1", setId: "a", note: full)
        #expect(try SessionWrites.localNotes(log, sessionId: "s1") == ["a": full])
    }

    @Test func survivesReopeningTheFile() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let s = try makeSet()
        do {
            let log = try MutationLog(directory: dir, ownerId: owner)
            try SessionWrites.logSet(log, s)
        }
        let reopened = try MutationLog(directory: dir, ownerId: owner)
        #expect(try reopened.all().count == 1)
        #expect(try reopened.all()[0].decodeArgs(SetRow.self) == s)
        let mode = try reopened.db.read { try String.fetchOne($0, sql: "PRAGMA journal_mode") }
        #expect(mode == "wal")
        let sync = try reopened.db.read { try Int.fetchOne($0, sql: "PRAGMA synchronous") }
        #expect(sync == 2) // FULL
    }

    @Test func oneDatabaseFilePerAccount() throws {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        let a = try MutationLog(directory: dir, ownerId: "a")
        let b = try MutationLog(directory: dir, ownerId: "b")
        try SessionWrites.logSet(a, try makeSet())
        #expect(try a.all().count == 1)
        #expect(try b.all().isEmpty)
    }

    @Test func refusesALoadTheDatabaseWouldRefuse() throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        var s = try makeSet(typed: 225, unit: .lb)
        s.loadKg = 102.0 // disagrees with 225 lb
        #expect(throws: SetWriteRefused.self) { try SessionWrites.logSet(log, s) }
        #expect(try log.all().isEmpty)
        var t = try makeSet()
        t.durationSeconds = 0
        #expect(throws: SetWriteRefused.self) { try SessionWrites.logSet(log, t) }
    }

    @Test func correctionKeepsThePlaceAndHoldsTheVoidBehindTheReplacement() throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        let original = try makeSet(index: 1, at: "2026-12-06T10:05:00.000Z")
        try SessionWrites.logSet(log, original)
        let built = try buildSetLoad(typedValue: 105, typedUnit: .kg, loadEntry: .total)
        let next = try #require(try SessionWrites.correct(log, original: original, built: built, reps: 5,
                                                           setType: .working, rpe: nil))
        #expect(next.setIndex == original.setIndex)
        #expect(next.performedAt == original.performedAt)
        #expect(next.prescriptionId == original.prescriptionId)
        #expect(next.id != original.id)
        let rows = try log.all()
        let insert = rows.first { $0.name == .logSet && $0.entityId == next.id }!
        let void = rows.first { $0.name == .voidSet }!
        #expect(insert.seq! < void.seq!)
        #expect(void.dependencies == [insert.mutationId])
        let live = try SessionWrites.liveSets(log, sessionId: "s1", serverSets: [], identityMatches: true)
        #expect(live.map(\.row.id) == [next.id])
    }

    @Test func noopCorrectionWritesNothing() throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        let original = try makeSet()
        try SessionWrites.logSet(log, original)
        // Same total typed the other way (lb) and unrated -> unrated is a no-op.
        let built = try buildSetLoad(typedValue: 100, typedUnit: .kg, loadEntry: .total)
        #expect(try SessionWrites.correct(log, original: original, built: built, reps: 5, setType: .working, rpe: nil) == nil)
        #expect(try log.all().count == 1)
        // Rating it IS a correction.
        #expect(try SessionWrites.correct(log, original: original, built: built, reps: 5, setType: .working, rpe: 8) != nil)
    }

    @Test func receiptsClaimOnlyWhatIsProven() throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        let s = try makeSet()
        let m = try SessionWrites.logSet(log, s)
        #expect(try SessionWrites.liveSets(log, sessionId: "s1", serverSets: [], identityMatches: false)[0].receipt == .held)
        try log.markSending(m.mutationId)
        #expect(try SessionWrites.liveSets(log, sessionId: "s1", serverSets: [], identityMatches: true)[0].receipt == .sending)
        try log.markAcked(m.mutationId)
        #expect(try SessionWrites.liveSets(log, sessionId: "s1", serverSets: [], identityMatches: true)[0].receipt == .saved)
    }

    @Test func correctionWaitingUntilTheVoidLands() throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        let original = try makeSet()
        try SessionWrites.logSet(log, original)
        let built = try buildSetLoad(typedValue: 110, typedUnit: .kg, loadEntry: .total)
        let next = try SessionWrites.correct(log, original: original, built: built, reps: 5, setType: .working, rpe: nil)!
        for m in try log.all() where m.name == .logSet { try log.markAcked(m.mutationId) }
        var live = try SessionWrites.liveSets(log, sessionId: "s1", serverSets: [], identityMatches: true)
        #expect(live.first { $0.id == next.id }?.receipt == .correctionWaiting)
        for m in try log.all() where m.name == .voidSet { try log.markAcked(m.mutationId) }
        live = try SessionWrites.liveSets(log, sessionId: "s1", serverSets: [], identityMatches: true)
        #expect(live.first { $0.id == next.id }?.receipt == .saved)
    }

    @Test func setsEncodeEveryColumnWithExplicitNulls() throws {
        let s = try makeSet()
        let obj = try JSONSerialization.jsonObject(with: jsonEncoder.encode(s)) as! [String: Any]
        #expect(Set(obj.keys) == ["id", "session_id", "exercise_id", "prescription_id", "set_index", "set_type",
                                  "load_kg", "reps", "performed_at", "rest_seconds_actual", "load_entry",
                                  "entered_load", "entered_unit", "rpe", "duration_seconds"])
        #expect(obj["rpe"] is NSNull)
        let text = String(data: try jsonEncoder.encode(try makeSet(typed: 225, unit: .lb)), encoding: .utf8)!
        #expect(text.contains("\"load_kg\":102.06"))
    }

    @Test func heldKeepsItsWireIdAndIsNeitherSentNorDead() throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        let m = try SessionWrites.logSet(log, try makeSet())
        try log.markHeld(m.mutationId, error: MutationError(message: "waiting", code: "version_too_new", status: nil),
                         minVersion: 1, maxVersion: 1)
        let held = try #require(try log.mutation(m.mutationId))
        #expect(held.state == .held && held.envelopeId == m.envelopeId && held.minVersion == 1 && held.maxVersion == 1)
        #expect(try log.unsent().isEmpty, "not sent while held")
        #expect(try log.counts() == MutationLog.Counts(pending: 0, dead: 0, acked: 0, held: 1))
        #expect(try log.named([.logSet]).map(\.mutationId) == [m.mutationId] && log.named([.insertSession]).isEmpty)
        try log.requeue([m.mutationId])
        #expect(try log.mutation(m.mutationId)?.state == .held, "requeue is for dead rows only")
        #expect(try log.releaseHeld() == 1)
        let back = try #require(try log.mutation(m.mutationId))
        #expect(back.state == .pending && back.envelopeId == m.envelopeId, "asked again under the same id")
        #expect(try log.releaseHeld() == 0)
    }

    @Test func exportIncludesDeadWritesWithTheirPayload() throws {
        let log = try MutationLog.inMemory(ownerId: owner)
        let m = try SessionWrites.logSet(log, try makeSet())
        try log.markDead(m.mutationId, error: MutationError(message: "nope", code: "23514", status: 400))
        let export = try JSONSerialization.jsonObject(with: log.exportJSON()) as! [String: Any]
        let rows = export["mutations"] as! [[String: Any]]
        #expect(rows.count == 1)
        #expect(rows[0]["state"] as? String == "dead")
        #expect((rows[0]["args"] as? [String: Any])?["load_kg"] as? Double == 100)
    }
}

@Suite struct LogBlockedTests {
    @Test func aFailedSetsReadRefusesLogForASessionStartedElsewhere() throws {
        let log = try MutationLog.inMemory(ownerId: "o")
        #expect(try SessionWrites.logBlockedReason(log, sessionId: "remote", serverReadFresh: false) != nil)
        #expect(try SessionWrites.logBlockedReason(log, sessionId: "remote", serverReadFresh: true) == nil)
    }

    @Test func aSessionStartedOnThisDeviceCanLogOffline() throws {
        let log = try MutationLog.inMemory(ownerId: "o")
        try SessionWrites.startSession(log, SessionInsert(id: "here", plannedWorkoutId: nil, startedAt: "2026-12-06T09:00:00.000Z"))
        #expect(try SessionWrites.logBlockedReason(log, sessionId: "here", serverReadFresh: false) == nil)
    }
}

@Suite struct LastActualsTests {
    func set(_ id: String, session: String, ex: String = "ex1", kg: Double, reps: Int, type: SetType = .working,
             at: String) -> SetRow {
        SetRow(id: id, sessionId: session, exerciseId: ex, prescriptionId: nil, setIndex: 0, setType: type, loadKg: kg,
               reps: reps, performedAt: at, restSecondsActual: nil, loadEntry: "total", enteredLoad: nil, enteredUnit: nil,
               rpe: nil, durationSeconds: nil)
    }

    @Test func theNewestWorkingRunOfAnotherSessionInOrder() {
        // newest first, as v_live_sets is read
        let rows = [
            set("now", session: "current", kg: 100, reps: 5, at: "2026-12-06T10:10:00.000Z"),
            set("c", session: "prev", kg: 60, reps: 6, at: "2026-12-01T10:03:00.000Z"),
            set("b", session: "prev", kg: 60, reps: 8, at: "2026-12-01T10:02:00.000Z"),
            set("w", session: "prev", kg: 40, reps: 10, type: .warmup, at: "2026-12-01T10:01:30.000Z"),
            set("a", session: "prev", kg: 60, reps: 8, at: "2026-12-01T10:01:00.000Z"),
            set("old", session: "older", kg: 55, reps: 8, at: "2026-11-20T10:00:00.000Z"),
        ]
        let last = LastActuals.build(rows, excludingSession: "current")["ex1"]!
        #expect(last.top.id == "c")
        #expect(last.run.map(\.reps) == [8, 8, 6])
    }

    @Test func fallsBackToAnySetTypeWhenNoWorkingSet() {
        let rows = [set("w", session: "prev", kg: 20, reps: 10, type: .warmup, at: "2026-12-01T10:00:00.000Z")]
        #expect(LastActuals.build(rows, excludingSession: nil)["ex1"]?.top.id == "w")
    }
}

@Suite struct InjuryTests {
    func injury(_ id: String, region: String = "Knee", side: EpisodeSide? = .left, opened: String, closed: String? = nil,
                last: String? = nil) -> InjuryState {
        InjuryState(episodeId: id, bodyRegion: region, side: side, openedOn: opened, closedOn: closed, lastReportedAt: nil,
                    lastReportedOn: last, reports: 0, state: closed == nil ? "active" : "closed")
    }

    @Test func painMatchesTheNewestOpenEpisodeOnRegionAndSide() {
        let list = [injury("a", opened: "2026-10-01"), injury("b", opened: "2026-11-01"),
                    injury("c", opened: "2026-12-01", closed: "2026-12-03"), injury("d", side: .right, opened: "2026-12-02")]
        #expect(Injuries.match(list, region: "Knee", side: .left)?.episodeId == "b")
        #expect(Injuries.match(list, region: "Knee", side: .na) == nil)
    }

    @Test func noMatchOpensAnEpisodeAndTheCheckinThreadsOntoIt() {
        var n = 0
        let w = Injuries.checkinWrites(ownerId: "o", now: "2026-12-06T08:00:00.000Z", today: "2026-12-06", note: nil,
                                       tags: ["pain"], energy: nil, pain: PainAnswer(region: "Ankle", side: nil, impact: .noChange),
                                       injuries: [], newId: { n += 1; return "id\(n)" })
        #expect(w.episode?.side == .na)
        #expect(w.episode?.openedOn == "2026-12-06")
        #expect(w.checkin.episodeId == w.episode?.id)
        #expect(w.checkin.trainingImpact == "none")
    }

    @Test func painOffWritesNoEpisodeAndNoImpact() {
        let w = Injuries.checkinWrites(ownerId: "o", now: "t", today: "2026-12-06", note: "fine", tags: ["great"], energy: 4,
                                       pain: PainAnswer(region: "Knee", side: .left, impact: .stopped), injuries: [])
        #expect(w.episode == nil)
        #expect(w.checkin.episodeId == nil && w.checkin.trainingImpact == nil)
    }

    @Test func aPainNumberIsWrittenOnlyWhenGivenAndOnlyOfAPainWithAPlace() throws {
        func writes(_ pain: PainAnswer, tags: [String] = ["pain"], phase: PainPhase = .post) -> PainCheckInsert? {
            Injuries.checkinWrites(ownerId: "o", now: "2026-12-06T08:00:00.000Z", today: "2026-12-06", note: nil, tags: tags, energy: 3,
                                   pain: pain, phase: phase, injuries: [injury("a", opened: "2026-10-01")]).painCheck
        }
        let known = writes(PainAnswer(region: "Knee", side: .left, number: 0))
        #expect(known?.episodeId == "a" && known?.pain == 0 && known?.phase == .post, "a 0 given is a 0")
        #expect(writes(PainAnswer(region: "Knee", side: .left, number: 2), phase: .nextMorning)?.phase == .nextMorning)
        #expect(writes(PainAnswer(region: "Knee", side: .left)) == nil, "not said is not a 0")
        #expect(writes(PainAnswer(number: 5)) == nil)
        #expect(writes(PainAnswer(region: "Knee", side: .left, number: 5), tags: ["great"]) == nil)
    }

    @Test func aPainNumberWaitsForTheInjuryItIsAbout() throws {
        let log = try MutationLog.inMemory(ownerId: "o")
        let new = Injuries.checkinWrites(ownerId: "o", now: "2026-12-06T08:00:00.000Z", today: "2026-12-06", note: nil, tags: ["pain"], energy: nil,
                                         pain: PainAnswer(region: "Knee", side: .left, number: 4), injuries: [])
        try SessionWrites.checkIn(log, episode: new.episode, checkin: new.checkin, painCheck: new.painCheck)
        let again = Injuries.checkinWrites(ownerId: "o", now: "2026-12-06T18:00:00.000Z", today: "2026-12-06", note: nil, tags: ["pain"], energy: nil,
                                           pain: PainAnswer(region: "Knee", side: .left, number: 2), injuries: Injuries.withPending([], log: log))
        #expect(again.episode == nil)
        try SessionWrites.checkIn(log, episode: nil, checkin: again.checkin, painCheck: again.painCheck)
        let all = try log.all(), opened = try #require(all.first { $0.name == .insertEpisode })
        #expect(all.map(\.name) == [.insertEpisode, .insertCheckin, .recordPainCheck, .insertCheckin, .recordPainCheck])
        #expect(all.filter { $0.name == .recordPainCheck }.allSatisfy { $0.dependencies == [opened.mutationId] })
        let sent = try #require(MutationEnvelopes.mutation(for: all[2], replacementSetId: nil))
        #expect(sent.name == "record_pain_check" && Set(sent.args.keys) == ["id", "episode_id", "phase", "nrs_0_10", "captured_at"])

        var wrong = try #require(again.painCheck)
        wrong.pain = 11
        #expect(throws: SetWriteRefused.self) { try SessionWrites.checkIn(log, episode: nil, checkin: again.checkin, painCheck: wrong) }
    }

    @Test func stillThereAsksAboutEarlierDaysOnlyThreeAtMost() {
        let list = [injury("a", opened: "2026-12-06"), injury("b", opened: "2026-11-01", last: "2026-12-05"),
                    injury("c", opened: "2026-11-02"), injury("d", opened: "2026-11-03"), injury("e", opened: "2026-11-04"),
                    injury("x", opened: "2026-11-01", closed: "2026-11-20")]
        #expect(Injuries.stillThere(list, today: "2026-12-06").map(\.episodeId) == ["b", "e", "d"])
    }
}
