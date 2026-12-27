// One adapter per vectored function: decode the TypeScript argument list,
// call the Swift port, encode the result the way pwa/src/lib/vectors/codec.ts
// encodes the TypeScript's. The registry mirrors
// pwa/src/lib/vectors/registry.ts name for name; a vector whose function has
// no adapter fails the replay (it is never skipped).
//
// Adapters only translate shapes. Any rule they contained would be a rule the
// vectors no longer check, so each one is a straight call.

import Foundation
@testable import StrengthCore

typealias Adapter = @Sendable ([JSValue]) throws -> JSValue

extension Array where Element == JSValue {
    /// A missing argument is `undefined`, as in JavaScript.
    func arg(_ i: Int) -> JSValue { i < count ? self[i] : .undefined }
}

private func n(_ x: Double) -> JSValue { .number(x) }
private func n(_ x: Double?) -> JSValue { x.map { .number($0) } ?? .null }
private func s(_ x: String) -> JSValue { .string(x) }
private func s(_ x: String?) -> JSValue { x.map { .string($0) } ?? .null }
private func b(_ x: Bool) -> JSValue { .bool(x) }
private func obj(_ pairs: [String: JSValue]) -> JSValue { .object(pairs) }

/// `{"$throws":{"name","code"}}`, as `outcome()` records a throw.
private func outcome(_ run: () throws(LoadIntegrityError) -> JSValue) -> JSValue {
    do {
        return try run()
    } catch {
        return obj(["$throws": obj(["name": s(error.name), "code": s(error.code)])])
    }
}

// MARK: - sections

struct VRow: PlanRowShape {
    var id: String
    var exerciseId: String
    var section: String?
    var supersetGroup: Int?
}

private func vRow(_ r: VRow) -> JSValue {
    obj(["id": s(r.id), "exercise_id": s(r.exerciseId), "section": s(r.section),
         "superset_group": r.supersetGroup.map { n(Double($0)) } ?? .null])
}

private func vRows(_ v: JSValue) throws -> [VRow] {
    try v.arr().map {
        VRow(id: try $0["id"].str(), exerciseId: try $0["exercise_id"].str(), section: try $0["section"].optStr(),
             supersetGroup: try $0["superset_group"].optNum().map { Int($0) })
    }
}

private func vEntry(_ e: PlanEntry<VRow>) -> JSValue {
    obj(["key": s(e.key), "rows": .array(e.rows.map(vRow)), "section": s(e.section),
         "supersetGroup": e.supersetGroup.map { n(Double($0)) } ?? .null, "exercises": n(Double(e.exercises))])
}

private func vBlock(_ b: PlanBlock<VRow>) -> JSValue {
    obj(["key": s(b.key), "section": s(b.section), "entries": .array(b.entries.map(vEntry))])
}

private func vBlocks(_ v: JSValue) throws -> [PlanBlock<VRow>] {
    try v.arr().map { b in
        PlanBlock(key: try b["key"].str(), section: try b["section"].optStr(), entries: try b["entries"].arr().map { e in
            PlanEntry(key: try e["key"].str(), rows: try vRows(e["rows"]), section: try e["section"].optStr(),
                      supersetGroup: try e["supersetGroup"].optNum().map { Int($0) }, exercises: try e["exercises"].int())
        })
    }
}

private func vBand(_ x: (Int, Int)?) -> JSValue {
    x.map { .array([n(Double($0.0)), n(Double($0.1))]) } ?? .null
}

// MARK: - shared decoders

private func authoredFields(_ row: JSValue) throws -> AuthoredLoadFields {
    AuthoredLoadFields(
        loadKg: try row["load_kg"].optNum(),
        loadEntry: try row["load_entry"].optStr(),
        enteredLoad: try row["entered_load"].optNum(),
        enteredUnit: try row["entered_unit"].optStr(),
        loadPctTm: try row["load_pct_tm"].optNum()
    )
}

private func displayable(_ row: JSValue) throws -> DisplayableLoad {
    DisplayableLoad(
        loadKg: try row["load_kg"].num(),
        loadEntry: try row["load_entry"].optEntry(),
        enteredLoad: try row["entered_load"].optNum(),
        enteredUnit: try row["entered_unit"].optUnit()
    )
}

/// `opts.typed` of formatLoad and friends: absent, undefined or null is no typed value.
private func typedOpt(_ opts: JSValue) throws -> TypedLoad? {
    let t = opts["typed"]
    switch t {
    case .null, .undefined: return nil
    default: return TypedLoad(value: try t["value"].num(), unit: try t["unit"].unit())
    }
}

private func typedValue(_ v: JSValue) throws -> TypedLoad? {
    switch v {
    case .null, .undefined: return nil
    default: return TypedLoad(value: try v["value"].num(), unit: try v["unit"].unit())
    }
}

private func pair(_ load: Double?, _ unit: LoadUnit?) -> JSValue {
    obj(["entered_load": n(load), "entered_unit": s(unit?.rawValue)])
}

