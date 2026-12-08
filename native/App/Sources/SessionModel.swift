// The live workout: entries built from the plan (ramps and supersets are
// adjacency, never tables), the session's live sets (server ∪ this log minus
// voids), and the writes (log, Fix last, finish) through the mutation log.

import Foundation
import Observation
import CoreBridge
import StrengthStore
import StrengthSync

/// One exercise as the lifter works it: consecutive prescriptions naming the
/// same exercise are a RAMP and become one entry with several brackets.
struct Entry: Identifiable, Equatable {
    var id: String
    var exerciseId: String
    var name: String
    var brackets: [ResolvedPrescription]
    var supersetGroup: Int?
    var section: String?
    var equipment: String?

    var plannedSets: Int { brackets.reduce(0) { $0 + max(0, $1.sets) } }
    var tracking: String { brackets.first?.tracking ?? "reps" }
    var isTick: Bool { tracking == "done" }
    var isTimed: Bool { tracking == "time" }

    /// The bracket the NEXT set falls in, given how many are already logged.
    func bracket(after logged: Int) -> ResolvedPrescription? {
        var cumulative = 0
        for b in brackets {
            cumulative += max(0, b.sets)
            if logged < cumulative { return b }
        }
        return brackets.last
    }
}

/// Builds entries from resolved prescriptions, in position order.
func buildEntries(_ rx: [ResolvedPrescription], equipment: [String: String?]) -> [Entry] {
    var out: [Entry] = []
    for p in rx.sorted(by: { $0.position < $1.position }) {
        if var last = out.last, last.exerciseId == p.exerciseId, last.supersetGroup == p.supersetGroup,
           last.section == p.section {
            last.brackets.append(p)
            out[out.count - 1] = last
        } else {
            out.append(Entry(id: p.id, exerciseId: p.exerciseId, name: p.exerciseName, brackets: [p],
                             supersetGroup: p.supersetGroup, section: p.section,
                             equipment: equipment[p.exerciseId] ?? nil))
        }
    }
    return out
}

/// What the lifter has staged for the next set of one entry.
struct Draft: Equatable {
    var load: String
    var reps: Int
    var rpe: Double?
    var durationSeconds: Int
    var setType: SetType
    var loadEntry: LoadEntryMode
    /// Where a staged number came from, quoted beside it ("plan 100 kg").
    var source: String?
    /// A typed pair this draft came from (a logged set, a plan, a unit
    /// switch). While the field still shows `carriedText`, THIS pair is what
    /// gets written, so a quoted conversion never becomes the stored number.
    var carried: TypedValue?
    var carriedText: String?

    /// What to write: the carried pair while untouched, else the field in `unit`.
    func typedForWrite(_ unit: LoadUnit) -> (value: Double, unit: LoadUnit)? {
        if let carried, load == carriedText { return (carried.value, carried.unit) }
        let text = load.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)
        guard let v = Double(text.isEmpty ? "0" : text) else { return nil }
        return (v, unit)
    }
}

/// How a typed pair reads in `unit`: as typed in its own unit, else a quote.
func shownText(_ t: TypedValue, in unit: LoadUnit) -> String {
    t.unit == unit ? jsNumberText(t.value) : jsNumberText(convertedLoadValue(t.unit == .kg ? t.value : t.value * kgPerLb, unit))
}

/// A plan number with no typed pair in this unit, staged as a loadable value
/// on the unit's step grid (5 lb / 2.5 kg; per hand 2.5 lb / 1 kg).
func stagedPlanValue(sideKg: Double, unit: LoadUnit, perSide: Bool) -> Double {
    let step: Double = unit == .kg ? (perSide ? 1 : 2.5) : (perSide ? 2.5 : 5)
    let v = toTypedDisplay(sideKg, unit)
    let onGrid = (v / step).rounded() * step
    return abs(onGrid - v) < 1e-9 ? v : (onGrid > 0 ? onGrid : v)
}

@MainActor @Observable
final class SessionModel {
    let session: ActiveSession
    let account: Account
    let rest: RestController

