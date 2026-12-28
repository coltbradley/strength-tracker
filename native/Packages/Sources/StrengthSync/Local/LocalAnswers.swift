// What the Record, Today and Program screens read from the local store, with
// this phone's log laid over it (ST-167).
//
// Each answer is one moment of the store. The log is read INSIDE that moment:
// a write acknowledged and pulled in between is then in the log's overlay, the
// rows or both, never in neither. Rows and log are joined by the client's own
// UUIDs, so both is still once.
//
// nil means "ask the way the app did before". A screen never shows part of an
// answer: every rule below that fails ends in nil, and so does every error.

import CoreBridge
import Foundation
import StrengthPresentation
import StrengthReads
import StrengthStore
import SyncedStore

/// The rows cannot answer this now.
private struct NotReady: Error {}

public struct LocalWeek: Equatable, Sendable {
    public var plan: TodayPlan
    /// Every day of the week, by day.
    public var prescriptions: [String: [ResolvedPrescription]]
}

public struct LocalRecord: Equatable, Sendable {
    /// Every session there is, newest first.
    public var sessions: [SessionSummary]
    /// By planned day.
    public var labels: [String: String]
    /// No e1RM is worked out here: they are laid in by `with(e1rms:)`.
    var lifts: [RecordIndexEntry]
    public var names: [String: String]

    /// The lifts with the server's e1RMs, for sessions this phone still counts.
    public func index(e1rms: [SessionE1rm]) -> RecordIndex {
        let newest = Dictionary(grouping: e1rms.sorted { $0.performedAt > $1.performedAt }, by: \.exerciseId)
        let entries = lifts.map { lift -> RecordIndexEntry in
            var e = lift
            let sessions = Set(e.sessions.map(\.id))
            e.e1rms = (newest[e.exerciseId] ?? []).filter { sessions.contains($0.sessionId) }
            return e
        }
        return RecordIndex(entries: entries, truncated: false)
    }
}

public struct LocalSession: Equatable, Sendable {
    public var sets: [LoggedSet]
    public var notes: [String: String]
    public var skips: [SessionSkipInsert]
    public var names: [String: String]
}

extension LocalSync {
    // MARK: The screens

    /// Planned days `from` through `to`, as `StrengthSync.week` answers them,
    /// and what is on each.
    public func week(from: String, to: String, saving cache: ReadCache? = nil) -> Cached<LocalWeek>? {
        let answer = moment([.plan, .training]) { r, _ -> (LocalWeek, [StoredExercise]) in
            let days = try r.planWorkouts(from: from, to: to)
            var rows: [String: [ResolvedPrescription]] = [:]
            for day in days {
                let found = try r.prescriptions(days: [day.id])
                // Counted without its exercise: a row whose exercise is not here
                // yet would be left out of the day without a word.
                guard found.count == day.exercise_count else { throw NotReady() }
                rows[day.id] = try found.map { try Self.same($0) }
            }
            let plan = TodayPlan(workouts: try days.map { try Self.same($0) },
                                 doneWorkoutIds: try r.doneDays(among: days.map(\.id)).sorted(), programNames: try r.programNames())
            return (LocalWeek(plan: plan, prescriptions: rows),
                    try r.exercises(Array(Set(rows.values.joined().map(\.exerciseId)))))
        }
        guard let answer else { return nil }
        if let cache { save(answer.value.0, SupabaseReads.weekKey(from, to), answer.value.1, asOf: answer.fetchedAt, in: cache) }
        return Cached(value: answer.value.0, fetchedAt: answer.fetchedAt, stale: answer.stale)
    }

