import Foundation
import StrengthReads
import Testing
@testable import StrengthPresentation

@Suite("Bringing in a running coach's plan (ST-53)")
struct PlanImportTests {
    static let hills = RunContent(
        plannedOn: "2026-12-08", title: "Hill repeats", description: "Walk back down.\nStay tall.", target: nil,
        steps: [PlanStep(kind: "warm_up", durationS: 900, target: "easy"), PlanStep(kind: "work", repeats: 6, durationS: 240, target: "uphill"),
                PlanStep(kind: "cool_down", durationS: 600, target: "easy")], sourceLabels: ["key"])

    func state(unread: [RunningPlan.Unread] = [RunningPlan.Unread(item: "cut off in the screenshot", on: "2026-12-12")]) -> RunningPlanState {
        let plan = RunningPlan(id: "draft-1", sourceKind: "coach_screenshot", sourceLabel: "Hollis Running", coversFrom: "2026-12-07",
                               coversTo: "2026-12-13", revision: 2, unreadable: unread, createdAt: "2026-12-06T10:00:00Z")
        let runs = [
            RunContent(plannedOn: "2026-12-13", title: "Long run", durationMin: 170, target: "hilly", sourceLabels: ["long"]),
            Self.hills,
            RunContent(plannedOn: "2026-12-07", title: "Easy", durationMin: 40, target: "RPE 3", sourceLabels: ["easy"]),
        ]
        return RunningPlanState(today: "2026-12-06", weekStart: "2026-11-30", draft: plan,
                                draftRuns: runs.enumerated().map { PlannedRun(id: "r\($0.offset)", sourceLabel: "Hollis Running", content: $0.element) },
                                warnings: [PlanWarning(reason: "Past your next step up.", plannedOn: "2026-12-13", title: "Long run")])
    }

    func problem(_ work: () throws -> Void) -> String? {
        do { try work() } catch { return (error as? PlanImportProblem)?.text }
        return nil
    }

    // MARK: P1b

    @Test("the check lists unread days, then runs by date, then the questions")
    func check() throws {
        let m = try #require(PlanCheckModel(state()))
        #expect(m.facts == "7–13 Dec · 3 runs read · 1 not read")
        #expect(m.unread.first?.day == "Sat 12 Dec")
        #expect(m.unread.first?.text == "cut off in the screenshot. Add it, or confirm without it.")
        #expect(m.unread.first?.runId == nil)
        #expect(m.runs.map(\.day) == ["Mon 7", "Tue 8", "Sun 13"])
        #expect(m.runs.map(\.facts) == ["40 min · RPE 3", "15 min easy · 6 × 4 min uphill · 10 min easy", "2:50 · hilly"])
        #expect(m.runs.map(\.tags) == [[], ["Key"], ["Long"]], "easy is not a tag")
        #expect(m.questions.first?.about == "Sun 13 Dec · Long run")
        #expect(PlanCheckModel(RunningPlanState(today: "2026-12-06", weekStart: "2026-11-30")) == nil)
    }

    @Test("steps in words")
    func steps() {
        #expect(PlanImportText.step(PlanStep(kind: "strides", repeats: 6)) == "6 strides")
        #expect(PlanImportText.step(PlanStep(kind: "strides", repeats: 6, durationS: 20)) == "6 × 20 s strides")
        #expect(PlanImportText.step(PlanStep(kind: "work", repeats: 5, distanceM: 1000, target: "4:10-4:20/km")) == "5 × 1,000 m 4:10-4:20/km")
        #expect(PlanImportText.step(PlanStep(kind: "recovery", repeats: 5, durationS: 90)) == "5 × 90 s recovery")
        #expect(PlanImportText.step(PlanStep(kind: "warm_up", durationS: 270)) == "4 min 30 s warm-up")
        #expect(PlanImportText.step(PlanStep(kind: "work")) == "No length given")
    }

    @Test("a total is said unless it is only the steps added up")
    func totals() {
        var run = Self.hills
        run.durationMin = 49 // 15 + 24 + 10
        #expect(PlanImportText.facts(run) == "15 min easy · 6 × 4 min uphill · 10 min easy")
        run.durationMin = 60
        #expect(PlanImportText.facts(run).hasPrefix("1:00 · 15 min easy"))
        run.steps = Array(repeating: PlanStep(kind: "work", distanceM: 400), count: 7)
        #expect(PlanImportText.facts(run).hasSuffix("3 more steps"))
        #expect(PlanImportText.facts(RunContent(plannedOn: "2026-12-08", title: "Run")) == "No length given")
    }

