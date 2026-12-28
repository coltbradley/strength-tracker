// What a change to the plan sends, for every native app (the iPhone's
// StrengthSync and the Mac's StrengthReads both build their requests here, so
// each payload is derived once). As pwa/src/lib/data.ts makes them; every change
// to an existing day is one call to a locking, atomic database function
// (docs/rules/plans.md, Plan locks):
//
//   - a row patch, a section change, a reorder or a delete: ONE
//     `apply_plan_edit`, which locks the day, applies the change and rewrites
//     every row's position as one transaction;
//   - a new day or template (copy, save as template, apply template, plan a
//     day): `create_planned_workout`, keyed by an operation id kept until the
//     server confirms;
//   - trading two days' dates and order: `swap_day_order`.
//
// Adding exercises is the PWA's one bulk INSERT into `prescriptions`, every
// column on every row (database.md, Bulk inserts); the day-lock triggers guard
// it like any other write. Nothing PATCHes a prescription.
//
// What an edit MEANS is decided by `PlanEditor`, a pure planner over `Sections`.

import Foundation

/// The fields of a prescription row that an edit or a copy reads.
public protocol PlanRowFields: PlanRowShape {
    var section: String? { get set }
    var supersetGroup: Int? { get set }
    var position: Int { get }
    var sets: Int { get }
    var repsMin: Int { get }
    var repsMax: Int { get }
    var loadKg: Double? { get }
    var loadPctTm: Double? { get }
    var restSeconds: Int? { get }
    var notes: String? { get }
    var setType: SetType? { get }
    var tracking: String? { get }
    var loadEntry: String? { get }
    var enteredLoad: Double? { get }
    var enteredUnit: String? { get }
    var role: String? { get }
    var targetRpe: Double? { get }
}

/// A JSON scalar for a prescription patch or insert.
public enum PlanValue: Equatable, Sendable, Encodable {
    case int(Int), number(Double), string(String), null

    public init(_ v: Int?) { self = v.map { .int($0) } ?? .null }
    public init(_ v: Double?) { self = v.map { .number($0) } ?? .null }
    public init(_ v: String?) { self = v.map { .string($0) } ?? .null }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.singleValueContainer()
        switch self {
        case .int(let i): try c.encode(i)
        case .number(let d): try c.encode(d)
        case .string(let s): try c.encode(s)
        case .null: try c.encodeNil()
        }
    }
}

/// One call to `apply_plan_edit_with_delete`.
public struct PlanEdit: Equatable, Sendable {
    public var orderedIds: [String]
    public var targetId: String?
    public var patch: [String: PlanValue]
    public var sectionIds: [String]
    public var section: String?
    public var applySection: Bool
    public var deleteId: String?

    public init(orderedIds: [String], targetId: String? = nil, patch: [String: PlanValue] = [:],
                sectionIds: [String] = [], section: String? = nil, applySection: Bool = false, deleteId: String? = nil) {
        self.orderedIds = orderedIds
        self.targetId = targetId
        self.patch = patch
        self.sectionIds = sectionIds
        self.section = section
        self.applySection = applySection
        self.deleteId = deleteId
    }

    /// `apply_plan_edit` v1 args: the RPC's parameters unprefixed, absent
    /// rather than null when unset (the server's STRICT key check).
    public func mutationArgs(plannedWorkoutId: String) -> [String: AnyEncodable] {
        var a: [String: AnyEncodable] = ["planned_workout_id": AnyEncodable(plannedWorkoutId), "ordered_ids": AnyEncodable(orderedIds)]
        if let targetId { a["target_id"] = AnyEncodable(targetId) }
        if !patch.isEmpty { a["patch"] = AnyEncodable(patch) }
        if !sectionIds.isEmpty { a["section_ids"] = AnyEncodable(sectionIds) }
        if applySection {
            a["apply_section"] = AnyEncodable(true)
            a["section"] = AnyEncodable(PlanValue(section))
        }
        if let deleteId { a["delete_id"] = AnyEncodable(deleteId) }
        return a
    }

