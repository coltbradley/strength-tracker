// A made-up lifting plan for the demo, previews and tests, in memory only. It
// refuses what the server refuses: a locked day, an order that does not name
// every row, a draft that changed since it was read. No real person's data.

import Foundation
import StrengthCore

extension FixtureReads: PlanBoardReads, PlanBoardWrites {
    public func planBoard(from: String, to: String) async -> Cached<PlanBoardData>? {
        let answer = await FixturePlanBoard.shared.planBoard(from: from, to: to)
        return answer.map { wrap($0.value) }
    }

    public func planDay(_ id: String) async throws -> PlanBoardDay? { try await online().planDay(id) }
    public func planTemplates() async throws -> [PlanBoardDay] { try await online().planTemplates() }
    public func planDrafts(today: String) async throws -> PlanDrafts { try await online().planDrafts(today: today) }
    public func planExercises() async throws -> [PlanExercise] { try await online().planExercises() }
    public func send(_ request: PlanRequest) async throws { try await online().send(request) }

    private func online() throws -> FixturePlanBoard {
        if stale == .offline { throw PlanWriteError.noAnswer }
        return .shared
    }
}

public actor FixturePlanBoard: PlanBoardReads, PlanBoardWrites {
    public static let shared = FixturePlanBoard()

    private var days: [PlanBoardDay]
    private var templates: [PlanBoardDay]
    private var drafts: [PlanDraftContent]
    private var runs: [PlannedRun]
    private var phases: [PlanPhase]
    /// Requests already done, as the server's ledger keeps them.
    private var done: Set<String> = []
    private var fault: (error: PlanWriteError, lands: Bool)?

    public init(today: String? = nil) {
        let sample = FixturePlanSample(today: today ?? FixtureRunningPlan.deviceDay())
        days = sample.days
        templates = sample.templates
        drafts = [sample.draft]
        runs = sample.runs
        phases = sample.phases
    }

    /// A board of one's own making, for tests.
    public init(days: [PlanBoardDay], templates: [PlanBoardDay] = [], drafts: [PlanDraftContent] = []) {
        self.days = days
        self.templates = templates
        self.drafts = drafts
        runs = []
        phases = []
    }

    // MARK: Reads

    public func planBoard(from: String, to: String) async -> Cached<PlanBoardData>? {
        let shown = days.filter { d in d.scheduledDate.map { $0 >= from && $0 <= to } ?? false }
            .sorted { ($0.scheduledDate ?? "", $0.dayIndex, $0.id) < ($1.scheduledDate ?? "", $1.dayIndex, $1.id) }
        return Cached(value: PlanBoardData(days: shown, runs: runs.filter { $0.content.plannedOn >= from && $0.content.plannedOn <= to }, phases: phases),
                      fetchedAt: Date(), stale: nil)
    }

    public func planDay(_ id: String) async throws -> PlanBoardDay? { days.first { $0.id == id } }
    public func planTemplates() async throws -> [PlanBoardDay] { templates }
    public func planExercises() async throws -> [PlanExercise] { FixturePlanSample.exercises }

    public func planDrafts(today: String) async throws -> PlanDrafts {
        let dates = Set(drafts.flatMap(\.days).compactMap(\.scheduledDate))
        let live = days.filter { d in d.scheduledDate.map { $0 >= today || dates.contains($0) } ?? true }
        return PlanDrafts(drafts: drafts.map { d in
            var d = d
            d.summary.overlaps = CoachDrafts.overlaps(d.days.map(\.draftDay), live: live.map { ($0.draftDay, "Winter strength") }, today: today)
            return d
        }, live: live)
    }

    // MARK: For tests

    /// The next write fails so; `lands` when it was done and only its answer was lost.
    public func failNext(_ error: PlanWriteError, lands: Bool = false) { fault = (error, lands) }
    /// Another device, or the coach.
    public func change(_ id: String, _ edit: @Sendable (inout PlanBoardDay) -> Void) {
        if let i = days.firstIndex(where: { $0.id == id }) { edit(&days[i]) }
    }
    public func coachEditsDraft() { drafts = drafts.map { var d = $0; d.summary.revision += 1; return d } }

    // MARK: Writes

    public func send(_ request: PlanRequest) async throws {
        let fault = fault
        self.fault = nil
        if let fault, !fault.lands { throw fault.error }
        if !done.contains(request.id) {
            try apply(request)
            done.insert(request.id)
        }
        if let fault { throw fault.error }
    }

    private func apply(_ request: PlanRequest) throws {
        switch request.write {
        case .edit(let edit, let id): try change(edit, id)
        case .swap(let a, let b):
            let i = try open(a), j = try open(b)
            guard days[i].programId == days[j].programId else { throw PlanWriteError.refused("The plan does not take that value.") }
            (days[i].scheduledDate, days[j].scheduledDate) = (days[j].scheduledDate, days[i].scheduledDate)
            (days[i].dayIndex, days[j].dayIndex) = (days[j].dayIndex, days[i].dayIndex)
        case .create(let new):
            let program = new.programId ?? days.first?.programId ?? FixturePlanSample.program
            let index = ((days + templates).filter { $0.programId == program }.map(\.dayIndex).max() ?? -1) + 1
            let day = PlanBoardDay(id: request.id, programId: program, dayIndex: index, label: new.label, scheduledDate: new.scheduledDate,
                                   notes: new.notes, planNote: new.planNote, rows: new.prescriptions.map(Self.stored))
            if new.isTemplate { templates.insert(day, at: 0) } else { days.append(day) }
        case .add(let rows):
            guard let first = rows.first else { return }
            let i = try open(first.plannedWorkoutId)
            days[i].rows += rows.filter { r in !days[i].rows.contains { $0.id == r.id } }.map(Self.stored)
        case .confirm(let id, let revision):
            guard let i = drafts.firstIndex(where: { $0.id == id }) else { throw PlanWriteError.changed("That draft is no longer waiting for an answer.") }
            guard drafts[i].summary.revision == revision else { throw PlanWriteError.changed("The coach changed this draft since you opened it.") }
            days += drafts.remove(at: i).days
        case .discard(let id):
            guard let i = drafts.firstIndex(where: { $0.id == id }) else { throw PlanWriteError.changed("That draft is no longer waiting for an answer.") }
            drafts.remove(at: i)
        }
    }

    /// Where a day that may be changed is.
    private func open(_ id: String) throws -> Int {
        guard let i = days.firstIndex(where: { $0.id == id }) else { throw PlanWriteError.changed("This day changed somewhere else since you opened it.") }
        if days[i].isLocked, case .refused(let why) = PlanEditError.from(code: "55000", message: "session") { throw PlanWriteError.refused(why) }
        return i
    }

    private func change(_ edit: PlanEdit, _ id: String) throws {
        let i = try open(id)
        var rows = days[i].rows
        if let gone = edit.deleteId { rows.removeAll { $0.id == gone } }
        if edit.deleteId == nil || !edit.orderedIds.isEmpty {
            guard edit.orderedIds.count == rows.count, Set(edit.orderedIds) == Set(rows.map(\.id)) else {
                throw PlanWriteError.changed("This day changed somewhere else since you opened it.")
            }
            rows = edit.orderedIds.compactMap { id in rows.first { $0.id == id } }
        }
        for n in rows.indices {
            if rows[n].id == edit.targetId { rows[n] = rows[n].applying(edit.patch) }
            if edit.applySection, edit.sectionIds.contains(rows[n].id) { rows[n].section = edit.section }
            rows[n].position = n
        }
        days[i].rows = rows
    }

    private static func stored(_ r: PrescriptionInsert) -> PlanBoardRow {
        PlanBoardRow(r, exerciseName: FixturePlanSample.exercises.first { $0.id == r.exerciseId }?.name ?? "Exercise")
    }
}