    // MARK: Corrections

    @Test("a correction replaces the draft and keeps every field it did not touch")
    func correct() throws {
        var form = PlanRunForm(Self.hills)
        #expect(form.heading == "Tue 8 Dec · Hill repeats")
        #expect(form.isUnchanged)
        form.title = "Hills"
        form.day = "2026-12-09"
        #expect(!form.isUnchanged)
        let d = try PlanImportEdit.draft(.save(form.content(), replacing: "r1", answering: nil), of: state())
        #expect(d.supersedes == "draft-1")
        #expect(d.id != "draft-1")
        #expect(d.sourceLabel == "Hollis Running")
        #expect(d.runs.map(\.title) == ["Easy", "Hills", "Long run"])
        #expect(d.runs[1].plannedOn == "2026-12-09")
        #expect(d.runs[1].steps == Self.hills.steps)
        #expect(d.runs[1].description == Self.hills.description)
        #expect(d.runs[1].sourceLabels == ["key"])
        #expect(d.unreadable.count == 1, "Saturday is still not read")
    }

    @Test("one step can be corrected; the others and its own target stay")
    func correctStep() throws {
        var form = PlanRunForm(Self.hills)
        var step = PlanStepForm(form.steps[1])
        #expect([step.repeats, step.time, step.metres, step.target] == ["6", "4", "", "uphill"])
        step.repeats = "5"
        step.time = "4:30"
        form.setStep(1, try step.step())
        let run = try form.content()
        #expect(run.steps?[1] == PlanStep(kind: "work", repeats: 5, durationS: 270, target: "uphill"))
        #expect(run.steps?[0] == Self.hills.steps?[0])
        #expect(run.durationMin == nil, "a total the plan never gave is not made up")
        step.repeats = "2.5"
        #expect(problem { _ = try step.step() } != nil)
        step.repeats = ""
        step.time = "4:75"
        #expect(problem { _ = try step.step() } != nil)
    }

    @Test("a total that was the steps added up follows them; the coach's own does not")
    func stepTotals() throws {
        var run = Self.hills
        run.durationMin = 49
        var form = PlanRunForm(run)
        form.removeStep(2)
        #expect(try form.content().durationMin == 39)
        run.durationMin = 60
        form = PlanRunForm(run)
        form.removeStep(2)
        #expect(try form.content().durationMin == 60)
    }

    @Test("adding the unread day answers it; so does removing the run an item was about")
    func unread() throws {
        var form = PlanRunForm(day: "2026-12-12")
        #expect(form.heading == "Add the run on Sat 12 Dec")
        form.title = "  Easy\nrun "
        form.time = "45"
        let added = try PlanImportEdit.draft(.save(form.content(), replacing: nil, answering: 0), of: state())
        #expect(added.unreadable.isEmpty)
        #expect(added.runs.count == 4)
        #expect(added.runs[2].title == "Easy run", "one line")
        // The same without opening it from the card: the day has a run now.
        #expect(try PlanImportEdit.draft(.save(form.content(), replacing: nil, answering: nil), of: state()).unreadable.isEmpty)

        let about = state(unread: [RunningPlan.Unread(item: "Hill repeats: the target of step 2", on: "2026-12-08"),
                                   RunningPlan.Unread(item: "a note at the bottom")])
        let m = try #require(PlanCheckModel(about))
        #expect(m.unread[0].runId == "r1")
        #expect(m.unread[0].text.hasSuffix("Check the run, or confirm it as it is."))
        #expect(try PlanImportEdit.draft(.remove("r1"), of: about).unreadable.map(\.item) == ["a note at the bottom"])
        // Corrected for another reason: still unread, under its new name.
        var hills = PlanRunForm(Self.hills)
        hills.title = "Hills"
        let renamed = try PlanImportEdit.draft(.save(hills.content(), replacing: "r1", answering: nil), of: about)
        #expect(renamed.unreadable.first?.item == "Hills: the target of step 2")
        #expect(try PlanImportEdit.draft(.save(hills.content(), replacing: "r1", answering: 0), of: about).unreadable.count == 1)
    }

