import Foundation
import Testing
import StrengthStore
@testable import StrengthSync

// Training maxes (ST-154): TrainingMaxSheet.tsx and data.ts are the reference.

private let config = SupabaseConfig(url: URL(string: "https://example.supabase.co")!, anonKey: "anon")

private func service(_ s: Script) -> TrainingMaxService {
    TrainingMaxService(config: config, cache: nil, token: { "t" }, load: { try await s.load($0) }, wait: { _ in })
}

private func tm(_ id: String, _ ex: String, _ kg: Double, _ date: String) -> TrainingMaxRow {
    TrainingMaxRow(id: id, exerciseId: ex, valueKg: kg, effectiveDate: date)
}

@Suite struct TrainingMaxRuleTests {
    @Test func theMaxInForceIsTheLatestDateNotAfterToday() {
        let rows = [tm("a", "squat", 140, "2026-11-01"), tm("b", "squat", 145, "2026-12-01"),
                    tm("c", "squat", 150, "2026-12-15")]
        #expect(TrainingMaxes.current(rows, today: "2026-12-08")?.id == "b")
        // Scheduled ahead is not current until its day.
        #expect(TrainingMaxes.current(rows, today: "2026-12-15")?.id == "c")
        #expect(TrainingMaxes.current(rows, today: "2026-10-31") == nil)
    }

    @Test func groupedNewestFirst() {
        let g = TrainingMaxes.grouped([tm("a", "squat", 140, "2026-11-01"), tm("b", "bench", 100, "2026-11-02"),
                                       tm("c", "squat", 145, "2026-12-01")])
        #expect(g["squat"]?.map(\.id) == ["c", "a"])
        #expect(g["bench"]?.map(\.id) == ["b"])
    }

    @Test func neededByThePlanDropsLiftsWithAMaxInForceToday() {
        let needed = [UnresolvedTm(exerciseId: "squat", exerciseName: "Squat"),
                      UnresolvedTm(exerciseId: "bench", exerciseName: "Bench")]
        // Bench has one only from next week: still needed today.
        let rows = [tm("a", "squat", 140, "2026-12-01"), tm("b", "bench", 100, "2026-12-15")]
        #expect(TrainingMaxes.stillNeeded(needed, rows: rows, today: "2026-12-08").map(\.exerciseId) == ["bench"])
    }

    @Test func aLbMaxIsStoredToTwoDecimals() {
        #expect(TrainingMaxes.storedKg(typed: 315, unit: .lb) == 142.88)
        #expect(TrainingMaxes.storedKg(typed: 142.5, unit: .kg) == 142.5)
    }
}

@Suite struct TrainingMaxServiceTests {
    @Test func setIsThePWAsUpsertOnTheDatedKey() async throws {
        let s = Script([(201, "")])
        try await service(s).set(exerciseId: "squat", valueKg: 142.88, effectiveDate: "2026-12-08")
        let req = try #require(s.requests.last)
        #expect(req.httpMethod == "POST")
        #expect(req.url?.path == "/rest/v1/training_maxes")
        #expect(req.url?.query == "on_conflict=user_id,exercise_id,effective_date")
        #expect(req.value(forHTTPHeaderField: "Prefer") == "resolution=merge-duplicates,return=minimal")
        let body = try JSONSerialization.jsonObject(with: req.httpBody!) as! [String: Any]
        #expect(Set(body.keys) == ["exercise_id", "value_kg", "effective_date"])
        #expect(body["value_kg"] as? Double == 142.88)
    }

    @Test func aMaxLoggedSetsUsedIsExplainedNotShownAsAnError() async throws {
        let refusal = #"{"code":"23514","message":"this training max was in force for logged sets, so changing or removing it would rewrite their history","hint":"Add a new training max dated from today instead."}"#
        let s = Script([(400, refusal)])
        await #expect(throws: TrainingMaxError.inForceForLoggedSets) {
            try await service(s).set(exerciseId: "squat", valueKg: 150, effectiveDate: "2026-12-01")
        }
        let d = Script([(400, refusal)])
        await #expect(throws: TrainingMaxError.inForceForLoggedSets) { try await service(d).delete(id: "a") }
        #expect(TrainingMaxError.inForceForLoggedSets.message.contains("Add a new one dated from today"))
    }

    @Test func otherRefusalsAndOfflineAreFailuresWithWords() async throws {
        let s = Script([(400, #"{"code":"23514","message":"new row violates check constraint \"training_maxes_value_kg_check\""}"#)])
        await #expect(throws: TrainingMaxError.failed("The server refused this: new row violates check constraint \"training_maxes_value_kg_check\"")) {
            try await service(s).set(exerciseId: "squat", valueKg: 150, effectiveDate: "2026-12-01")
        }
        let off = Script([(-1, "")])
        await #expect(throws: TrainingMaxError.self) {
            try await service(off).set(exerciseId: "squat", valueKg: 150, effectiveDate: "2026-12-01")
        }
    }

    @Test func outOfRangeNeverLeavesThePhone() async throws {
        let s = Script([])
        await #expect(throws: TrainingMaxError.outOfRange) {
            try await service(s).set(exerciseId: "squat", valueKg: 601, effectiveDate: "2026-12-01")
        }
        #expect(s.requests.isEmpty)
    }

    @Test func deleteAsksForTheRowBack() async throws {
        let s = Script([(200, #"[{"id":"a"}]"#)])
        try await service(s).delete(id: "a")
        #expect(s.requests.last?.httpMethod == "DELETE")
        #expect(s.requests.last?.url?.query == "id=eq.a&select=id")
        let gone = Script([(200, "[]")])
        await #expect(throws: TrainingMaxError.self) { try await service(gone).delete(id: "a") }
    }

    @Test func rowsDecodeNumericStringsAndUnresolvedDedupes() async throws {
        let s = Script([(200, #"[{"id":"a","exercise_id":"squat","value_kg":"142.50","effective_date":"2026-12-01"}]"#),
                        (200, #"[{"exercise_id":"squat","exercise_name":"Squat"},{"exercise_id":"squat","exercise_name":"Squat"}]"#)])
        let svc = service(s)
        #expect(await svc.rows()?.value == [tm("a", "squat", 142.5, "2026-12-01")])
        #expect(await svc.unresolved() == [UnresolvedTm(exerciseId: "squat", exerciseName: "Squat")])
        #expect(s.requests.last?.url?.query?.contains("load_pct_tm=not.is.null") == true)
    }
}