    var entries: [Entry] = []
    var sets: [LoggedSet] = []
    var serverSets: [SetRow] = []
    var drafts: [String: Draft] = [:]
    var openEntryId: String?
    var unit: LoadUnit
    var loading = true
    var asOf: Date?
    var stale: StaleReason?
    var error: String?
    /// Why LOG is refused right now (the session's sets could not be read).
    var blockedReason: String?
    /// Session-local per-side choice per exercise (not an account pref).
    var entryOverride: [String: LoadEntryMode] = [:]
    /// "Last time" per exercise (the previous session's run).
    var lastActuals: [String: LastActual] = [:]
    /// Entries skipped in THIS session (written as session_skips at Finish).
    var skips: [String: SkipRecord] = [:]
    /// The newest note on each set this phone wrote.
    var notes: [String: String] = [:]
    /// The End screen's set count, and whether the server confirmed it
    /// (nil until asked). Only a server-confirmed zero offers Discard.
    var endCount: SessionSetCount?
    /// The queued discard this screen is waiting on (its mutation id).
    var discardAttempt: String?
    /// What became of a discard that is not done yet (waiting, refused).
    var discardNotice: String?

    init(session: ActiveSession, account: Account, rest: RestController, deviceUnit: LoadUnit) {
        self.session = session
        self.account = account
        self.rest = rest
        // The unit for THIS session lives with the session, never in a pref.
        let stored = try? account.log.value(String.self, for: "session_unit:\(session.id)")
        unit = stored.flatMap(LoadUnit.init(rawValue:)) ?? deviceUnit
    }

    var identityMatches: Bool { account.worker.identityMatches() }

    func load() async {
        loading = true
        defer { loading = false }
        var rx: [ResolvedPrescription] = []
        if let pw = session.plannedWorkoutId, let r = await account.reads.prescriptions(plannedWorkoutId: pw) {
            rx = r.value
            asOf = r.fetchedAt
            stale = r.stale
        }
        let exerciseIds = Array(Set(rx.map(\.exerciseId)))
        var equipment: [String: String?] = [:]
        if let ex = await account.reads.exercises(ids: exerciseIds) {
            for e in ex.value { equipment[e.id] = e.equipment }
        }
        entries = buildEntries(rx, equipment: equipment)
        let extras = (try? account.log.value([ExtraExercise].self, for: "session_extras:\(session.id)")) ?? []
        for x in extras where !entries.contains(where: { $0.id == "extra:\(x.id)" }) {
            entries.append(Entry(id: "extra:\(x.id)", exerciseId: x.id, name: x.name, brackets: [], supersetGroup: nil,
                                 section: nil, equipment: x.equipment))
        }
        skips = (try? account.log.value([String: SkipRecord].self, for: "session_skips:\(session.id)")) ?? [:]
        let exerciseIdsForLast = Array(Set(entries.map(\.exerciseId)))
        if let last = await account.reads.lastActuals(exerciseIds: exerciseIdsForLast, excludingSession: session.id) {
            lastActuals = last.value
        }
        let read = await account.reads.sessionSets(sessionId: session.id)
        if let read { serverSets = read.value }
        blockedReason = try? SessionWrites.logBlockedReason(
            account.log, sessionId: session.id, serverReadFresh: read != nil && read?.stale == nil)
        refreshSets()
        claimOrphans()
        if openEntryId == nil { openEntryId = firstUnfinished()?.id ?? entries.first?.id }
    }

    func refreshSets() {
        sets = (try? SessionWrites.liveSets(account.log, sessionId: session.id, serverSets: serverSets,
                                            identityMatches: identityMatches)) ?? sets
        notes = (try? SessionWrites.localNotes(account.log, sessionId: session.id)) ?? notes
    }

    /// Every logged set must be visible somewhere: one whose exercise has no
    /// entry gets a fallback entry.
    private func claimOrphans() {
        let known = Set(entries.map(\.exerciseId))
        for s in sets where !known.contains(s.row.exerciseId) && !entries.contains(where: { $0.id == "extra:\(s.row.exerciseId)" }) {
            entries.append(Entry(id: "extra:\(s.row.exerciseId)", exerciseId: s.row.exerciseId, name: "Exercise",
                                 brackets: [], supersetGroup: nil, section: nil, equipment: nil))
        }
    }

