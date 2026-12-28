import Foundation
import StrengthCore
import StrengthReads
import Testing
@testable import StrengthPresentation

/// A Tuesday.
private let today = "2026-12-29"

private func row(_ id: String, _ exercise: String = "Barbell_Squat", day: String = "d", sets: Int = 3, reps: Int = 5, to high: Int? = nil, kg: Double? = nil,
                 pct: Double? = nil, resolved: Double? = nil, entry: String? = nil, typed: Double? = nil, in unit: String? = nil, type: String = "working",
                 group: Int? = nil, section: String? = nil, tracking: String = "reps", rest: Int? = nil, notes: String? = nil, rpe: Double? = nil) -> PlanBoardRow {
    PlanBoardRow(id: id, plannedWorkoutId: day, exerciseId: exercise, exerciseName: exercise.replacingOccurrences(of: "_", with: " "), position: 0, sets: sets,
                 repsMin: reps, repsMax: high ?? reps, restSeconds: rest, notes: notes, loadKg: kg, loadPctTm: pct, resolvedLoadKg: resolved, supersetGroup: group,
                 loadEntry: entry, setTypeName: type, section: section, tracking: tracking, enteredLoad: typed, enteredUnit: unit, targetRpe: rpe)
}

private func day(_ id: String, _ date: String?, rows: [PlanBoardRow] = [row("r")], program: String = "p", index: Int = 0, label: String? = nil,
                 skipped: Bool = false, locked: Bool = false, done: Bool = false) -> PlanBoardDay {
    PlanBoardDay(id: id, programId: program, dayIndex: index, label: label ?? id, scheduledDate: date, skippedAt: skipped ? "x" : nil, rows: rows,
                 isLocked: locked || done, isDone: done)
}

private func run(_ on: String, min: Double? = nil, km: Double? = nil) -> PlannedRun {
    PlannedRun(id: on, sourceLabel: "Hollis", content: RunContent(plannedOn: on, title: "Easy", distanceKm: km, durationMin: min))
}

private func board(_ days: [PlanBoardDay], runs: [PlannedRun] = [], phases: [PlanPhase] = []) -> [PlanBoardWeek] {
    PlanBoard.weeks(PlanBoardData(days: days, runs: runs, phases: phases), today: today, before: 1, from: 2, unit: .kg)
}

@Test func weeksRunMondayToSundayAndNameThemselves() {
    let weeks = board([])
    #expect(weeks.map(\.id) == ["2026-12-21", "2026-12-28", "2027-01-04"])
    #expect(weeks.map(\.title) == ["Last week", "This week", "Next week"])
    #expect(weeks[1].range == "28 Dec to 3 Jan" && weeks[1].isNow)
    #expect(weeks[1].days.map(\.number) == ["28", "29", "30", "31", "1 Jan", "2", "3"])
    #expect(weeks[1].days.filter(\.isToday).map(\.id) == [today])
    #expect(PlanBoard.window(today: today, before: 1, from: 2)! == ("2026-12-21", "2027-01-10"))
}

@Test func aWeekStartsOnTheDayTheSettingSays() {
    func first(_ startsOn: Int, _ today: String = today) -> [String] {
        PlanBoard.weeks(PlanBoardData(days: [], runs: [], phases: []), today: today, before: 0, from: 1, startsOn: startsOn, unit: .kg).flatMap(\.days).map(\.id)
    }
    #expect(first(0).first == "2026-12-27" && first(6).first == "2026-12-26" && first(1).first == "2026-12-28")
    #expect(first(0, "2026-12-27").first == "2026-12-27" && first(1, "2026-12-27").first == "2026-12-21")
    #expect(first(0).count == 7 && first(0).last == "2027-01-02")
    #expect(PlanBoard.weekdays(startsOn: 1) == ["Mon", "Tue", "Wed", "Thu", "Fri", "Sat", "Sun"])
    #expect(PlanBoard.weekdays(startsOn: 6).first == "Sat" && PlanBoard.weekdays(startsOn: 0).first == "Sun")
    #expect(PlanBoard.window(today: today, before: 1, from: 2, startsOn: 0)! == ("2026-12-20", "2027-01-09"))
    #expect(PlanBoard.weekStartKey == "weekStartsOn")
}