private func solution(_ x: TypedLoadSolution?) -> JSValue {
    guard let x else { return .null }
    return obj(["entered_load": n(x.enteredLoad), "entered_unit": s(x.enteredUnit.rawValue)])
}

/// A row of any shape, as `repairAuthoredLoad<T>` takes one: the repair sets
/// the authored pair and every other key rides through untouched.
private struct DictRow: AuthoredLoadRow {
    var fields: [String: JSValue]
    var authoredLoadFields: AuthoredLoadFields {
        // Decoding failures surface through `authoredFields` in the adapter.
        (try? authoredFields(.object(fields))) ?? AuthoredLoadFields()
    }
    mutating func setEnteredPair(load: Double?, unit: LoadUnit?) {
        fields["entered_load"] = n(load)
        fields["entered_unit"] = s(unit?.rawValue)
    }
}

private func roundCount(_ v: JSValue) throws -> RoundCount {
    RoundCount(progress: try v["progress"].int(), finished: try v["finished"].bool(), skipped: try v["skipped"].truthyBool())
}

private func member(_ v: JSValue) throws -> RoundMemberProgress {
    RoundMemberProgress(progress: try v["progress"].int(), target: try v["target"].int(), skipped: try v["skipped"].bool())
}

private func placement(_ p: RoundPlacement) -> JSValue {
    obj(["secondOfRound": b(p.secondOfRound), "roundOpenAfter": b(p.roundOpenAfter)])
}

private func loadEntryInput(_ v: JSValue) throws -> LoadEntryInput {
    LoadEntryInput(
        override: try v["override"].optEntry(),
        prescribed: try v["prescribed"].optEntry(),
        equipment: try v["equipment"].optStr(),
        name: try v["name"].str()
    )
}

// MARK: - entries, sessionOrder

/// A prescription row of any shape: the rules read a few keys, and every key
/// rides back out untouched (absent stays absent, undefined stays undefined).
struct DictEntryRow: EntryRow {
    var fields: [String: JSValue]
    var id: String { (try? JSValue.object(fields)["id"].str()) ?? "" }
    var exerciseId: String { (try? JSValue.object(fields)["exercise_id"].str()) ?? "" }
    var exerciseName: String { (try? JSValue.object(fields)["exercise_name"].str()) ?? "" }
    var sets: Double { (try? JSValue.object(fields)["sets"].num()) ?? 0 }
    var supersetGroup: Int? { (try? JSValue.object(fields)["superset_group"].optNum()).flatMap { $0.map { Int($0) } } }
    var setType: String? { (try? JSValue.object(fields)["set_type"].optStr()) ?? nil }
    var section: String? { (try? JSValue.object(fields)["section"].optStr()) ?? nil }

    init(fields: [String: JSValue]) { self.fields = fields }

    /// declaredToBracket's object, key for key.
    init(declared d: DeclaredBracket) {
        fields = [
            "id": s(d.id), "planned_workout_id": s(d.plannedWorkoutId), "exercise_id": s(d.exerciseId),
            "exercise_name": s(d.exerciseName), "position": n(Double(d.position)), "sets": n(d.sets),
            "reps_min": n(d.repsMin), "reps_max": n(d.repsMax), "rest_seconds": n(d.restSeconds),
            "notes": s(d.notes), "load_kg": n(d.loadKg), "load_pct_tm": n(d.loadPctTm), "tm_kg": n(d.tmKg),
            "resolved_load_kg": n(d.resolvedLoadKg), "plate_load_kg": n(d.plateLoadKg),
            "superset_group": d.supersetGroup.map { n(Double($0)) } ?? .null, "set_type": s(d.setType),
            "section": s(d.section), "tracking": s(d.tracking),
        ]
    }
}

struct DictEntrySet: EntrySet {
    var fields: [String: JSValue]
    var exerciseId: String { (try? JSValue.object(fields)["exercise_id"].str()) ?? "" }
    var prescriptionId: String? { (try? JSValue.object(fields)["prescription_id"].optStr()) ?? nil }
    var setType: String? { (try? JSValue.object(fields)["set_type"].optStr()) ?? nil }
}

private func fields(_ v: JSValue) throws -> [String: JSValue] {
    guard case let .object(o) = v else { throw AdapterError("expected an object, got \(canonical(v))") }
    return o
}

private func vEntryRows(_ v: JSValue) throws -> [DictEntryRow] { try v.arr().map { DictEntryRow(fields: try fields($0)) } }
private func vEntrySets(_ v: JSValue) throws -> [DictEntrySet] { try v.arr().map { DictEntrySet(fields: try fields($0)) } }

private func vExerciseEntry(_ v: JSValue) throws -> ExerciseEntry<DictEntryRow> {
    let sub = v["substitutedFor"]
    return ExerciseEntry(
        key: try v["key"].str(), exerciseId: try v["exercise_id"].str(), name: try v["name"].str(),
        brackets: try vEntryRows(v["brackets"]),
        substitutedFor: sub == .undefined || sub == .null
            ? nil : SubstitutedFor(exerciseId: try sub["exercise_id"].str(), name: try sub["name"].str()))
}