    // MARK: per-entry reads

    func setsFor(_ e: Entry) -> [LoggedSet] {
        let ids = Set(e.brackets.map(\.id))
        let firstForExercise = entries.first { $0.exerciseId == e.exerciseId }?.id == e.id
        let rxIds = Set(entries.flatMap { $0.brackets.map(\.id) })
        return sets.filter { s in
            if let p = s.row.prescriptionId, ids.contains(p) { return true }
            // Unlinked or dangling sets are claimed by the first entry for their exercise.
            let unclaimed = s.row.prescriptionId == nil || !rxIds.contains(s.row.prescriptionId!)
            return firstForExercise && unclaimed && s.row.exerciseId == e.exerciseId
        }
    }

    /// Done, or skipped: a skipped member counts as finished (AGENTS superset
    /// rule). The rule is SessionFocus.memberFinished, through RoundMember.
    func isFinished(_ e: Entry) -> Bool { roundMember(e).finished }

    /// How far `e` has got, as the round maths counts it: sets logged against
    /// the plan's sets, and whether it is skipped for today.
    func roundMember(_ e: Entry) -> RoundMember {
        RoundMember(id: e.id, progress: setsFor(e).count, target: e.plannedSets,
                    skipped: skips[e.id]?.scope == .exercise)
    }

    /// The superset run `e` belongs to, as SupersetRounds counts it, and `e`'s
    /// place in it. A straight set is a run of one.
    func round(of e: Entry) -> (members: [RoundMember], mine: Int) {
        guard let i = entries.firstIndex(where: { $0.id == e.id }),
              let run = SupersetRounds.run(groups: entries.map(\.supersetGroup), at: i)
        else { return ([roundMember(e)], 0) }
        return (run.map { roundMember(entries[$0]) }, i - run.lowerBound)
    }

    func firstUnfinished() -> Entry? { entries.first { !isFinished($0) } }

    func loadEntryMode(_ e: Entry) -> LoadEntryMode {
        if let o = entryOverride[e.exerciseId] { return o }
        if let p = e.brackets.first?.loadEntry, let m = LoadEntryMode(rawValue: p) { return m }
        return defaultLoadEntry(equipment: e.equipment, name: e.name)
    }

    func offersPerSide(_ e: Entry) -> Bool {
        let eq = e.equipment?.lowercased()
        return entryOverride[e.exerciseId] != nil || e.brackets.contains { $0.loadEntry == "per_side" }
            || eq == "dumbbell" || eq == "kettlebells" || eq == "kettlebell"
    }

    /// Superset label (A1, A2…), or nil for a straight set. A label only:
    /// which member closes a round depends on what is skipped and logged, and
    /// is decided by SupersetRounds.logDecision, never by position.
    func supersetLabel(_ e: Entry) -> String? {
        guard let g = e.supersetGroup, let i = entries.firstIndex(where: { $0.id == e.id }),
              let run = SupersetRounds.run(groups: entries.map(\.supersetGroup), at: i)
        else { return nil }
        return SupersetRounds.label(group: g, position: i - run.lowerBound + 1)
    }

    // MARK: drafts