@Test func aDayIsMarkedInTheIPhonesWords() {
    func word(_ d: PlanBoardDay) -> String { PlanMark.of(d, today: today).word }
    #expect(word(day("a", "2026-12-28")) == "Missed")
    #expect(word(day("a", "2026-12-28", done: true)) == "Done")
    #expect(word(day("a", "2026-12-28", skipped: true)) == "Skipped")
    // Nothing in it: a draft, never missed.
    #expect(word(day("a", "2026-12-28", rows: [])) == "Draft")
    #expect(word(day("a", today)) == "Today")
    #expect(word(day("a", "2026-12-30")) == "")
    // A session that started and never ended is not done.
    #expect(word(day("a", "2026-12-28", locked: true)) == "Missed")
}

@Test func aWeekSaysCountsAndNeverARatio() {
    let week = board([
        day("a", "2026-12-28", rows: [row("1", sets: 2, type: "warmup"), row("2", sets: 4)], done: true), day("b", "2026-12-30", rows: [row("3", sets: 3)]),
        day("c", "2026-12-31", rows: []),
    ], runs: [run("2026-12-29", min: 45), run("2027-01-02", min: 85), run("2027-01-03", km: 5)])[1]
    #expect(week.facts == ["2 days", "7 sets", "3 runs", "2 h 10 min", "and 5.0 km"])
    #expect(week.counts == "1 done · 1 to go")
    #expect(!(week.facts.joined() + week.counts).contains("%"))
}

@Test func aRunWithNoLengthIsNotHiddenInASum() {
    #expect(board([], runs: [run("2026-12-29", min: 45), run("2026-12-30")])[1].facts == ["2 runs", "45 min", "1 with no length given"])
    #expect(board([], runs: [run("2026-12-30")])[1].facts == ["1 run"])
}

@Test func aCardListsEachLiftOnceWithItsWorkingRows() {
    let card = PlanBoard.card(day("a", "2026-12-30", rows: [
        row("1", kg: 60, entry: "total", type: "warmup"), row("2", sets: 1, reps: 3, kg: 110, entry: "total"), row("3", sets: 3, reps: 5, kg: 100, entry: "total"),
        row("4", "Bench", reps: 8, to: 10, kg: 60, entry: "per_side", group: 1), row("5", "Row", pct: 80, group: 1),
    ]), today: today, unit: .kg)
    #expect(card.lifts.map(\.name) == ["Barbell Squat", "A Bench", "A Row"])
    #expect(card.lifts.map(\.scheme) == ["1×3 @ 110 kg · 3×5 @ 100 kg", "3×8-10 @ 30 kg each", "3×5 @ 80% TM (no TM set)"])
    #expect(card.more == nil && card.spoken == "a, 3 lifts")
}

@Test func aLongDaySaysHowManyMore() {
    let rows = (0..<8).map { row("\($0)", "E\($0)") }
    let card = PlanBoard.card(day("a", today, rows: rows), today: today, unit: .kg)
    #expect(card.lifts.count == 5 && card.more == "3 more lifts")
    #expect(PlanBoard.card(day("a", today, rows: Array(rows.prefix(6))), today: today, unit: .kg).more == nil)
}

@Test func aPhaseIsABandWhereItCrossesTheWeek() {
    func phase(_ id: String, _ modality: String, _ a: String, _ b: String) -> PlanPhase {
        PlanPhase(id: id, position: 0, name: id, kind: nil, modality: modality, startsOn: a, endsOn: b, focus: nil, sessionsPerWeek: nil)
    }
    let weeks = board([], phases: [phase("run", "running", "2026-12-01", "2027-02-01"), phase("base", "strength", "2026-12-01", "2026-12-30"),
                                   phase("heavy", "strength", "2026-12-31", "2027-02-01")])
    #expect(weeks[1].bands.map(\.id) == ["base", "heavy", "run"])
    #expect(weeks[1].bands.map { [$0.first, $0.last] } == [[0, 2], [3, 6], [0, 6]])
    #expect(weeks[1].bands[0].endsHere && !weeks[1].bands[0].startsHere && weeks[1].bands[2].isRunning)
    #expect(weeks[0].bands.map(\.id) == ["base", "run"])
}