    /// The RPC's argument object, every key present.
    public func body(plannedWorkoutId: String) -> [String: AnyEncodable] {
        [
            "p_planned_workout_id": AnyEncodable(plannedWorkoutId),
            "p_target_id": AnyEncodable(PlanValue(targetId)),
            "p_patch": AnyEncodable(patch),
            "p_section_ids": AnyEncodable(sectionIds),
            "p_section": AnyEncodable(PlanValue(section)),
            "p_apply_section": AnyEncodable(applySection),
            "p_ordered_ids": AnyEncodable(orderedIds),
            "p_delete_id": AnyEncodable(PlanValue(deleteId)),
        ]
    }
}

public struct AnyEncodable: Encodable, @unchecked Sendable {
    let encodeTo: (Encoder) throws -> Void
    public init<T: Encodable>(_ v: T) { encodeTo = v.encode }
    public func encode(to encoder: Encoder) throws { try encodeTo(encoder) }
}

/// A prescription row to insert. Every column is written on every row: a
/// PostgREST bulk insert fills a missing key with NULL, not the default.
public struct PrescriptionInsert: Equatable, Sendable, Encodable {
    public var id: String
    public var plannedWorkoutId: String
    public var exerciseId: String
    public var position: Int
    public var sets: Int
    public var repsMin: Int
    public var repsMax: Int
    public var loadKg: Double?
    public var loadPctTm: Double?
    public var restSeconds: Int?
    public var notes: String?
    public var setType: String
    public var section: String?
    public var tracking: String
    public var supersetGroup: Int?
    public var loadEntry: String?
    public var enteredLoad: Double?
    public var enteredUnit: String?
    public var role: String?
    /// The coach's own number, 5 to 10. nil is none set, never easy.
    public var targetRpe: Double?

    enum CodingKeys: String, CodingKey {
        case id, position, sets, notes, section, tracking, role, targetRpe = "target_rpe"
        case plannedWorkoutId = "planned_workout_id", exerciseId = "exercise_id", repsMin = "reps_min"
        case repsMax = "reps_max", loadKg = "load_kg", loadPctTm = "load_pct_tm", restSeconds = "rest_seconds"
        case setType = "set_type", supersetGroup = "superset_group", loadEntry = "load_entry"
        case enteredLoad = "entered_load", enteredUnit = "entered_unit"
    }

    public func encode(to encoder: Encoder) throws {
        var c = encoder.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        try c.encode(plannedWorkoutId, forKey: .plannedWorkoutId)
        try c.encode(exerciseId, forKey: .exerciseId)
        try c.encode(position, forKey: .position)
        try c.encode(sets, forKey: .sets)
        try c.encode(repsMin, forKey: .repsMin)
        try c.encode(repsMax, forKey: .repsMax)
        try c.encode(PlanValue(loadKg), forKey: .loadKg)
        try c.encode(PlanValue(loadPctTm), forKey: .loadPctTm)
        try c.encode(PlanValue(restSeconds), forKey: .restSeconds)
        try c.encode(PlanValue(notes), forKey: .notes)
        try c.encode(setType, forKey: .setType)
        try c.encode(PlanValue(section), forKey: .section)
        try c.encode(tracking, forKey: .tracking)
        try c.encode(PlanValue(supersetGroup), forKey: .supersetGroup)
        try c.encode(PlanValue(loadEntry), forKey: .loadEntry)
        try c.encode(PlanValue(enteredLoad), forKey: .enteredLoad)
        try c.encode(PlanValue(enteredUnit), forKey: .enteredUnit)
        try c.encode(PlanValue(role), forKey: .role)
        try c.encode(PlanValue(targetRpe), forKey: .targetRpe)
    }

    /// copyPrescriptionRow: a copy under a new id and day.
    public static func copy<Row: PlanRowFields>(_ r: Row, id: String, plannedWorkoutId: String, position: Int? = nil) -> PrescriptionInsert {
        PrescriptionInsert(
            id: id, plannedWorkoutId: plannedWorkoutId, exerciseId: r.exerciseId, position: position ?? r.position,
            sets: r.sets, repsMin: r.repsMin, repsMax: r.repsMax, loadKg: r.loadKg, loadPctTm: r.loadPctTm,
            restSeconds: r.restSeconds, notes: r.notes, setType: r.setType?.rawValue ?? "working", section: r.section,
            tracking: r.tracking ?? "reps", supersetGroup: r.supersetGroup, loadEntry: r.loadEntry,
            enteredLoad: r.enteredLoad, enteredUnit: r.enteredUnit, role: r.role, targetRpe: r.targetRpe
        )
    }
}

