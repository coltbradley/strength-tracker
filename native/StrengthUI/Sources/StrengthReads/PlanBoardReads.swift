// The lifting plan as a desk shows it: weeks of days with every row in them,
// the saved workouts and the coach's drafts; and the writes that change them.
//
// A write is one `PlanRequest`. What it sends is derived by StrengthCore's
// `PlanEditor` and `PlanMutations`, the same code the iPhone sends from. They
// are online only and never kept to send later (docs/rules/plans.md).

import Foundation
import StrengthCore

/// One `v_resolved_prescriptions` row.
public struct PlanBoardRow: Codable, Equatable, Sendable, Identifiable, PlanRowFields {
    public var id: String
    public var plannedWorkoutId: String
    public var exerciseId: String
    public var exerciseName: String
    public var position: Int
    public var sets: Int
    public var repsMin: Int
    public var repsMax: Int
    public var restSeconds: Int?
    public var notes: String?
    /// The whole load the plan stores (AGENTS: load_kg).
    public var loadKg: Double?
    /// Already a percent: 75 is 75%.
    public var loadPctTm: Double?
    /// `loadKg`, or a percentage worked out from the training max.
    public var resolvedLoadKg: Double?
    public var supersetGroup: Int?
    public var loadEntry: String?
    public var setTypeName: String?
    public var section: String?
    public var tracking: String?
    public var enteredLoad: Double?
    public var enteredUnit: String?
    public var role: String?
    public var targetRpe: Double?

    public var setType: SetType? { setTypeName.flatMap(SetType.init(rawValue:)) }

    public init(id: String, plannedWorkoutId: String, exerciseId: String, exerciseName: String, position: Int, sets: Int, repsMin: Int, repsMax: Int,
                restSeconds: Int? = nil, notes: String? = nil, loadKg: Double? = nil, loadPctTm: Double? = nil, resolvedLoadKg: Double? = nil,
                supersetGroup: Int? = nil, loadEntry: String? = nil, setTypeName: String? = "working", section: String? = nil,
                tracking: String? = "reps", enteredLoad: Double? = nil, enteredUnit: String? = nil, role: String? = nil, targetRpe: Double? = nil) {
        self.id = id
        self.plannedWorkoutId = plannedWorkoutId
        self.exerciseId = exerciseId
        self.exerciseName = exerciseName
        self.position = position
        self.sets = sets
        self.repsMin = repsMin
        self.repsMax = repsMax
        self.restSeconds = restSeconds
        self.notes = notes
        self.loadKg = loadKg
        self.loadPctTm = loadPctTm
        self.resolvedLoadKg = resolvedLoadKg ?? loadKg
        self.supersetGroup = supersetGroup
        self.loadEntry = loadEntry
        self.setTypeName = setTypeName
        self.section = section
        self.tracking = tracking
        self.enteredLoad = enteredLoad
        self.enteredUnit = enteredUnit
        self.role = role
        self.targetRpe = targetRpe
    }

    /// A row as it will be stored, seen as one that is.
    public init(_ r: PrescriptionInsert, exerciseName: String) {
        self.init(id: r.id, plannedWorkoutId: r.plannedWorkoutId, exerciseId: r.exerciseId, exerciseName: exerciseName, position: r.position,
                  sets: r.sets, repsMin: r.repsMin, repsMax: r.repsMax, restSeconds: r.restSeconds, notes: r.notes, loadKg: r.loadKg,
                  loadPctTm: r.loadPctTm, supersetGroup: r.supersetGroup, loadEntry: r.loadEntry, setTypeName: r.setType, section: r.section,
                  tracking: r.tracking, enteredLoad: r.enteredLoad, enteredUnit: r.enteredUnit, role: r.role, targetRpe: r.targetRpe)
    }

