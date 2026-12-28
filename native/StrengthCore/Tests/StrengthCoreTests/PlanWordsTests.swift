import Testing

@testable import StrengthCore

@Suite("How a planned workout is written") struct PlanWordsTests {
    @Test("a load reads as a logged set does: per hand, and as typed") func loads() {
        #expect(PlanWords.line(PlannedLine(sets: 3, repsMin: 3, repsMax: 5, kg: 112.5, entry: "total", enteredLoad: 112.5, enteredUnit: "kg"), .kg) == "3×3-5 @ 112.5 kg")
        let row = PlannedLine(sets: 3, repsMin: 10, repsMax: 12, kg: 58.97, entry: "per_side", enteredLoad: 65, enteredUnit: "lb")
        #expect(PlanWords.line(row, .lb) == "3×10-12 @ 65 lb each")
        #expect(PlanWords.line(row, .kg) == "3×10-12 @ 29.5 kg each")
        #expect(PlanWords.line(PlannedLine(sets: 1, repsMin: 5, repsMax: 5, kg: 61.23, entry: "total", enteredLoad: 61.235, enteredUnit: "kg"), .kg) == "1×5 @ 61.235 kg")
        #expect(PlanWords.line(PlannedLine(sets: 3, repsMin: 8, repsMax: 8, kg: 60, enteredLoad: 30, enteredUnit: "kg"), .kg) == "3×8 @ 60 kg", "an unknown entry shows the total")
        #expect(PlanWords.line(PlannedLine(sets: 3, repsMin: 8, repsMax: 8, kg: 0), .kg) == "3×8")
    }

    @Test("a percentage is already one, and yields to the load it became") func percentages() {
        #expect(PlanWords.line(PlannedLine(sets: 3, repsMin: 5, repsMax: 5, pctTm: 75), .kg) == "3×5 @ 75% TM (no TM set)")
        #expect(PlanWords.line(PlannedLine(sets: 3, repsMin: 5, repsMax: 5, pctTm: 82.5), .kg) == "3×5 @ 82.5% TM (no TM set)")
        #expect(PlanWords.line(PlannedLine(sets: 3, repsMin: 5, repsMax: 5, kg: 105, pctTm: 75), .kg) == "3×5 @ 105 kg")
    }

    @Test("a tick and a hold are not counted in reps") func otherKinds() {
        #expect(PlanWords.line(PlannedLine(sets: 2, repsMin: 1, repsMax: 1, tracking: "done"), .kg) == "2×done")
        #expect(PlanWords.line(PlannedLine(sets: 3, repsMin: 30, repsMax: 30, tracking: "time"), .kg) == "3×timed")
    }

    @Test("the next set alone, without how many there are") func oneSet() {
        func one(_ p: PlannedLine) -> String? { PlanWords.oneSet(p, .kg) }
        #expect(one(PlannedLine(sets: 3, repsMin: 3, repsMax: 5, kg: 112.5)) == "3-5 @ 112.5 kg")
        #expect(one(PlannedLine(sets: 3, repsMin: 10, repsMax: 10)) == "10 reps" && one(PlannedLine(sets: 3, repsMin: 1, repsMax: 1)) == "1 rep")
        #expect(one(PlannedLine(sets: 3, repsMin: 30, repsMax: 30, tracking: "time", kg: 60)) == "timed @ 60 kg")
        #expect(one(PlannedLine(sets: 3, repsMin: 30, repsMax: 30, tracking: "time")) == nil && one(PlannedLine(sets: 2, repsMin: 1, repsMax: 1, tracking: "done")) == nil)
    }

    @Test("warm-ups are counted apart") func counts() {
        #expect(PlanWords.sets(working: 12, warmups: 1) == "12 sets + 1 warm-up")
        #expect(PlanWords.sets(working: 1, warmups: 2) == "1 set + 2 warm-ups")
        #expect(PlanWords.sets(working: 9, warmups: 0) == "9 sets")
        #expect(PlanWords.sets(working: 0, warmups: 3) == "3 warm-up sets" && PlanWords.sets(working: 0, warmups: 0) == "")
    }

    @Test("each different note once, whichever set carries it") func notes() {
        #expect(PlanWords.notes([nil, " Stop at a hard 3. ", "", "Stop at a hard 3.", "Pause the first rep."]) == ["Stop at a hard 3.", "Pause the first rep."])
        #expect(PlanWords.notes([nil, "  "]).isEmpty)
    }