private func vExerciseEntries(_ v: JSValue) throws -> [ExerciseEntry<DictEntryRow>] { try v.arr().map(vExerciseEntry) }

/// The entry object as entries.ts builds it: `substitutedFor` only when swapped.
private func jsEntry(_ e: ExerciseEntry<DictEntryRow>) -> JSValue {
    var o: [String: JSValue] = ["key": s(e.key), "exercise_id": s(e.exerciseId), "name": s(e.name),
                                "brackets": .array(e.brackets.map { .object($0.fields) })]
    if let sub = e.substitutedFor { o["substitutedFor"] = obj(["exercise_id": s(sub.exerciseId), "name": s(sub.name)]) }
    return .object(o)
}

private func vDeclaredGroup(_ v: JSValue) throws -> DeclaredGroup {
    DeclaredGroup(sets: try v["sets"].num(), repsMin: try v["reps_min"].num(), repsMax: try v["reps_max"].num(),
                  loadKg: try v["load_kg"].optNum(), setType: try v["set_type"].str(),
                  restSeconds: try v["rest_seconds"].num(), supersetGroup: try v["superset_group"].optNum(),
                  section: try v["section"].optStr(), tracking: try v["tracking"].optStr())
}

private func vExtras(_ v: JSValue) throws -> [SessionExtra] {
    try v.arr().map { e in
        let scheme = e["scheme"]
        return SessionExtra(exerciseId: try e["exercise_id"].str(), name: try e["name"].str(),
                            scheme: scheme == .undefined || scheme == .null ? nil : try scheme.arr().map(vDeclaredGroup))
    }
}

private func vSubs(_ v: JSValue) throws -> [String: Substitution] {
    guard case let .object(o) = v else { return [:] }
    return try o.mapValues {
        Substitution(exerciseId: try $0["exercise_id"].str(), name: try $0["name"].str(),
                     plannedExerciseId: try $0["planned_exercise_id"].str(), plannedName: try $0["planned_name"].str())
    }
}

private func vKind(_ v: JSValue) throws -> BracketKind {
    if v == .undefined { return .working }
    guard let k = BracketKind(rawValue: try v.str()) else { throw AdapterError("unknown bracket kind \(canonical(v))") }
    return k
}

private func vKeys(_ v: JSValue) throws -> [String]? {
    v == .undefined ? nil : try v.arr().map { try $0.str() }
}

// MARK: - loadStyle

private func vLoadStyle(_ v: JSValue) throws -> LoadStyleMode? {
    switch v {
    case .undefined, .null: return nil
    default:
        guard let m = LoadStyleMode(rawValue: try v.str()) else { throw AdapterError("unknown load style \(canonical(v))") }
        return m
    }
}

// MARK: - setReceipt

private func vQueueEntry(_ v: JSValue) throws -> ReceiptQueueEntry {
    let op: ReceiptQueueEntry.Op?
    switch v["op"] {
    case .null, .undefined: op = nil
    case let o:
        op = ReceiptQueueEntry.Op(kind: try o["kind"].str(), table: try o["table"].str(),
                                  payloadId: try o["payload"]["id"].optStr(),
                                  payloadSetId: try o["payload"]["set_id"].optStr())
    }
    let owner: ReceiptQueueEntry.Owner
    switch v["user_id"] {
    case .undefined: owner = .legacy
    case .null: owner = .unknown
    case let u: owner = .user(try u.str())
    }
    let link = v["correction_link"]
    guard let state = ReceiptQueueEntry.State(rawValue: try v["state"].str()) else {
        throw AdapterError("unknown queue state \(canonical(v["state"]))")
    }
    return ReceiptQueueEntry(op: op, owner: owner, correctionReplacementId: try link["replacement_id"].optStr(),
                             correctionOriginalId: try link["original_id"].optStr(), state: state,
                             lastError: try v["last_error"].optStr())
}

private func jsReceipt(_ r: SetReceiptProjection) -> JSValue {
    var o: [String: JSValue] = ["state": s(r.state.rawValue)]
    if let reason = r.reason { o["reason"] = s(reason) }
    return .object(o)
}

private func vReceipt(_ v: JSValue) throws -> SetReceiptProjection {
    guard let state = SetReceiptProjection.State(rawValue: try v["state"].str()) else {
        throw AdapterError("unknown receipt state \(canonical(v["state"]))")
    }
    return SetReceiptProjection(state: state, reason: try v["reason"].optStr())
}

// MARK: - registry entries (merged into vectorAdapters)

