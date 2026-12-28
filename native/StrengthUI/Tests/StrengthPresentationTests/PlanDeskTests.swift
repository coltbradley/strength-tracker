import Foundation
import StrengthCore
import StrengthReads
import Testing
@testable import StrengthPresentation

/// A Tuesday; the sample's week starts the day before.
private let today = "2026-12-29"
/// This week's Upper A (Wednesday), and next week's Lower A.
private let upper = "plan-4-2", nextLower = "plan-5-0"

@MainActor private func opened(_ day: String? = upper) async -> (PlanDesk, FixturePlanBoard) {
    let source = FixturePlanBoard(today: today)
    let desk = PlanDesk(source: source, today: today, unit: .kg)
    await desk.load()
    desk.selected = day
    return (desk, source)
}

@MainActor private func type(_ text: String, _ row: String, _ field: PlanField, _ desk: PlanDesk) async -> PlanCell {
    let cell = PlanCell(row: row, field: field)
    desk.type(text, in: cell)
    await desk.commit(cell)
    return cell
}

/// Everything but the exercise list.
private struct HalfRead: PlanBoardReads, PlanBoardWrites {
    let board: FixturePlanBoard
    func planBoard(from: String, to: String) async -> Cached<PlanBoardData>? { await board.planBoard(from: from, to: to) }
    func planDay(_ id: String) async throws -> PlanBoardDay? { try await board.planDay(id) }
    func planTemplates() async throws -> [PlanBoardDay] { try await board.planTemplates() }
    func planDrafts(today: String) async throws -> PlanDrafts { try await board.planDrafts(today: today) }
    func planExercises() async throws -> [PlanExercise] { throw PlanWriteError.noAnswer }
    func send(_ request: PlanRequest) async throws { try await board.send(request) }
}

@MainActor @Suite struct PlanDeskTests {
    @Test func theSampleBoardIsFull() async throws {
        let (desk, _) = await opened()
        let this = desk.weeks.first { $0.isNow }
        let now = try #require(this)
        #expect(now.counts == "1 done · 2 to go")
        #expect(now.facts == ["3 days", "38 sets", "4 runs", "3 h 35 min", "and 5.0 km"])
        #expect(now.bands.count == 2 && desk.drafts.count == 1 && desk.canChange)
        #expect(Set(desk.weeks.flatMap(\.days).flatMap(\.lifts).map(\.mark)).count >= 5)
    }

    @Test func aCellIsSavedAndTakenBack() async throws {
        let (desk, source) = await opened()
        let cell = await type("82.5", "\(upper)-r0", .load, desk)
        #expect(desk.saving == .saved("Saved") && desk.typed[cell] == nil)
        #expect(try await source.planDay(upper)?.rows[0].loadKg == 82.5)
        #expect(desk.undoTitle == "Undo load of Bench Press")
        await desk.undo()
        #expect(try await source.planDay(upper)?.rows[0].loadKg == 87.5)
        #expect(desk.saving == .saved("Undone: load of Bench Press") && desk.undoTitle == nil)
    }

    @Test func quickTabbingSavesEveryCell() async throws {
        let (desk, source) = await opened()
        async let one = type("5", "\(upper)-r0", .sets, desk)
        async let two = type("3-5", "\(upper)-r0", .reps, desk)
        async let three = type("90", "\(upper)-r0", .rest, desk)
        _ = await (one, two, three)
        let saved = try await source.planDay(upper)
        let row = try #require(saved).rows[0]
        #expect(row.sets == 5 && row.repsMin == 3 && row.repsMax == 5 && row.restSeconds == 90)
    }

    @Test func aFailedSaveKeepsWhatWasTyped() async throws {
        let (desk, source) = await opened()
        await source.failNext(.noAnswer)
        let cell = await type("82.5", "\(upper)-r0", .load, desk)
        #expect(desk.typed[cell] == "82.5" && desk.problems[cell]?.contains("did not answer") == true && desk.hasUnsaved)
        await desk.commit(cell)
        #expect(desk.typed[cell] == nil && desk.problems[cell] == nil)
        #expect(try await source.planDay(upper)?.rows[0].loadKg == 82.5)
    }

    @Test func aCellNobodyAnsweredCanBeSentAgainAsItIs() async throws {
        let (desk, source) = await opened()
        await source.failNext(.noAnswer, lands: true)
        let cell = await type("82.5", "\(upper)-r0", .load, desk)
        #expect(desk.canRetry(cell) && desk.canTryAgain && !desk.isWaiting)
        await desk.tryAgain()
        #expect(desk.saving == .saved("Saved") && !desk.canTryAgain && !desk.hasUnsaved)
        // A no is not sent again, and neither is text that says nothing.
        await source.failNext(.refused("No."))
        let no = await type("5", "\(upper)-r0", .sets, desk)
        #expect(!desk.canRetry(no) && !desk.canTryAgain && desk.typed[no] == "5")
        #expect(!desk.canRetry(await type("lots", "\(upper)-r1", .sets, desk)))
    }

