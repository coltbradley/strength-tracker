import Foundation
import Testing
import CoreBridge
import StrengthStore
@testable import StrengthSync

private func rx(_ id: String, _ ex: String, pos: Int, section: String? = nil, ss: Int? = nil) -> ResolvedPrescription {
    var o: [String: Any] = ["id": id, "planned_workout_id": "day", "exercise_id": ex, "exercise_name": ex,
                            "position": pos, "sets": 3, "reps_min": 5, "reps_max": 5]
    o["section"] = section ?? NSNull()
    o["superset_group"] = ss ?? NSNull()
    return try! JSONDecoder().decode(ResolvedPrescription.self, from: JSONSerialization.data(withJSONObject: o))
}

/// squat ramp (a,b), bench/row superset A (c,d), curl (e)
private let day = [rx("a", "squat", pos: 0), rx("b", "squat", pos: 1), rx("c", "bench", pos: 2, ss: 1),
                   rx("d", "row", pos: 3, ss: 1), rx("e", "curl", pos: 4)]

private func json(_ v: some Encodable) throws -> [String: Any] {
    try JSONSerialization.jsonObject(with: PlanEditService.json(v)) as! [String: Any]
}

private final class Recorder: @unchecked Sendable {
    var requests: [URLRequest] = []
    var reply: (Data, Int) = (Data("[]".utf8), 200)
}

private func service(_ rec: Recorder) -> PlanEditService {
    PlanEditService(config: SupabaseConfig(url: URL(string: "https://example.supabase.co")!, anonKey: "anon"),
                    token: { "tok" }, load: { req in
                        rec.requests.append(req)
                        return (rec.reply.0, HTTPURLResponse(url: req.url!, statusCode: rec.reply.1, httpVersion: nil, headerFields: nil)!)
                    })
}

@Suite struct PlanEditTests {
    @Test func sectioningOneBracketCarriesTheWholeRamp() throws {
        let edit = try PlanEditor.commitRow(day, rowId: "b", patch: ["sets": .int(4)], section: "Activations", supersetGroup: nil)
        #expect(edit.targetId == "b")
        #expect(edit.applySection)
        #expect(Set(edit.sectionIds) == ["a", "b"], "the ramp travels whole")
        #expect(edit.section == "Activations")
        #expect(edit.orderedIds == ["a", "b", "c", "d", "e"], "activations rank first, which they already are")
        #expect(edit.patch["superset_group"] == .null)
        #expect(edit.patch["sets"] == .int(4))
    }

    @Test func sectioningACooldownMovesItToTheEnd() throws {
        let edit = try PlanEditor.commitRow(day, rowId: "a", patch: [:], section: "Cooldown", supersetGroup: nil)
        #expect(edit.orderedIds == ["c", "d", "e", "a", "b"])
    }

    @Test func aRowPatchWithoutASectionChangeSendsNoSectionIds() throws {
        let edit = try PlanEditor.commitRow(day, rowId: "e", patch: ["reps_min": .int(8)], section: nil, supersetGroup: nil)
        #expect(!edit.applySection)
        #expect(edit.sectionIds.isEmpty)
    }