let entriesAdapters: [String: Adapter] = [
    "plannedExerciseId": { a in s(Entries.plannedExerciseId(try vExerciseEntry(a.arg(0)))) },
    "isLocalBracket": { a in b(Entries.isLocalBracket(try a.arg(0).optStr())) },
    "groupRamps": { a in .array(Entries.groupRamps(try vEntryRows(a.arg(0))).map { .array($0.map { .object($0.fields) }) }) },
    "bracketKind": { a in s(Entries.bracketKind(DictEntryRow(fields: try fields(a.arg(0)))).rawValue) },
    "workingSets": { a in n(Entries.workingSets(try vExerciseEntry(a.arg(0)))) },
    "warmupSets": { a in n(Entries.warmupSets(try vExerciseEntry(a.arg(0)))) },
    "targetSets": { a in n(Entries.targetSets(try vExerciseEntry(a.arg(0)))) },
    "progressSets": { a in n(Double(Entries.progressSets(try vExerciseEntry(a.arg(0)), try vEntrySets(a.arg(1))))) },
    "entryMet": { a in b(Entries.entryMet(try vExerciseEntry(a.arg(0)), try vEntrySets(a.arg(1)))) },
    "bracketFor": { a in
        Entries.bracketFor(try vExerciseEntry(a.arg(0)), try a.arg(1).num(), try vKind(a.arg(2))).map { .object($0.fields) } ?? .null
    },
    "isOrphanSet": { a in
        b(Entries.isOrphanSet(DictEntrySet(fields: try fields(a.arg(0))), Set(try a.arg(1).arr().map { try $0.str() })))
    },
    "buildEntries": { a in
        let exercises = try a.arg(3).arr().map { (id: try $0["id"].str(), name: try $0["name"].str()) }
        let built: [ExerciseEntry<DictEntryRow>] = Entries.buildEntries(
            try vEntryRows(a.arg(0)), try vExtras(a.arg(1)), try vEntrySets(a.arg(2)), exercises, try vSubs(a.arg(4)))
        return .array(built.map(jsEntry))
    },
    "setsForEntry": { a in
        .array(Entries.setsForEntry(try vExerciseEntry(a.arg(0)), try vEntrySets(a.arg(1)), try vEntryRows(a.arg(2)),
                                    Set(try a.arg(3).arr().map { try $0.str() })).map { .object($0.fields) })
    },
    "supersetLetter": { a in s(Entries.supersetLetter(try a.arg(0).int())) },
    "supersetPartner": { a in
        let done = Set(try a.arg(2).arr().map { try $0.str() })
        return Entries.supersetPartner(try vExerciseEntries(a.arg(0)), try a.arg(1).optStr()) { done.contains($0.key) }
            .map(jsEntry) ?? .null
    },
    "supersetInfo": { a in
        .array(Entries.supersetInfo(try vExerciseEntries(a.arg(0))).map {
            .array([s($0.key), obj(["tag": s($0.tag.tag), "first": b($0.tag.first), "last": b($0.tag.last)])])
        })
    },
]

let sessionOrderAdapters: [String: Adapter] = [
    "reconcileEntryOrder": { a in
        .array(SessionOrder.reconcileEntryOrder(try vExerciseEntries(a.arg(0)), try a.arg(1).arr().map { try $0.str() }).map(jsEntry))
    },
    "sessionEntryMoveIndex": { a in
        guard let dir = SessionOrder.Direction(rawValue: try a.arg(2).str()) else { throw AdapterError("bad direction") }
        return SessionOrder.sessionEntryMoveIndex(try vExerciseEntries(a.arg(0)), try a.arg(1).str(), dir, try vKeys(a.arg(3)))
            .map { n(Double($0)) } ?? .null
    },
    "moveSessionEntry": { a in
        .array(SessionOrder.moveSessionEntry(try vExerciseEntries(a.arg(0)), try a.arg(1).str(), try a.arg(2).num(),
                                             try vKeys(a.arg(3))).map(jsEntry))
    },
    "orderedEntryBlocks": { a in
        .array(SessionOrder.orderedEntryBlocks(try vExerciseEntries(a.arg(0)), try vKeys(a.arg(1))).map { .array($0.map(jsEntry)) })
    },
    "blockMoveIndex": { a in
        n(Double(SessionOrder.blockMoveIndex(try a.arg(0).arr().map { try $0.arr() }, try a.arg(1).int(), try a.arg(2).int())))
    },
]

let loadStyleAdapters: [String: Adapter] = [
    "offersLoadStyle": { a in b(LoadStyle.offersLoadStyle(equipment: try a.arg(0).optStr(), name: try a.arg(1).str())) },
    "defaultLoadStyle": { a in s(LoadStyle.defaultLoadStyle(equipment: try a.arg(0).optStr(), name: try a.arg(1).str()).rawValue) },
    "resolveLoadStyle": { a in
        s(LoadStyle.resolveLoadStyle(override: try vLoadStyle(a.arg(0)), equipment: try a.arg(1).optStr(), name: try a.arg(2).str()).rawValue)
    },
    "offersLoadStyleSwitch": { a in
        b(LoadStyle.offersLoadStyleSwitch(equipment: try a.arg(0).optStr(), name: try a.arg(1).str(), override: try vLoadStyle(a.arg(2))))
    },
]