/// One group of sets the add sheet asks for: "3 × 5 @ 100 kg".
public struct SetGroup: Equatable, Sendable {
    public var sets: Int
    public var repsMin: Int
    public var repsMax: Int
    /// The four authored load fields, built by `buildSetLoad`; nil = by feel.
    public var load: BuiltLoad?
    public var setType: String
    public var restSeconds: Int
    public var supersetGroup: Int?
    public var section: String?
    public var tracking: String

    public init(sets: Int, repsMin: Int, repsMax: Int, load: BuiltLoad?, setType: String = "working",
                restSeconds: Int = 120, supersetGroup: Int? = nil, section: String? = nil, tracking: String = "reps") {
        self.sets = sets
        self.repsMin = repsMin
        self.repsMax = repsMax
        self.load = load
        self.setType = setType
        self.restSeconds = restSeconds
        self.supersetGroup = supersetGroup
        self.section = section
        self.tracking = tracking
    }
}

public enum PlanEditError: Error, Equatable, LocalizedError {
    /// The plan said no on purpose (a lock, a torn superset): say it, never report it.
    case refused(String)
    case failed(String)
    /// The server will not run this edit now (`unsupported`): it is held on
    /// this phone and sent by itself later. Not a failure; never reported.
    case held(String)

    public var errorDescription: String? {
        switch self {
        case .refused(let m), .failed(let m), .held(let m): m
        }
    }

    /// throwPlanEditError: the two lock answers, in the PWA's words.
    public static func from(code: String?, message: String) -> PlanEditError {
        if code == "23001" {
            return .refused("You've already logged sets for this workout, so its exercise plan is locked. "
                + "Keep the training history intact and edit a future day instead.")
        }
        if code == "55000", message.lowercased().contains("session") {
            return .refused("This workout's plan is locked because a session refers to it. Keep the day intact so "
                + "sets still queued on another device can sync against the right exercises, or edit a future day.")
        }
        return .failed(message)
    }
}

/// What each editor action writes. Pure: rows in, one `PlanEdit` (or insert
/// rows) out, refused before anything is sent when it would tear a superset.
public enum PlanEditor {
    /// The patch for one row: sets, reps, rest and (when the load changed) all
    /// four authored load fields, which must be a load the database accepts.
    public static func rowPatch(sets: Int, repsMin: Int, repsMax: Int, restSeconds: Int?,
                                load: BuiltLoad?, clearLoad: Bool = false, setType: String? = nil) throws -> [String: PlanValue] {
        guard sets >= 1, repsMin >= 0, repsMax >= repsMin else {
            throw PlanEditError.refused("Sets must be at least 1 and the rep range must run low to high.")
        }
        var p: [String: PlanValue] = [
            "sets": .int(sets), "reps_min": .int(repsMin), "reps_max": .int(repsMax), "rest_seconds": PlanValue(restSeconds),
        ]
        if let setType { p["set_type"] = .string(setType) }
        if let b = load {
            if case .rejected(_, let m) = SetLoad.isAcceptedAuthoredLoad(b.authoredFields, table: .prescriptions) {
                throw PlanEditError.refused(m)
            }
            p["load_kg"] = .number(b.loadKg)
            p["load_entry"] = .string(b.loadEntry.rawValue)
            p["entered_load"] = PlanValue(b.enteredLoad)
            p["entered_unit"] = PlanValue(b.enteredUnit?.rawValue)
            p["load_pct_tm"] = .null
        } else if clearLoad {
            p["load_kg"] = .null
            p["load_entry"] = .null
            p["entered_load"] = .null
            p["entered_unit"] = .null
        }
        return p
    }