    @Test func aNewerEditWaitsBehindAnUndoNobodyAnswered() async throws {
        let (desk, source) = await opened()
        _ = await type("82.5", "\(upper)-r0", .load, desk)
        await source.failNext(.noAnswer)
        await desk.undo()
        #expect(desk.isWaiting)
        let cell = await type("90", "\(upper)-r0", .load, desk)
        #expect(desk.typed[cell] == "90" && desk.problems[cell] != nil && !desk.canRetry(cell))
        #expect(try await source.planDay(upper)?.rows[0].loadKg == 82.5)
        await desk.tryAgain()
        // The undo landed, then the edit made after it.
        #expect(try await source.planDay(upper)?.rows[0].loadKg == 90)
        #expect(!desk.hasUnsaved && desk.undoTitle == "Undo load of Bench Press")
        await desk.undo()
        #expect(try await source.planDay(upper)?.rows[0].loadKg == 87.5 && desk.undoTitle == nil)
    }

    @Test func lettingGoOfAnUndoStillSavesWhatWasTypedAfterIt() async throws {
        let (desk, source) = await opened()
        _ = await type("82.5", "\(upper)-r0", .load, desk)
        await source.failNext(.noAnswer)
        await desk.undo()
        _ = await type("5", "\(upper)-r1", .sets, desk)
        await desk.readPlanAgain()
        let saved = try await source.planDay(upper)
        #expect(saved?.rows[0].loadKg == 82.5 && saved?.rows[1].sets == 5 && !desk.hasUnsaved)
        #expect(desk.undoTitle?.hasPrefix("Undo sets of") == true)
    }

    @Test func aRefusedRetryIsNotHiddenByTheCellsBehindIt() async throws {
        let (desk, source) = await opened()
        _ = await type("82.5", "\(upper)-r0", .load, desk)
        await source.failNext(.noAnswer)
        await desk.undo()
        let cell = await type("5", "\(upper)-r1", .sets, desk)
        await source.failNext(.refused("No."))
        await desk.tryAgain()
        #expect(desk.saving == .failed("Not undone. No.") && desk.canRetry(cell) && desk.typed[cell] == "5")
    }

    @Test func closingWithoutSavingLetsGoOfEverything() async {
        let (desk, source) = await opened()
        await source.failNext(.noAnswer)
        await desk.moveSelected(by: 2)
        _ = await type("5", "\(upper)-r0", .sets, desk)
        #expect(desk.hasUnsaved)
        desk.letGo()
        #expect(!desk.hasUnsaved && !desk.isWaiting && desk.problems.isEmpty && !desk.canTryAgain)
    }

    @Test func textForARowThatLeftThePlanIsLetGo() async {
        let (desk, source) = await opened()
        let cell = await type("lots", "\(upper)-r4", .sets, desk)
        #expect(desk.hasUnsaved)
        await source.change(upper) { $0.rows.removeLast() }
        await desk.load()
        #expect(!desk.hasUnsaved && desk.problems[cell] == nil)
    }

    @Test func aLoadNotSavedKeepsTheUnitItWasTypedIn() async throws {
        let (desk, source) = await opened()
        await source.failNext(.noAnswer)
        let cell = await type("82.5", "\(upper)-r0", .load, desk)
        desk.show(today: today, unit: .lb)
        #expect(desk.typed[cell] == "82.5 kg")
        await desk.tryAgain()
        #expect(try await source.planDay(upper)?.rows[0].loadKg == 82.5)
        #expect(["30 each", "80%", "225 lb", "", "heavy"].map { PlanCells.inUnit($0, .kg) } == ["30 kg each", "80%", "225 lb", "", "heavy"])
    }

    @Test func aDraftIsPrintedAgainInTheOtherUnit() async {
        let (desk, _) = await opened()
        let kg = desk.drafts
        desk.show(today: today, unit: .lb)
        #expect(desk.drafts.count == 1 && desk.drafts != kg && desk.drafts[0].revision == kg[0].revision)
        desk.show(today: today, unit: .kg)
        #expect(desk.drafts == kg)
    }

    @Test func eachListThatCannotBeReadSaysItsOwnName() async {
        let source = HalfRead(board: FixturePlanBoard(today: today))
        let desk = PlanDesk(source: source, today: today, unit: .kg)
        await desk.load()
        #expect(desk.drafts.count == 1 && desk.draftsProblem == nil)
        #expect(desk.listProblems == ["The exercise list could not be read, so no lift can be added yet. The server did not answer."])
    }

