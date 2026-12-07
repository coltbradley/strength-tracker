// The plan editor's writes, as pwa/src/lib/data.ts makes them. Every change to
// an existing day goes through a locking, atomic database function
// (docs/rules/plans.md § Plan locks):
//
//   - a row patch, a section change, a reorder or a delete: ONE call to
//     `apply_plan_edit_with_delete`, which locks the day, applies the change
//     and rewrites every row's position as one transaction;
//   - a new day or template (copy, save as template, apply template, plan a
//     day): `create_planned_workout_atomic`, keyed by an operation id kept
//     until the server confirms, so a retry after an ambiguous answer replays
//     instead of creating twice;
//   - a day-order swap: `swap_planned_workout_order`.
//
// Adding exercises is the PWA's one bulk INSERT into `prescriptions`, every
// column on every row (database.md § Bulk inserts); the day-lock triggers
// guard it like any other write. Nothing here PATCHes a prescription.
//
// What an edit MEANS (which rows travel with a section, what order the day is
// stored in, whether a superset still holds together) is decided by
// `PlanEditor`, a pure planner over StrengthCore's `Sections`, so it is tested
// without a network.

import Foundation
import CoreBridge
import StrengthStore
import Supabase

extension ResolvedPrescription: PlanRowShape {}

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

    enum CodingKeys: String, CodingKey {
        case id, position, sets, notes, section, tracking, role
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
    }

    /// copyPrescriptionRow: a copy under a new id and day.
    public static func copy(_ r: ResolvedPrescription, id: String, plannedWorkoutId: String, position: Int? = nil) -> PrescriptionInsert {
        PrescriptionInsert(
            id: id, plannedWorkoutId: plannedWorkoutId, exerciseId: r.exerciseId, position: position ?? r.position,
            sets: r.sets, repsMin: r.repsMin, repsMax: r.repsMax, loadKg: r.loadKg, loadPctTm: r.loadPctTm,
            restSeconds: r.restSeconds, notes: r.notes, setType: r.setType?.rawValue ?? "working", section: r.section,
            tracking: r.tracking ?? "reps", supersetGroup: r.supersetGroup, loadEntry: r.loadEntry,
            enteredLoad: r.enteredLoad, enteredUnit: r.enteredUnit, role: r.role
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

    public var errorDescription: String? {
        switch self {
        case .refused(let m), .failed(let m): m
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

    /// commitRx: patch one row and carry a changed section to its whole entry.
    public static func commitRow(_ rows: [ResolvedPrescription], rowId: String, patch: [String: PlanValue],
                                 section newSection: String?, supersetGroup: Int?) throws -> PlanEdit {
        guard let r = rows.first(where: { $0.id == rowId }) else { throw PlanEditError.failed("That exercise is gone; reload the day.") }
        let next = Sections.normalizeSection(newSection)
        let moved = next != Sections.normalizeSection(r.section)
        let mates = moved
            ? Sections.sectionUnit(rows, rowId).filter { $0.id != rowId && Sections.normalizeSection($0.section) != next }.map(\.id)
            : []
        let proposed = rows.map { o -> ResolvedPrescription in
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
    public static func move(_ rows: [ResolvedPrescription], entryKey: String, by dir: Int) -> PlanEdit? {
        Sections.moveEntry(Sections.planBlocks(rows), entryKey, dir).map { PlanEdit(orderedIds: Sections.blockRowIds($0)) }
    }

    /// Move a whole part of the day within its rank band.
    public static func moveBlock(_ rows: [ResolvedPrescription], blockKey: String, by dir: Int) -> PlanEdit? {
        Sections.moveBlock(Sections.planBlocks(rows), blockKey, dir).map { PlanEdit(orderedIds: Sections.blockRowIds($0)) }
    }

    /// Rename (or, with nil, dissolve) a section from its heading.
    public static func renameSection(_ rows: [ResolvedPrescription], blockKey: String, to name: String?) -> PlanEdit? {
        guard let block = Sections.planBlocks(rows).first(where: { $0.key == blockKey }), block.section != nil else { return nil }
        let next = Sections.normalizeSection(name)
        guard next != block.section else { return nil }
        let ids = block.entries.flatMap { $0.rows.map(\.id) }
        let proposed = rows.map { o -> ResolvedPrescription in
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
    public static func additionRows(plannedWorkoutId: String, existing: [ResolvedPrescription],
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
                    enteredLoad: g.load?.enteredLoad, enteredUnit: g.load?.enteredUnit?.rawValue, role: nil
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

/// A day the server created (or replayed) for an operation id.
public struct CreatedDay: Equatable, Sendable {
    public var plannedWorkoutId: String
    public var programId: String
    public var dayIndex: Int
    public var replayed: Bool

    public init(plannedWorkoutId: String, programId: String, dayIndex: Int, replayed: Bool) {
        self.plannedWorkoutId = plannedWorkoutId
        self.programId = programId
        self.dayIndex = dayIndex
        self.replayed = replayed
    }
}

public struct TemplateSummary: Equatable, Sendable, Identifiable {
    public var id: String
    public var label: String?
    public var exerciseCount: Int

    public init(id: String, label: String?, exerciseCount: Int) {
        self.id = id
        self.label = label
        self.exerciseCount = exerciseCount
    }
}

/// The network half. Online only; each call is one atomic server write.
public final class PlanEditService: @unchecked Sendable {
    let config: SupabaseConfig
    let http: HTTPClient

    public convenience init(config: SupabaseConfig, auth: AuthClient, session: URLSession = .shared) {
        self.init(config: config, token: { try await auth.session.accessToken }, load: { try await session.data(for: $0) })
    }

    init(config: SupabaseConfig, token: @escaping HTTPClient.Token, load: @escaping HTTPClient.Load) {
        self.config = config
        http = HTTPClient(anonKey: config.anonKey, token: token, load: load)
    }

    func request(_ path: String, _ query: [(String, String)] = [], method: String = "GET", body: Data? = nil,
                 prefer: String? = nil) async throws -> Data {
        var comps = URLComponents(url: config.url.appendingPathComponent("rest/v1/\(path)"), resolvingAgainstBaseURL: false)!
        if !query.isEmpty {
            comps.percentEncodedQueryItems = query.map {
                URLQueryItem(name: $0.0, value: $0.1.addingPercentEncoding(withAllowedCharacters: .urlQueryValueAllowed))
            }
        }
        var req = URLRequest(url: comps.url!)
        req.httpMethod = method
        req.httpBody = body
        req.timeoutInterval = 20
        if let prefer { req.setValue(prefer, forHTTPHeaderField: "Prefer") }
        switch await http.send(req) {
        case .network(let m), .token(.noAnswer(let m)): throw PlanEditError.failed("Couldn’t reach the server: \(m)")
        case .token(.signedOut): throw PlanEditError.failed("You’re signed out.")
        case .response(let data, let status):
            guard (200..<300).contains(status) else {
                let e = postgrestError(data, status: status)
                throw PlanEditError.from(code: e.code, message: e.message)
            }
            return data
        }
    }

    static func json<T: Encodable>(_ v: T) throws -> Data {
        let e = JSONEncoder()
        e.outputFormatting = [.sortedKeys]
        return try e.encode(v)
    }

    /// isPlannedDayLocked: does any session point at this day? nil = couldn't tell.
    public func isDayLocked(_ plannedWorkoutId: String) async -> Bool? {
        guard let data = try? await request("sessions", [("select", "id"), ("planned_workout_id", "eq.\(plannedWorkoutId)"), ("limit", "1")]),
              let rows = try? JSONSerialization.jsonObject(with: data) as? [Any]
        else { return nil }
        return !rows.isEmpty
    }

    public func apply(_ edit: PlanEdit, to plannedWorkoutId: String) async throws {
        _ = try await request("rpc/apply_plan_edit_with_delete", method: "POST",
                              body: try Self.json(edit.body(plannedWorkoutId: plannedWorkoutId)))
    }

    /// The bulk add: every row in one INSERT, so a superset is never half-stored.
    public func insert(_ rows: [PrescriptionInsert]) async throws {
        guard !rows.isEmpty else { return }
        _ = try await request("prescriptions", method: "POST", body: try Self.json(rows), prefer: "return=minimal")
    }

    public func swapOrder(_ first: String, _ second: String) async throws {
        _ = try await request("rpc/swap_planned_workout_order", method: "POST",
                              body: try Self.json(["p_first_id": first, "p_second_id": second]))
    }

    /// create_planned_workout_atomic. The caller keeps `operationId` until this
    /// returns, so a retry of an ambiguous create replays rather than duplicates.
    public func createDay(ownerId: String, operationId: String, programId: String?, label: String?,
                          scheduledDate: String?, isTemplate: Bool, prescriptions: [PrescriptionInsert]) async throws -> CreatedDay {
        let workout: [String: PlanValue] = ["label": PlanValue(label), "scheduled_date": PlanValue(scheduledDate)]
        let body: [String: AnyEncodable] = [
            "p_user_id": AnyEncodable(ownerId),
            "p_operation_id": AnyEncodable(operationId),
            "p_program_id": AnyEncodable(PlanValue(programId)),
            "p_create_confirmed_program": AnyEncodable(programId == nil),
            "p_workout": AnyEncodable(WorkoutJSON(fields: workout, isTemplate: isTemplate)),
            "p_prescriptions": AnyEncodable(prescriptions),
        ]
        let data = try await request("rpc/create_planned_workout_atomic", method: "POST", body: try Self.json(body))
        let obj = try JSONSerialization.jsonObject(with: data)
        guard let r = (obj as? [String: Any]) ?? (obj as? [[String: Any]])?.first,
              let id = r["planned_workout_id"] as? String, let pid = r["program_id"] as? String,
              let idx = r["day_index"] as? Int
        else { throw PlanEditError.failed("The server did not confirm the new day.") }
        return CreatedDay(plannedWorkoutId: id, programId: pid, dayIndex: idx, replayed: r["replayed"] as? Bool ?? false)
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

    /// The saved workouts, newest first (getTemplates).
    public func templates() async throws -> [TemplateSummary] {
        struct Row: Decodable { var id: String; var label: String? }
        let rows = try JSONDecoder().decode([Row].self, from: try await request("planned_workouts", [
            ("select", "id,label"), ("is_template", "eq.true"), ("order", "day_index.desc"),
        ]))
        guard !rows.isEmpty else { return [] }
        struct Rx: Decodable { var planned_workout_id: String }
        let rx = try JSONDecoder().decode([Rx].self, from: try await request("prescriptions", [
            ("select", "planned_workout_id"), ("planned_workout_id", "in.(\(rows.map(\.id).joined(separator: ",")))"),
        ]))
        var counts: [String: Int] = [:]
        for r in rx { counts[r.planned_workout_id, default: 0] += 1 }
        return rows.map { TemplateSummary(id: $0.id, label: $0.label, exerciseCount: counts[$0.id] ?? 0) }
    }

    /// A template's rows, through the same resolved view every plan read uses.
    public func rows(of plannedWorkoutId: String) async throws -> [ResolvedPrescription] {
        try JSONDecoder().decode([ResolvedPrescription].self, from: try await request("v_resolved_prescriptions", [
            ("select", "*"), ("planned_workout_id", "eq.\(plannedWorkoutId)"), ("order", "position"),
        ]))
    }

    /// deleteTemplate: a template only (pw_delete_template); days applied from it are copies.
    public func deleteTemplate(_ id: String) async throws {
        _ = try await request("planned_workouts", [("id", "eq.\(id)"), ("is_template", "eq.true")], method: "DELETE")
    }
}