    func draft(for e: Entry) -> Draft {
        if let d = drafts[e.id] { return d }
        let logged = setsFor(e)
        let bracket = e.bracket(after: logged.count)
        let mode = loadEntryMode(e)
        var load = ""
        var source: String?
        var carried: TypedValue?
        // The last set carries forward only within its own bracket: a ramp's
        // next bracket stages its own plan (the warmup's 60 is not the top set).
        let sameBracket = logged.last.map { bracket == nil || $0.row.prescriptionId == bracket?.id } ?? false
        let carryFrom = sameBracket ? logged.last?.row : nil
        if let last = carryFrom, !e.isTick {
            if let el = last.enteredLoad, let eu = last.enteredUnit.flatMap(LoadUnit.init(rawValue:)),
               last.loadEntry == mode.rawValue {
                carried = TypedValue(value: el, unit: eu)
                load = shownText(carried!, in: unit)
            } else {
                let side = mode == .perSide ? last.loadKg / 2 : last.loadKg
                load = jsNumberText(toTypedDisplay(side, unit))
            }
        } else if let b = bracket, !e.isTick {
            if let entered = b.enteredLoad, let eu = b.enteredUnit.flatMap(LoadUnit.init(rawValue:)), eu == unit,
               (b.loadEntry ?? "total") == mode.rawValue, b.loadPctTm == nil {
                load = jsNumberText(entered)
            } else if let kg = b.resolvedLoadKg ?? b.loadKg {
                let side = mode == .perSide ? kg / 2 : kg
                load = jsNumberText(stagedPlanValue(sideKg: side, unit: unit, perSide: mode == .perSide))
                source = "plan \(formatLoadWithUnit(kg, unit, typed: b.enteredLoad.flatMap { v in b.enteredUnit.flatMap(LoadUnit.init(rawValue:)).map { TypedValue(value: v, unit: $0) } }))"
            }
        }
        let reps = carryFrom?.reps ?? bracket.map { $0.repsMax > 0 ? $0.repsMax : $0.repsMin } ?? 5
        return Draft(load: load, reps: e.isTimed ? 0 : max(reps, 0), rpe: nil,
                     durationSeconds: logged.last?.row.durationSeconds ?? 60,
                     setType: bracket?.setType ?? .working, loadEntry: mode, source: source,
                     carried: carried, carriedText: carried == nil ? nil : load)
    }

    func setUnit(_ u: LoadUnit) {
        // A staged number keeps the pair it was typed as; the new unit only quotes it.
        for (k, d) in drafts {
            guard let t = d.typedForWrite(unit), t.value > 0 else { continue }
            var next = d
            next.carried = TypedValue(value: t.value, unit: t.unit)
            next.load = shownText(next.carried!, in: u)
            next.carriedText = next.load
            drafts[k] = next
        }
        unit = u
        try? account.log.setValue(u.rawValue, for: "session_unit:\(session.id)")
    }

    // MARK: writes

    /// Log the next set of `e`. The set is durable (On this phone) when this returns true.
    @discardableResult
    func log(_ e: Entry, draft d: Draft) -> Bool {
        error = nil
        guard identityMatches else {
            error = "This workout belongs to a different account than the one signed in, so nothing was logged."
            return false
        }
        if let blockedReason {
            error = blockedReason
            return false
        }
        let logged = setsFor(e)
        let bracket = e.bracket(after: logged.count)
        let built: BuiltLoad
        do {
            if e.isTick {
                built = BuiltLoad(loadKg: 0, loadEntry: .total, enteredLoad: nil, enteredUnit: nil)
            } else {
                guard let typed = d.typedForWrite(unit) else {
                    error = "Enter the weight as a number."
                    return false
                }
                built = try buildSetLoad(typedValue: typed.value, typedUnit: typed.unit, loadEntry: d.loadEntry, maxTotalKg: 999)
            }
        } catch {
            self.error = error.localizedDescription
            return false
        }
        // Every round decision (who records a rest, whether rest starts, who is
        // next) is SessionFocus's, through SupersetRounds, from the counts
        // BEFORE this set (ST-147). A skipped member counts as finished.
        let run = round(of: e)
        let decision = SupersetRounds.logDecision(members: run.members, mine: run.mine)
        // The in-round gap is not a rest: a set logged while another member is
        // already ahead this round records null (AGENTS superset rule).
        let restBefore: Int? = decision.recordsRest ? rest.elapsed(sessionId: session.id) : nil
        let nextIndex = (sets.filter { $0.row.exerciseId == e.exerciseId }.map(\.row.setIndex).max() ?? -1) + 1
        let row = SetRow(
            id: UUID().uuidString.lowercased(), sessionId: session.id, exerciseId: e.exerciseId,
            prescriptionId: bracket?.id, setIndex: nextIndex, setType: d.setType, loadKg: built.loadKg,
            reps: (e.isTick || e.isTimed) ? 0 : d.reps, performedAt: ISOTime.string(Date()),
            restSecondsActual: restBefore, loadEntry: built.loadEntry.rawValue, enteredLoad: built.enteredLoad,
            enteredUnit: built.enteredUnit?.rawValue, rpe: e.isTick ? nil : d.rpe,
            durationSeconds: e.isTimed ? max(1, d.durationSeconds) : nil)
        do {
            try SessionWrites.logSet(account.log, row)
        } catch {
            self.error = error.localizedDescription
            return false
        }
        // The staged RPE clears after every log; load and reps carry forward.
        var next = d
        next.rpe = nil
        next.source = nil
        // Carry the staged numbers forward within a bracket; a new bracket stages its own plan.
        drafts[e.id] = e.bracket(after: logged.count + 1)?.id == bracket?.id ? next : nil
        // A set logged on a skipped exercise means it happened after all
        // (Session.tsx); the decision above already counted it as unskipped.
        if skips[e.id]?.scope == .exercise { unskip(e) }
        refreshSets()
        Task { await account.worker.flush() }

        if isFinished(e) { drafts[e.id] = nil }
        // Next: the member still owing this round, else the next round's
        // first; once the whole run is finished, the first unfinished entry.
        let upNext = decision.next.flatMap { id in entries.first { $0.id == id } } ?? firstUnfinished()
        if decision.startsRest {
            rest.start(sessionId: session.id, seconds: bracket?.restSeconds ?? defaultRest, exerciseName: e.name,
                       next: upNext.map { "\($0.name), set \(setsFor($0).count + 1)" })
        } else {
            // Mid-round: no rest, straight to the member who still owes it.
            rest.stop(cancelNotification: true)
        }
        openEntryId = upNext?.id ?? openEntryId
        return true
    }

