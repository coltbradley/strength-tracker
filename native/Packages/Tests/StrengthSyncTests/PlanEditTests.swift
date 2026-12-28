import Foundation
#if canImport(FoundationNetworking)
import FoundationNetworking
#endif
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

private func service(_ rec: Recorder, log: MutationLog? = nil) -> PlanEditService {
    PlanEditService(config: SupabaseConfig(url: URL(string: "https://example.supabase.co")!, anonKey: "anon"),
                    token: { "tok" }, load: { req in
                        rec.requests.append(req)
                        return (rec.reply.0, HTTPURLResponse(url: req.url!, statusCode: rec.reply.1, httpVersion: nil, headerFields: nil)!)
                    }, log: log)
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
        #expect(a.keys.count == 20 && Set(a.keys) == Set(b.keys), "every row has every key")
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

    @Test func theRowEditorSendsOnlyWhatChanged() throws {
        var r = rx("a", "squat", pos: 0)
        r.setType = .backoff
        func changes(sets: Int = 3, rest: Int? = nil, warmup: Bool = false) throws -> [String: PlanValue] {
            try PlanEditor.rowChanges(r, sets: sets, repsMin: 5, repsMax: 5, restSeconds: rest, load: nil, warmup: warmup)
        }
        #expect(try changes().isEmpty, "an untouched row writes nothing")
        #expect(try changes(sets: 4) == ["sets": .int(4)], "no rest is made up, and a back-off set stays one")
        #expect(try changes(rest: 90) == ["rest_seconds": .int(90)])
        #expect(try changes(warmup: true) == ["set_type": .string("warmup")])
        r.restSeconds = 90
        #expect(try changes() == ["rest_seconds": .null], "a rest taken away is cleared")
        r.setType = .warmup
        #expect(try changes(rest: 90) == ["set_type": .string("working")])
    }

    @Test func locksAreRefusalsInThePWAsWords() {
        #expect(PlanEditError.from(code: "23001", message: "x") == .refused(
            "You've already logged sets for this workout, so its exercise plan is locked. Keep the training history intact and edit a future day instead."))
        if case .refused = PlanEditError.from(code: "55000", message: "planned workout is referenced by a session") {} else {
            Issue.record("a session lock is a refusal")
        }
        #expect(PlanEditError.from(code: "55000", message: "other") == .failed("other"))
    }

    @Test func serviceSendsMutationsAndFallsBackOnlyOnTheKillSwitch() async throws {
        let rec = Recorder()
        let s = service(rec)
        func envelope() throws -> [String: Any] {
            let body = try JSONSerialization.jsonObject(with: rec.requests.last!.httpBody!) as! [String: Any]
            return body["p_envelope"] as! [String: Any]
        }

        rec.reply = (Data(#"{"status":"accepted","mutation_id":"m1","data":{"applied":true},"replayed":false}"#.utf8), 200)
        try await s.apply(PlanEdit(orderedIds: ["b", "a"]), to: "day", mutationId: "m1")
        #expect(rec.requests.last?.url?.path == "/rest/v1/rpc/apply_mutation")
        let e = try envelope()
        #expect(e["name"] as? String == "apply_plan_edit" && e["version"] as? Int == 1 && e["mutation_id"] as? String == "m1")
        #expect((e["client"] as? [String: String])?["platform"] == "ios")
        let args = e["args"] as! [String: Any]
        #expect(Set(args.keys) == ["planned_workout_id", "ordered_ids"], "unset args are absent, never null")

        // A lock comes back ledgered as rejected with its SQLSTATE.
        rec.reply = (Data(#"{"status":"rejected","code":"23001","message":"locked","mutation_id":"m2","replayed":false}"#.utf8), 200)
        await #expect(throws: PlanEditError.refused(
            "You've already logged sets for this workout, so its exercise plan is locked. Keep the training history intact and edit a future day instead.")) {
            try await s.apply(PlanEditor.delete(rowId: "a"), to: "day", mutationId: "m2")
        }
        #expect(rec.requests.count == 2, "a refusal is final: no direct retry")

        // retry is never a no, and never falls back.
        rec.reply = (Data(#"{"status":"retry","code":"40001","mutation_id":"m3","replayed":false}"#.utf8), 200)
        await #expect(throws: PlanEditError.self) { try await s.apply(PlanEdit(orderedIds: []), to: "day", mutationId: "m3") }
        #expect(rec.requests.count == 3)

        // unsupported is HELD, never sent to the locking RPC directly
        // (docs/rules/offline.md, "native holds"): it waits in the log under
        // its own mutation id, with the args it was first sent with.
        let rec2 = Recorder()
        rec2.reply = (Data(#"{"status":"unsupported","code":"version_too_old","min_version":2,"max_version":2,"mutation_id":"m4","replayed":false}"#.utf8), 200)
        let log = try MutationLog.inMemory(ownerId: "u")
        let s2 = service(rec2, log: log)
        await #expect(throws: PlanEditError.held(heldCopy(code: "version_too_old"))) {
            try await s2.apply(PlanEdit(orderedIds: ["a"]), to: "day", mutationId: "m4")
        }
        #expect(rec2.requests.map { $0.url!.path } == ["/rest/v1/rpc/apply_mutation"], "no direct write")
        let held = try #require(try log.mutation("m4"))
        #expect(held.state == .held && held.name == .applyPlanEdit && held.envelopeId == "m4")
        #expect(held.lastErrorCode == "version_too_old" && held.minVersion == 2 && held.maxVersion == 2)
        let firstArgs = (try JSONSerialization.jsonObject(with: rec2.requests[0].httpBody!) as! [String: Any])["p_envelope"]
            .flatMap { ($0 as? [String: Any])?["args"] } as! [String: Any]
        let again = try #require(MutationEnvelopes.envelope(for: held, replacementSetId: nil, client: [:]))
        #expect(NSDictionary(dictionary: again["args"] as! [String: Any]) == NSDictionary(dictionary: firstArgs))
        #expect(again["name"] as? String == "apply_plan_edit" && again["mutation_id"] as? String == "m4")

        // Asked again by hand with the same id: the same row, held again.
        await #expect(throws: PlanEditError.self) {
            try await s2.apply(PlanEdit(orderedIds: ["a"]), to: "day", mutationId: "m4")
        }
        #expect(try log.all().count == 1)

        // No apply_mutation at all: held too.
        rec2.reply = (Data(#"{"code":"PGRST202","message":"no function"}"#.utf8), 404)
        await #expect(throws: PlanEditError.held(heldCopy(code: "no_contract"))) { try await s2.swapOrder("d1", "d2") }
        #expect(rec2.requests.allSatisfy { $0.url!.path == "/rest/v1/rpc/apply_mutation" })
        #expect(try log.counts().held == 2)

        // create: the operation id is the mutation id; the owner is never sent.
        rec.reply = (Data(#"{"status":"accepted","mutation_id":"op1","data":{"planned_workout_id":"op1","program_id":"p","day_index":3,"replayed":false},"replayed":false}"#.utf8), 200)
        let made = try await s.createDay(ownerId: "u", operationId: "op1", programId: nil, label: "Push", scheduledDate: "2026-12-10",
                                         isTemplate: false, prescriptions: [])
        #expect(made == CreatedDay(plannedWorkoutId: "op1", programId: "p", dayIndex: 3, replayed: false))
        let c = try envelope()
        #expect(c["name"] as? String == "create_planned_workout" && c["mutation_id"] as? String == "op1")
        let cargs = c["args"] as! [String: Any]
        #expect(cargs["create_confirmed_program"] as? Bool == true && cargs["program_id"] == nil && cargs["p_user_id"] == nil)

        rec.reply = (Data(#"{"status":"accepted","replayed":false}"#.utf8), 200)
        try await s.swapOrder("d1", "d2")
        #expect(try envelope()["name"] as? String == "swap_day_order")

        rec.reply = (Data(#"[{"id":"s1"}]"#.utf8), 200)
        #expect(await s.isDayLocked("day") == true)
        rec.reply = (Data("[]".utf8), 200)
        #expect(await s.isDayLocked("day") == false)
        rec.reply = (Data(#"{"message":"boom"}"#.utf8), 500)
        #expect(await s.isDayLocked("day") == nil, "unknown is not unlocked")
    }
}
