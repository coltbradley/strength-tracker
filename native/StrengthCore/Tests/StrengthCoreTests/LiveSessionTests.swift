import Foundation
import Testing

@testable import StrengthCore

@Suite("The live workout's keys") struct LiveSessionTests {
    @Test("RPE rates the set just done, until the rest is over") func rpe() {
        #expect(RpeKey.ratesLastSet(isResting: true, isMidRound: false, canRateLast: true))
        #expect(RpeKey.ratesLastSet(isResting: false, isMidRound: true, canRateLast: true))
        #expect(!RpeKey.ratesLastSet(isResting: false, isMidRound: false, canRateLast: true))
        #expect(!RpeKey.ratesLastSet(isResting: true, isMidRound: false, canRateLast: false), "nothing logged, or only ticked")
        #expect(RpeKey.question(last: "Squat · Set 2 · 100 kg × 5") == "How hard was Squat · Set 2 · 100 kg × 5?")
    }

    @Test("the plan suggests a warm-up, the lifter decides") func kind() {
        func next(_ chosen: BracketKind? = nil, done: Int, work: Int = 0, planned: Int = 3, skipped: Bool = false) -> BracketKind {
            NextKind.of(chosen: chosen, warmupsPlanned: 2, warmupsDone: done, workPlanned: planned, workDone: work, warmupsSkipped: skipped)
        }
        #expect(next(done: 1) == .warmup && next(done: 2) == .working && next(done: 0, skipped: true) == .working)
        #expect(next(.working, done: 1) == .working && next(.warmup, done: 2) == .warmup)
        #expect(next(done: 1, work: 1) == .working, "the second working set is not stored as the warm-up still owed")
        #expect(next(done: 1, work: 1, planned: 0) == .warmup, "a plan of warm-ups alone")
        #expect(SessionWords.logLabel(isTick: false, isWarmup: true) == "Log warm-up" && SessionWords.logLabel(isTick: true, isWarmup: false) == "Done")
    }

    @Test("a typed count never says more than is logged") func count() {
        #expect(CountEntry.typed("12", most: 100) == ("12", 12))
        #expect(CountEntry.typed("150", most: 100) == ("15", 15), "the last digit is not taken")
        #expect(CountEntry.typed("8 reps", most: 100) == ("8", 8))
        let blank = CountEntry.typed("", most: 100)
        #expect(blank.text == "" && blank.value == nil)
        #expect(CountEntry.typed("0", least: 1, most: 7200).value == 1 && CountEntry.typed("99999999999999999999", most: 7200).value == 999)
    }

    @Test("a hold starts from the last one, and its clock counts whole seconds") func hold() {
        #expect(Hold.start(here: 40, lastTime: 90) == 40 && Hold.start(here: nil, lastTime: 90) == 90 && Hold.start(here: nil, lastTime: nil) == 60)
        let t = Date(timeIntervalSince1970: 1_000)
        #expect(Hold.seconds(from: t, to: t.addingTimeInterval(45.9)) == 45)
        #expect(Hold.seconds(from: t, to: t) == 1 && Hold.seconds(from: t, to: t.addingTimeInterval(-60)) == 1, "a clock set back")
        #expect(Hold.seconds(from: t, to: t.addingTimeInterval(1e12)) == 7200)
    }

    @Test("a hold's target is reached once, from when it began") func holdTarget() throws {
        let t = Date(timeIntervalSince1970: 1_000)
        let hold = HoldClock(entryId: "rx", name: "Plank", start: t, target: 45)
        #expect(hold.left(at: t) == 45 && hold.left(at: t.addingTimeInterval(44.5)) == 0.5)
        #expect(hold.left(at: t.addingTimeInterval(45)) == nil && hold.left(at: t.addingTimeInterval(90)) == nil, "opened again past it, it is not said again")
        let kept = try JSONDecoder().decode(HoldClock.self, from: JSONEncoder().encode(hold))
        #expect(kept == hold && Hold.seconds(from: kept.start, to: t.addingTimeInterval(90)) == 90, "it went on while the screen was closed")
        #expect(kept.isWorthKeeping(at: t) && kept.isWorthKeeping(at: t.addingTimeInterval(7199)))
        #expect(!kept.isWorthKeeping(at: t.addingTimeInterval(7200)) && !kept.isWorthKeeping(at: t.addingTimeInterval(-1)))
    }

    @Test("sets from another device never take what the lifter entered") func staged() {
        let warm = NextSlot(kind: .warmup, bracketId: "w"), top = NextSlot(kind: .working, bracketId: "a"), back = NextSlot(kind: .working, bracketId: "b")
        #expect(StagedNumbers.after(was: top, now: top, isOwn: false) == .keep)
        #expect(StagedNumbers.after(was: top, now: back, isOwn: false) == .drop, "the top set's load is not the back-off's")
        #expect(StagedNumbers.after(was: top, now: back, isOwn: true) == .keep)
        #expect(StagedNumbers.after(was: warm, now: top, isOwn: true) == .keepAs(.warmup), "typed for a warm-up, never logged as work")
        #expect(StagedNumbers.after(was: warm, now: top, isOwn: false) == .drop)
    }

    @Test("a bodyweight lift hides its load only while that is zero") func addedLoad() {
        #expect(!AddedLoad.isShown(isBodyweight: true, isAsked: false, typed: 0))
        #expect(AddedLoad.isShown(isBodyweight: true, isAsked: true, typed: 0))
        #expect(AddedLoad.isShown(isBodyweight: true, isAsked: false, typed: 10), "planned, or carried from the last set")
        #expect(AddedLoad.isShown(isBodyweight: true, isAsked: false, typed: nil), "what cannot be read is refused, so it has to be seen")
        #expect(AddedLoad.isShown(isBodyweight: false, isAsked: false, typed: 0))
    }

    @Test("each offered reason fits the column") func reasons() {
        #expect(Set(SessionWords.skipReasons).count == SessionWords.skipReasons.count)
        #expect(SessionWords.skipReasons.allSatisfy { !$0.isEmpty && SessionWords.skipReason(did: nil, $0) == $0 })
    }

    @Test("a superset names its other lifts") func superset() {
        #expect(SessionWords.superset("A1", with: ["Face Pull"]) == "A1 · superset with Face Pull")
        #expect(SessionWords.superset("B2", with: ["Dips", "Curl", "Plank"]) == "B2 · superset with Dips, Curl and Plank")
        #expect(SessionWords.superset("A1", with: []) == "A1 · superset", "the others were skipped")
    }
}
