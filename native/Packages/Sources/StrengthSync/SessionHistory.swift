// The whole session history, a page at a time (ST-155), and what a finished
// session holds besides its sets: skips, set notes and what its plan asked for.

import CoreBridge
import Foundation
import StrengthPresentation
import StrengthStore

/// The pages read so far. Pages are cut on (started_at, id), so two sessions
/// that started at the same instant are never lost at a page's edge.
public struct SessionHistory: Equatable, Sendable {
    public static let pageSize = 60

    private(set) var first: [SessionSummary] = []
    private(set) var older: [SessionSummary] = []
    /// The server has nothing older than what is held.
    public private(set) var complete = false

    public init() {}

    /// Every session there is: nothing older is left to ask for.
    public init(whole: [SessionSummary]) {
        first = whole
        complete = true
    }

    public var sessions: [SessionSummary] {
        var seen = Set<String>()
        return (first + older).filter { seen.insert($0.id).inserted }
    }

    /// The row the next page starts after.
    public var cursor: SessionSummary? { older.last ?? first.last }

    /// The newest page, read again. Older pages stay only while they still
    /// start where this page ends; otherwise a session would fall between them.
    public mutating func refresh(_ page: [SessionSummary]) {
        let sameEdge = page.last?.id == first.last?.id && page.last?.startedAt == first.last?.startedAt
        first = page
        if !sameEdge || older.isEmpty {
            older = []
            complete = page.count < Self.pageSize
        }
    }

    /// The page read after `cursor`; one read for an edge that has since moved is dropped.
    public mutating func append(_ page: [SessionSummary], after: SessionSummary) {
        guard after.id == cursor?.id else { return }
        older += page
        complete = page.count < Self.pageSize
    }