    @Test("the last run cannot go, and a run that is gone says so")
    func remove() {
        var one = state()
        one.draftRuns = [one.draftRuns[0]]
        #expect(problem { _ = try PlanImportEdit.draft(.remove("r0"), of: one) }?.contains("only run") == true)
        #expect(problem { _ = try PlanImportEdit.draft(.remove("nope"), of: self.state()) } != nil)
    }

    @Test("renaming the coach keeps the rest; an empty name does not go")
    func rename() throws {
        let d = try PlanImportEdit.draft(.rename(" Hollis\u{200B} Coaching "), of: state())
        #expect(d.sourceLabel == "Hollis Coaching")
        #expect(d.unreadable.count == 1)
        #expect(problem { _ = try PlanImportEdit.draft(.rename(" \n "), of: self.state()) } != nil)
    }

    @Test("a moved run widens the window, and removing one never narrows it")
    func window() throws {
        var form = PlanRunForm(Self.hills)
        form.day = "2026-12-15"
        let d = try PlanImportEdit.draft(.save(form.content(), replacing: "r1", answering: nil), of: state())
        #expect([d.coversFrom, d.coversTo] == ["2026-12-07", "2026-12-15"])
        let gone = try PlanImportEdit.draft(.remove("r0"), of: state())
        #expect([gone.coversFrom, gone.coversTo] == ["2026-12-07", "2026-12-13"])
        form.day = "2028-12-15"
        #expect(problem { _ = try PlanImportEdit.draft(.save(form.content(), replacing: "r1", answering: nil), of: self.state()) } != nil)
    }

    @Test("what is typed for a run is checked before it is sent")
    func typed() throws {
        var form = PlanRunForm(day: nil)
        #expect(problem { _ = try form.content() } != nil, "no day")
        form.day = "2026-12-12"
        #expect(problem { _ = try form.content() } != nil, "no name")
        form.title = String(repeating: "a", count: 100)
        form.distance = "12,5"
        form.time = "2:50"
        form.target = "hilly"
        form.called = ["long", "key"]
        let run = try form.content()
        #expect(run.title.count == 80)
        #expect(run.distanceKm == 12.5)
        #expect(run.durationMin == 170)
        #expect(run.sourceLabels == ["key", "long"])
        for bad in ["45:00", "x", "1:75", "0", "-5", "inf", "7000"] {
            form.time = bad
            #expect(problem { _ = try form.content() } != nil, "\(bad)")
        }
        form.time = ""
        for bad in ["0", "0.001", "501"] {
            form.distance = bad
            #expect(problem { _ = try form.content() } != nil, "\(bad)")
        }
    }

    @Test("a retry of the same draft keeps its id; a changed one is another draft")
    func retry() throws {
        let first = try PlanImportEdit.draft(.remove("r1"), of: state())
        let again = try PlanImportEdit.draft(.remove("r1"), of: state())
        #expect(first.id != again.id)
        #expect(PlanImportEdit.retrying(first, again).id == first.id)
        let other = try PlanImportEdit.draft(.remove("r2"), of: state())
        #expect(PlanImportEdit.retrying(first, other).id == other.id)
        #expect(PlanImportEdit.retrying(nil, other) == other)
        let s = PlanImportEdit.written(first, over: state(), fromFiles: false)
        #expect(s.draft?.id == first.id)
        #expect(s.draftRuns.map(\.content) == first.runs)
        #expect(s.warnings.isEmpty)
    }

    // MARK: Files

