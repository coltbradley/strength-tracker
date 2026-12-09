import Foundation
import Testing
@testable import StrengthSync

private func day(_ id: String, date: String?, ex: [String], label: String? = nil, rows: [String] = []) -> DraftDay {
    DraftDay(id: id, dayIndex: 0, label: label, scheduledDate: date, exerciseCount: ex.count, rows: rows,
             exercises: ex.map { DraftExercise(exerciseId: $0, name: $0) })
}

@Suite struct CoachDraftTests {
    @Test func sameDateOrSimilarUpcomingDayOverlaps() {
        let draft = [day("d1", date: "2026-12-10", ex: ["squat", "bench", "row"])]
        let live: [(day: DraftDay, programName: String)] = [
            (day("l1", date: "2026-12-10", ex: ["curl"]), "Block 2"),                    // same date
            (day("l2", date: "2026-12-12", ex: ["squat", "bench", "row", "x"]), "Block 2"), // 3/4 = 0.75, ahead
            (day("l3", date: "2026-11-01", ex: ["squat", "bench", "row"]), "Block 1"),    // similar but past
        ]
        let o = CoachDrafts.overlaps(draft, live: live, today: "2026-12-06")
        #expect(o.map(\.reason) == [.sameDate, .similarDay])
        #expect(o.map(\.programName) == ["Block 2", "Block 2"])
    }

    @Test func emptyDraftDaysMatchNothing() {
        let o = CoachDrafts.overlaps([day("d1", date: "2026-12-10", ex: [])],
                                     live: [(day("l1", date: "2026-12-10", ex: ["a"]), "P")], today: "2026-12-06")
        #expect(o.isEmpty)
    }

    @Test func revisionIsOrderIndependentAndSeesRowChanges() {
        let a = [day("1", date: "2026-12-10", ex: ["a"], rows: ["r1:a"]), day("2", date: nil, ex: ["b"], rows: ["r2:b"])]
        #expect(CoachDrafts.revision(a) == CoachDrafts.revision(a.reversed()))
        var b = a
        b[0].rows = ["r1:a", "r3:c"]
        #expect(CoachDrafts.revision(a) != CoachDrafts.revision(b))
    }

    @Test func jaccardMatchesThePWA() {
        #expect(CoachDrafts.jaccard([], []) == 0)
        #expect(CoachDrafts.jaccard(["a", "b"], ["b", "c"]) == 1.0 / 3.0)
    }

    @Test func guardrailReviewParsesLikeThePWA() {
        #expect(GuardrailReview.parse(nil) == nil)
        #expect(GuardrailReview.parse(["authored_by": "claude", "warnings": []]) == nil, "Claude's own, no warnings")
        let claim = GuardrailReview.parse(["authored_by": "human_coach", "warnings": "garbage"])
        #expect(claim?.authoredBy == .humanCoach, "a malformed body never hides a claim of human authorship")
        #expect(claim?.warnings == [])
        let r = GuardrailReview.parse(["warnings": [
            ["rule": "weekly_volume", "reason": "Squat volume jumps 40%", "scheduled_date": "2026-12-10", "downgraded_from": "block"],
            ["rule": "x"], "nope",
        ]])
        #expect(r?.authoredBy == .claude)
        #expect(r?.warnings.map(\.reason) == ["Squat volume jumps 40%"])
        #expect(r?.warnings.first?.downgradedFrom == "block")
    }
}