    var defaultRest: Int = 120

    /// LAST SET is derived from the live sets (newest by performed_at, then
    /// set_index), never a held copy, so nothing targets a voided row.
    var lastSet: LoggedSet? { sets.last }

    /// The set's number within its exercise as the lifter counts it (1-based).
    func ordinal(of s: SetRow) -> Int {
        let same = sets.filter { $0.row.exerciseId == s.exerciseId }.map(\.row)
        return (same.firstIndex { $0.id == s.id } ?? same.count) + 1
    }

    func entryName(for exerciseId: String) -> String {
        entries.first { $0.exerciseId == exerciseId }?.name ?? "Exercise"
    }

    /// Fix last: a correction in the SET's own load convention.
    /// The unit and text a correction starts from: the set's own typed pair,
    /// else its stored kg total at two decimals (exact for numeric(6,2)).
    static func correctionPrefill(_ s: SetRow) -> (unit: LoadUnit, text: String) {
        let mode = LoadEntryMode(rawValue: s.loadEntry ?? "total") ?? .total
        if let el = s.enteredLoad, let u = s.enteredUnit.flatMap(LoadUnit.init(rawValue:)) {
            return (u, jsNumberText(el))
        }
        return (.kg, jsNumberText(toTypedDisplay(mode == .perSide ? s.loadKg / 2 : s.loadKg, .kg)))
    }

