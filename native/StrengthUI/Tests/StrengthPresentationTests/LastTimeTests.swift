import Foundation
import StrengthCore
import Testing

@testable import StrengthPresentation

// A lift of a finished session against its last time. Synthetic only.

private let zone = TimeZone(identifier: "UTC")!

/// Sets of one session, a minute apart.
private func session(_ id: String, _ day: String, _ sets: [(Double, Int)], type: SetType = .working, entry: String? = "total",
                     unit: String = "kg", seconds: Bool = false, rpe: Double? = nil) -> [RecordSet] {
    sets.enumerated().map { i, s in
        let side = entry == "per_side" ? s.0 / 2 : s.0
        let typed = unit == "lb" ? (side / SetLoad.kgPerLb).rounded() : side
        return RecordSet(id: "\(id)\(type.rawValue)\(i)", sessionId: id, exerciseId: "squat",
                         at: Dates.instant("\(day)T17:3\(type == .warmup ? 0 : i + 1):00Z")!, type: type,
                         set: WrittenSet(kg: s.0, entry: entry, enteredLoad: entry == nil ? nil : typed, enteredUnit: entry == nil ? nil : unit,
                                         reps: seconds ? 0 : s.1, seconds: seconds ? s.1 : nil), rpe: rpe)
    }
}

private func read(_ now: [RecordSet], _ past: LiftPast?, same: Set<String> = [], isHandHeld: Bool = false, unit: LoadUnit = .kg) -> LastTime.Answer {
    LastTime.read(now, past: past, sameWorkout: same, isHandHeld: isHandHeld, unit: unit, today: "2026-12-28", timeZone: zone)
}

private func words(_ now: [(Double, Int)], _ before: [(Double, Int)], entry: String? = "total", unit: LoadUnit = .kg, seconds: Bool = false) -> String? {
    read(session("now", "2026-12-28", now, entry: entry, unit: unit.rawValue, seconds: seconds),
         LiftPast(sets: session("old", "2026-12-21", before, entry: entry, unit: unit.rawValue, seconds: seconds)), unit: unit).lastTime?.headline
}

@Suite("A lift against its last time") struct LastTimeTests {
    @Test("the best set leads: its load, its reps, then how many sets") func headline() {
        #expect(words([(112.5, 5)], [(110, 5)]) == "+2.5 kg at the same reps")
        #expect(words([(112.5, 4)], [(110, 5)]) == "+2.5 kg, one rep fewer")
        #expect(words([(105, 8), (105, 8)], [(110, 5)]) == "−5 kg, 3 more reps, one more set")
        #expect(words([(110, 6)], [(110, 5)]) == "One more rep")
        #expect(words([(110, 3)], [(110, 5)]) == "2 reps fewer")
        #expect(words([(110, 5)], [(110, 5), (110, 5), (110, 4)]) == "2 sets fewer", "never only the good half of it")
        #expect(words([(110, 5), (110, 5)], [(110, 5), (110, 5)]) == "Same as last time")
        #expect(words([(110, 5), (110, 5)], [(110, 5), (110, 4)]) == "One more rep in all")
        #expect(words([(110, 5), (100, 8)], [(110, 5), (100, 6)]) == "Same best set")
        #expect(words([(100, 8), (110, 5)], [(110, 5), (100, 8)]) == "Same as last time")
        #expect(words([(0, 12)], [(0, 10)]) == "2 more reps")
        #expect(words([(0, 50)], [(0, 45)], seconds: true) == "5 s longer")
        #expect(words([(24, 40)], [(20, 40)], seconds: true) == "+4 kg for the same time")
    }

    @Test("a difference reads as clean as a load does, in either unit") func decimals() {
        #expect(words([(21.25, 5)], [(20, 5)]) == "+1.25 kg at the same reps")
        #expect(words([(102.06, 5)], [(99.79, 5)], unit: .lb) == "+5 lb at the same reps")
        #expect(words([(58.97, 10)], [(54.43, 10)], entry: "per_side", unit: .lb) == "+5 lb each at the same reps")
        #expect(words([(65, 10)], [(60, 10)], entry: "per_side") == "+2.5 kg each at the same reps")
        // 225 lb and 102 kg are one weight, typed twice.
        let lb = session("now", "2026-12-28", [(102.06, 5)], unit: "lb")
        #expect(read(lb, LiftPast(sets: session("old", "2026-12-21", [(102, 5)]))).lastTime?.headline == "Same as last time")
        #expect(read(lb, LiftPast(sets: session("old", "2026-12-21", [(100, 5)]))).lastTime?.headline == "+2.1 kg at the same reps")
    }