    @Test("files: a day from the name, a day for the rest, then one draft")
    func files() throws {
        var m = PlanFilesModel([
            .read(name: "2026-12-08.fit", run: Self.hills, unreadable: ["the target of step 2"]),
            .read(name: "easy.fit", run: RunContent(plannedOn: "", title: "Easy", distanceKm: 8), unreadable: []),
            .rejected(name: "tuesday.fit", why: "this is a recorded activity, not a planned workout"),
            .rejected(name: "week-50.pdf", why: "No FIT workout file found."),
        ])
        #expect(m.runs.map(\.day) == ["2026-12-08", nil])
        #expect(m.runs[0].unread == "Could not read: the target of step 2.")
        #expect(m.rejected.map(\.why) == ["A recorded run, not a planned one.", "Not a workout file. Send a FIT file, or a ZIP of them."])
        #expect(problem { _ = try m.draft(coach: "Hollis Running", state: self.state()) } == "1 run still needs a day.")
        #expect(m.suggestedDay(1, today: "2026-12-06") == "2026-12-09")
        #expect(m.suggestedDay(0, today: "2026-12-06") == "2026-12-06")
        m.setDay(1, "2026-12-07")
        #expect(problem { _ = try m.draft(coach: " ", state: self.state()) } != nil)
        let d = try m.draft(coach: "Hollis Running", state: state())
        #expect(d.supersedes == "draft-1", "a waiting draft is replaced")
        #expect(d.runs.map(\.plannedOn) == ["2026-12-07", "2026-12-08"])
        #expect([d.coversFrom, d.coversTo] == ["2026-12-07", "2026-12-08"])
        #expect(d.unreadable == [RunningPlan.Unread(item: "Hill repeats: the target of step 2", on: "2026-12-08")])
        var later = state()
        later.today = "2026-12-20"
        #expect(problem { _ = try m.draft(coach: "Hollis Running", state: later) } != nil, "all over already")
        m.leaveOut(0)
        #expect(m.runs.map(\.file) == ["easy.fit"])
    }

    @Test("a draft from many files stays inside the server's limits")
    func limits() throws {
        let results = (0..<30).map { i in
            PlanFileResult.read(name: "\(i).fit", run: RunContent(plannedOn: Dates.day(fromNumber: Dates.dayNumber("2026-12-10")! + i), title: "Run \(i)"),
                                unreadable: ["one", "two", String(repeating: "z", count: 300)])
        }
        let d = try PlanFilesModel(results).draft(coach: "Hollis Running", state: state(unread: []))
        #expect(d.unreadable.count == 50)
        #expect(d.unreadable.last?.item == "41 more things")
        #expect(d.unreadable.allSatisfy { $0.item.unicodeScalars.count <= 200 })
        let crowd = (0..<11).map { PlanFileResult.read(name: "\($0).fit", run: RunContent(plannedOn: "2026-12-10", title: "Run"), unreadable: []) }
        #expect(problem { _ = try PlanFilesModel(crowd).draft(coach: "H", state: self.state()) }?.contains("at most 10") == true)
    }

    @Test("only a FIT file or a ZIP is sent")
    func sniff() {
        let fit: [UInt8] = [14, 32, 0, 0, 0, 0, 0, 0, 0x2e, 0x46, 0x49, 0x54, 0, 0]
        let zip: [UInt8] = [0x50, 0x4b, 3, 4, 0, 0, 0, 0, 0, 0, 0, 0, 0, 0]
        #expect(PlanFilesModel.looksLikeWorkouts(Data(fit)))
        #expect(PlanFilesModel.looksLikeWorkouts(Data(zip)))
        #expect(!PlanFilesModel.looksLikeWorkouts(Data("%PDF-1.7 and more".utf8)))
        #expect(!PlanFilesModel.looksLikeWorkouts(Data()))
    }

    // MARK: Refusals

    @Test("a refusal says whether the draft on screen is still the one waiting")
    func refused() {
        var now = state()
        #expect(PlanImportText.afterRefusal("that plan is already over", shown: "draft-1", now: now).hasPrefix("The last day of this plan has passed"))
        #expect(PlanImportText.afterRefusal("odd", shown: "draft-1", now: now) == "Odd.")
        #expect(PlanImportText.afterRefusal("that draft was replaced by a newer one", shown: "draft-0", now: now)
            == "The draft changed somewhere else. This is the one waiting now.")
        #expect(PlanImportText.afterRefusal("that draft is no longer waiting", shown: "draft-1", now: nil)
            == "This draft was changed somewhere else. Nothing was changed here.")
        #expect(PlanImportText.afterRefusal("x", shown: nil, now: now, fromFiles: true).hasSuffix("Make the draft again to use these files."))
        now.draft = nil
        #expect(PlanImportText.afterRefusal("x", shown: "draft-1", now: now) == "That draft is no longer waiting. Nothing was changed here.")
    }
}