    func correct(_ original: SetRow, load: String, reps: Int, rpe: Double?, setType: SetType) -> Bool {
        error = nil
        let mode = LoadEntryMode(rawValue: original.loadEntry ?? "total") ?? .total
        let prefill = Self.correctionPrefill(original)
        do {
            let built: BuiltLoad
            if load == prefill.text {
                // The load was not touched: keep it exactly, so a reps- or
                // RPE-only fix never rewrites what was lifted.
                built = BuiltLoad(loadKg: original.loadKg, loadEntry: mode, enteredLoad: original.enteredLoad,
                                  enteredUnit: original.enteredUnit.flatMap(LoadUnit.init(rawValue:)))
            } else {
                let text = load.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)
                guard let typed = Double(text.isEmpty ? "0" : text) else {
                    error = "Enter the weight as a number."
                    return false
                }
                built = try buildSetLoad(typedValue: typed, typedUnit: prefill.unit, loadEntry: typed == 0 ? .total : mode,
                                         maxTotalKg: 999)
            }
            try SessionWrites.correct(account.log, original: original, built: built, reps: reps, setType: setType, rpe: rpe)
        } catch {
            self.error = error.localizedDescription
            return false
        }
        refreshSets()
        Task { await account.worker.flush() }
        return true
    }

    func addExtra(_ x: ExerciseInfo) {
        var extras = (try? account.log.value([ExtraExercise].self, for: "session_extras:\(session.id)")) ?? []
        if !extras.contains(where: { $0.id == x.id }) {
            extras.append(ExtraExercise(id: x.id, name: x.name, equipment: x.equipment))
            try? account.log.setValue(extras, for: "session_extras:\(session.id)")
        }
        if !entries.contains(where: { $0.exerciseId == x.id }) {
            entries.append(Entry(id: "extra:\(x.id)", exerciseId: x.id, name: x.name, brackets: [], supersetGroup: nil,
                                 section: nil, equipment: x.equipment))
        }
        openEntryId = entries.first { $0.exerciseId == x.id }?.id
    }

    // MARK: discard (ST-148)

    /// AGENTS "Empty session": a local zero is not proof (an adopted orphan
    /// whose server read failed looks exactly like one), so with nothing
    /// visible here the server is asked fresh; a cached or failed answer
    /// leaves the count unconfirmed and Discard is not offered.
    func confirmEmptiness() async {
        let local = sets.count
        var server: Int?
        if local == 0, let read = await account.reads.sessionSets(sessionId: session.id), read.stale == nil {
            server = read.value.count
        }
        endCount = SessionWrites.resolveSessionSetCount(local: local, server: server)
    }

    /// Discard this session: queued, then flushed, then read back from the
    /// log. Nothing claims "discarded" until the server took it; Postgres
    /// refuses a session with sets (23514) and the session then stays open.
    func discard() async -> DiscardOutcome? {
        error = nil
        discardNotice = nil
        guard identityMatches else {
            error = "This workout belongs to a different account than the one signed in, so it was not discarded."
            return nil
        }
        guard endCount?.confirmedEmpty == true, discardAttempt == nil else { return nil }
        do {
            discardAttempt = try SessionWrites.discard(account.log, sessionId: session.id).mutationId
        } catch {
            self.error = error.localizedDescription
            return nil
        }
        await account.worker.flush()
        return resolveDiscard()
    }

    /// What the queued discard has come to; the End screen asks again on every
    /// log change while it waits.
    @discardableResult
    func resolveDiscard() -> DiscardOutcome? {
        guard let id = discardAttempt, let outcome = try? SessionWrites.discardOutcome(account.log, mutationId: id)
        else { return nil }
        switch outcome {
        case .discarded:
            discardAttempt = nil
            discardNotice = nil
            rest.stop(cancelNotification: true)
        case .queued:
            discardNotice = "Discard is waiting to sync. The session stays open until the server confirms it."
        case .refused(let hasSets, _):
            discardAttempt = nil
            // No longer an empty session (or not one we can discard): End only.
            endCount = nil
            discardNotice = hasSets
                ? "A set from another device reached this session first. The workout is staying in your history, so end the session instead."
                : "The server refused this discard. The session is still open; check Sync status for details."
        }
        return outcome
    }

    func finish(sessionRpe: Double?) -> Bool {
        do {
            // One row per entry STILL skipped when Finish is tapped (End.tsx).
            let rows = skips.values.sorted { $0.exerciseId < $1.exerciseId }.map {
                SessionSkipInsert(sessionId: session.id, prescriptionId: $0.prescriptionId, exerciseId: $0.exerciseId,
                                  scope: $0.scope, reason: $0.reason)
            }
            try SessionWrites.finish(account.log, sessionId: session.id, endedAt: Date(), sessionRpe: sessionRpe, skips: rows)
        } catch {
            self.error = error.localizedDescription
            return false
        }
        rest.stop(cancelNotification: true)
        Task { await account.worker.flush() }
        return true
    }
}