    enum CodingKeys: String, CodingKey {
        case id, position, sets, notes, section, tracking, role
        case plannedWorkoutId = "planned_workout_id", exerciseId = "exercise_id", exerciseName = "exercise_name"
        case repsMin = "reps_min", repsMax = "reps_max", restSeconds = "rest_seconds"
        case loadKg = "load_kg", loadPctTm = "load_pct_tm", resolvedLoadKg = "resolved_load_kg"
        case supersetGroup = "superset_group", loadEntry = "load_entry", setTypeName = "set_type"
        case enteredLoad = "entered_load", enteredUnit = "entered_unit", targetRpe = "target_rpe"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        plannedWorkoutId = try c.decode(String.self, forKey: .plannedWorkoutId)
        exerciseId = try c.decode(String.self, forKey: .exerciseId)
        exerciseName = try c.decodeIfPresent(String.self, forKey: .exerciseName) ?? "Exercise"
        position = try c.decode(Int.self, forKey: .position)
        sets = try c.decode(Int.self, forKey: .sets)
        repsMin = try c.decode(Int.self, forKey: .repsMin)
        repsMax = try c.decode(Int.self, forKey: .repsMax)
        restSeconds = try c.decodeIfPresent(Int.self, forKey: .restSeconds)
        notes = try c.decodeIfPresent(String.self, forKey: .notes)
        loadKg = try c.lossyDouble(.loadKg)
        loadPctTm = try c.lossyDouble(.loadPctTm)
        resolvedLoadKg = try c.lossyDouble(.resolvedLoadKg)
        supersetGroup = try c.decodeIfPresent(Int.self, forKey: .supersetGroup)
        loadEntry = try c.decodeIfPresent(String.self, forKey: .loadEntry)
        setTypeName = try c.decodeIfPresent(String.self, forKey: .setTypeName)
        section = try c.decodeIfPresent(String.self, forKey: .section)
        tracking = try c.decodeIfPresent(String.self, forKey: .tracking)
        enteredLoad = try c.lossyDouble(.enteredLoad)
        enteredUnit = try c.decodeIfPresent(String.self, forKey: .enteredUnit)
        role = try c.decodeIfPresent(String.self, forKey: .role)
        targetRpe = try c.lossyDouble(.targetRpe)
    }
}

/// A planned day (or a dateless saved workout) and everything in it.
public struct PlanBoardDay: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var programId: String
    public var dayIndex: Int
    public var label: String?
    public var scheduledDate: String?
    /// The coach's, from the plan.
    public var notes: String?
    /// The lifter's own.
    public var planNote: String?
    public var skippedAt: String?
    public var rows: [PlanBoardRow]
    /// Some session points at it, so its rows are locked for good.
    public var isLocked: Bool
    /// A session of it ended. A started one that did not is not done.
    public var isDone: Bool

    public init(id: String, programId: String, dayIndex: Int, label: String?, scheduledDate: String?, notes: String? = nil, planNote: String? = nil,
                skippedAt: String? = nil, rows: [PlanBoardRow], isLocked: Bool = false, isDone: Bool = false) {
        self.id = id
        self.programId = programId
        self.dayIndex = dayIndex
        self.label = label
        self.scheduledDate = scheduledDate
        self.notes = notes
        self.planNote = planNote
        self.skippedAt = skippedAt
        self.rows = rows
        self.isLocked = isLocked
        self.isDone = isDone
    }
}

public struct PlanBoardData: Codable, Equatable, Sendable {
    /// Dated days of confirmed programs, by date.
    public var days: [PlanBoardDay]
    /// The running coach's plan in force.
    public var runs: [PlannedRun]
    /// Of the season in force, when it is confirmed.
    public var phases: [PlanPhase]

    public init(days: [PlanBoardDay], runs: [PlannedRun], phases: [PlanPhase]) {
        self.days = days
        self.runs = runs
        self.phases = phases
    }
}

public struct PlanExercise: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var name: String
    public var equipment: String?
    public init(id: String, name: String, equipment: String?) {
        self.id = id
        self.name = name
        self.equipment = equipment
    }
}

/// A draft that waits for a yes, in full: `summary` holds what a confirm
/// compares, `days` what it would put on the calendar.
public struct PlanDraftContent: Equatable, Sendable, Identifiable {
    public var summary: CoachDraft
    public var days: [PlanBoardDay]
    public var id: String { summary.id }
    public init(summary: CoachDraft, days: [PlanBoardDay]) {
        self.summary = summary
        self.days = days
    }
}

public struct PlanDrafts: Equatable, Sendable {
    public var drafts: [PlanDraftContent]
    /// Days already on the calendar that a draft can be set beside.
    public var live: [PlanBoardDay]
    public init(drafts: [PlanDraftContent], live: [PlanBoardDay]) {
        self.drafts = drafts
        self.live = live
    }
}

// MARK: Writes

/// A new day, whole. It is also what `create_planned_workout` returns the same
/// day for, however often it is asked: its id is the request's.
public struct PlanNewDay: Equatable, Sendable {
    /// nil: the server uses the newest confirmed program, or starts one.
    public var programId: String?
    public var label: String?
    public var scheduledDate: String?
    public var isTemplate: Bool
    public var notes: String?
    public var planNote: String?
    public var prescriptions: [PrescriptionInsert]
    public init(programId: String?, label: String?, scheduledDate: String?, isTemplate: Bool = false, notes: String? = nil, planNote: String? = nil,
                prescriptions: [PrescriptionInsert]) {
        self.programId = programId
        self.label = label
        self.scheduledDate = scheduledDate
        self.isTemplate = isTemplate
        self.notes = notes
        self.planNote = planNote
        self.prescriptions = prescriptions
    }
}