@Test func theInspectorKeepsTheDaysStructure() {
    var d = day("a", "2026-12-30", rows: [
        row("1", type: "warmup"), row("2"), row("3", "Bench", group: 1), row("4", "Row", group: 1), row("5", "Plank", section: "Finisher", tracking: "time"),
    ])
    d.notes = " Squat first. "
    d.planNote = "Gym closes at eight."
    let page = PlanDayPage.of(d, today: today)
    #expect(page.parts.map(\.title) == ["Main work", "Finisher"])
    #expect(page.parts[0].items.map(\.superset) == [nil, "Superset A"])
    #expect(page.parts[0].items[0].rows.map(\.id) == ["1", "2"])
    #expect(page.parts[0].items[1].name == "Bench and Row")
    #expect(page.facts == "4 exercises · 12 sets + 3 warm-ups")
    #expect(page.coachNotes == "Squat first." && page.ownNote == "Gym closes at eight." && page.lock == nil)
    #expect(page.parts[0].items[0].canMoveDown && !page.parts[0].items[0].canMoveUp)
    #expect(PlanDayPage.of(day("a", "2026-12-30", locked: true), today: today).lock == PlanDayPage.locked)
    #expect(PlanDayPage.of(day("a", "2026-12-30"), today: today).parts[0].title == nil)
}

// MARK: Cells

private func patch(_ r: PlanBoardRow, _ f: PlanField, _ text: String, _ unit: LoadUnit = .kg, equipment: String? = nil) throws -> [String: PlanValue] {
    try PlanCells.patch(r, f, typed: text, unit: unit, equipment: equipment)
}

@Test func aCellLeftAsItWasWritesNothing() throws {
    let rows = [row("1", kg: 102.06, entry: "total", typed: 225, in: "lb", rest: 90, notes: "Slow", rpe: 7.5), row("2", kg: 100), row("3", pct: 82.5), row("4", tracking: "time"),
                row("5", kg: 60, entry: "per_side"), row("6", kg: 33.33, entry: "per_side")]
    for r in rows { for f in PlanField.allCases { for unit in LoadUnit.allCases {
        #expect(try patch(r, f, PlanCells.editing(r, f, unit: unit), unit).isEmpty, "\(r.id) \(f)")
    } } }
}

@Test func aTypedLoadIsKeptAsTyped() throws {
    let r = row("1", kg: 100, entry: "total", typed: 100, in: "kg")
    #expect(try patch(r, .load, "102.5") == ["load_kg": .number(102.5), "load_entry": .string("total"), "entered_load": .number(102.5), "entered_unit": .string("kg"), "load_pct_tm": .null])
    #expect(try patch(r, .load, "102,5") == patch(r, .load, "102.5"))
    let lb = try patch(r, .load, "225 lb")
    #expect(lb["entered_load"] == .number(225) && lb["entered_unit"] == .string("lb") && lb["load_kg"] == .number(102.06))
    #expect(PlanCells.editing(r.applying(lb), .load, unit: .kg) == "225 lb")
    #expect(PlanCells.shown(r.applying(lb), .load, unit: .lb) == "225 lb")
    #expect(try patch(r, .load, "225", .lb) == lb)
}

@Test func oneHandsLoadIsNeverHalvedOrDoubledByGuess() throws {
    let each = row("1", "Dumbbell_Lunge", kg: 60, entry: "per_side", typed: 30, in: "kg")
    #expect(PlanCells.shown(each, .load, unit: .kg) == "30 kg each" && PlanCells.editing(each, .load, unit: .kg) == "30 each")
    #expect(try patch(each, .load, "32")["load_kg"] == .number(64))
    #expect(try patch(each, .load, "70 total")["load_kg"] == .number(70))
    // No load yet: the exercise's own way.
    #expect(try patch(row("1", "Dumbbell_Press"), .load, "30", equipment: "dumbbell")["load_kg"] == .number(60))
    #expect(try patch(row("1"), .load, "30", equipment: "barbell")["load_kg"] == .number(30))
    // A load with no entry on record is a total.
    #expect(try patch(row("1", "Dumbbell_Lunge", kg: 40), .load, "44", equipment: "dumbbell")["load_kg"] == .number(44))
}

