import Foundation
import StrengthCore
@testable import StrengthPresentation
import StrengthReads
import Testing

// native/fixtures/mac-plan-edits.json: what the desk really sends for each thing
// it can do, driven through `PlanDesk`, and what the plan holds afterwards.
// scripts/mac-plan-replay.test.mjs sends it to the real migrations and compares.
// UPDATE_NATIVE_FIXTURES=1 writes it again.

private let today = "2026-12-29"
private let program = uuid(0xd1), draftA = uuid(0xd2), draftB = uuid(0xd3)
private let dayA = uuid(0xc1), dayB = uuid(0xc2), lockedDay = uuid(0xc3), template = uuid(0xc4)

private func uuid(_ n: Int) -> String { String(format: "00000000-0000-4000-8000-%012x", n) }

private func row(_ n: Int, _ day: String, _ exercise: String, _ position: Int, sets: Int = 3, reps: Int = 5, kg: Double? = nil, entry: String? = nil,
                 typed: Double? = nil, type: String = "working", section: String? = nil, tracking: String = "reps", rpe: Double? = nil) -> PlanBoardRow {
    PlanBoardRow(id: uuid(n), plannedWorkoutId: day, exerciseId: exercise, exerciseName: exercise.replacingOccurrences(of: "_", with: " "), position: position,
                 sets: sets, repsMin: reps, repsMax: reps, restSeconds: 120, loadKg: kg, loadEntry: entry, setTypeName: type, section: section, tracking: tracking,
                 enteredLoad: typed, enteredUnit: typed == nil ? nil : "kg", targetRpe: rpe)
}

private func day(_ id: String, _ index: Int, _ label: String, _ date: String?, program: String = program, notes: String? = nil, planNote: String? = nil,
                 locked: Bool = false, rows: [PlanBoardRow]) -> PlanBoardDay {
    PlanBoardDay(id: id, programId: program, dayIndex: index, label: label, scheduledDate: date, notes: notes, planNote: planNote, rows: rows, isLocked: locked)
}

private struct World {
    let days = [
        day(dayA, 0, "Lower A", "2026-12-30", notes: "Squat first.", planNote: "Gym closes at eight.", rows: [
            row(1, dayA, "Barbell_Squat", 0, sets: 2, kg: 60, entry: "total", typed: 60, type: "warmup"),
            row(2, dayA, "Barbell_Squat", 1, kg: 100, entry: "total", typed: 100, rpe: 8),
            row(3, dayA, "Dumbbell_Row", 2, reps: 8, kg: 60, entry: "per_side", typed: 30),
            row(4, dayA, "Pullups", 3, reps: 6),
            row(5, dayA, "Plank", 4, reps: 1, section: "Finisher", tracking: "time"),
        ]),
        day(dayB, 1, "Upper A", "2027-01-01", rows: [row(6, dayB, "Dumbbell_Row", 0, kg: 40, entry: "per_side", typed: 20)]),
        day(lockedDay, 2, "Lower B", "2026-12-28", locked: true, rows: [row(7, lockedDay, "Barbell_Squat", 0, kg: 90, entry: "total", typed: 90)]),
    ]
    let templates = [day(template, 3, "Hotel gym", nil, rows: [row(8, template, "Pullups", 0, reps: 8, rpe: 7.5)])]
    let drafts = [(draftA, uuid(0xc5), 9), (draftB, uuid(0xc6), 10)].map { id, on, n in
        PlanDraftContent(summary: CoachDraft(id: id, name: "Block \(n)", createdAt: "", days: [], sameNameAs: nil, overlaps: [], revision: 0),
                         days: [day(on, 0, "Lower A", "2027-01-0\(n - 4)", program: id, rows: [row(n, on, "Barbell_Squat", 0, kg: 105, entry: "total", typed: 105)])])
    }
}