/// A skip held on this phone until Finish writes it.
struct SkipRecord: Codable, Equatable {
    var exerciseId: String
    var prescriptionId: String?
    var scope: SessionSkipInsert.Scope
    var reason: String?
}

extension SessionModel {
    func skip(_ e: Entry, scope: SessionSkipInsert.Scope, reason: String?) {
        let trimmed = reason?.trimmingCharacters(in: .whitespacesAndNewlines)
        skips[e.id] = SkipRecord(exerciseId: e.exerciseId, prescriptionId: e.brackets.first?.id, scope: scope,
                                 reason: (trimmed?.isEmpty ?? true) ? nil : String(trimmed!.prefix(200)))
        persistSkips()
        // Skipping the open member moves to whoever is NOW in its superset
        // (SessionFocus, through SupersetRounds), else the first unfinished entry.
        if scope == .exercise, openEntryId == e.id {
            openEntryId = SupersetRounds.now(round(of: e).members) ?? firstUnfinished()?.id ?? e.id
        }
    }

    func unskip(_ e: Entry) {
        skips[e.id] = nil
        persistSkips()
    }

    private func persistSkips() {
        try? account.log.setValue(skips, for: "session_skips:\(session.id)")
    }

    /// Note on the LAST set (the Note target is derived from the live sets).
    func saveNote(_ text: String, on set: SetRow) -> Bool {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return false }
        do {
            try SessionWrites.setNote(account.log, sessionId: session.id, setId: set.id, note: String(t.prefix(500)))
        } catch {
            self.error = error.localizedDescription
            return false
        }
        refreshSets()
        Task { await account.worker.flush() }
        return true
    }

    /// "Last time · 60 kg × 8, 8, 6", in this entry's convention (Session.tsx lastTime).
    func lastTimeText(_ e: Entry) -> String? {
        guard let a = lastActuals[e.exerciseId] else { return nil }
        let mode = loadEntryMode(e)
        func shown(_ s: SetRow) -> String {
            let typedHere = s.enteredLoad != nil && s.enteredUnit == unit.rawValue && (s.loadEntry ?? nil) == mode.rawValue
            let kg = mode == .perSide ? s.loadKg / 2 : s.loadKg
            let value = formatLoad(kg, unit, typed: typedHere ? TypedValue(value: s.enteredLoad!, unit: unit) : nil)
            return "\(value) \(unit.rawValue)\(mode == .perSide ? "/side" : "")"
        }
        if e.isTick { return nil }
        if a.run.allSatisfy({ $0.loadKg == 0 }) { return "Last time · \(a.run.map { "\($0.reps)" }.joined(separator: ", ")) reps" }
        let run = a.run.isEmpty ? [a.top] : a.run
        let same = run.allSatisfy { $0.loadKg == run[0].loadKg }
        let body = same ? "\(shown(run[0])) × \(run.map { "\($0.reps)" }.joined(separator: ", "))"
            : run.map { "\(shown($0)) × \($0.reps)" }.joined(separator: " · ")
        return "Last time · \(body)"
    }

    /// The staged total in kg, for the load picture (presentation only).
    func stagedTotalKg(_ e: Entry) -> Double? {
        let d = draft(for: e)
        guard let t = d.typedForWrite(unit), let b = try? buildSetLoad(typedValue: t.value, typedUnit: t.unit, loadEntry: d.loadEntry)
        else { return nil }
        return b.loadKg
    }

    var isBarbell: (Entry) -> Bool {
        { ($0.equipment ?? "").lowercased() == "barbell" }
    }

    /// Bar and plates on hand for this unit (the PWA's device defaults).
    var barKg: Double { unit == .kg ? 20 : 45 * kgPerLb }
    var plateInventory: [Double] {
        unit == .kg ? [25, 20, 15, 10, 5, 2.5, 1.25] : [45, 35, 25, 10, 5, 2.5].map { $0 * kgPerLb }
    }
}

/// An exercise added mid-session (session-local; it becomes real only through its sets).
struct ExtraExercise: Codable, Equatable {
    var id: String
    var name: String
    var equipment: String?
}