    /// Every session, and every lift with the sessions it was done in.
    public func record() -> Cached<LocalRecord>? {
        moment([.training]) { r, mine in
            let gone = Self.gone(mine)
            let started = try r.present("sessions", among: mine.filter { $0.name == .insertSession }.compactMap(\.entityId))
            let log = mine.filter { m in
                // The server has the session, open, ended or discarded: its row speaks.
                if m.name == .insertSession, let id = m.entityId { return !started.contains(id) }
                // A discard the server refused did nothing.
                if m.name == .patchSession, m.state == .dead, let p = try? m.decodeArgs(SessionPatch.self) { return p.discardedAt == nil }
                return true
            }
            let sessions = SessionHistory.merged(try r.sessions(limit: .max).map { try Self.same($0) }, log: log, readAt: nil)

            let logged = mine.filter { $0.name == .logSet }
            let landed = try r.present("sets", among: logged.compactMap(\.entityId))
            var refs = try r.liveSetRefs().map {
                RecordSetRow(id: $0.id, exerciseId: $0.exercise_id, sessionId: $0.session_id, performedAt: $0.performed_at)
            }
            var onPhone = Set<String>()
            for m in logged {
                guard let s = try? m.decodeArgs(SetRow.self), !landed.contains(s.id) else { continue }
                refs.append(RecordSetRow(id: s.id, exerciseId: s.exerciseId, sessionId: s.sessionId, performedAt: s.performedAt))
                if m.state != .acked, !gone.sets.contains(s.id), !gone.sessions.contains(s.sessionId) { onPhone.insert(s.exerciseId) }
            }
            refs.removeAll { gone.sets.contains($0.id) || gone.sessions.contains($0.sessionId) }
            var lifts = Records.buildIndex(sets: refs, e1rms: [])
            for i in lifts.indices { lifts[i].onPhone = onPhone.contains(lifts[i].exerciseId) }

            let days = try r.days(Array(Set(sessions.compactMap(\.plannedWorkoutId))))
            return LocalRecord(sessions: sessions,
                               labels: Dictionary(uniqueKeysWithValues: days.map { ($0.id, DayTitle.of($0.label, index: $0.day_index)) }),
                               lifts: lifts, names: Self.names(try r.exercises(lifts.map(\.exerciseId))))
        }
    }

    /// One session's sets, notes and skips.
    public func session(_ id: String, identityMatches: Bool) -> Cached<LocalSession>? {
        moment([.training]) { r, mine in
            let here = mine.filter { $0.sessionId == id }
            guard try !r.present("sessions", among: [id]).isEmpty || here.contains(where: { $0.name == .insertSession }) else {
                throw NotReady()
            }
            let written = try self.log.forSession(id).filter { $0.name == .logSet }.compactMap(\.entityId)
            let sets = try SessionWrites.liveSets(self.log, sessionId: id, serverSets: try r.liveSets(session: id).map(Self.set),
                                                  identityMatches: identityMatches, serverVoids: try r.present("set_voids", among: written),
                                                  settled: try r.settled())
            var notes = try r.setNotes(sets.map(\.id))
            for m in here where m.name == .setNote {
                if let n = try? m.decodeArgs(SetNoteUpsert.self) { notes[n.setId] = n.note }
            }
            var skips = try r.skips(session: id).map { try Self.same($0) as SessionSkipInsert }
            for m in here where m.name == .insertSessionSkip {
                if let k = try? m.decodeArgs(SessionSkipInsert.self), !skips.contains(where: { $0.id == k.id }) { skips.append(k) }
            }
            let used = Set(sets.map(\.row.exerciseId) + skips.map(\.exerciseId))
            return LocalSession(sets: sets, notes: notes, skips: skips, names: Self.names(try r.exercises(Array(used))))
        }
    }

    // MARK: When there is an answer