    /// Server sessions, plus the ones this phone started that have not reached
    /// it, minus the ones discarded here. An unsent session is older than the
    /// loaded pages only if it says so, and sorts by its own start.
    /// `readAt`: when the newest page was read (nil: never). It may be a saved
    /// copy, so a session that reached the server after it is still added.
    public static func merged(_ server: [SessionSummary], log: [Mutation], readAt: Date?) -> [SessionSummary] {
        var byId = Dictionary(server.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for m in log where m.name == .insertSession {
            guard let s = try? m.decodeArgs(SessionInsert.self), byId[s.id] == nil, m.mayBeMissing(from: readAt) else { continue }
            byId[s.id] = SessionSummary(id: s.id, plannedWorkoutId: s.plannedWorkoutId, startedAt: s.startedAt,
                                        endedAt: nil, sessionRpe: nil)
        }
        for m in log where m.name == .patchSession {
            guard let p = try? m.decodeArgs(SessionPatch.self) else { continue }
            guard p.discardedAt == nil else { byId[p.sessionId] = nil; continue }
            guard var held = byId[p.sessionId] else { continue }
            held.endedAt = held.endedAt ?? p.endedAt
            held.sessionRpe = held.sessionRpe ?? p.sessionRpe
            held.notes = held.notes ?? p.notes
            byId[p.sessionId] = held
        }
        let dated: [(row: SessionSummary, start: Date)] = byId.values.map { row in
            (row: row, start: ISOTime.date(row.startedAt) ?? Date.distantPast)
        }
        let newestFirst = dated.sorted { a, b in
            if a.start != b.start { return a.start > b.start }
            return a.row.id > b.row.id
        }
        return newestFirst.map { $0.row }
    }

    /// Planned days whose session this phone finished and the plan read at
    /// `readAt` cannot know yet. A finish the server refused is not one, nor is
    /// a session discarded here; once a later read is in, its word counts, so a
    /// day whose session went elsewhere can be started again.
    public static func finishedDays(_ log: [Mutation], readAt: Date?) -> Set<String> {
        var days: [String: String] = [:], ended: Set<String> = []
        for m in log where m.name == .insertSession && m.state != .dead {
            if let s = try? m.decodeArgs(SessionInsert.self) { days[s.id] = s.plannedWorkoutId }
        }
        for m in log where m.name == .patchSession && m.state != .dead {
            guard let p = try? m.decodeArgs(SessionPatch.self) else { continue }
            if p.discardedAt != nil { days[p.sessionId] = nil }
            if p.endedAt != nil, m.mayBeMissing(from: readAt) { ended.insert(p.sessionId) }
        }
        return Set(days.filter { ended.contains($0.key) }.values)
    }

    /// The finished session of a planned day: the newest, when it was done twice.
    public static func finished(_ plannedWorkoutId: String, in sessions: [SessionSummary]) -> SessionSummary? {
        sessions.filter { $0.plannedWorkoutId == plannedWorkoutId && $0.endedAt != nil }
            .max { (ISOTime.date($0.startedAt) ?? .distantPast) < (ISOTime.date($1.startedAt) ?? .distantPast) }
    }
}

public extension SessionSummary {
    /// Whole minutes from start to end; nil while open, or when a time cannot be read.
    var minutes: Int? {
        guard let from = ISOTime.date(startedAt), let to = endedAt.flatMap(ISOTime.date), to >= from else { return nil }
        return Int(to.timeIntervalSince(from) / 60)
    }
}

extension Mutation {
    /// Whether a server read made at `readAt` can lack this write: it is not
    /// confirmed, or it was confirmed about then or later. The slack covers a
    /// read already on its way when the write landed.
    func mayBeMissing(from readAt: Date?) -> Bool {
        guard state == .acked else { return true }
        guard let readAt, let at = ackedAt.flatMap(ISOTime.date) else { return readAt == nil }
        return at > readAt.addingTimeInterval(-15)
    }
}

public struct SetNote: Codable, Equatable, Sendable {
    public var setId: String
    public var note: String
    enum CodingKeys: String, CodingKey { case note, setId = "set_id" }
    public init(setId: String, note: String) {
        self.setId = setId
        self.note = note
    }
}

/// One prescription as a session answered it, from `v_adherence`: the load is
/// the one planned for that day, a percentage of that day's training max included.
public struct PlannedRow: Codable, Equatable, Sendable {
    public var prescriptionId: String
    public var exerciseId: String
    public var repsMin: Int
    public var repsMax: Int
    public var loadKg: Double?
    public var loadEntry: String?
    public var enteredLoad: Double?
    public var enteredUnit: String?
    public var loggedEntry: String?
    /// From the prescription itself; the view does not carry them.
    public var sets: Int?
    public var tracking: String?
    enum CodingKeys: String, CodingKey {
        case sets, tracking
        case prescriptionId = "prescription_id", exerciseId = "exercise_id", repsMin = "reps_min", repsMax = "reps_max"
        case loadKg = "prescribed_load_kg", loadEntry = "prescribed_load_entry", enteredLoad = "prescribed_entered_load"
        case enteredUnit = "prescribed_entered_unit", loggedEntry = "actual_load_entry"
    }

    /// One a prescription, in the order they were first answered.
    static func lifts(_ rows: [PlannedRow]) -> [AskedLift] {
        var order: [String] = []
        var by: [String: [PlannedRow]] = [:]
        for r in rows {
            if by[r.prescriptionId] == nil { order.append(r.prescriptionId) }
            by[r.prescriptionId, default: []].append(r)
        }
        return order.compactMap { id in
            guard let all = by[id], let r = all.first else { return nil }
            // One side says "per hand" and the other says nothing: the numbers may be on different scales.
            let isUnclear = all.contains { ($0.loadEntry == "per_side" && $0.loggedEntry == nil) || ($0.loadEntry == nil && $0.loggedEntry == "per_side") }
            let load = r.loadKg.map { WrittenSet(kg: $0, entry: r.loadEntry, enteredLoad: r.enteredLoad, enteredUnit: r.enteredUnit, reps: 0) }
            return AskedLift(id: id, exerciseId: r.exerciseId, sets: r.sets, repsMin: r.repsMin, repsMax: r.repsMax,
                               tracking: r.tracking, load: load, isLoadUnclear: isUnclear)
        }
    }
}

public extension RecordSet {
    /// nil when its time cannot be read.
    init?(_ s: SetRow, receipt: SetReceipt = .saved) {
        guard let at = ISOTime.date(s.performedAt) else { return nil }
        self.init(id: s.id, sessionId: s.sessionId, exerciseId: s.exerciseId, at: at, type: s.setType,
                  set: WrittenSet(kg: s.loadKg, entry: s.loadEntry, enteredLoad: s.enteredLoad, enteredUnit: s.enteredUnit, reps: s.reps,
                                  seconds: s.durationSeconds),
                  rpe: s.rpe, unsaved: receipt == .saved ? nil : receipt.label)
    }
}

public extension SupabaseReads {
    /// One session, for a page opened by its id.
    func session(id: String) async -> Cached<[SessionSummary]>? {
        await cached("session", "session:\(id)") {
            try decode([SessionSummary].self, try await get("sessions", [
                ("select", "id,planned_workout_id,started_at,ended_at,session_rpe,notes"), ("id", "eq.\(id)"), ("discarded_at", "is.null"),
            ]))
        }
    }