private actor Recorder: PlanBoardReads, PlanBoardWrites {
    let board: FixturePlanBoard
    private(set) var sent: [PlanRequest] = []
    init(_ world: World) { board = FixturePlanBoard(days: world.days, templates: world.templates, drafts: world.drafts) }
    func planBoard(from: String, to: String) async -> Cached<PlanBoardData>? { await board.planBoard(from: from, to: to) }
    func planDay(_ id: String) async throws -> PlanBoardDay? { try await board.planDay(id) }
    func planTemplates() async throws -> [PlanBoardDay] { try await board.planTemplates() }
    func planDrafts(today: String) async throws -> PlanDrafts { try await board.planDrafts(today: today) }
    func planExercises() async throws -> [PlanExercise] { [] }
    func send(_ request: PlanRequest) async throws {
        try await board.send(request)
        sent.append(request)
    }
}

@MainActor private final class Ids {
    private var n = 0x1000
    func next() -> String { n += 1; return uuid(n) }
}

private func object(_ request: PlanRequest, _ what: String) throws -> [String: Any] {
    var out: [String: Any] = ["what": what, "id": request.id]
    if let body = try request.envelopeBody(client: ["platform": "mac", "build": "fixture"]) {
        out["body"] = try JSONSerialization.jsonObject(with: body)
        return out
    }
    switch request.write {
    case .add(let rows): out["insert"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(rows))
    case .confirm(let draft, let revision): out["confirm"] = ["draft": draft, "revision": revision] as [String: Any]
    case .discard(let draft): out["discard"] = ["draft": draft]
    default: Issue.record("a write with no payload")
    }
    return out
}

private func seen(_ days: [PlanBoardDay]) throws -> Any { try JSONSerialization.jsonObject(with: JSONEncoder().encode(days)) }

