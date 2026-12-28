import Foundation
import StrengthCore
import Testing
@testable import StrengthPresentation

private func set(_ id: String, _ kg: Double, _ reps: Int, _ type: SetType = .working, unsaved: String? = nil) -> RecordSet {
    RecordSet(id: id, sessionId: "s", exerciseId: "squat", at: Date(timeIntervalSince1970: 0), type: type,
              set: WrittenSet(kg: kg, entry: "total", reps: reps), unsaved: unsaved)
}

private func lift(_ sets: [RecordSet], notes: [String: String] = [:]) -> SessionPage.Lift {
    SessionPage.build(sets: sets, notes: notes, planned: [], unit: .kg).lifts[0]
}

private func condition(_ title: String, _ state: ConditionRow.State) -> ConditionRow { ConditionRow(id: title.count, title: title, state: state) }

@Suite("Sections that close") struct FoldsTests {
    @Test("nothing chosen: each section is as it starts") func starts() {
        #expect(Folds.isOpen(.planDay, in: "") && Folds.isOpen(.sessionLifts, in: ""))
        #expect(!Folds.isOpen(.phaseMoves, in: "") && !Folds.isOpen(.loadFormula, in: "") && !Folds.isOpen(.list("distance"), in: ""))
        for block in TrendsBlock.allCases { #expect(Folds.isOpen(.trends(block), in: "")) }
    }

    @Test("a choice is kept by kind, beside the others, and only while it differs") func kept() {
        var stored = Folds.setting(.planDay, open: false, in: "")
        stored = Folds.setting(.phaseMoves, open: true, in: stored)
        #expect(stored == "phase-moves=open,plan-day=closed")
        #expect(!Folds.isOpen(.planDay, in: stored) && Folds.isOpen(.phaseMoves, in: stored) && Folds.isOpen(.sessionLifts, in: stored))
        stored = Folds.setting(.planDay, open: true, in: stored)
        stored = Folds.setting(.phaseMoves, open: false, in: stored)
        #expect(stored.isEmpty)
        #expect(Folds.isOpen(.planDay, in: "plan-day=?,,=x"), "a string that cannot be read hides nothing")
    }

    @Test("a folded lift says its sets, its best, how it went and that there is a note") func lifts() {
        let l = lift([set("w", 60, 5, .warmup), set("a", 110, 5), set("b", 112.5, 3)], notes: ["b": "Knee felt fine."])
        #expect(l.line(best: nil, last: nil) == "2 sets + 1 warm-up, best 112.5 kg × 3 · 1 note")
        #expect(l.line(best: nil, last: LastTime(headline: "One more rep")) == "2 sets + 1 warm-up, best 112.5 kg × 3 · One more rep · 1 note")
        #expect(l.line(best: "Most you have done for 3", last: LastTime(headline: "One more rep")).contains("Most you have done for 3 · 1 note"))
        #expect(lift([set("a", 0, 0)]).line(best: nil, last: nil) == "1 set", "a tick has no best")
    }

    @Test("a lift with a set that is not saved is never folded") func unsaved() {
        #expect(lift([set("a", 100, 5), set("b", 100, 5, unsaved: "On this phone")]).staysOpen)
        #expect(!lift([set("a", 100, 5)]).staysOpen)
    }

    @Test("a planned day says its lifts, and its notes") func planned() {
        #expect(Folds.lifts(["Back Squat", "Bench Press"], notes: 0) == "Back Squat, Bench Press")
        #expect(Folds.lifts(["Back Squat"], notes: 1) == "Back Squat · 1 note from your coach")
        #expect(Folds.lifts(["Back Squat"], notes: 2) == "Back Squat · 2 notes from your coach")
    }

    @Test("a list says how far back it goes") func span() {
        let weeks = [WeekText(monday: 21, title: "Week of Mon 21 Dec, so far (to Wed 23 Dec)", text: "a"), WeekText(monday: 14, title: "Week of Mon 14 Dec", text: "b")]
        #expect(Folds.span(weeks, "week") == "2 weeks, back to Mon 14 Dec")
        #expect(Folds.span([weeks[0]], "week") == "Mon 21 Dec")
        #expect(Folds.span([WeekText(monday: 1, title: "Tue 22 Dec · Run", text: ""), WeekText(monday: 0, title: "Sun 6 Dec · Trail run", text: "")], "run") == "2 runs, back to Sun 6 Dec")
        #expect(Folds.span([], "run") == nil)
    }

    @Test("conditions say what they are, or how many were met") func conditions() {
        let groups = [ConditionGroup(title: "All of these", rows: [condition("12 sessions done", .met), condition("Squat at 140 kg", .notMet)])]
        #expect(Folds.met(groups) == "1 of 2 were met")
        #expect(Folds.conditions(groups) == "12 sessions done · Squat at 140 kg")
    }

    @Test("Trends says where the lifts stand") func panel() {
        func row(_ name: String, _ status: String) -> LiftRow { LiftRow(id: name, exerciseId: name, name: name, value: "100 kg", status: status) }
        let model = StrengthPanelModel(lifts: [row("Squat", "Steady"), row("Bench", "Up"), row("Row", "Steady"), row("Press", "Too few weeks to say")], benchmarks: [])
        #expect(model.line == "Up: Bench. Steady: Squat and Row.")
        #expect(StrengthPanelModel(lifts: [row("Press", "Too few weeks to say")], benchmarks: []).line == "Press 100 kg")
        #expect(StrengthPanelModel(lifts: [], benchmarks: []).line == StrengthPanelModel.empty)
    }
}