let setReceiptAdapters: [String: Adapter] = [
    "projectSetReceipt": { a in
        let i = a.arg(0)
        return jsReceipt(SetReceiptRules.projectSetReceipt(
            setId: try i["setId"].str(), ownerId: try i["ownerId"].str(),
            serverSetIds: Set(try i["serverSetIds"].arr().map { try $0.str() }),
            serverVoidIds: Set(try i["serverVoidIds"].arr().map { try $0.str() }),
            entries: try i["entries"].arr().map(vQueueEntry), correctionOf: try i["correctionOf"].optStr()))
    },
    "setQueueHeld": { a in
        b(SetReceiptRules.setQueueHeld(try a.arg(0).arr().map(vQueueEntry), try a.arg(1).str(), try a.arg(2).optStr()))
    },
    "correctionWaiting": { a in
        guard case let .object(links) = a.arg(1) else { throw AdapterError("expected the links object") }
        let map = try links.mapValues { try $0.str() }
        return SetReceiptRules.correctionWaiting(try vReceipt(a.arg(0)), map, try a.arg(2).str())
            .map { obj(["originalId": s($0)]) } ?? .null
    },
]

// MARK: - the registry

let vectorAdapters: [String: [String: Adapter]] = [
    "setLoad": [
        "buildSetLoad": { a in
            let i = a.arg(0)
            let value = try i["typedValue"].num()
            let unit = try i["typedUnit"].str()
            let entry = try i["loadEntry"].str()
            let max = try i["maxTotalKg"].optNum()
            return outcome { () throws(LoadIntegrityError) in
                let r = try SetLoad.buildSetLoad(typedValue: value, rawTypedUnit: unit, rawLoadEntry: entry, maxTotalKg: max)
                return obj([
                    "load_kg": n(r.loadKg), "load_entry": s(r.loadEntry.rawValue),
                    "entered_load": n(r.enteredLoad), "entered_unit": s(r.enteredUnit?.rawValue),
                ])
            }
        },
        "isAcceptedAuthoredLoad": { a in
            let table: SetLoad.Table
            switch a.arg(1) {
            case .undefined: table = .sets
            default:
                guard let t = SetLoad.Table(rawValue: try a.arg(1).str()) else { throw AdapterError("bad table") }
                table = t
            }
            switch SetLoad.isAcceptedAuthoredLoad(try authoredFields(a.arg(0)), table: table) {
            case .ok: return obj(["ok": b(true)])
            case let .rejected(code, message): return obj(["ok": b(false), "code": s(code), "message": s(message)])
            }
        },
        "provenanceForTotal": { a in
            let total = try a.arg(0).num()
            let unit = try a.arg(1).unit()
            let entry = try a.arg(2).entry()
            return outcome { () throws(LoadIntegrityError) in
                let p = try SetLoad.provenanceForTotal(total, unit: unit, loadEntry: entry)
                return pair(p.enteredLoad, p.enteredUnit)
            }
        },
        "typedFromDraft": { a in
            let d = a.arg(0)
            let t = SetLoad.typedFromDraft(
                entryKg: try d["entryKg"].num(),
                enteredLoad: try d["enteredLoad"].optNum(),
                enteredUnit: try d["enteredUnit"].optUnit(),
                displayUnit: try a.arg(1).unit()
            )
            return obj(["value": n(t.value), "unit": s(t.unit.rawValue)])
        },
        "shownLoadValue": { a in
            n(SetLoad.shownLoadValue(try displayable(a.arg(0)), unit: try a.arg(1).unit()))
        },
        "typedLoadCandidates": { a in
            let c = SetLoad.typedLoadCandidates(try authoredFields(a.arg(0)))
            return obj(["lb": n(c.lb), "kg": n(c.kg)])
        },
        "solveTypedLoad": { a in
            solution(SetLoad.solveTypedLoad(try authoredFields(a.arg(0))))
        },
        "repairAuthoredLoad": { a in
            guard case let .object(fields) = a.arg(0) else { throw AdapterError("row is not an object") }
            _ = try authoredFields(a.arg(0)) // surface a decoding failure instead of defaulting
            let r = SetLoad.repairAuthoredLoad(DictRow(fields: fields))
            return obj([
                "row": .object(r.row.fields),
                "restored": b(r.restored),
                "was": obj(["entered_load": n(r.was.enteredLoad), "entered_unit": s(r.was.enteredUnit)]),
                "alternative": solution(r.alternative),
            ])
        },
        "constants": { _ in
            obj([
                "KG_PER_LB": n(SetLoad.kgPerLb),
                "MAX_LOAD_KG_COLUMN": n(SetLoad.maxLoadKgColumn),
                "MAX_ENTERED_LOAD": n(SetLoad.maxEnteredLoad),
                "LOAD_MISMATCH_MESSAGE": s(SetLoad.loadMismatchMessage),
                "REPAIR_GRID": obj(["lb": n(SetLoad.repairGrid[.lb]!), "kg": n(SetLoad.repairGrid[.kg]!)]),
            ])
        },
    ],
    "displayLoad": [
        "convertedLoadValue": { a in n(DisplayLoad.convertedLoadValue(try a.arg(0).num(), try a.arg(1).unit())) },
        "formatLoad": { a in
            s(DisplayLoad.formatLoad(try a.arg(0).num(), try a.arg(1).unit(), typed: try typedOpt(a.arg(2))))
        },
        "formatLoadWithUnit": { a in
            s(DisplayLoad.formatLoadWithUnit(try a.arg(0).num(), try a.arg(1).unit(), typed: try typedOpt(a.arg(2))))
        },
        "formatTyped": { a in s(DisplayLoad.formatTyped(try a.arg(0).num(), try a.arg(1).unit())) },
        "displayLoadNumber": { a in
            n(DisplayLoad.displayLoadNumber(try a.arg(0).num(), try a.arg(1).unit(), typed: try typedOpt(a.arg(2))))
        },
        "loadableDefault": { a in
            n(DisplayLoad.loadableDefault(try a.arg(0).num(), try a.arg(1).unit(), stepKg: try a.arg(2).num()))
        },
        "formatSetLoad": { a in s(DisplayLoad.formatSetLoad(try displayable(a.arg(0)), try a.arg(1).unit())) },
        "stageLoad": { a in
            let i = a.arg(0)
            let labelRaw = try i["label"].optStr()
            let label = try labelRaw.map { raw -> PlanRef.Label in
                guard let l = PlanRef.Label(rawValue: raw) else { throw AdapterError("bad label \(raw)") }
                return l
            }
            let r = DisplayLoad.stageLoad(
                unit: try i["unit"].unit(),
                stepKg: try i["stepKg"].num(),
                sourceEntryKg: try i["sourceEntryKg"].num(),
                origin: try typedValue(i["origin"]),
                label: label
            )
            var out: [String: JSValue] = ["entryKg": n(r.entryKg)]
            if let v = r.enteredLoad { out["enteredLoad"] = n(v) }
            if let u = r.enteredUnit { out["enteredUnit"] = s(u.rawValue) }
            if let p = r.planRef {
                out["planRef"] = obj(["label": s(p.label.rawValue), "value": n(p.value), "unit": s(p.unit.rawValue)])
            }
            return .object(out)
        },
        "formatPlanRef": { a in
            let r = a.arg(0)
            var ref: PlanRef? = nil
            switch r {
            case .null, .undefined: break
            default:
                guard let l = PlanRef.Label(rawValue: try r["label"].str()) else { throw AdapterError("bad label") }
                ref = PlanRef(label: l, value: try r["value"].num(), unit: try r["unit"].unit())
            }
            return s(DisplayLoad.formatPlanRef(ref, try a.arg(1).unit()))
        },
    ],
    "units": [
        "kgToLb": { a in n(Units.kgToLb(try a.arg(0).num())) },
        "lbToKg": { a in n(Units.lbToKg(try a.arg(0).num())) },
        "toDisplay": { a in n(Units.toDisplay(try a.arg(0).num(), try a.arg(1).unit())) },
        "toTypedDisplay": { a in n(Units.toTypedDisplay(try a.arg(0).num(), try a.arg(1).unit())) },
        "stagedDisplayLoad": { a in
            n(Units.stagedDisplayLoad(
                try a.arg(0).num(),
                enteredLoad: try a.arg(1).optNum(),
                enteredUnit: try a.arg(2).optUnit(),
                unit: try a.arg(3).unit()
            ))
        },
        "fromDisplay": { a in n(Units.fromDisplay(try a.arg(0).num(), try a.arg(1).unit())) },
        "toStoredKg": { a in n(Units.toStoredKg(try a.arg(0).num())) },
        "constants": { _ in obj(["KG_PER_LB": n(Units.kgPerLb), "MAX_BODYWEIGHT_KG": n(Units.maxBodyweightKg)]) },
    ],
    "loadEntry": [
        "isBodyweightEquipment": { a in b(LoadEntry.isBodyweightEquipment(try a.arg(0).optStr())) },
        "defaultLoadEntry": { a in
            s(LoadEntry.defaultLoadEntry(equipment: try a.arg(0).optStr(), name: try a.arg(1).str()).rawValue)
        },
        "resolveLoadEntry": { a in s(LoadEntry.resolveLoadEntry(try loadEntryInput(a.arg(0))).rawValue) },
        "offersLoadEntry": { a in b(LoadEntry.offersLoadEntry(try loadEntryInput(a.arg(0)))) },
        "totalKg": { a in n(LoadEntry.totalKg(try a.arg(0).num(), try a.arg(1).entry())) },
        "enteredKg": { a in n(LoadEntry.enteredKg(try a.arg(0).num(), try a.arg(1).entry())) },
    ],
    "plates": [
        "plateDisplayValue": { a in n(Plates.plateDisplayValue(try a.arg(0).num(), try a.arg(1).unit())) },
        "split": { a in
            let r = Plates.split(
                try a.arg(0).num(),
                barKg: try a.arg(1).num(),
                inventoryKg: try a.arg(2).arr().map { try $0.num() },
                unit: try a.arg(3).optUnit()
            )
            return obj([
                "plates": .array(r.plates.map { obj(["plate": n($0.plate), "count": n(Double($0.count))]) }),
                "perSideKg": n(r.perSideKg),
                "exact": b(r.exact),
                "achievedKg": n(r.achievedKg),
            ])
        },
    ],
    "corrections": [
        "isNoopCorrection": { a in
            let o = a.arg(0)
            let x = a.arg(1)
            let old = LoggedSetFacts(
                loadKg: try o["load_kg"].num(), reps: try o["reps"].int(),
                setType: try o["set_type"].setType(), rpe: try o["rpe"].optNum()
            )
            let next = Correction(
                loadKg: try x["load_kg"].num(), reps: try x["reps"].int(), setType: try x["set_type"].setType(),
                loadEntry: try x["load_entry"].optEntry(), enteredLoad: try x["entered_load"].optNum(),
                enteredUnit: try x["entered_unit"].optUnit(), rpe: try x["rpe"].optNum()
            )
            return b(Corrections.isNoopCorrection(old: old, next: next))
        },
    ],
    "sections": [
        "normalizeSection": { a in s(Sections.normalizeSection(try a.arg(0).optStr())) },
        "sectionRank": { a in n(Double(Sections.sectionRank(try a.arg(0).optStr()))) },
        "supersetRunIssues": { a in .array(Sections.supersetRunIssues(try vRows(a.arg(0))).map(s)) },
        "planEntries": { a in .array(Sections.planEntries(try vRows(a.arg(0))).map(vEntry)) },
        "planBlocks": { a in .array(Sections.planBlocks(try vRows(a.arg(0))).map(vBlock)) },
        "canonicalRowIds": { a in .array(Sections.canonicalRowIds(try vRows(a.arg(0))).map(s)) },
        "sectionUnit": { a in .array(Sections.sectionUnit(try vRows(a.arg(0)), try a.arg(1).str()).map(vRow)) },
        "entryBand": { a in vBand(Sections.entryBand(try vBlocks(a.arg(0)), try a.arg(1).str())) },
        "blockBand": { a in vBand(Sections.blockBand(try vBlocks(a.arg(0)), try a.arg(1).str())) },
        "moveBlock": { a in
            Sections.moveBlock(try vBlocks(a.arg(0)), try a.arg(1).str(), try a.arg(2).int()).map { .array($0.map(vBlock)) } ?? .null
        },
        "moveEntry": { a in
            Sections.moveEntry(try vBlocks(a.arg(0)), try a.arg(1).str(), try a.arg(2).int()).map { .array($0.map(vBlock)) } ?? .null
        },
    ],
    "sessionFocus": [
        "memberFinished": { a in b(SessionFocus.memberFinished(try member(a.arg(0)))) },
        "supersetRoundView": { a in
            var override: SupersetMember? = nil
            switch a.arg(2) {
            case .null, .undefined: break
            default:
                guard let m = SupersetMember(rawValue: try a.arg(2).int()) else { throw AdapterError("bad override") }
                override = m
            }
            guard let v = SessionFocus.supersetRoundView(try member(a.arg(0)), try member(a.arg(1)), nowOverride: override) else {
                return .null
            }
            return obj([
                "nowIndex": n(Double(v.nowIndex.rawValue)),
                "tail": b(v.tail),
                "states": .array([s(v.states.0.rawValue), s(v.states.1.rawValue)]),
                "roundIndex": n(Double(v.roundIndex)),
                "roundTotal": n(Double(v.roundTotal)),
            ])
        },
        "roundPlacement": { a in
            let partner: RoundCount?
            switch a.arg(1) {
            case .null, .undefined: partner = nil
            default: partner = try roundCount(a.arg(1))
            }
            return placement(SessionFocus.roundPlacement(mineProgress: try a.arg(0)["progress"].int(), partner: partner))
        },
        "circuitPlacement": { a in
            placement(SessionFocus.circuitPlacement(
                mineProgress: try a.arg(0)["progress"].int(),
                others: try a.arg(1).arr().map(roundCount)
            ))
        },
        "pinnedOverviewEntryKey": { a in
            s(SessionFocus.pinnedOverviewEntryKey(requestedKey: try a.arg(0).optStr(), correctedEntryKey: try a.arg(1).optStr()))
        },
        "transitionPresentation": { a in
            func presentation(_ v: JSValue) throws -> SessionPresentation {
                guard let p = SessionPresentation(rawValue: try v.str()) else { throw AdapterError("bad presentation") }
                return p
            }
            let r = SessionFocus.transitionPresentation(
                current: try presentation(a.arg(0)),
                next: try presentation(a.arg(1)),
                overviewSelection: try a.arg(2).optStr(),
                priorFocusKey: try a.arg(3).optStr()
            )
            return obj(["presentation": s(r.presentation.rawValue), "focusKey": s(r.focusKey)])
        },
    ],
    "rpe": [
        "constants": { _ in
            obj([
                "RPE_MIN": n(Rpe.min),
                "RPE_MAX": n(Rpe.max),
                "RPE_STEP": n(Rpe.step),
                "RPE_FLOOR_OFFERED": n(Rpe.floorOffered),
                "RPE_SCALE": .array(Rpe.scale.map(n)),
                "RPE_CHOICES": .array(Rpe.choices.map(n)),
                "SESSION_RPE_MIN": n(Double(Rpe.sessionMin)),
                "SESSION_RPE_MAX": n(Double(Rpe.sessionMax)),
                "SESSION_RPE_CHOICES": .array(Rpe.sessionChoices.map { n(Double($0)) }),
            ])
        },
    ],
    "e1rm": [
        "epleyE1rm": { a in n(E1rm.epleyE1rm(loadKg: try a.arg(0).num(), reps: try a.arg(1).int())) },
        "qualifiesForE1rm": { a in
            let x = a.arg(0)
            return b(E1rm.qualifiesForE1rm(setType: try x["set_type"].setType(), reps: try x["reps"].int(), loadKg: try x["load_kg"].num()))
        },
    ],
    "format": [
        "formatAuthoredLoad": { a in
            s(Format.formatAuthoredLoad(
                try a.arg(0).num(),
                loadEntry: try a.arg(1).optEntry(),
                enteredLoad: try a.arg(2).optNum(),
                enteredUnit: try a.arg(3).optUnit(),
                displayUnit: try a.arg(4).unit()
            ))
        },
        "formatPlate": { a in s(Format.formatPlate(try a.arg(0).num(), try a.arg(1).unit())) },
        "formatStoredTwin": { a in s(Format.formatStoredTwin(try a.arg(0).num(), try a.arg(1).unit())) },
    ],
    "entries": entriesAdapters,
    "sessionOrder": sessionOrderAdapters,
    "loadStyle": loadStyleAdapters,
    "setReceipt": setReceiptAdapters,
    "fuzzy": [
        "score": { a in n(Double(Fuzzy.score(try a.arg(0).str(), try a.arg(1).str()))) },
        "rank": { a in .array(Fuzzy.rank(try a.arg(0).arr().map { try $0.str() }, try a.arg(1).str()) { $0 }.map { s($0) }) },
    ],
    "settings": ["read": { a in try readSetting(try a.arg(0).str(), a.arg(1)) }],
]