    /// The patch for what the row editor changed, and nothing it did not: an
    /// unset rest stays unset, and a back-off row stays one unless it became a
    /// warm-up. Empty when nothing was touched.
    public static func rowChanges<Row: PlanRowFields>(_ row: Row, sets: Int, repsMin: Int, repsMax: Int, restSeconds: Int?,
                                  load: BuiltLoad?, clearLoad: Bool = false, warmup: Bool) throws -> [String: PlanValue] {
        var p = try rowPatch(sets: sets, repsMin: repsMin, repsMax: repsMax, restSeconds: restSeconds, load: load, clearLoad: clearLoad)
        if sets == row.sets { p["sets"] = nil }
        if repsMin == row.repsMin { p["reps_min"] = nil }
        if repsMax == row.repsMax { p["reps_max"] = nil }
        if restSeconds == row.restSeconds { p["rest_seconds"] = nil }
        if warmup != (row.setType == .warmup) { p["set_type"] = .string(warmup ? "warmup" : "working") }
        return p
    }

    /// commitRx: patch one row and carry a changed section to its whole entry.
    public static func commitRow<Row: PlanRowFields>(_ rows: [Row], rowId: String, patch: [String: PlanValue],
                                 section newSection: String?, supersetGroup: Int?) throws -> PlanEdit {
        guard let r = rows.first(where: { $0.id == rowId }) else { throw PlanEditError.failed("That exercise is gone; reload the day.") }
        let next = Sections.normalizeSection(newSection)
        let moved = next != Sections.normalizeSection(r.section)
        let mates = moved
            ? Sections.sectionUnit(rows, rowId).filter { $0.id != rowId && Sections.normalizeSection($0.section) != next }.map(\.id)
            : []
        let proposed = rows.map { o -> Row in
            var o = o
            if o.id == rowId { o.section = next; o.supersetGroup = supersetGroup }
            else if mates.contains(o.id) { o.section = next }
            return o
        }
        let issues = Sections.supersetRunIssues(proposed)
        guard issues.isEmpty else { throw PlanEditError.refused(issues.joined(separator: " ")) }
        var p = patch
        p["superset_group"] = PlanValue(supersetGroup)
        return PlanEdit(orderedIds: Sections.canonicalRowIds(proposed), targetId: rowId, patch: p,
                        sectionIds: moved ? [rowId] + mates : [], section: next, applySection: moved)
    }

    /// ↑/↓ on a whole exercise; nil when there is nowhere to go.
    public static func move<Row: PlanRowFields>(_ rows: [Row], entryKey: String, by dir: Int) -> PlanEdit? {
        Sections.moveEntry(Sections.planBlocks(rows), entryKey, dir).map { PlanEdit(orderedIds: Sections.blockRowIds($0)) }
    }

    /// Move a whole part of the day within its rank band.
    public static func moveBlock<Row: PlanRowFields>(_ rows: [Row], blockKey: String, by dir: Int) -> PlanEdit? {
        Sections.moveBlock(Sections.planBlocks(rows), blockKey, dir).map { PlanEdit(orderedIds: Sections.blockRowIds($0)) }
    }

    /// Rename (or, with nil, dissolve) a section from its heading.
    public static func renameSection<Row: PlanRowFields>(_ rows: [Row], blockKey: String, to name: String?) -> PlanEdit? {
        guard let block = Sections.planBlocks(rows).first(where: { $0.key == blockKey }), block.section != nil else { return nil }
        let next = Sections.normalizeSection(name)
        guard next != block.section else { return nil }
        let ids = block.entries.flatMap { $0.rows.map(\.id) }
        let proposed = rows.map { o -> Row in
            var o = o
            if ids.contains(o.id) { o.section = next }
            return o
        }
        return PlanEdit(orderedIds: Sections.canonicalRowIds(proposed), sectionIds: ids, section: next, applySection: true)
    }

    /// Remove one row: the delete and the final order land in one transaction.
    public static func delete(rowId: String) -> PlanEdit { PlanEdit(orderedIds: [], deleteId: rowId) }