@Test func aBlankLoadIsByFeelAndAPercentIsAShareOfTheMax() throws {
    #expect(try patch(row("1", kg: 100, entry: "total"), .load, "  ") == ["load_kg": .null, "load_entry": .null, "entered_load": .null, "entered_unit": .null])
    #expect(try patch(row("1", pct: 80), .load, "") == ["load_pct_tm": .null])
    #expect(try patch(row("1", pct: 80), .load, "82.5%") == ["load_kg": .null, "load_entry": .null, "entered_load": .null, "entered_unit": .null, "load_pct_tm": .number(82.5)])
    #expect(PlanCells.shown(row("1", pct: 80, resolved: 96), .load, unit: .kg) == "80% TM (96 kg)")
    #expect(PlanCells.shown(row("1", pct: 80), .load, unit: .kg) == "80% TM (no TM set)")
    #expect(PlanCells.shown(row("1"), .load, unit: .kg) == "")
}

@Test func whatThePlanWouldRefuseIsRefusedInTheCell() {
    let r = row("1", kg: 100, entry: "total")
    let bad: [(PlanField, String)] = [(.sets, "0"), (.sets, "21"), (.sets, "3.5"), (.sets, ""), (.reps, "10-8"), (.reps, "0"), (.reps, "a"), (.reps, "1-2-3"), (.load, "0"),
                                      (.load, "-5"), (.load, "1e3"), (.load, "heavy"), (.load, "0%"), (.load, "201%"), (.load, "99999"), (.rest, "2"), (.rest, "1:75"), (.rest, "61 min"),
                                      (.rpe, "4"), (.rpe, "8.3"), (.rpe, "11")]
    for (f, t) in bad { #expect(throws: PlanEditError.self, "\(f) \(t)") { try patch(r, f, t) } }
}

@Test func theOtherCellsReadWhatPeopleWrite() throws {
    let r = row("1", rest: 60, notes: "Slow", rpe: 8)
    #expect(try patch(r, .reps, "8-10") == ["reps_min": .int(8), "reps_max": .int(10)])
    #expect(try patch(r, .reps, "8 \u{2013} 10") == patch(r, .reps, "8-10"))
    #expect(try patch(r, .reps, "5") == [:])
    for t in ["1:30", "90", "90 s", "1.5 min"] { #expect(try patch(r, .rest, t) == ["rest_seconds": .int(90)], "\(t)") }
    #expect(try patch(r, .rest, "") == ["rest_seconds": .null])
    #expect(try patch(r, .rpe, "8.5") == ["target_rpe": .number(8.5)])
    #expect(try patch(r, .rpe, "") == ["target_rpe": .null])
    #expect(try patch(r, .notes, "") == ["notes": .null])
    #expect(!PlanCells.canType(row("1", tracking: "time"), .reps) && PlanCells.canType(row("1", tracking: "time"), .load))
}

// MARK: Moves

private let a = day("Lower A", "2026-12-30"), b = day("Upper A", "2027-01-01", index: 1)

@Test func aDropOnAPlannedDayTrades() {
    #expect(PlanMoves.drop(a, on: "2027-01-01", days: [a, b], today: today) == .trade(with: "Upper A"))
    #expect(PlanMoves.drop(a, on: "2026-12-30", days: [a, b], today: today) == .nothing)
}

@Test func aDropOnAnEmptyDateOffersACopyAndSaysWhy() {
    guard case .ask(let ask) = PlanMoves.drop(a, on: "2027-01-02", days: [a, b], today: today) else { Issue.record("no question"); return }
    #expect(ask.title == "Copy Lower A to Sat 2 Jan?" && ask.action == .copyDay("Lower A", to: "2027-01-02"))
    #expect(ask.message.contains("not move to an empty date yet") && ask.message.contains("cannot be undone here"))
}

@Test func aDropThatCannotBeIsRefusedInWords() {
    func why(_ d: PlanBoardDay, _ on: String, _ days: [PlanBoardDay]) -> String? {
        if case .refuse(let w) = PlanMoves.drop(d, on: on, days: days, today: today) { w } else { nil }
    }
    #expect(why(a, "2026-12-20", [a])?.contains("has passed") == true)
    #expect(why(day("X", "2026-12-28", locked: true), "2027-01-01", [b]) == "X has a session, so it stays where it is.")
    #expect(why(a, "2027-01-01", [day("Y", "2027-01-01", locked: true)]) == "Y has a session, so it stays on Fri 1 Jan.")
    #expect(why(a, "2027-01-01", [day("Y", "2027-01-01", program: "q")])?.contains("another program") == true)
    #expect(why(a, "2027-01-01", [b, day("Y", "2027-01-01")])?.contains("2 workouts") == true)
    // A missed day would push the other one into the past.
    #expect(why(day("M", "2026-12-28"), "2027-01-01", [b])?.contains("Upper A on Mon 28 Dec, which has passed") == true)
}

@Test func aSkippedDayIsNamedBeforeItIsCopied() {
    let ask = PlanMoves.copyWeek(from: "2026-12-28", to: "2027-01-04", days: [a, day("Lower B", "2026-12-28", skipped: true)], today: today)
    #expect(ask?.message.hasPrefix("Skipped, and copied too: Lower B on Mon 28 Dec. Loads stay") == true)
}

@Test func aWeekIsCopiedOnTheSameWeekdays() {
    let days = [a, b, day("E", "2026-12-31", rows: [])]
    let ask = PlanMoves.copyWeek(from: "2026-12-28", to: "2027-01-04", days: days + [day("There", "2027-01-06")], today: today)
    #expect(ask?.title == "Copy 2 days to 4 to 10 Jan?")
    #expect(ask?.message.hasPrefix("Already there, and staying: There on Wed 6 Jan. ") == true)
    #expect(PlanMoves.weekCopies(from: "2026-12-28", to: "2027-01-04", days: days).map(\.date) == ["2027-01-06", "2027-01-08"])
    #expect(PlanMoves.copyWeek(from: "2026-12-07", to: "2026-12-14", days: [day("O", "2026-12-07")], today: today) == nil)
}

// MARK: Drafts

@Test func aDraftSaysWhatItAddsAndHowItDiffers() {
    let old = day("Lower A", "2026-12-30", rows: [row("1", kg: 100, entry: "total"), row("2", "Lunge"), row("3", "Plank"), row("6", "Curl")])
    let new = day("Lower A", "2027-01-06", rows: [row("4", kg: 105, entry: "total", rpe: 8), row("5", "Lunge"), row("8", "Plank"), row("7", "Calf")], program: "q")
    let draft = PlanDraftContent(summary: CoachDraft(id: "q", name: "Block 2", createdAt: "", days: [], sameNameAs: nil, overlaps: [],
                                                     review: GuardrailReview(authoredBy: .humanCoach, warnings: []), revision: 4), days: [new])
    let page = PlanDraftReview.page(draft, live: [old, day("Other", "2027-01-06", rows: [row("9", "Swim")])], today: today, unit: .kg)
    #expect(page.lead == "Adds 1 day, 6 Jan." && page.needsAttest && page.revision == 4)
    #expect(page.days[0].already == ["Other is already on this date and stays."])
    #expect(page.days[0].beside == "Beside Lower A, Wed 30 Dec")
    #expect(page.days[0].changes.map(\.kind) == [.changed, .same, .same, .added, .missing])
    #expect(page.days[0].changes[0].before == "3×5 @ 100 kg" && page.days[0].changes[0].after == "3×5 @ 105 kg, RPE 8")
}