    @Test("a week says only what there is") func week() {
        #expect(PlanWords.week(done: 2, toGo: 1, missed: 0, skipped: 0) == "2 done · 1 to go")
        #expect(PlanWords.week(done: 0, toGo: 0, missed: 1, skipped: 1) == "1 missed · 1 skipped")
        #expect(PlanWords.week(done: 0, toGo: 0, missed: 0, skipped: 0) == "")
    }

    @Test("a finished day says what is known, and where it is") func finished() {
        #expect(PlanWords.finished(minutes: 52, sets: 13, warmups: 1, onPhone: false) == "Done · 52 min · 12 sets + 1 warm-up")
        #expect(PlanWords.finished(minutes: 72, sets: 1, onPhone: true) == "Done on this phone · 1 h 12 min · 1 set")
        #expect([-1, 0, 1, 2].map { PlanWords.weekName($0, from: "Mon 11 Jan") } == ["Last week", "This week", "Next week", "Week from Mon 11 Jan"])
        #expect(PlanWords.finished(minutes: 120, sets: nil, onPhone: false) == "Done · 2 h")
        #expect(PlanWords.finished(minutes: nil, sets: nil, onPhone: false) == "Done")
        #expect(PlanWords.finished(minutes: 0, sets: 0, onPhone: false) == "Done · 0 sets")
    }

    @Test("what the plan said, beside the number staged from it") func source() {
        func plan(_ kg: Double?, _ entry: String?, _ typed: Double? = nil, _ unit: String? = nil, pct: Double? = nil) -> PlannedLine {
            PlannedLine(sets: 3, repsMin: 5, repsMax: 5, kg: kg, pctTm: pct, entry: entry, enteredLoad: typed, enteredUnit: unit)
        }
        // A whole load from the other unit: the coach's own number.
        #expect(PlanWords.source(plan(100, "total", 100, "kg"), beside: 220, .total, .lb) == "plan 100 kg")
        #expect(PlanWords.source(plan(102.06, "total", 225, "lb"), beside: 102.5, .total, .kg) == "plan 225 lb")
        // One hand's, beside one hand's, and beside the whole when the lifter holds one.
        #expect(PlanWords.source(plan(58.97, "per_side", 65, "lb"), beside: 29, .perSide, .kg) == "plan 65 lb each")
        #expect(PlanWords.source(plan(58.97, "per_side", 65, "lb"), beside: 130, .total, .lb) == "plan 65 lb each")
        // The whole beside one hand's: written so, unknown (never read as one hand's), or a percentage.
        #expect(PlanWords.source(plan(60, "total", 60, "kg"), beside: 30, .perSide, .kg) == "plan 60 kg in all")
        #expect(PlanWords.source(plan(60, nil), beside: 30, .perSide, .kg) == "plan 60 kg in all")
        #expect(PlanWords.source(plan(60, "per_side", pct: 75), beside: 30, .perSide, .kg) == "plan 60 kg in all")
        // Nobody typed these: the stored kg, a percentage in the workout's unit.
        #expect(PlanWords.source(plan(100, nil), beside: 220, .total, .lb) == "plan 100 kg")
        #expect(PlanWords.source(plan(84.38, nil, pct: 75), beside: 185, .total, .lb) == "plan 186 lb")
        #expect(PlanWords.source(plan(84.38, nil, pct: 75), beside: 85, .total, .kg) == "plan 84.4 kg")
        // Nothing to explain.
        #expect(PlanWords.source(plan(60, nil), beside: 60, .total, .kg) == nil)
        #expect(PlanWords.source(plan(60, "per_side"), beside: 30, .perSide, .kg) == nil)
        #expect(PlanWords.source(plan(nil, nil, pct: 75), beside: 0, .total, .kg) == nil && PlanWords.source(plan(0, "total"), beside: 0, .total, .kg) == nil)
    }

    @Test("a day's counts, the same words on every device") func dayCounts() {
        #expect(PlanWords.day(exercises: 4, working: 12, warmups: 1) == "4 exercises · 12 sets + 1 warm-up")
        #expect(PlanWords.day(exercises: 1, working: 1, warmups: 0) == "1 exercise · 1 set")
        #expect(PlanWords.day(exercises: 1, working: 0, warmups: 0) == "1 exercise" && PlanWords.day(exercises: 0, working: 0, warmups: 0) == "")
    }
}