/// Four weeks behind and four ahead of a day, with a ramp, a superset, named
/// parts, both kinds of note, a skipped day, a missed one and a draft.
struct FixturePlanSample {
    static let program = "plan-prog-1"
    static let exercises = [
        PlanExercise(id: "Barbell_Squat", name: "Back Squat", equipment: "barbell"),
        PlanExercise(id: "Barbell_Bench_Press", name: "Bench Press", equipment: "barbell"),
        PlanExercise(id: "Barbell_Deadlift", name: "Deadlift", equipment: "barbell"),
        PlanExercise(id: "Barbell_Row", name: "Barbell Row", equipment: "barbell"),
        PlanExercise(id: "Overhead_Press", name: "Overhead Press", equipment: "barbell"),
        PlanExercise(id: "Romanian_Deadlift", name: "Romanian Deadlift", equipment: "barbell"),
        PlanExercise(id: "Dumbbell_Lunge", name: "Dumbbell Lunge", equipment: "dumbbell"),
        PlanExercise(id: "Dumbbell_Incline_Press", name: "Incline Dumbbell Press", equipment: "dumbbell"),
        PlanExercise(id: "Pullups", name: "Pull-up", equipment: "body only"),
        PlanExercise(id: "Face_Pull", name: "Face Pull", equipment: "cable"),
        PlanExercise(id: "Plank", name: "Plank", equipment: "body only"),
        PlanExercise(id: "Standing_Calf_Raise", name: "Standing Calf Raise", equipment: "machine"),
    ]