    @Test func aBadValueIsNeverSent() async throws {
        let (desk, source) = await opened()
        let cell = await type("lots", "\(upper)-r0", .sets, desk)
        #expect(desk.problems[cell] == "Sets are a whole number from 1 to 20." && desk.typed[cell] == "lots")
        #expect(try await source.planDay(upper)?.rows[0].sets == 4)
        desk.forget(cell)
        #expect(!desk.hasUnsaved)
    }

    @Test func aDayThatGotASessionRefusesAndSaysSo() async throws {
        let (desk, source) = await opened()
        await source.change(upper) { $0.isLocked = true }
        let cell = await type("5", "\(upper)-r0", .sets, desk)
        #expect(desk.problems[cell]?.contains("locked") == true && desk.typed[cell] == "5")
        // Read again, so the table is closed now.
        #expect(desk.day.map(desk.canEdit) == false)
    }

    @Test func aRowAddedElsewhereStopsAnEditOfTheOldDay() async throws {
        let (desk, source) = await opened()
        await source.change(upper) { $0.rows.removeLast() }
        let cell = await type("5", "\(upper)-r0", .sets, desk)
        #expect(desk.problems[cell] == "This day changed somewhere else since you opened it.")
        #expect(desk.day?.rows.count == 4)
        await desk.commit(cell)
        #expect(desk.day?.rows[0].sets == 5)
    }

    @Test func undoLeavesAChangeMadeElsewhere() async throws {
        let (desk, source) = await opened()
        _ = await type("5", "\(upper)-r0", .sets, desk)
        await source.change(upper) { $0.rows[0].sets = 6 }
        await desk.undo()
        #expect(try await source.planDay(upper)?.rows[0].sets == 6)
        #expect(desk.saving == .failed("Not undone: sets of Bench Press changed since, here or on another device.") && desk.undoTitle == nil)
    }

    @Test func aLoadThatCouldNotBePutBackIsNotOffered() {
        #expect(!PlanDesk.canPutBack(["load_kg": .number(100), "load_entry": .string("total"), "entered_load": .number(50), "entered_unit": .string("kg")]))
        #expect(PlanDesk.canPutBack(["load_kg": .null]) && PlanDesk.canPutBack(["sets": .int(3)]))
        #expect(PlanDesk.canPutBack(["load_kg": .number(100), "load_entry": .string("total"), "entered_load": .number(100), "entered_unit": .string("kg"), "load_pct_tm": .null]))
    }

    @Test func daysTradePlacesAndTradeBack() async throws {
        let (desk, source) = await opened()
        await desk.moveSelected(by: 2)
        #expect(try await source.planDay(upper)?.scheduledDate == "2027-01-01")
        #expect(desk.saving == .saved("Upper A traded places with Lower B"))
        await desk.undo()
        #expect(try await source.planDay(upper)?.scheduledDate == "2026-12-30")
    }

    @Test func aTradeNobodyAnsweredIsNeverMadeTwice() async throws {
        let (desk, source) = await opened()
        await source.failNext(.noAnswer, lands: true)
        await desk.moveSelected(by: 2)
        #expect(desk.isWaiting && desk.undoTitle == nil)
        // Nothing else structural goes first.
        await desk.move("\(upper)-r0", by: 1, in: upper)
        #expect(desk.isWaiting)
        await desk.tryAgain()
        #expect(!desk.isWaiting && desk.saving == .saved("Upper A traded places with Lower B"))
        #expect(try await source.planDay(upper)?.scheduledDate == "2027-01-01")
    }

    @Test func liftsMoveWholeAndMoveBack() async throws {
        let (desk, _) = await opened()
        let day = try #require(desk.day), before = day.rows.map(\.id)
        let page = try #require(desk.page)
        let first = page.parts[0].items[0].id
        await desk.move(first, by: 1, in: upper)
        #expect(desk.day?.rows.map(\.id).first == "\(upper)-r1" && desk.day?.rows[2].id == "\(upper)-r0")
        await desk.undo()
        #expect(desk.day?.rows.map(\.id) == before)
    }

    @Test func anAddedLiftJoinsTheMainWorkAndCanBeTakenBack() async throws {
        let (desk, _) = await opened(nextLower)
        await desk.add(PlanExercise(id: "Pullups", name: "Pull-up", equipment: "body only"), to: nextLower)
        // Before the finisher, where the table draws it.
        #expect(desk.day?.rows.map(\.exerciseId).suffix(2) == ["Pullups", "Plank"])
        #expect(desk.undoTitle == "Undo adding Pull-up")
        await desk.undo()
        #expect(desk.day?.rows.count == 6)
    }

    @Test func removingAsksFirstAndIsNotOfferedBack() async throws {
        let (desk, _) = await opened()
        let day = try #require(desk.day)
        let row = day.rows[3]
        desk.askToRemove(row)
        let ask = try #require(desk.ask)
        #expect(ask.isDestructive && ask.message.contains("cannot be undone here") && desk.day?.rows.count == 5)
        await desk.perform(ask)
        #expect(desk.day?.rows.count == 4 && desk.undoTitle == nil && desk.ask == nil)
    }