    @Test("a missing rating says nothing, and nor does a given one") func ratings() {
        let old = LiftPast(sets: session("old", "2026-12-21", [(110, 5)], rpe: 9))
        let answers = [nil, 6, 10].map { read(session("now", "2026-12-28", [(110, 5)], rpe: $0), old) }
        #expect(Set(answers.map { $0.lastTime?.headline }) == ["Same as last time"])
    }

    @Test("the same day of the plan first, else the last session with the lift, and it says which") func which() {
        let now = session("now", "2026-12-28", [(110, 5)])
        let past = LiftPast(sets: session("light", "2026-12-24", [(90, 8)]) + session("same", "2026-12-21", [(110, 5), (110, 4)])
            + session("older", "2026-12-14", [(107.5, 5)]) + session("later", "2026-12-30", [(120, 5)]))
        #expect(read(now, past).lastTime?.detail == "Last time, Thu 24 Dec · 90 kg × 8")
        let same = read(now, past, same: ["same", "older", "later"]).lastTime
        #expect(same?.detail == "Same workout, Mon 21 Dec · 110 kg × 5, 4" && same?.headline == "One set fewer")
        #expect(read(session("now", "2026-12-28", [(110, 5), (110, 4)]), past, same: ["same"]).lastTime?.headline == "Same as that day")
        #expect(read(now, past, same: ["light"]).lastTime?.detail == "Last time, Thu 24 Dec · 90 kg × 8")
    }

    @Test("first only when all of the past was read, unknown otherwise") func honest() {
        let now = session("now", "2026-12-28", [(110, 5)])
        #expect(read(now, LiftPast(sets: now)) == .against(LastTime(headline: "First time", way: .first)))
        #expect(read(now, nil) == .unknown)
        #expect(read(now, LiftPast(sets: now, isPartial: true)) == .unknown, "a saved copy may lack it")
        #expect(read(now, LiftPast(sets: now, isCutOff: true)) == .unknown)
        // The oldest session of a cut-off read may lack some of its sets.
        let old = session("old", "2026-12-21", [(110, 5)])
        #expect(read(now, LiftPast(sets: now + old, isCutOff: true)) == .unknown)
        #expect(read(now, LiftPast(sets: now + old, isPartial: true)).lastTime?.headline == "Same as last time", "with its day beside it")
        #expect(read(now, LiftPast(sets: session("old", "2026-12-21", [(60, 8)], type: .warmup))).lastTime?.headline == "First working sets")
        #expect(LastTime.unknown(0, of: 3) == nil)
        #expect(LastTime.unknown(3, of: 3) == "Last time could not be read, so nothing is compared.")
        #expect(LastTime.unknown(1, of: 3) == "Last time could not be read for some lifts.")
    }

    @Test("warm-ups and ticks are not compared") func nothing() {
        let old = LiftPast(sets: session("old", "2026-12-21", [(110, 5)]))
        #expect(read(session("now", "2026-12-28", [(60, 8)], type: .warmup), old) == .nothing)
        #expect(read(session("now", "2026-12-28", [(0, 0)]), old) == .nothing && read([], old) == .nothing)
        let warm = session("now", "2026-12-28", [(140, 1)], type: .warmup) + session("now", "2026-12-28", [(110, 5)])
        #expect(read(warm, old).lastTime?.headline == "Same as last time")
    }