    var days: [PlanBoardDay] = []
    var templates: [PlanBoardDay] = []
    var draft: PlanDraftContent
    var runs: [PlannedRun] = []
    var phases: [PlanPhase] = []

    init(today: String) {
        let monday = PostgRESTAnalysisReads.weekStart(of: today) ?? today
        func on(_ n: Int) -> String { PostgRESTAnalysisReads.day(monday, plus: n) ?? monday }
        var index = 0
        for week in -4..<4 {
            let up = Double(week + 4) * 2.5
            for (weekday, make) in [(0, Self.lowerA), (2, Self.upperA), (4, Self.lowerB)] {
                let id = "plan-\(week + 4)-\(weekday)", date = on(7 * week + weekday)
                let isPast = date < today, wasSkipped = week == -2 && weekday == 4, wasMissed = week == -1 && weekday == 2
                let made = make(id, up)
                days.append(PlanBoardDay(
                    id: id, programId: Self.program, dayIndex: index, label: made.label, scheduledDate: date, notes: made.notes,
                    planNote: weekday == 0 && week == 0 ? "Gym closes at eight on Mondays. Start by half past six." : nil,
                    skippedAt: wasSkipped ? "\(date)T09:00:00+00:00" : nil, rows: made.rows,
                    isLocked: isPast && !wasSkipped && !wasMissed, isDone: isPast && !wasSkipped && !wasMissed))
                index += 1
            }
        }
        days.append(PlanBoardDay(id: "plan-empty", programId: Self.program, dayIndex: index, label: "Conditioning", scheduledDate: on(12), rows: []))

        templates = [
            PlanBoardDay(id: "template-1", programId: Self.program, dayIndex: 101, label: "Hotel gym", scheduledDate: nil,
                         rows: [Self.row("template-1", 0, "Dumbbell_Incline_Press", 3, 10, kg: 40, entry: "per_side"),
                                Self.row("template-1", 1, "Dumbbell_Lunge", 3, 10, kg: 32, entry: "per_side"),
                                Self.row("template-1", 2, "Pullups", 3, 8)]),
            PlanBoardDay(id: "template-2", programId: Self.program, dayIndex: 100, label: "Short upper", scheduledDate: nil,
                         rows: [Self.row("template-2", 0, "Barbell_Bench_Press", 3, 5, kg: 80), Self.row("template-2", 1, "Barbell_Row", 3, 8, kg: 70)]),
        ]

        let labels: [(Int, (String, Double) -> (label: String, notes: String?, rows: [PlanBoardRow]))] = [(28, Self.lowerA), (30, Self.upperA), (32, Self.lowerB)]
        let next = labels.enumerated().map { i, d in
            let made = d.1("draft-\(i)", 22.5)
            var rows = made.rows
            if i == 0 { rows.removeLast(); rows.append(Self.row("draft-0", 9, "Standing_Calf_Raise", 3, 12, kg: 60)) }
            return PlanBoardDay(id: "draft-\(i)", programId: "plan-draft", dayIndex: i, label: made.label, scheduledDate: on(d.0), notes: made.notes, rows: rows)
        }
        draft = PlanDraftContent(
            summary: CoachDraft(id: "plan-draft", name: "Winter strength, block 2", createdAt: "\(today)T07:00:00+00:00", days: next.map(\.draftDay),
                                sameNameAs: nil, overlaps: [], revision: 3), days: next)

        for week in -2..<4 {
            let days: [(Int, String, Double?, Double?, [String])] = [
                (1, "Easy", 45, nil, ["easy"]), (3, "Hill repeats", 50, nil, ["key"]), (5, "Long run", 100 + Double(week + 2) * 10, nil, ["long"]), (6, "Shakeout", nil, 5, ["easy"]),
            ]
            for (n, d) in days.enumerated() {
                runs.append(PlannedRun(id: "plan-run-\(week + 2)-\(n)", sourceLabel: "Hollis Running", position: n, content: RunContent(
                    plannedOn: on(7 * week + d.0), title: d.1, distanceKm: d.3, durationMin: d.2, sourceLabels: d.4)))
            }
        }
        phases = [
            PlanPhase(id: "plan-ph-1", position: 1, name: "Base strength", kind: "accumulation", modality: "strength", startsOn: on(-28), endsOn: on(6), focus: nil, sessionsPerWeek: 3),
            PlanPhase(id: "plan-ph-2", position: 2, name: "Heavier work", kind: "intensification", modality: "strength", startsOn: on(7), endsOn: on(48), focus: nil, sessionsPerWeek: 3),
            PlanPhase(id: "plan-ph-3", position: 3, name: "Hills", kind: "build", modality: "running", startsOn: on(-14), endsOn: on(27), focus: nil, sessionsPerWeek: 4),
        ]
    }