@MainActor @Test func macPlanFixtureIsCurrent() async throws {
    let world = World(), recorder = Recorder(world), ids = Ids()
    let at = Date(timeIntervalSince1970: 1_798_538_400)
    let desk = PlanDesk(source: recorder, today: today, unit: .kg, now: { at }, newId: ids.next)
    var steps: [[String: Any]] = []
    func did(_ what: String, _ work: () async -> Void) async throws {
        let before = await recorder.sent.count
        await work()
        if case .saved = desk.saving {} else { Issue.record("\(what): \(desk.saving) \(desk.problems.values)") }
        for request in await recorder.sent.dropFirst(before) { steps.append(try object(request, what)) }
    }
    func cell(_ n: Int, _ field: PlanField, _ text: String) async throws {
        try await did("\(field.rawValue) \(text.isEmpty ? "blank" : text)") {
            desk.type(text, in: PlanCell(row: uuid(n), field: field))
            await desk.commit(PlanCell(row: uuid(n), field: field))
        }
    }
    func yes(_ what: String, _ ask: () async -> Void) async throws {
        await ask()
        let asked = try #require(desk.ask)
        try await did(what) { await desk.perform(asked) }
    }

    await desk.load()
    desk.selected = dayA
    try await cell(2, .sets, "4")
    try await cell(2, .reps, "3-5")
    try await cell(2, .load, "102.5")
    try await cell(2, .load, "225 lb")
    try await cell(2, .rpe, "8.5")
    try await cell(2, .rest, "3:00")
    try await cell(2, .notes, "Pause the first rep.")
    try await cell(3, .load, "32")
    try await cell(4, .load, "80%")
    try await did("undo the percentage") { await desk.undo() }
    try await cell(1, .load, "")
    try await did("undo the blank") { await desk.undo() }
    let item = try #require(desk.page).parts[0].items[0].id
    try await did("move down") { await desk.move(item, by: 1, in: dayA) }
    try await did("undo the move") { await desk.undo() }
    try await did("add") { await desk.add(PlanExercise(id: "Face_Pull", name: "Face Pull", equipment: "cable"), to: dayA) }
    let row = try #require(desk.day).rows[3]
    try await yes("remove") { desk.askToRemove(row) }
    try await did("trade") { await desk.moveSelected(by: 2) }
    try await did("undo the trade") { await desk.undo() }
    let monday = "2026-12-28"
    try await yes("copy a day") { await desk.drop(dayB, on: "2027-01-02") }
    // The locked day copies too: a copy only reads it.
    try await yes("copy a week") { desk.askToCopyWeek(monday) }
    try await did("plan a day") { desk.askToPlan(on: "2027-01-20")
        if let ask = desk.ask { await desk.perform(ask) } }
    await desk.loadTemplates()
    try await yes("use a saved workout") { await desk.drop(template, on: "2027-01-21") }
    let first = try #require(desk.drafts.first { $0.id == draftA })
    try await did("confirm") { await desk.confirm(first) }
    let second = try #require(desk.drafts.first { $0.id == draftB })
    try await yes("discard") { desk.askToDiscard(second) }

    let end = await recorder.planBoard(from: "2026-12-01", to: "2027-02-28")?.value.days ?? []
    let open = try #require(end.first { $0.id == dayA })
    func refused(_ n: Int, _ write: PlanWrite, _ what: String) throws -> [String: Any] { try object(PlanRequest(id: uuid(0x9000 + n), at: at, write: write), what) }
    let locked = world.days[2]
    let lockedEdit = try PlanEditor.commitRow(locked.rows, rowId: uuid(7), patch: ["sets": .int(5)], section: nil, supersetGroup: nil)
    let extra = PrescriptionInsert.copy(locked.rows[0], id: uuid(0x9100), plannedWorkoutId: lockedDay, position: 1)
    let refusals: [String: Any] = [
        "locked": [
            try refused(1, .edit(lockedEdit, day: lockedDay), "a cell"), try refused(2, .edit(PlanEditor.delete(rowId: uuid(7)), day: lockedDay), "a removal"),
            try refused(3, .add([extra]), "an added lift"), try refused(4, .swap(dayB, lockedDay), "a trade"),
        ],
        // The day as it was before a lift was added and one removed.
        "staleDay": [try refused(5, .edit(PlanEdit(orderedIds: world.days[0].rows.map(\.id), targetId: uuid(2), patch: ["sets": .int(6)]), day: dayA), "a cell")],
        "staleDraft": [try refused(6, .confirm(draft: draftB, revision: 0), "a yes")],
        "otherUser": [
            try refused(7, .edit(PlanEdit(orderedIds: open.rows.map(\.id), targetId: uuid(2), patch: ["sets": .int(6)]), day: dayA), "a cell"),
            try refused(8, .swap(dayA, dayB), "a trade"), try refused(9, .confirm(draft: draftB, revision: 0), "a yes"),
            try refused(10, .create(PlanNewDay(programId: program, label: "X", scheduledDate: "2027-01-22", prescriptions: [])), "a copy"),
        ],
    ]
    let fixture: [String: Any] = [
        "today": today,
        "seed": ["program": program, "days": try seen(world.days), "templates": try seen(world.templates),
                 "drafts": try world.drafts.map { ["id": $0.id, "days": try seen($0.days)] as [String: Any] }] as [String: Any],
        "steps": steps, "after": try seen(end), "refused": refusals,
    ]
    let bytes = try JSONSerialization.data(withJSONObject: fixture, options: [.prettyPrinted, .sortedKeys])
    var url = URL(fileURLWithPath: #filePath)
    while url.lastPathComponent != "native" { url.deleteLastPathComponent() }
    url.appendPathComponent("fixtures/mac-plan-edits.json")
    if ProcessInfo.processInfo.environment["UPDATE_NATIVE_FIXTURES"] == "1" { return try (bytes + Data("\n".utf8)).write(to: url) }
    let kept = try JSONSerialization.jsonObject(with: Data(contentsOf: url)) as? NSDictionary
    let made = try JSONSerialization.jsonObject(with: bytes) as? NSDictionary
    #expect(kept == made, "The desk sends something else now. Run with UPDATE_NATIVE_FIXTURES=1 and replay it.")
}