    @Test("two sets that may be written differently are shown, not compared") func unalike() {
        let pair = session("now", "2026-12-28", [(60, 10)], entry: "per_side")
        let unknown = LiftPast(sets: session("old", "2026-12-21", [(30, 10)], entry: nil))
        let last = read(pair, unknown, isHandHeld: true).lastTime
        #expect(last?.headline == nil && last?.offset == nil && last?.detail == "Last time, Mon 21 Dec · 30 kg × 10")
        #expect(read(session("now", "2026-12-28", [(110, 5)]), LiftPast(sets: session("old", "2026-12-21", [(100, 5)], entry: nil))).lastTime?.headline
            == "+10 kg at the same reps")
        #expect(read(session("now", "2026-12-28", [(0, 40)], seconds: true), LiftPast(sets: session("old", "2026-12-21", [(0, 12)]))).lastTime?.headline == nil)
    }

    @Test("the mark: the middle is last time, right is more, and it stays on its line") func offset() {
        func at(_ now: (Double, Int), _ old: (Double, Int)) -> Double {
            LastTime.offset(WrittenSet(kg: now.0, reps: now.1), WrittenSet(kg: old.0, reps: old.1))
        }
        #expect(at((110, 5), (110, 5)) == 0)
        #expect(abs(at((115, 5), (110, 5)) - 0.4545) < 0.001)
        #expect(at((111, 5), (110, 5)) == 0.2 && at((109, 9), (110, 5)) == -0.2)
        #expect(at((200, 5), (110, 5)) == 1 && at((50, 5), (110, 5)) == -1 && at((10, 5), (0, 5)) == 1)
        #expect(at((110, 7), (110, 5)) == 0.4)
    }

    // MARK: The whole workout in a line

    private func way(_ now: [(Double, Int)], _ before: [(Double, Int)], seconds: Bool = false) -> LastTime.Way? {
        read(session("now", "2026-12-28", now, seconds: seconds), LiftPast(sets: session("old", "2026-12-21", before, seconds: seconds))).lastTime?.way
    }

    private func line(_ ways: [LastTime.Way?], bests: Int = 0, unknown: Int = 0) -> String? {
        var all: [String: LastTime.Answer] = [:]
        for (i, w) in ways.enumerated() { all["lift\(i)"] = .against(LastTime(headline: nil, way: w)) }
        for i in 0..<unknown { all["unread\(i)"] = .unknown }
        all["ticked"] = .nothing
        let marked = (0..<max(bests, 1)).map { ("lift\($0)", $0 < bests ? [5, 8] : []) }
        return LastTime.summary(all, bests: Dictionary(uniqueKeysWithValues: marked))
    }

    @Test("a lift is up, the same or lower by its best set, and neither when it gave one for the other") func ways() {
        #expect(way([(112.5, 5)], [(110, 5)]) == .up && way([(110, 6)], [(110, 5)]) == .up && way([(112.5, 6)], [(110, 5)]) == .up)
        #expect(way([(105, 5)], [(110, 5)]) == .lower && way([(110, 4)], [(110, 5)]) == .lower)
        #expect(way([(112.5, 4)], [(110, 5)]) == .heavierForFewer && way([(100, 8)], [(110, 5)]) == .lighterForMore)
        // Bodyweight, holds and carries.
        #expect(way([(0, 12)], [(0, 10)]) == .up && way([(0, 40)], [(0, 45)], seconds: true) == .lower)
        #expect(way([(28, 30)], [(24, 40)], seconds: true) == .heavierForShorter && way([(20, 50)], [(24, 40)], seconds: true) == .lighterForLonger)
    }

    @Test("fewer sets, by plan or not, are not lower; as many sets are told apart by all their reps") func setCounts() {
        #expect(way([(110, 5)], [(110, 5), (110, 5), (110, 5)]) == .same && way([(110, 5), (110, 5)], [(110, 5)]) == .same)
        #expect(way([(110, 5), (110, 5)], [(110, 5), (110, 4)]) == .up && way([(110, 5), (110, 3)], [(110, 5), (110, 4)]) == .lower)
        #expect(way([(110, 5), (100, 8)], [(110, 5), (100, 6)]) == .same, "same best set")
    }

    @Test("the line counts lifts, and names what is counted once") func summary() {
        #expect(line([.up, .up, .same, .up], bests: 1) == "3 lifts up on last time, 1 the same · 1 new best")
        #expect(line([.up]) == "1 lift up on last time")
        #expect(line([.same, .same]) == "2 lifts the same as last time")
        #expect(line([.lower, .up, .first, .heavierForFewer], bests: 2)
            == "1 lift up on last time, 1 heavier for fewer reps, 1 lower, 1 for the first time · 2 new bests")
        #expect(line([.lighterForMore, .lower]) == "1 lift lighter for more reps than last time, 1 lower")
        #expect(line([.lower, .lower, .lower, .lower]) == "4 lifts lower than last time", "a deload week is stated, not judged")
    }

    @Test("nothing to compare is nothing said, and what was not compared is not counted") func quiet() {
        #expect(line([]) == nil && line([.first, .first]) == nil && line([], unknown: 3) == nil)
        #expect(line([.up, nil], unknown: 1) == "1 lift up on last time")
        #expect(line([.first], bests: 1) == "1 new best")
        #expect(LastTime.summary([:], bests: [:]) == nil)
    }
}