public enum PlanWrite: Equatable, Sendable {
    case edit(PlanEdit, day: String)
    /// Two days of one program trade dates and order.
    case swap(String, String)
    case create(PlanNewDay)
    /// The one bulk insert; there is no mutation for it yet.
    case add([PrescriptionInsert])
    /// Only at the revision that was read.
    case confirm(draft: String, revision: Int)
    case discard(draft: String)
}

/// One write under one id. The same request sent again is the same act: the
/// server answers it from what it already did.
public struct PlanRequest: Equatable, Sendable {
    public var id: String
    public var at: Date
    public var write: PlanWrite

    public init(id: String = UUID().uuidString.lowercased(), at: Date = Date(), write: PlanWrite) {
        self.id = id
        self.at = at
        self.write = write
    }

    /// The named mutation and its arguments; nil for the three direct writes.
    public var mutation: (name: String, args: [String: AnyEncodable])? {
        switch write {
        case .edit(let edit, let day): ("apply_plan_edit", edit.mutationArgs(plannedWorkoutId: day))
        case .swap(let a, let b): ("swap_day_order", PlanMutations.swapArgs(a, b))
        case .create(let d):
            ("create_planned_workout", PlanMutations.createArgs(
                operationId: id, programId: d.programId, label: d.label, scheduledDate: d.scheduledDate, isTemplate: d.isTemplate,
                notes: d.notes, planNote: d.planNote, prescriptions: d.prescriptions))
        case .add, .confirm, .discard: nil
        }
    }

    /// The `apply_mutation` body.
    public func envelopeBody(client: [String: String]) throws -> Data? {
        guard let mutation else { return nil }
        let f = ISO8601DateFormatter()
        f.formatOptions = [.withInternetDateTime, .withFractionalSeconds]
        let envelope = PlanMutations.envelope(name: mutation.name, mutationId: id, issuedAt: f.string(from: at), client: client, args: mutation.args)
        return try Self.json(["p_envelope": AnyEncodable(envelope)])
    }

    static func json<T: Encodable>(_ value: T) throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return try e.encode(value)
    }
}

public enum PlanWriteError: Error, Equatable, Sendable {
    /// Nobody answered. It may have been done: only the SAME request is safe to send again.
    case noAnswer
    case signedOut
    /// The plan said no. Nothing changed, and the same thing asked again gets the same no.
    case refused(String)
    /// The day or draft is not what was read. Nothing changed.
    case changed(String)
    /// The server could not do it now. Nothing changed; the same request may be sent again.
    case failed(String)
}

public protocol PlanBoardReads: Sendable {
    func planBoard(from: String, to: String) async -> Cached<PlanBoardData>?
    /// One day as the server has it now; nil when it is gone. Never from the cache.
    func planDay(_ id: String) async throws -> PlanBoardDay?
    /// Newest first.
    func planTemplates() async throws -> [PlanBoardDay]
    func planDrafts(today: String) async throws -> PlanDrafts
    func planExercises() async throws -> [PlanExercise]
}

public protocol PlanBoardWrites: Sendable {
    /// Throws `PlanWriteError`; returning means the server has it.
    func send(_ request: PlanRequest) async throws
}

public typealias PlanBoardSource = PlanBoardReads & PlanBoardWrites

extension PlanBoardRow {
    /// The row after a patch the server took. A percentage waits for the next
    /// read: only the server knows the training max.
    public func applying(_ patch: [String: PlanValue]) -> PlanBoardRow {
        var r = self
        for (key, value) in patch {
            switch (key, value) {
            case ("sets", .int(let v)): r.sets = v
            case ("reps_min", .int(let v)): r.repsMin = v
            case ("reps_max", .int(let v)): r.repsMax = v
            case ("rest_seconds", _): r.restSeconds = value.int
            case ("notes", _): r.notes = value.string
            case ("load_kg", _): r.loadKg = value.double; r.resolvedLoadKg = value.double
            case ("load_pct_tm", _): r.loadPctTm = value.double
            case ("load_entry", _): r.loadEntry = value.string
            case ("entered_load", _): r.enteredLoad = value.double
            case ("entered_unit", _): r.enteredUnit = value.string
            case ("target_rpe", _): r.targetRpe = value.double
            case ("set_type", _): r.setTypeName = value.string
            case ("superset_group", _): r.supersetGroup = value.int
            default: break
            }
        }
        return r
    }
}

private extension PlanValue {
    var int: Int? { if case .int(let v) = self { v } else { nil } }
    var string: String? { if case .string(let v) = self { v } else { nil } }
    var double: Double? {
        switch self {
        case .number(let v): v
        case .int(let v): Double(v)
        default: nil
        }
    }
}