    @Test func aWeekIsCopiedOnceEvenWhenAnAnswerIsLost() async throws {
        let (desk, source) = await opened()
        desk.askToCopyWeek("2027-01-18")
        let ask = try #require(desk.ask)
        #expect(ask.title == "Copy 3 days to 25 to 31 Jan?" && ask.message.hasPrefix("Loads stay"))
        await source.failNext(.noAnswer, lands: true)
        await desk.perform(ask)
        #expect(desk.isWaiting)
        await desk.tryAgain()
        let copies = await source.planBoard(from: "2027-01-25", to: "2027-01-31")?.value.days ?? []
        #expect(copies.map(\.label) == ["Lower A", "Upper A", "Lower B"] && desk.saving == .saved("Copied 3 days"))
        let old = try await source.planDay("plan-7-0")
        let made = try #require(copies.first), from = try #require(old)
        #expect(made.notes == from.notes && made.rows.map(\.targetRpe) == from.rows.map(\.targetRpe) && Set(made.rows.map(\.id)).isDisjoint(with: from.rows.map(\.id)))
    }

    @Test func aDraftGoesOnThePlanOnlyAsItWasRead() async throws {
        let (desk, source) = await opened()
        await source.coachEditsDraft()
        await desk.confirm(desk.drafts[0])
        #expect(desk.saving == .failed("The coach changed this draft since you opened it.") && desk.drafts[0].revision == 4)
        await desk.confirm(desk.drafts[0])
        #expect(desk.drafts.isEmpty && desk.data?.days.contains { $0.id == "draft-0" } == true)
    }

    @Test func aSavedWorkoutLandsWhereItIsDropped() async throws {
        let (desk, _) = await opened()
        await desk.loadTemplates()
        await desk.drop("template-1", on: "2027-01-02")
        let ask = try #require(desk.ask)
        await desk.perform(ask)
        #expect(desk.data?.days.contains { $0.scheduledDate == "2027-01-02" && $0.label == "Hotel gym" } == true)
        await desk.drop("template-1", on: "2026-12-01")
        #expect(desk.ask == nil && desk.saving == .failed("Tue 1 Dec has passed. Drop it on today or later."))
    }

    @Test func anEmptyDayIsPlannedAndOpened() async {
        let (desk, _) = await opened()
        desk.askToPlan(on: "2027-01-02")
        #expect(desk.ask?.title == "Plan a day on Sat 2 Jan?" && desk.ask?.message.contains("cannot be undone here") == true)
        #expect(desk.data?.days.contains { $0.scheduledDate == "2027-01-02" } == false)
        if let ask = desk.ask { await desk.perform(ask) }
        #expect(desk.day?.scheduledDate == "2027-01-02" && desk.page?.empty == PlanDayPage.nothing)
    }

    @Test func offlineThePlanIsReadOnlyAndSaysWhy() async {
        let desk = PlanDesk(source: FixturePlanBoard(today: today, stale: .offline), today: today, unit: .kg)
        await desk.load()
        #expect(!desk.canChange && desk.readOnly?.contains("keeps no changes to send later") == true && desk.undoTitle == nil)
    }

    @Test func theSampleAndTheAccountBothHaveABoard() {
        #expect(FixtureReads().planBoardSource(today: today) is FixturePlanBoard)
        let account = PostgRESTAnalysisReads(config: PostgRESTConfig(url: URL(string: "https://example.invalid")!, anonKey: "x"),
                                             accessToken: { "x" }, cache: InMemoryReadCache())
        #expect(account.planBoardSource(today: today) is PostgRESTAnalysisReads)
    }

    @Test func leavingADaySavesWhatWasTypedAndKeepsWhatCouldNotBe() async throws {
        let (desk, source) = await opened()
        desk.type("5", in: PlanCell(row: "\(upper)-r0", field: .sets))
        desk.type("nonsense", in: PlanCell(row: "\(upper)-r1", field: .reps))
        // Typed back to what it was: nothing to save.
        desk.type("3", in: PlanCell(row: "\(upper)-r2", field: .sets))
        #expect(desk.typed.count == 2)
        desk.selected = nextLower
        await desk.commitAll()
        #expect(try await source.planDay(upper)?.rows[0].sets == 5)
        #expect(desk.unsavedDays == [upper] && desk.typed.count == 1)
    }

    @Test func undoWaitsWhileACellIsTypedIn() async {
        let (desk, _) = await opened()
        _ = await type("5", "\(upper)-r0", .sets, desk)
        desk.isTyping = true
        #expect(desk.undoTitle == nil)
        desk.isTyping = false
        #expect(desk.undoTitle == "Undo sets of Bench Press")
    }
}
