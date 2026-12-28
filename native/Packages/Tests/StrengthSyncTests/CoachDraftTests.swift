import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
import CoreBridge
import Testing
@testable import StrengthSync

private func day(_ id: String, date: String?, ex: [String], label: String? = nil) -> DraftDay {
    DraftDay(id: id, dayIndex: 0, label: label, scheduledDate: date, exerciseCount: ex.count,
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

// #111: the confirm is one UPDATE that carries the revision the card loaded.
@Suite struct CoachDraftDecisionTests {
    private func service(_ s: Script) -> CoachDraftService {
        CoachDraftService(config: SupabaseConfig(url: URL(string: "https://example.supabase.co")!, anonKey: "anon"),
                          token: { "t" }, load: { try await s.load($0) })
    }

    private func query(_ r: URLRequest) -> [String: String] {
        let items = URLComponents(url: r.url!, resolvingAgainstBaseURL: false)?.queryItems ?? []
        return Dictionary(uniqueKeysWithValues: items.map { ($0.name, $0.value ?? "") })
    }

    private let draft = CoachDraft(id: "p1", name: "Block 3", createdAt: "2026-12-09T00:00:00Z", days: [], sameNameAs: nil,
                                   overlaps: [], revision: 7)

    @Test func confirmIsOneUpdateAtTheReviewedRevision() async throws {
        let s = Script([(200, #"[{"id":"p1"}]"#)])
        try await service(s).confirm(draft)
        #expect(s.requests.count == 1, "no read first: a check before the write is the race")
        let r = s.requests[0]
        #expect(r.httpMethod == "PATCH")
        #expect(r.value(forHTTPHeaderField: "Prefer") == "return=representation")
        #expect(query(r) == ["id": "eq.p1", "confirmed_at": "is.null", "discarded_at": "is.null", "revision": "eq.7",
                             "select": "id"])
        let body = try JSONSerialization.jsonObject(with: r.httpBody ?? Data()) as? [String: Any]
        #expect(body.map { Array($0.keys) } == ["confirmed_at"])
    }

    @Test func aRefusedConfirmSaysWhyAndNeverSendsTwice() async throws {
        let changed = Script([(200, "[]"), (200, #"[{"confirmed_at":null,"discarded_at":null}]"#)])
        await #expect(throws: CoachDraftError.notAsReviewed("The coach changed this draft since you opened it")) {
            try await service(changed).confirm(draft)
        }
        #expect(changed.requests.map { $0.httpMethod ?? "GET" } == ["PATCH", "GET"])

        for gone in [#"[{"confirmed_at":"2026-12-09T01:00:00Z","discarded_at":null}]"#,
                     #"[{"confirmed_at":null,"discarded_at":"2026-12-09T01:00:00Z"}]"#, "[]"] {
            let s = Script([(200, "[]"), (200, gone)])
            await #expect(throws: CoachDraftError.notAsReviewed(CoachDraftService.notWaiting)) { try await service(s).confirm(draft) }
        }
    }

    @Test func discardIsASoftDeleteAtAnyRevision() async throws {
        let s = Script([(200, #"[{"id":"p1"}]"#)])
        try await service(s).discard(draft)
        #expect(s.requests.map(\.httpMethod) == ["PATCH"])
        #expect(query(s.requests[0])["revision"] == nil)
        await #expect(throws: CoachDraftError.notAsReviewed(CoachDraftService.notWaiting)) {
            try await service(Script([(200, "[]")])).discard(draft)
        }
    }

    @Test func theCardCarriesTheServersRevisionReadBeforeTheDays() async throws {
        let s = Script([
            (200, #"[{"id":"p1","name":"Block 3","created_at":"2026-12-09T00:00:00Z","confirmed_at":null,"guardrail_review":null,"revision":7}]"#),
            (200, #"[{"id":"d1","program_id":"p1","day_index":0,"label":"A","scheduled_date":"2026-12-20","exercise_count":1}]"#),
            (200, #"[{"id":"r1","planned_workout_id":"d1","exercise_id":"squat","exercise_name":"Squat","position":0}]"#),
        ])
        let drafts = try await service(s).drafts(ownerId: "o", today: "2026-12-10")
        #expect(drafts.map(\.revision) == [7])
        #expect(drafts.first?.days.first?.exercises.map(\.name) == ["Squat"])
        #expect(s.requests.map { $0.url!.lastPathComponent } == ["programs", "v_plan_workouts", "v_resolved_prescriptions"])
        #expect(query(s.requests[0])["select"]?.contains("revision") == true)
    }

    @Test func aLongDraftIsReadPageByPageAndAFailedPageIsNotAShortDraft() async throws {
        let program = #"[{"id":"p1","name":"B","created_at":"x","confirmed_at":null,"guardrail_review":null,"revision":1}]"#
        func days(_ r: Range<Int>) -> String {
            "[" + r.map { #"{"id":"d\#($0)","program_id":"p1","day_index":\#($0)}"# }.joined(separator: ",") + "]"
        }
        let n = CoachDraftService.page
        let s = Script([(200, program), (200, days(0..<n)), (200, days(n..<(n + 1)))] + Array(repeating: (200, "[]"), count: 6))
        #expect(try await service(s).drafts(ownerId: "o", today: "2026-12-10").first?.days.count == n + 1)
        #expect(s.requests[1...2].map { query($0)["offset"] } == ["0", "\(n)"])

        let broken = Script([(200, program), (200, days(0..<n)), (500, "{}")])
        await #expect(throws: CoachDraftError.self) { try await service(broken).drafts(ownerId: "o", today: "2026-12-10") }
    }
}