    /// What the plan asked for, for the sets this session logged against it.
    func planned(sessionId: String) async -> Cached<[AskedLift]>? {
        let answer: Cached<[PlannedRow]>? = await cached("session_planned", "planned:\(sessionId)") {
            var rows = try decode([PlannedRow].self, try await get("v_adherence", [
                ("select", "prescription_id,exercise_id,reps_min,reps_max,prescribed_load_kg,prescribed_load_entry,prescribed_entered_load,prescribed_entered_unit,actual_load_entry"),
                ("session_id", "eq.\(sessionId)"), ("order", "performed_at.asc,set_id.asc"),
            ]))
            guard !rows.isEmpty else { return [] }
            struct Asked: Decodable { var id: String; var sets: Int; var tracking: String? }
            let asked = try decode([Asked].self, try await get("prescriptions", [
                ("select", "id,sets,tracking"), ("id", Self.inList(Set(rows.map(\.prescriptionId)).sorted())),
            ]))
            let by = Dictionary(asked.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            for i in rows.indices {
                rows[i].sets = by[rows[i].prescriptionId]?.sets
                rows[i].tracking = by[rows[i].prescriptionId]?.tracking
            }
            return rows
        }
        return answer.map { Cached(value: PlannedRow.lifts($0.value), fetchedAt: $0.fetchedAt, stale: $0.stale) }
    }

    /// The page of sessions that started before `last` (the last row held).
    func sessions(before last: SessionSummary) async -> Cached<[SessionSummary]>? {
        await cached("older_sessions", "sessions-before:\(last.startedAt):\(last.id)") {
            try decode([SessionSummary].self, try await get("sessions", [
                ("select", "id,planned_workout_id,started_at,ended_at,session_rpe,notes"), ("discarded_at", "is.null"),
                ("or", "(started_at.lt.\"\(last.startedAt)\",and(started_at.eq.\"\(last.startedAt)\",id.lt.\(last.id)))"),
                ("order", "started_at.desc,id.desc"), ("limit", "\(SessionHistory.pageSize)"),
            ]))
        }
    }

    /// What the lifter skipped, as written at Finish.
    func skips(sessionId: String) async -> Cached<[SessionSkipInsert]>? {
        await cached("session_skips", "skips:\(sessionId)") {
            try decode([SessionSkipInsert].self, try await get("session_skips", [
                ("select", "id,session_id,prescription_id,exercise_id,scope,reason"), ("session_id", "eq.\(sessionId)"),
                ("order", "created_at.asc,id.asc"),
            ]))
        }
    }

    /// The notes on one session's sets, asked for in pieces a URL can hold.
    func setNotes(sessionId: String, setIds: [String]) async -> Cached<[SetNote]>? {
        guard !setIds.isEmpty else { return Cached(value: [], fetchedAt: Date(), stale: nil) }
        return await cached("set_notes", "set-notes:\(sessionId)") {
            var out: [SetNote] = []
            for start in stride(from: 0, to: setIds.count, by: 80) {
                out += try decode([SetNote].self, try await get("set_notes", [
                    ("select", "set_id,note"), ("set_id", Self.inList(Array(setIds[start..<min(start + 80, setIds.count)]))),
                ]))
            }
            return out
        }
    }
}