    /// `read`'s answer from one moment of the rows, with the log's mutations
    /// they do not hold yet, or nil. `current`: what a write in no log must not
    /// have overtaken; a day's old name on a past session does no harm.
    private func moment<T>(_ current: [SyncedPart], _ read: (LocalReads, [Mutation]) throws -> T) -> Cached<T>? {
        guard !closed, !blind else { return nil }
        var stale: StaleReason? = online ? nil : .offline
        for part in SyncedPart.allCases {
            switch failures[part.rawValue] {
            case nil: break
            case .noAnswer: stale = .offline
            // Refused, signed out, or could not be saved: said today's way.
            default: return nil
            }
        }
        do {
            return try store.read { r in
                let groups = try r.groups(), behind = try r.behind()
                var asOf = Date.distantFuture
                for part in SyncedPart.allCases {
                    guard !current.contains(part) || behind[part.rawValue] == nil, let g = groups[part.rawValue], !g.rereading, !g.midRound,
                          let at = g.syncedAt.flatMap(ISOTime.date) else { throw NotReady() }
                    asOf = min(asOf, at)
                }
                let settled = try r.settled()
                let mine = try log.all().filter { !settled.contains($0.mutationId) }
                return Cached(value: try read(r, mine), fetchedAt: asOf, stale: stale)
            }
        } catch {
            if !(error is NotReady) { report(error) }
            return nil
        }
    }

    /// Sets voided and sessions discarded here, before the rows say so.
    private static func gone(_ mine: [Mutation]) -> (sets: Set<String>, sessions: Set<String>) {
        var sets = Set<String>(), sessions = Set<String>()
        for m in mine {
            if m.name == .voidSet, let id = m.entityId { sets.insert(id) }
            if m.name == .patchSession, m.state != .dead, let p = try? m.decodeArgs(SessionPatch.self), p.discardedAt != nil {
                sessions.insert(p.sessionId)
            }
        }
        return (sets, sessions)
    }

    /// The same row in the type the screens use: both have the server's names.
    private static func same<From: Encodable, To: Decodable>(_ row: From) throws -> To {
        try JSONDecoder().decode(To.self, from: JSONEncoder().encode(row))
    }

    /// By hand: `SetRow` insists on an `rpe` key, so that a read which left the
    /// column out is not taken for sets without one, and an encoded nil has none.
    private static func set(_ s: StoredSet) throws -> SetRow {
        guard let session = s.session_id, let exercise = s.exercise_id, let index = s.set_index, let type = s.set_type.flatMap(SetType.init),
              let kg = s.load_kg, let reps = s.reps, let at = s.performed_at else { throw NotReady() }
        return SetRow(id: s.id, sessionId: session, exerciseId: exercise, prescriptionId: s.prescription_id, setIndex: index, setType: type,
                      loadKg: kg, reps: reps, performedAt: at, restSecondsActual: s.rest_seconds_actual, loadEntry: s.load_entry,
                      enteredLoad: s.entered_load, enteredUnit: s.entered_unit, rpe: s.rpe, durationSeconds: s.duration_seconds)
    }

    private static func names(_ exercises: [StoredExercise]) -> [String: String] {
        Dictionary(uniqueKeysWithValues: exercises.compactMap { e in e.name.map { (e.id, $0) } })
    }

    /// The workout screen reads the server and then `ReadCache`, never this
    /// store. So the week leaves the plan there, where fetching it used to: a
    /// workout still opens with its plan offline, and a week this store cannot
    /// answer has a saved copy to fall back on. Never over a newer one.
    private func save(_ week: LocalWeek, _ key: String, _ exercises: [StoredExercise], asOf: Date, in cache: ReadCache) {
        let info = Dictionary(uniqueKeysWithValues: exercises.map { ($0.id, ExerciseInfo(id: $0.id, name: $0.name ?? "Exercise", equipment: $0.equipment)) })
        func put(_ key: String, _ value: some Encodable) {
            do {
                if let (_, at) = try cache.get(key), at >= asOf { return }
                try cache.put(key, try JSONEncoder().encode(value), at: asOf)
            } catch { report(error) }
        }
        put(key, week.plan)
        for (day, rows) in week.prescriptions {
            put(SupabaseReads.prescriptionsKey(day), rows)
            let ids = Set(rows.map(\.exerciseId)).sorted()
            if !ids.isEmpty { put(SupabaseReads.exercisesKey(ids), ids.compactMap { info[$0] }) }
        }
    }
}
