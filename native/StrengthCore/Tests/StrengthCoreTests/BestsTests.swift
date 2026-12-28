import Foundation
import Testing
@testable import StrengthCore

@Suite struct BestsTests {
    let day: TimeInterval = 86400
    /// `n` places it in its session; `d` is the day.
    func s(_ id: String, _ kg: Double, _ reps: Int, d: Double = 0, n: Double = 0, session: String? = nil, entry: String? = "total",
           type: SetType = .working, seconds: Int? = nil) -> PastSet {
        PastSet(id: id, sessionId: session ?? "day\(d)", at: Date(timeIntervalSince1970: 1_800_000_000 + d * day + n * 60), type: type,
                set: WrittenSet(kg: kg, entry: entry, reps: reps, seconds: seconds))
    }
    func best(_ x: PastSet, _ past: [PastSet], session: [PastSet] = [], older: [LiftHistory.RepBest] = [], hand: Bool = false) -> Int? {
        Bests.reps(of: x, session: session + [x], history: LiftHistory(sets: past, older: older), isHandHeld: hand)
    }
    var now: PastSet { s("now", 112.5, 5) }

    @Test func heavierThanEverAtThatManyRepsOrMore() {
        #expect(best(now, [s("a", 110, 5, d: -7), s("b", 120, 3, d: -7)]) == 5)
        #expect(best(now, [s("a", 115, 8, d: -7)]) == nil, "more reps with more weight covers it")
        #expect(best(now, [s("a", 112.5, 5, d: -7)]) == nil, "the same again is not more")
    }
    @Test func silentWithNothingToCompare() {
        #expect(best(now, []) == nil)
        #expect(best(now, [s("a", 120, 3, d: -7)]) == nil, "never done for 5 before")
        #expect(Bests.reps(of: now, session: [now], history: nil, isHandHeld: false) == nil, "the records could not be read")
    }
    @Test func thisSessionCountsByItsLiveSetsOnly() {
        let past = [s("a", 100, 5, d: -7)]
        let first = s("one", 112.5, 5, n: -5)
        #expect(best(now, past, session: [first]) == nil, "the first of three equal sets was the best")
        #expect(best(first, past) == 5)
        // The server already had this session's row, since corrected or taken back.
        #expect(best(now, past + [s("typo", 200, 5, n: -9, session: "day0.0")]) == 5)
        // A set done after it does not undo what was true.
        #expect(best(now, past + [s("later", 150, 5, d: 7)]) == 5)
    }
    @Test func warmUpsHoldsAndTicksAreNeverBests() {
        let past = [s("a", 60, 5, d: -7)]
        #expect(best(s("w", 100, 5, type: .warmup), past) == nil)
        #expect(best(s("b", 100, 5, type: .backoff), past) == nil)
        #expect(best(s("t", 100, 0, seconds: 30), past) == nil && best(s("d", 0, 0), past) == nil && best(s("bw", 0, 12), past) == nil)
        #expect(best(now, past + [s("w", 150, 5, d: -7, type: .warmup)]) == 5, "a warm-up is no record to beat")
        #expect(best(now, past + [s("b", 115, 5, d: -7, type: .backoff)]) == nil, "a back-off was really lifted")
    }
    @Test func theSameLoadInAnotherUnitIsNotMore() {
        // 225 lb and 102 kg, both ways round.
        #expect(best(s("x", 102.06, 5), [s("a", 102, 5, d: -7)]) == nil && best(s("x", 102, 5), [s("a", 102.06, 5, d: -7)]) == nil)
        #expect(best(s("x", 104.33, 5), [s("a", 102, 5, d: -7)]) == 5)
        #expect(best(s("x", 102.5, 5), [s("a", 102.06, 5, d: -7)]) == 5, "the next real step up still counts")
    }
    @Test func perHandLoadsAreComparedAsPairs() {
        let pair = s("x", 60, 10, entry: "per_side")
        #expect(best(pair, [s("a", 55, 10, d: -7, entry: "per_side")], hand: true) == 10)
        #expect(best(pair, [s("a", 32.5, 10, d: -7)], hand: true) == nil, "one dumbbell of 32.5 may be the heavier")
        #expect(best(pair, [s("a", 27.5, 10, d: -7)], hand: true) == 10)
    }
    @Test func anUnknownEntryIsNeverTakenForATotal() {
        #expect(best(s("x", 60, 10, entry: nil), [s("a", 40, 10, d: -7)]) == nil, "its own")
        #expect(best(s("x", 60, 10, entry: "per_side"), [s("a", 35, 10, d: -7, entry: nil)], hand: true) == nil)
        #expect(best(s("x", 40, 10), [s("a", 30, 10, d: -7, entry: nil)], hand: true) == nil)
        #expect(best(s("x", 40, 10), [s("a", 30, 10, d: -7, entry: nil)]) == 10, "a barbell has no hands to mix up")
    }
    @Test func theOldestPartComesFromTheRecords() {
        #expect(best(now, [s("a", 100, 5, d: -7)], older: [.init(kg: 115, reps: 6)]) == nil)
        #expect(best(now, [s("a", 100, 5, d: -7)], older: [.init(kg: 115, reps: 4), .init(kg: 110, reps: 6)]) == 5)
        #expect(best(s("x", 60, 10, entry: "per_side"), [], older: [.init(kg: 35, reps: 10)], hand: true) == nil)
    }
    @Test func aSessionListsWhatStillStands() {
        let past = LiftHistory(sets: [s("a", 100, 5, d: -7), s("b", 90, 8, d: -7)])
        let session = [s("1", 60, 5, n: 0, type: .warmup), s("2", 105, 5, n: 1), s("3", 110, 5, n: 2), s("4", 110, 5, n: 3), s("5", 95, 8, n: 4)]
        #expect(Bests.standing(session: session, history: past, isHandHeld: false) == [5, 8])
        #expect(Bests.standing(session: session, history: nil, isHandHeld: false).isEmpty)
        #expect(Bests.words([5, 8]) == "Most you have done for 5 and 8" && Bests.words([5]) == "Most you have done for 5")
        #expect(Bests.words([3, 5, 8]) == "Most you have done for 3, 5 and 8" && Bests.words([]) == nil)
    }
    @Test func whatCanBeHeldInOneHand() {
        #expect(Bests.isHandHeld(equipment: "dumbbell", name: "Row") && Bests.isHandHeld(equipment: "kettlebells", name: "Swing"))
        #expect(!Bests.isHandHeld(equipment: "barbell", name: "Squat") && !Bests.isHandHeld(equipment: "machine", name: "Leg Press"))
        #expect(Bests.isHandHeld(equipment: nil, name: "Mystery"))
    }
}
