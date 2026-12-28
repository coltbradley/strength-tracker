import CoreBridge
import Foundation
import Testing
@testable import StrengthStore

// One way to fix a set, from the live workout and from a finished session.

private let start = "2026-12-06T10:00:00.000Z"

private func row(_ kg: Double, entry: String? = "total", typed: Double?, unit: String? = "kg", id: String = "a", reps: Int = 5) -> SetRow {
    SetRow(id: id, sessionId: "s1", exerciseId: "row", prescriptionId: "rx", setIndex: 2, setType: .working, loadKg: kg, reps: reps,
           performedAt: "2026-12-06T10:05:00.000Z", restSecondsActual: 90, loadEntry: entry, enteredLoad: typed,
           enteredUnit: typed == nil ? nil : unit, rpe: nil, durationSeconds: nil)
}

private func finishedSession(_ sets: [SetRow]) throws -> MutationLog {
    let log = try MutationLog.inMemory(ownerId: "o")
    try SessionWrites.startSession(log, SessionInsert(id: "s1", plannedWorkoutId: nil, startedAt: start))
    for s in sets { try SessionWrites.logSet(log, s) }
    try SessionWrites.finish(log, sessionId: "s1", endedAt: ISOTime.date("2026-12-06T11:00:00.000Z")!, sessionRpe: nil)
    return log
}

@Suite struct SetFixesTests {
    @Test func theEditorStartsFromWhatWasTyped() {
        let pair = SetFixes.start(row(58.97, entry: "per_side", typed: 65, unit: "lb"), exercise: .total, unit: .kg)
        #expect(pair == SetFixStart(unit: .lb, mode: .perSide, text: "65"))
        // Nothing typed is known: the stored total, never called the other convention.
        #expect(SetFixes.start(row(102.06, entry: nil, typed: nil), exercise: .perSide, unit: .lb) == SetFixStart(unit: .kg, mode: .total, text: "102.06"))
        // Logged at no load: the exercise's own way, in the unit on screen.
        #expect(SetFixes.start(row(0, typed: 0), exercise: .perSide, unit: .lb) == SetFixStart(unit: .lb, mode: .perSide, text: "0"))
    }

    @Test func aFinishedSessionsSetIsFixedAsALiveOneIs() throws {
        let old = row(58.97, entry: "per_side", typed: 65, unit: "lb")
        let log = try finishedSession([old])
        let from = SetFixes.start(old, exercise: .perSide, unit: .kg)
        let new = try #require(try SetFixes.save(log, original: old, start: from, load: "70", reps: 6, seconds: nil, rpe: 8, setType: .working, note: "Good"))
        #expect(new.loadKg == 63.5 && new.loadEntry == "per_side" && new.enteredLoad == 70 && new.enteredUnit == "lb")
        #expect(new.setIndex == old.setIndex && new.performedAt == old.performedAt && new.prescriptionId == old.prescriptionId && new.restSecondsActual == 90)
        let void = try #require(try log.all().first { $0.name == .voidSet })
        let insert = try #require(try log.all().first { $0.entityId == new.id && $0.name == .logSet })
        #expect(void.entityId == old.id && void.dependencies == [insert.mutationId], "held behind its replacement")
        #expect(try SessionWrites.localNotes(log, sessionId: "s1")[new.id] == "Good")
    }

    @Test func anUntouchedLoadIsNeverRewritten() throws {
        let old = row(102.06, entry: nil, typed: nil)
        let log = try finishedSession([old])
        let from = SetFixes.start(old, exercise: .total, unit: .kg)
        #expect(try SetFixes.save(log, original: old, start: from, load: from.text, reps: 5, seconds: nil, rpe: nil, setType: .working, note: nil) == nil)
        let new = try #require(try SetFixes.save(log, original: old, start: from, load: from.text, reps: 4, seconds: nil, rpe: nil, setType: .working, note: nil))
        #expect(new.loadKg == 102.06 && new.loadEntry == nil && new.enteredLoad == nil)
        #expect(throws: SetWriteRefused.self) {
            try SetFixes.save(log, original: old, start: from, load: "heavy", reps: 5, seconds: nil, rpe: nil, setType: .working, note: nil)
        }
    }

    @Test func onlySetsKnownToBeCurrentCanBeFixed() throws {
        let here = try finishedSession([])
        #expect(try SetFixes.blockedReason(here, sessionId: "s1", readFresh: false) == nil, "begun here, all of it is in this log")
        let other = try MutationLog.inMemory(ownerId: "o")
        #expect(try SetFixes.blockedReason(other, sessionId: "s1", readFresh: true) == nil)
        #expect(try SetFixes.blockedReason(other, sessionId: "s1", readFresh: false) != nil)
        #expect(try SetFixes.wasLoggedHere(other, row(100, typed: 100)) == false)
        #expect(try SetFixes.wasLoggedHere(finishedSession([row(100, typed: 100)]), row(100, typed: 100)))
    }

    @Test func thePageShowsAFixAtOnceAndClaimsOnlyWhatIsProven() throws {
        // Both sets came from the server; neither was logged here.
        let a = row(100, typed: 100), b = row(100, typed: 100, id: "b", reps: 4)
        let log = try MutationLog.inMemory(ownerId: "o")
        let shown = try SessionWrites.liveSets(log, sessionId: "s1", serverSets: [a, b], identityMatches: true)
        let new = try SetFixes.save(log, original: a, start: SetFixes.start(a, exercise: .total, unit: .kg), load: "105", reps: 5,
                                    seconds: nil, rpe: nil, setType: .working, note: nil)
        let fixed = try SetFixes.refreshed(log, sessionId: "s1", shown: shown, adding: new, identityMatches: true)
        #expect(Set(fixed.map(\.id)) == Set(["b", new?.id].compactMap { $0 }))
        #expect(fixed.first { $0.id == "b" }?.receipt == .saved && fixed.first { $0.id == new?.id }?.receipt == .onThisPhone)
        // Fixed again before it was sent, it is still one set, and still not saved.
        let twice = try SetFixes.save(log, original: new!, start: SetFixes.start(new!, exercise: .total, unit: .kg), load: "107.5", reps: 5,
                                      seconds: nil, rpe: nil, setType: .working, note: nil)
        let again = try SetFixes.refreshed(log, sessionId: "s1", shown: fixed, adding: twice, identityMatches: true)
        #expect(again.count == 2 && again.first { $0.id == twice?.id }?.receipt == .onThisPhone)
        try SessionWrites.remove(log, b)
        #expect(try SetFixes.refreshed(log, sessionId: "s1", shown: again, adding: nil, identityMatches: true).map(\.id) == [twice?.id])
    }
}