    // MARK: Days

    private static func row(_ day: String, _ n: Int, _ exercise: String, _ sets: Int, _ reps: Int, to high: Int? = nil, kg: Double? = nil, entry: String = "total",
                            rest: Int? = 120, type: String = "working", group: Int? = nil, section: String? = nil, tracking: String = "reps",
                            notes: String? = nil, rpe: Double? = nil) -> PlanBoardRow {
        PlanBoardRow(id: "\(day)-r\(n)", plannedWorkoutId: day, exerciseId: exercise, exerciseName: exercises.first { $0.id == exercise }?.name ?? exercise,
                     position: n, sets: sets, repsMin: reps, repsMax: high ?? reps, restSeconds: rest, notes: notes, loadKg: kg, supersetGroup: group,
                     loadEntry: kg == nil ? nil : entry, setTypeName: type, section: section, tracking: tracking,
                     enteredLoad: kg.map { entry == "per_side" ? $0 / 2 : $0 }, enteredUnit: kg == nil ? nil : "kg", targetRpe: rpe)
    }

    static func lowerA(_ day: String, _ up: Double) -> (label: String, notes: String?, rows: [PlanBoardRow]) {
        ("Lower A", "Squat first while you are fresh. Stop a set when the bar slows.", [
            row(day, 0, "Barbell_Squat", 2, 5, kg: 60, rest: 90, type: "warmup"),
            row(day, 1, "Barbell_Squat", 1, 3, kg: 90, rest: 120, type: "warmup"),
            row(day, 2, "Barbell_Squat", 4, 5, kg: 107.5 + up, rest: 180, notes: "Pause the first rep of each set.", rpe: 8),
            row(day, 3, "Romanian_Deadlift", 3, 8, kg: 85 + up, rest: 120),
            row(day, 4, "Dumbbell_Lunge", 3, 10, kg: 40, entry: "per_side", rest: 90),
            row(day, 5, "Plank", 3, 1, rest: 60, section: "Finisher", tracking: "time"),
        ])
    }

    static func upperA(_ day: String, _ up: Double) -> (label: String, notes: String?, rows: [PlanBoardRow]) {
        ("Upper A", nil, [
            row(day, 0, "Barbell_Bench_Press", 4, 5, kg: 77.5 + up, rest: 150, rpe: 8),
            row(day, 1, "Barbell_Row", 3, 8, to: 10, kg: 65 + up, rest: 90, group: 1),
            row(day, 2, "Dumbbell_Incline_Press", 3, 8, to: 10, kg: 52, entry: "per_side", rest: 90, group: 1),
            row(day, 3, "Pullups", 3, 6, to: 8, rest: 120),
            row(day, 4, "Face_Pull", 3, 15, kg: 20, rest: 60, section: "Accessories"),
        ])
    }

    static func lowerB(_ day: String, _ up: Double) -> (label: String, notes: String?, rows: [PlanBoardRow]) {
        ("Lower B", nil, [
            row(day, 0, "Barbell_Deadlift", 1, 5, kg: 100, rest: 120, type: "warmup"),
            row(day, 1, "Barbell_Deadlift", 3, 4, kg: 135 + up, rest: 180, rpe: 8),
            row(day, 2, "Overhead_Press", 3, 6, kg: 47.5, rest: 120),
            row(day, 3, "Standing_Calf_Raise", 3, 12, kg: 60, rest: 60, section: "Accessories"),
        ])
    }
}
