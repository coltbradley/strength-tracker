// The plan editor's exact server calls (apply_mutation envelopes, plus the
// direct bulk insert that has no mutation yet), in the order a person makes them,
// written to native/fixtures/plan-edits.json and replayed against the real
// migration chain (locks, triggers, RLS) by scripts/native-payload-replay.test.mjs.
// Fails when the committed fixture no longer matches what PlanEditor produces;
// UPDATE_NATIVE_FIXTURES=1 rewrites it.

import CoreBridge
import Foundation
import Testing
@testable import StrengthSync

private let fixtureURL = URL(fileURLWithPath: #filePath)
    .deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
    .appendingPathComponent("fixtures/plan-edits.json")

private let owner = "00000000-0000-4000-8000-0000000000a1"
private let program = "00000000-0000-4000-8000-0000000000d1"
private let day = "00000000-0000-4000-8000-000000000401"
private let template = "00000000-0000-4000-8000-000000000402"
private let otherDay = "00000000-0000-4000-8000-000000000403"

/// What the server would now hold, so the next edit is computed from it.
private func resolved(_ rows: [PrescriptionInsert]) throws -> [ResolvedPrescription] {
    try rows.map { r in
        var o = try JSONSerialization.jsonObject(with: PlanEditService.json(r)) as! [String: Any]
        o["exercise_name"] = r.exerciseId
        return try JSONDecoder().decode(ResolvedPrescription.self, from: JSONSerialization.data(withJSONObject: o))
    }
}

private func applied(_ rows: [ResolvedPrescription], _ e: PlanEdit) -> [ResolvedPrescription] {
    var rows = rows
    if let d = e.deleteId { return rows.filter { $0.id != d }.enumerated().map { var r = $1; r.position = $0; return r } }
    if e.applySection { for i in rows.indices where e.sectionIds.contains(rows[i].id) { rows[i].section = e.section } }
    if let t = e.targetId, let i = rows.firstIndex(where: { $0.id == t }), case .int(let s)? = e.patch["sets"] { rows[i].sets = s }
    if let t = e.targetId, let i = rows.firstIndex(where: { $0.id == t }) {
        if case .int(let g)? = e.patch["superset_group"] { rows[i].supersetGroup = g } else if e.patch["superset_group"] == .null { rows[i].supersetGroup = nil }
    }
    let byId = Dictionary(uniqueKeysWithValues: rows.map { ($0.id, $0) })
    return e.orderedIds.enumerated().map { var r = byId[$1]!; r.position = $0; return r }
}

func planEditSteps() throws -> [[String: Any]] {
    var steps: [[String: Any]] = []
    func encoded(_ v: some Encodable) throws -> Any { try JSONSerialization.jsonObject(with: PlanEditService.json(v)) }
    func step(_ kind: String, _ body: Any) { steps.append(["kind": kind, "body": body]) }
    var m = 0
    /// One envelope for apply_mutation, as PlanEditService sends it.
    func mutation(_ name: String, _ args: [String: AnyEncodable], id: String? = nil) throws {
        m += 1
        let mid = id ?? String(format: "00000000-0000-4000-8000-%012d", 700 + m)
        step("mutation", try encoded(PlanEditService.envelope(name: name, mutationId: mid, issuedAt: "2026-12-06T12:00:00.000Z",
                                                              client: ["platform": "ios", "build": "fixture"], args: args)))
    }

    // 1. Plan a day in an existing program.
    try mutation("create_planned_workout", PlanEditService.createArgs(operationId: day, programId: program, label: "Push",
                                                                     scheduledDate: "2026-12-10", isTemplate: false, prescriptions: []), id: day)

    // 2. Add exercises: a squat ramp (60 kg warmup, 225 lb top), a bench/row
    //    superset in one insert, a curl, and a plank under Abs.
    var n = 0
    let ids = { () -> String in n += 1; return String(format: "00000000-0000-4000-8000-%012d", 500 + n) }
    let warm = try SetLoad.buildSetLoad(typedValue: 60, typedUnit: .kg, loadEntry: .total)
    let top = try SetLoad.buildSetLoad(typedValue: 225, typedUnit: .lb, loadEntry: .total)
    let db = try SetLoad.buildSetLoad(typedValue: 30, typedUnit: .kg, loadEntry: .perSide)
    var inserted: [PrescriptionInsert] = []
    for additions in [
        [("Barbell_Squat", [SetGroup(sets: 1, repsMin: 8, repsMax: 8, load: warm, setType: "warmup"),
                            SetGroup(sets: 3, repsMin: 5, repsMax: 5, load: top)])],
        [("Dumbbell_Row", [SetGroup(sets: 3, repsMin: 10, repsMax: 12, load: db, supersetGroup: 1)]),
         ("Pullups", [SetGroup(sets: 3, repsMin: 6, repsMax: 8, load: nil, supersetGroup: 1)])],
        [("Face_Pull", [SetGroup(sets: 2, repsMin: 15, repsMax: 20, load: nil)])],
        [("Plank", [SetGroup(sets: 2, repsMin: 30, repsMax: 45, load: nil, section: "Abs", tracking: "time")])],
    ] as [[(exerciseId: String, groups: [SetGroup])]] {
        let rows = try PlanEditor.additionRows(plannedWorkoutId: day, existing: try resolved(inserted), additions: additions, newId: ids)
        inserted += rows
        step("insert", try encoded(rows))
    }
    var rows = try resolved(inserted)

    // 3. Edit the top squat bracket and put it under Activations: the ramp goes with it.
    var patch = try PlanEditor.rowPatch(sets: 4, repsMin: 5, repsMax: 5, restSeconds: 180, load: top)
    patch.removeValue(forKey: "superset_group")
    let e1 = try PlanEditor.commitRow(rows, rowId: inserted[1].id, patch: patch, section: "Activations", supersetGroup: nil)
    try mutation("apply_plan_edit", e1.mutationArgs(plannedWorkoutId: day)); rows = applied(rows, e1)

    // 4. Move the face pull above the superset.
    guard let e2 = PlanEditor.move(rows, entryKey: inserted[4].id, by: -1) else { throw PlanEditError.failed("move") }
    try mutation("apply_plan_edit", e2.mutationArgs(plannedWorkoutId: day)); rows = applied(rows, e2)

    // 5. Rename Abs to Cooldown (it runs last now).
    guard let e3 = PlanEditor.renameSection(rows, blockKey: "sec:Abs", to: "Cooldown") else { throw PlanEditError.failed("rename") }
    try mutation("apply_plan_edit", e3.mutationArgs(plannedWorkoutId: day)); rows = applied(rows, e3)

    // 6. Remove the face pull.
    let e4 = PlanEditor.delete(rowId: inserted[4].id)
    try mutation("apply_plan_edit", e4.mutationArgs(plannedWorkoutId: day)); rows = applied(rows, e4)

    // 7. Save the day as a template: a dateless copy.
    var t = 0
    let copies = rows.enumerated().map { i, r in
        t += 1
        return PrescriptionInsert.copy(r, id: String(format: "00000000-0000-4000-8000-%012d", 600 + t), plannedWorkoutId: template, position: i)
    }
    try mutation("create_planned_workout", PlanEditService.createArgs(operationId: template, programId: program, label: "Push template",
                                                                     scheduledDate: nil, isTemplate: true, prescriptions: copies), id: template)

    // 8. Plan a second day and swap the two (a day a session points at
    //    refuses the swap, so this one is fresh).
    try mutation("create_planned_workout", PlanEditService.createArgs(operationId: otherDay, programId: program, label: "Pull",
                                                                     scheduledDate: "2026-12-12", isTemplate: false, prescriptions: []), id: otherDay)
    try mutation("swap_day_order", ["first_id": AnyEncodable(day), "second_id": AnyEncodable(otherDay)])

    steps.append(["kind": "expect", "body": rows.map { ["id": $0.id, "section": $0.section.map { $0 as Any } ?? NSNull(), "sets": $0.sets] }])
    return steps
}

@Test func planEditFixtureIsCurrent() throws {
    let produced = try JSONSerialization.data(withJSONObject: ["format": 1, "steps": try planEditSteps()],
                                              options: [.prettyPrinted, .sortedKeys])
    if ProcessInfo.processInfo.environment["UPDATE_NATIVE_FIXTURES"] == "1" {
        try produced.write(to: fixtureURL)
    }
    let committed = try Data(contentsOf: fixtureURL)
    let a = try JSONSerialization.jsonObject(with: produced) as! NSDictionary
    let b = try JSONSerialization.jsonObject(with: committed) as! NSDictionary
    #expect(a == b, "native/fixtures/plan-edits.json is stale: UPDATE_NATIVE_FIXTURES=1 swift test")
}
