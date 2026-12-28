import Foundation
import Testing

@testable import StrengthCore

private func set(_ kg: Double, _ reps: Int, entry: String = "total") -> WrittenSet { WrittenSet(kg: kg, entry: entry, reps: reps) }

@Suite("What the workout and its finish say") struct SessionWordsTests {
    @Test("warm-ups are counted apart") func counts() {
        #expect(SessionWords.lead(seconds: 52 * 60 + 40, sets: 12, warmups: 1) == "52 min · 12 sets + 1 warm-up")
        #expect(SessionWords.lead(seconds: 72 * 60, sets: 1, warmups: 0) == "1 h 12 min · 1 set")
        #expect(SessionWords.lead(seconds: 7200, sets: 0, warmups: 2) == "2 h · 2 warm-ups")
        #expect(SessionWords.lead(seconds: 20, sets: 0, warmups: 0) == "Under a minute · nothing logged")
    }

    @Test("where an exercise is") func step() {
        #expect(SessionWords.step(isWarmup: true, done: 0, of: 1) == "Warm-up 1 of 1")
        #expect(SessionWords.step(isWarmup: false, done: 1, of: 3) == "Set 2 of 3")
        #expect(SessionWords.step(isWarmup: false, done: 3, of: 3) == "All 3 sets done")
        #expect(SessionWords.step(isWarmup: false, done: 3, of: 0) == "Set 4")
    }

    @Test("a set's rating and kind follow it, a missing rating is not mentioned") func tail() {
        #expect(SessionWords.tail(rpe: 8, type: .working) == " · RPE 8")
        #expect(SessionWords.tail(rpe: 8.5, type: .warmup) == " · RPE 8.5 · warm-up")
        #expect(SessionWords.tail(rpe: nil, type: .working) == "")
    }

    @Test("a planned set reads as a logged one will") func planned() {
        let bells = WrittenSet(kg: 58.97, entry: "per_side", enteredLoad: 65, enteredUnit: "lb", reps: 0)
        #expect(SessionWords.planned(load: bells, tracking: "reps", repsMin: 10, repsMax: 12, .lb) == "65 lb each × 10-12")
        #expect(SessionWords.planned(load: nil, tracking: nil, repsMin: 5, repsMax: 5, .kg) == "× 5")
        #expect(SessionWords.planned(load: set(24, 0), tracking: "time", repsMin: 0, repsMax: 0, .kg) == "24 kg · timed")
        #expect(SessionWords.planned(load: nil, tracking: "done", repsMin: 0, repsMax: 0, .kg) == "Tick when done")
    }

    @Test("the coach's notes of every bracket, each once") func notes() {
        #expect(SessionWords.coachNotes(["Brace.", nil, " Brace.\n", "", "Stop at a hard 3."]) == ["Brace.", "Stop at a hard 3."])
    }

    @Test("the finish leads only when the plan is met, never after one set by feel") func nothingLeft() {
        #expect(SessionWords.nothingLeft(finished: [true, true], openIsPlanned: true))
        #expect(!SessionWords.nothingLeft(finished: [true, true], openIsPlanned: false))
        #expect(!SessionWords.nothingLeft(finished: [true, false], openIsPlanned: true))
        #expect(!SessionWords.nothingLeft(finished: [], openIsPlanned: true))
    }

    @Test("one lift of the finish, beside last time") func lift() {
        let last = [set(110, 5), set(110, 5), set(110, 4)]
        let squat = FinishedLift(exerciseId: "s", name: "Squat", sets: [set(112.5, 5), set(112.5, 5)], warmups: [set(60, 15)], last: last)
        #expect(squat.done(.kg) == "112.5 kg × 5, 5" && squat.lastTime(.kg) == "Last time 110 kg × 5, 5, 4" && squat.skippedRest == nil)
        var row = FinishedLift(exerciseId: "r", name: "Row", sets: [set(60, 12, entry: "per_side")], warmups: [], last: [], isSkipped: true, reason: "Grip gone")
        #expect(row.done(.kg) == "30 kg each × 12" && row.skippedRest == "Skipped the rest · Grip gone" && row.lastTime(.kg) == nil)
        row.sets = []
        row.last = last
        #expect(row.done(.kg) == "Skipped · Grip gone" && row.skippedRest == nil && row.lastTime(.kg) == nil)
        row.isSkipped = false
        #expect(row.done(.kg) == "Not logged")
        row.warmups = [set(60, 15)]
        #expect(row.done(.kg) == "Warm-up only · 60 kg × 15")
    }

    @Test("only a proven receipt is saved") func receipts() {
        #expect(ReceiptWords.line(total: 12, saved: 12, needReview: 0) == "All 12 saved")
        #expect(ReceiptWords.line(total: 12, saved: 9, needReview: 0) == "3 still on this phone")
        #expect(ReceiptWords.line(total: 12, saved: 9, needReview: 1) == "1 needs review · 2 still on this phone")
        #expect(ReceiptWords.line(total: 0, saved: 0, needReview: 0) == nil)
    }

    @Test("a rest is never moved to end before now, and says how long it has been") func rest() {
        let now = Date(timeIntervalSince1970: 1000)
        #expect(RestRules.moved(now.addingTimeInterval(20), by: -30, now: now) == now)
        #expect(RestRules.moved(now.addingTimeInterval(40), by: -30, now: now) == now.addingTimeInterval(10))
        #expect(RestRules.overLine(elapsed: 127.9) == "Rest over · 2:07")
        #expect(RestRules.overLine(elapsed: 3601) == nil)
    }

    @Test("a double tap is one set") func lock() {
        let t = Date(timeIntervalSince1970: 1000)
        var lock = TapLock()
        #expect(lock.allows(t))
        lock.hold(t)
        #expect(!lock.allows(t.addingTimeInterval(0.1)))
        #expect(lock.allows(t.addingTimeInterval(0.25)))
        #expect(lock.allows(t.addingTimeInterval(-60)))
    }

    @Test("a set logged at no load is corrected as its exercise is loaded") func correctionConvention() throws {
        let mode = Corrections.entryMode(loadKg: 0, stored: "total", exercise: .perSide)
        #expect(mode == .perSide)
        #expect(try SetLoad.buildSetLoad(typedValue: 30, typedUnit: .kg, loadEntry: mode).loadKg == 60)
        #expect(Corrections.entryMode(loadKg: 60, stored: "total", exercise: .perSide) == .total, "a loaded set keeps its own")
        #expect(Corrections.entryMode(loadKg: 60, stored: nil, exercise: .perSide) == .total)
    }

    @Test("skipping the member a round waited for closes it") func skipClosesRound() {
        let ahead = RoundCount(progress: 2, finished: false), level = RoundCount(progress: 1, finished: false)
        #expect(SessionFocus.skipClosesRound(mineProgress: 1, others: [ahead]))
        #expect(!SessionFocus.skipClosesRound(mineProgress: 1, others: [level]))
        #expect(!SessionFocus.skipClosesRound(mineProgress: 1, others: [ahead, level]), "another member still owes this round")
        #expect(SessionFocus.skipClosesRound(mineProgress: 1, others: [ahead, RoundCount(progress: 1, finished: true)]))
        #expect(!SessionFocus.skipClosesRound(mineProgress: 1, others: [RoundCount(progress: 2, finished: true, skipped: true)]))
        #expect(!SessionFocus.skipClosesRound(mineProgress: 1, others: []))
    }
}