    /// prescriptionGroupRows: one row per group, appended after the day, every
    /// load accepted before any row is written. A superset needs both members
    /// in the same insert.
    public static func additionRows<Row: PlanRowFields>(plannedWorkoutId: String, existing: [Row],
                                    additions: [(exerciseId: String, groups: [SetGroup])],
                                    newId: () -> String = { UUID().uuidString.lowercased() }) throws -> [PrescriptionInsert] {
        let proposed: [ProposedRow] = existing.map { ProposedRow(id: $0.id, exerciseId: $0.exerciseId, section: $0.section, supersetGroup: $0.supersetGroup) }
            + additions.flatMap { a in a.groups.map { ProposedRow(id: "new", exerciseId: a.exerciseId, section: $0.section, supersetGroup: $0.supersetGroup) } }
        let issues = Sections.supersetRunIssues(proposed)
        guard issues.isEmpty else { throw PlanEditError.refused(issues.joined(separator: " ")) }
        var position = (existing.map(\.position).max() ?? -1) + 1
        return try additions.flatMap { a in
            try a.groups.map { g in
                if let b = g.load, case .rejected(_, let m) = SetLoad.isAcceptedAuthoredLoad(b.authoredFields, table: .prescriptions) {
                    throw PlanEditError.refused(m)
                }
                defer { position += 1 }
                return PrescriptionInsert(
                    id: newId(), plannedWorkoutId: plannedWorkoutId, exerciseId: a.exerciseId, position: position,
                    sets: g.sets, repsMin: g.repsMin, repsMax: g.repsMax, loadKg: g.load?.loadKg, loadPctTm: nil,
                    restSeconds: g.restSeconds, notes: nil, setType: g.setType, section: Sections.normalizeSection(g.section),
                    tracking: g.tracking, supersetGroup: g.supersetGroup, loadEntry: g.load?.loadEntry.rawValue,
                    enteredLoad: g.load?.enteredLoad, enteredUnit: g.load?.enteredUnit?.rawValue, role: nil, targetRpe: nil
                )
            }
        }
    }

    struct ProposedRow: PlanRowShape {
        var id: String
        var exerciseId: String
        var section: String?
        var supersetGroup: Int?
    }
}

/// The mutations' argument objects and their envelope.
public enum PlanMutations {
    /// `create_planned_workout` args: the RPC's, unprefixed; the owner is the
    /// caller. A note that is nil is left out.
    public static func createArgs(operationId: String, programId: String?, label: String?, scheduledDate: String?, isTemplate: Bool,
                                  notes: String? = nil, planNote: String? = nil,
                                  prescriptions: [PrescriptionInsert]) -> [String: AnyEncodable] {
        var fields: [String: PlanValue] = ["label": PlanValue(label), "scheduled_date": PlanValue(scheduledDate)]
        if let notes { fields["notes"] = .string(notes) }
        if let planNote { fields["plan_note"] = .string(planNote) }
        var a: [String: AnyEncodable] = [
            "operation_id": AnyEncodable(operationId),
            "create_confirmed_program": AnyEncodable(programId == nil),
            "workout": AnyEncodable(WorkoutJSON(fields: fields, isTemplate: isTemplate)),
            "prescriptions": AnyEncodable(prescriptions),
        ]
        if let programId { a["program_id"] = AnyEncodable(programId) }
        return a
    }

    /// `swap_day_order` args: the two days trade their dates and their order.
    public static func swapArgs(_ first: String, _ second: String) -> [String: AnyEncodable] {
        ["first_id": AnyEncodable(first), "second_id": AnyEncodable(second)]
    }

    /// The envelope apply_mutation reads (pwa/src/lib/mutations.ts).
    public static func envelope(name: String, mutationId: String, issuedAt: String, client: [String: String],
                                args: [String: AnyEncodable]) -> [String: AnyEncodable] {
        ["mutation_id": AnyEncodable(mutationId), "name": AnyEncodable(name), "version": AnyEncodable(1),
         "client": AnyEncodable(client), "issued_at": AnyEncodable(issuedAt), "args": AnyEncodable(args)]
    }

    struct WorkoutJSON: Encodable {
        var fields: [String: PlanValue]
        var isTemplate: Bool
        func encode(to encoder: Encoder) throws {
            var c = encoder.container(keyedBy: Key.self)
            for (k, v) in fields { try c.encode(v, forKey: Key(k)) }
            try c.encode(isTemplate, forKey: Key("is_template"))
        }
        struct Key: CodingKey {
            var stringValue: String
            var intValue: Int? { nil }
            init(_ s: String) { stringValue = s }
            init?(stringValue: String) { self.stringValue = stringValue }
            init?(intValue: Int) { nil }
        }
    }
}