// MARK: - settings

private func stored(_ v: JSValue) throws -> SettingJSON? {
    switch v {
    case .undefined: nil
    case .null: .null
    case let .bool(x): .bool(x)
    case let .number(x): .number(x)
    case let .string(x): .string(x)
    case let .array(x): .array(try x.map { try stored($0) ?? .null })
    case let .object(x): .object(try x.compactMapValues(stored))
    }
}

private func readSetting(_ key: String, _ raw: JSValue) throws -> JSValue {
    let raw = try stored(raw)
    func pair<V>(_ k: SettingKey<PerUnit<V>>, _ one: (V) -> JSValue) -> JSValue {
        let v = k.read(raw)
        return obj(["kg": one(v.kg), "lb": one(v.lb)])
    }
    func loads(_ k: SettingKey<PerUnit<[Double]>>) -> JSValue { pair(k) { .array($0.map { n($0) }) } }
    func load(_ k: SettingKey<PerUnit<Double>>) -> JSValue { pair(k) { n($0) } }
    func whole(_ k: SettingKey<Int>) -> JSValue { n(Double(k.read(raw))) }
    switch key {
    case "unit": return s(SettingKeys.unit.read(raw).rawValue)
    case "appearance": return s(SettingKeys.appearance.read(raw).rawValue)
    case "plates": return loads(SettingKeys.plates)
    case "bars": return loads(SettingKeys.bars)
    case "bar": return load(SettingKeys.bar)
    case "loadStepCoarse": return load(SettingKeys.loadStepCoarse)
    case "loadStepFine": return load(SettingKeys.loadStepFine)
    case "fallbackLoad": return load(SettingKeys.fallbackLoad)
    case "fallbackReps": return whole(SettingKeys.fallbackReps)
    case "defaultRest": return whole(SettingKeys.defaultRest)
    case "weekStartsOn": return whole(SettingKeys.weekStartsOn)
    case "autoStartRest": return b(SettingKeys.autoStartRest.read(raw))
    case "restSound": return b(SettingKeys.restSound.read(raw))
    default: throw AdapterError("no Swift setting \(key)")
    }
}