    @Test func tearingASupersetIsRefusedBeforeSending() {
        #expect(throws: PlanEditError.refused("Superset A needs two distinct exercises.")) {
            try PlanEditor.commitRow(day, rowId: "d", patch: [:], section: nil, supersetGroup: nil)
        }
    }

    @Test func movesAWholeEntryNeverARow() throws {
        let up = try #require(PlanEditor.move(day, entryKey: "e", by: -1))
        #expect(up.orderedIds == ["a", "b", "e", "c", "d"], "curl jumps the whole superset")
        let down = try #require(PlanEditor.move(day, entryKey: "a", by: 1))
        #expect(down.orderedIds == ["c", "d", "a", "b", "e"], "the ramp moves as one")
        #expect(PlanEditor.move(day, entryKey: "a", by: -1) == nil)
    }

    @Test func renamesAndDissolvesASectionFromItsHeading() throws {
        let rows = [rx("a", "plank", pos: 0, section: "Abs"), rx("b", "squat", pos: 1), rx("c", "crunch", pos: 2, section: "Abs")]
        let r = try #require(PlanEditor.renameSection(rows, blockKey: "sec:Abs", to: "Cooldown"))
        #expect(Set(r.sectionIds) == ["a", "c"])
        #expect(r.orderedIds == ["b", "a", "c"])
        let d = try #require(PlanEditor.renameSection(rows, blockKey: "sec:Abs", to: nil))
        #expect(d.section == nil && d.applySection)
        #expect(PlanEditor.renameSection(rows, blockKey: "sec:Abs", to: " Abs ") == nil, "same name writes nothing")
    }

    @Test func aDeleteIsOnlyADelete() throws {
        let body = try json(PlanEditor.delete(rowId: "c").body(plannedWorkoutId: "day"))
        #expect(body["p_delete_id"] as? String == "c")
        #expect(body["p_target_id"] is NSNull)
        #expect((body["p_patch"] as? [String: Any])?.isEmpty == true)
        #expect(body["p_apply_section"] as? Bool == false)
        #expect(Set(body.keys) == ["p_planned_workout_id", "p_target_id", "p_patch", "p_section_ids", "p_section",
                                   "p_apply_section", "p_ordered_ids", "p_delete_id"])
    }

    @Test func additionsCarryEveryColumnAndAppend() throws {
        var n = 0
        let load = try SetLoad.buildSetLoad(typedValue: 225, typedUnit: .lb, loadEntry: .total)
        let rows = try PlanEditor.additionRows(plannedWorkoutId: "day", existing: day,
                                               additions: [("press", [SetGroup(sets: 1, repsMin: 5, repsMax: 5, load: load, setType: "warmup"),
                                                                      SetGroup(sets: 3, repsMin: 5, repsMax: 5, load: nil)])],
                                               newId: { n += 1; return "n\(n)" })
        #expect(rows.map(\.position) == [5, 6])
        #expect(rows.map(\.id) == ["n1", "n2"])
        let a = try json(rows[0]), b = try json(rows[1])
        #expect(a.keys.count == 19 && Set(a.keys) == Set(b.keys), "every row has every key")
        #expect(b["load_kg"] is NSNull && b["role"] is NSNull)
        #expect(a["entered_unit"] as? String == "lb")
        #expect(a["load_kg"] as? Double == load.loadKg)
    }

    @Test func aLoneSupersetMemberIsRefused() {
        #expect(throws: PlanEditError.self) {
            try PlanEditor.additionRows(plannedWorkoutId: "day", existing: day,
                                        additions: [("press", [SetGroup(sets: 3, repsMin: 5, repsMax: 5, load: nil, supersetGroup: 2)])])
        }
        #expect((try? PlanEditor.additionRows(plannedWorkoutId: "day", existing: day, additions: [
            ("press", [SetGroup(sets: 3, repsMin: 5, repsMax: 5, load: nil, supersetGroup: 2)]),
            ("dip", [SetGroup(sets: 3, repsMin: 5, repsMax: 5, load: nil, supersetGroup: 2)]),
        ]))?.count == 2, "a pair in one insert is fine")
    }

    @Test func rowPatchRestatesTheWholeLoadOrNone() throws {
        let p = try PlanEditor.rowPatch(sets: 3, repsMin: 5, repsMax: 8, restSeconds: 90,
                                        load: try SetLoad.buildSetLoad(typedValue: 30, typedUnit: .kg, loadEntry: .perSide))
        #expect(p["load_kg"] == .number(60) && p["load_entry"] == .string("per_side") && p["entered_load"] == .number(30))
        #expect(p["load_pct_tm"] == .null)
        let q = try PlanEditor.rowPatch(sets: 3, repsMin: 5, repsMax: 8, restSeconds: nil, load: nil)
        #expect(q["load_kg"] == nil, "an untouched load is not in the patch")
        #expect(throws: PlanEditError.self) { try PlanEditor.rowPatch(sets: 0, repsMin: 5, repsMax: 5, restSeconds: nil, load: nil) }
        #expect(throws: PlanEditError.self) { try PlanEditor.rowPatch(sets: 3, repsMin: 8, repsMax: 5, restSeconds: nil, load: nil) }
    }

    @Test func locksAreRefusalsInThePWAsWords() {
        #expect(PlanEditError.from(code: "23001", message: "x") == .refused(
            "You've already logged sets for this workout, so its exercise plan is locked. Keep the training history intact and edit a future day instead."))
        if case .refused = PlanEditError.from(code: "55000", message: "planned workout is referenced by a session") {} else {
            Issue.record("a session lock is a refusal")
        }
        #expect(PlanEditError.from(code: "55000", message: "other") == .failed("other"))
    }

    @Test func serviceCallsTheAtomicFunctions() async throws {
        let rec = Recorder()
        let s = service(rec)
        try await s.apply(PlanEdit(orderedIds: ["b", "a"]), to: "day")
        #expect(rec.requests.last?.url?.path == "/rest/v1/rpc/apply_plan_edit_with_delete")
        #expect(rec.requests.last?.httpMethod == "POST")

        try await s.swapOrder("d1", "d2")
        #expect(rec.requests.last?.url?.path == "/rest/v1/rpc/swap_planned_workout_order")

        rec.reply = (Data(#"{"planned_workout_id":"op1","program_id":"p","day_index":3,"replayed":false}"#.utf8), 200)
        let made = try await s.createDay(ownerId: "u", operationId: "op1", programId: nil, label: "Push", scheduledDate: "2026-12-10",
                                         isTemplate: false, prescriptions: [])
        #expect(made == CreatedDay(plannedWorkoutId: "op1", programId: "p", dayIndex: 3, replayed: false))
        let body = try JSONSerialization.jsonObject(with: rec.requests.last!.httpBody!) as! [String: Any]
        #expect(body["p_create_confirmed_program"] as? Bool == true, "no program: the user's own, confirmed")
        #expect((body["p_workout"] as? [String: Any])?["is_template"] as? Bool == false)

        rec.reply = (Data(#"{"code":"23001","message":"locked"}"#.utf8), 409)
        await #expect(throws: PlanEditError.self) { try await s.apply(PlanEditor.delete(rowId: "a"), to: "day") }

        rec.reply = (Data(#"[{"id":"s1"}]"#.utf8), 200)
        #expect(await s.isDayLocked("day") == true)
        rec.reply = (Data("[]".utf8), 200)
        #expect(await s.isDayLocked("day") == false)
        rec.reply = (Data(#"{"message":"boom"}"#.utf8), 500)
        #expect(await s.isDayLocked("day") == nil, "unknown is not unlocked")
    }
}
