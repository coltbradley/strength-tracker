// The live workout: entries built from the plan (ramps and supersets are
// adjacency, never tables), the session's live sets (server ∪ this log minus
// voids), and the writes (log, Fix last, finish) through the mutation log.

import Foundation
import Observation
import CoreBridge
import StrengthPresentation
import StrengthStore
import StrengthSync

/// One exercise as the lifter works it. What an entry IS (a ramp, which
/// sets are its, how far along it is, which prescription its next set
/// stamps) is StrengthCore's `Entries`, the port of entries.ts held to
/// vectors/entries.json (ST-149, ST-161): this struct carries the plan rows
/// the screens show, and every rule goes through `core`.
struct Entry: Identifiable, Equatable {
    var id: String
    var exerciseId: String
    var name: String
    var brackets: [ResolvedPrescription]
    var supersetGroup: Int?
    var section: String?
    var equipment: String?

    var tracking: String { brackets.first?.tracking ?? "reps" }
    var isTick: Bool { tracking == "done" }
    var isTimed: Bool { tracking == "time" }
    var isBodyweight: Bool { LoadEntry.isBodyweightEquipment(equipment) }

    /// StrengthCore's view of this entry.
    var core: ExerciseEntry<RxRow> {
        ExerciseEntry(key: id, exerciseId: exerciseId, name: name, brackets: brackets.map(RxRow.init))
    }
    /// The "of N": working sets, or the warmups when the plan asks only for warmups.
    var targetSets: Int { Int(Entries.targetSets(core)) }
    /// Prescribed warmups: their own count, never part of the target.
    var warmupSets: Int { Int(Entries.warmupSets(core)) }

    /// The prescription the (n+1)th set of `kind` stamps. Warmups and working
    /// sets walk their OWN brackets (Entries.bracketFor): one cursor for both
    /// is how a warmup took the first working bracket's link, for good, on an
    /// append-only table.
    func bracket(_ kind: BracketKind, after n: Int) -> ResolvedPrescription? {
        Entries.bracketFor(core, Double(n), kind).flatMap { row in brackets.first { $0.id == row.id } }
    }

}

/// A prescription row as StrengthCore's entry rules read it. A wrapper, not a
/// conformance: `ResolvedPrescription.setType`/`sets` are typed differently.
struct RxRow: EntryRow {
    var id: String
    var exerciseId: String
    var exerciseName: String
    var sets: Double
    var supersetGroup: Int?
    var setType: String?
    var section: String?

    init(_ rx: ResolvedPrescription) {
        id = rx.id
        exerciseId = rx.exerciseId
        exerciseName = rx.exerciseName
        sets = Double(rx.sets)
        supersetGroup = rx.supersetGroup
        setType = rx.setType?.rawValue
        section = rx.section
    }

    /// The iPhone declares no mid-session set-groups (an added exercise has no
    /// scheme), but StrengthCore's buildEntries can build one.
    init(declared d: DeclaredBracket) {
        id = d.id
        exerciseId = d.exerciseId
        exerciseName = d.exerciseName
        sets = d.sets
        supersetGroup = d.supersetGroup
        setType = d.setType
        section = d.section
    }
}

/// A logged set as StrengthCore's entry rules read it.
extension LoggedSet: @retroactive EntrySet {
    public var exerciseId: String { row.exerciseId }
    public var prescriptionId: String? { row.prescriptionId }
    public var setType: String? { row.setType.rawValue }
}

/// Entries from resolved prescriptions, in position order: consecutive rows
/// for the same exercise in the same superset group are one ramp
/// (Entries.groupRamps, as the PWA's session and Today preview group them).
func buildEntries(_ rx: [ResolvedPrescription], equipment: [String: String?]) -> [Entry] {
    let sorted = rx.sorted { $0.position < $1.position }
    var byId: [String: ResolvedPrescription] = [:]
    for r in sorted where byId[r.id] == nil { byId[r.id] = r }
    return Entries.groupRamps(sorted.map(RxRow.init)).map { group in
        let brackets = group.compactMap { byId[$0.id] }
        return Entry(id: group[0].id, exerciseId: group[0].exerciseId, name: group[0].exerciseName, brackets: brackets,
                     supersetGroup: group[0].supersetGroup, section: group[0].section,
                     equipment: equipment[group[0].exerciseId] ?? nil)
    }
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
    /// The number on screen is the lifter's own, not yet logged.
    var isTyped = false
    /// So are the reps.
    var repsAreSet = false
    /// And the seconds, by hand or by the clock.
    var secondsAreSet = false
    /// Some of it is the lifter's, and not only staged.
    var isOwn: Bool { isTyped || repsAreSet || secondsAreSet || rpe != nil }
    /// A typed pair this draft came from (a logged set, a plan, a unit
    /// switch). While the field still shows `carriedText`, THIS pair is what
    /// gets written, so a quoted conversion never becomes the stored number.
    var carried: TypedValue?
    var carriedText: String?

    /// The lifter's own number: from here it is what they typed, not the plan's.
    mutating func type(_ text: String) {
        guard text != load else { return }
        load = text
        isTyped = true
        source = nil
        carried = nil
        carriedText = nil
    }

    mutating func setReps(_ n: Int) {
        reps = n
        repsAreSet = true
    }

    mutating func setSeconds(_ n: Int) {
        durationSeconds = n
        secondsAreSet = true
    }

    /// What to write: the carried pair while untouched, else the field in `unit`.
    func typedForWrite(_ unit: LoadUnit) -> (value: Double, unit: LoadUnit)? {
        if let carried, load == carriedText { return (carried.value, carried.unit) }
        let text = load.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)
        guard let v = Double(text.isEmpty ? "0" : text) else { return nil }
        return (v, unit)
    }
}

/// What the lifter has entered on the finish, kept across a "Back" and on this phone until it is saved.
struct EndDraft: Codable, Equatable {
    var rpe: Double?
    var bodyweight = TypedWeighIn()
    var note = ""
}

/// How a typed pair reads in `unit`: as typed in its own unit, else a quote.
func shownText(_ t: TypedValue, in unit: LoadUnit) -> String {
    t.unit == unit ? jsNumberText(t.value) : jsNumberText(convertedLoadValue(t.unit == .kg ? t.value : t.value * kgPerLb, unit))
}

/// A plan number with no typed pair in this unit, staged as a loadable value
/// on the exercise's step grid (LoadPresentation.stepKg: the lifter's own step,
/// else 5 lb / 2.5 kg, per hand 2.5 lb / 1 kg).
func stagedPlanValue(sideKg: Double, unit: LoadUnit, stepKg: Double) -> Double {
    let step = Plates.plateDisplayValue(stepKg, unit)
    let v = toTypedDisplay(sideKg, unit)
    guard step > 0 else { return v }
    let onGrid = ((v / step).rounded() * step * 100).rounded() / 100
    return abs(onGrid - v) < 1e-9 ? v : (onGrid > 0 ? onGrid : v)
}

@MainActor @Observable
final class SessionModel: FixableSession {
    let session: ActiveSession
    let account: Account
    let rest: RestController

    var entries: [Entry] = []
    var sets: [LoggedSet] = []
    var serverSets: [SetRow] = []
    /// This phone's changes the server had before `serverSets` was read: a set
    /// among them that is not in it was fixed or removed on another device.
    private var settled: Set<String> = []
    private var isReadingAgain = false
    var drafts: [String: Draft] = [:]
    var openEntryId: String?
    var unit: LoadUnit
    var loading = true
    /// The first reads have answered or failed. The plan is on screen before
    /// that, but LOG waits: the sets decide `set_index`, and the equipment
    /// decides whether a number is one hand's.
    private(set) var ready = false
    var asOf: Date?
    var stale: StaleReason?
    var error: String?
    /// Why LOG is refused right now (the session's sets could not be read).
    var blockedReason: String?
    /// The lifter's per-exercise prefs (ExercisePref, synced through the
    /// account's log): read on load and after each change made here.
    var prefs: [String: ExercisePref] = [:]
    /// This phone's settings, for the gym inventory (device-local).
    var settings = DeviceSettings()
    /// "Last time" per exercise (the previous session's run).
    var lastActuals: [String: LastActual] = [:]
    /// What each lift is read against; none for one that could not be read.
    private var past = WorkoutPast()
    private var readingHistory: Set<String> = []
    /// Lifts whose past was asked for and answered, with something or with nothing.
    private var askedHistory: Set<String> = []
    /// The other sessions of this day of the plan have been asked for.
    private var knowsSameWorkout = false
    private let isOnline: @MainActor () -> Bool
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
    var end = EndDraft()

    /// Notes on sets another device logged, and whether they have been read.
    private var serverNotes: [String: String] = [:]
    private(set) var knowsServerNotes = false
    private var tapLock = TapLock()
    /// The hold being timed now.
    private var hold: HoldClock?
    /// What the lifter said the next set of an entry is.
    private var chosenKinds: [String: BracketKind] = [:]

    init(session: ActiveSession, account: Account, rest: RestController, deviceUnit: LoadUnit, isOnline: @escaping @MainActor () -> Bool) {
        self.session = session
        self.isOnline = isOnline
        self.account = account
        self.rest = rest
        // The unit for THIS session lives with the session, never in a pref.
        let stored = try? account.log.value(String.self, for: "session_unit:\(session.id)")
        unit = stored.flatMap(LoadUnit.init(rawValue:)) ?? deviceUnit
        if let kept = try? account.log.value(EndDraft.self, for: "session_end:\(session.id)") { end = kept }
        // Only read here: SwiftUI may make a model it never shows.
        if let kept = try? account.log.value(HoldClock.self, for: "session_hold:\(session.id)"), kept.isWorthKeeping(at: Date()) { hold = kept }
    }

    var identityMatches: Bool { account.worker.identityMatches() }

    /// The plan's rows in position order, as StrengthCore's entry rules read them.
    private var rxRows: [RxRow] = []
    private var rxById: [String: ResolvedPrescription] = [:]
    private var knownRxIds: Set<String> = []
    /// Names and equipment per exercise: the plan's, the extras', the sets'.
    private var exerciseInfo: [String: ExerciseInfo] = [:]
    /// Exercises added mid-session (session-local until they have sets).
    private var extras: [ExtraExercise] = []
    /// The workout as the plan has it, stand-ins beside their lift. `entries` is today's order of it.
    private var planned: [Entry] = []
    /// Today's order as entry ids, once it was changed. This session's, on this phone: never synced, never the plan's.
    private var order: [String]?
    /// Lifts put off since the last set.
    private var putOff: Set<String> = []
    /// Counts the changes of order, for what is felt.
    private(set) var orderChanges = 0
    private var planLoaded = false
    /// The day's plan could be read neither from the server nor from this phone.
    private(set) var isPlanMissing = false

    /// The reads go together, and the plan shows as soon as it is here: in
    /// turn, each with its own time limit, they held the screen blank for a
    /// minute on a weak connection.
    func load() async {
        loading = true
        defer { loading = false }
        if let hold { rest.announce(hold, sound: settings[SettingKeys.restSound]) }
        prefs = account.prefs.state().prefs
        extras = (try? account.log.value([ExtraExercise].self, for: "session_extras:\(session.id)")) ?? []
        for x in extras { exerciseInfo[x.id] = ExerciseInfo(id: x.id, name: x.name, equipment: x.equipment) }
        skips = (try? account.log.value([String: SkipRecord].self, for: "session_skips:\(session.id)")) ?? [:]
        order = (try? account.log.value([String].self, for: "session_order:\(session.id)")) ?? order
        let reads = account.reads, sessionId = session.id
        let sent = sentAlready
        async let setsRead = reads.sessionSets(sessionId: sessionId)

        var rx: [ResolvedPrescription] = []
        /// The entry opened here, and not by the lifter.
        var opening: String?
        if let pw = session.plannedWorkoutId {
            // What this phone has is shown at once; the read replaces it.
            if !planLoaded, let saved = reads.savedPrescriptions(plannedWorkoutId: pw) {
                show(saved.value)
                opening = openFirst()
            }
            let r = await reads.prescriptions(plannedWorkoutId: pw)
            rx = r?.value ?? []
            asOf = r?.fetchedAt
            stale = r?.stale
            isPlanMissing = r == nil
        }
        show(rx)
        // The plan read may not hold what was opened from the saved one.
        if let id = openEntryId, id == opening || !entries.contains(where: { $0.id == id }) { openEntryId = nil }
        opening = openFirst()

        let planned = Array(Set(rx.map(\.exerciseId) + extras.map(\.id)))
        async let infoRead = Self.exercises(planned, reads)
        async let lastRead = Self.lastActuals(planned, reads, excluding: sessionId)
        take(await setsRead, sent: sent)
        let info = await infoRead, last = await lastRead
        for e in info { exerciseInfo[e.id] = e }
        lastActuals.merge(last) { $1 }
        refreshSets()
        // An exercise only the sets know, so an entry built for orphan sets is
        // named (Entries.buildEntries).
        await nameOthers(than: Set(planned))
        // The sets can say the first exercise is already done, unless the lifter has moved on.
        if openEntryId == opening { openEntryId = toOpen ?? openEntryId ?? entries.first?.id }
        // The plan changed under a hold: nothing on screen could stop its clock.
        if let id = hold?.entryId, !isPlanMissing, !entries.contains(where: { $0.id == id }) { setHold(nil) }
        ready = true
        readHistories()
        await readServerNotes()
    }

    /// Put the day's plan on screen.
    private func show(_ rx: [ResolvedPrescription]) {
        let sorted = rx.sorted { $0.position < $1.position }
        rxRows = sorted.map(RxRow.init)
        rxById = Dictionary(sorted.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        knownRxIds = Set(rxRows.map(\.id))
        planLoaded = true
        refreshSets()
    }

    /// Open the first entry with work left, if none is open: which one it was.
    private func openFirst() -> String? {
        guard openEntryId == nil else { return nil }
        openEntryId = toOpen ?? entries.first?.id
        return openEntryId
    }

    /// The lift being held, whose clock would otherwise run out of sight, else the first with work left.
    private var toOpen: String? { entries.first { $0.id == hold?.entryId }?.id ?? firstUnfinished()?.id }

    private var sentAlready: Set<String> { Set((try? account.log.ackedIds()) ?? []) }

    /// `sent`: what the server had been given before it was asked.
    private func take(_ read: Cached<[SetRow]>?, sent: Set<String>) {
        if let read { serverSets = read.value }
        let isFresh = read != nil && read?.stale == nil
        if isFresh { settled = sent }
        blockedReason = try? SessionWrites.logBlockedReason(account.log, sessionId: session.id, serverReadFresh: isFresh)
    }

    /// Ask for this session's sets again: no pull runs while a workout is open,
    /// so the synced rows cannot say what another device did to it. What the
    /// lifter entered, the open lift and the rest stay as they are; a set being
    /// fixed that has changed is refused at Save, as ever.
    func readSetsAgain() async {
        guard ready, !isReadingAgain else { return }
        isReadingAgain = true
        defer { isReadingAgain = false }
        let sent = sentAlready
        // A saved copy says nothing new.
        guard let read = await account.reads.sessionSets(sessionId: session.id), read.stale == nil else { return }
        let slots = Dictionary(entries.map { ($0.id, slot($0)) }, uniquingKeysWith: { a, _ in a })
        let others = foreignSets
        take(read, sent: sent)
        let isSame = others == foreignSets
        // The note of a set not seen before is not known until it is read.
        if !isSame { knowsServerNotes = false }
        refreshSets()
        for e in entries {
            guard let was = slots[e.id] else { continue }
            switch StagedNumbers.after(was: was, now: slot(e), isOwn: drafts[e.id]?.isOwn == true || holdStart(e) != nil) {
            case .keep: break
            case .keepAs(let kind): chosenKinds[e.id] = kind
            case .drop: drafts[e.id] = nil
            }
        }
        if !entries.contains(where: { $0.id == openEntryId }) {
            openEntryId = nil
            _ = openFirst()
        }
        guard !isSame else { return }
        await nameOthers(than: Set(exerciseInfo.keys))
        await readServerNotes()
    }

    private func slot(_ e: Entry) -> NextSlot { NextSlot(kind: nextKind(e), bracketId: nextBracket(e)?.id) }

    /// The exercises only the sets know.
    private func nameOthers(than known: Set<String>) async {
        let others = Array(Set(sets.map(\.row.exerciseId)).subtracting(known))
        guard !others.isEmpty else { return }
        let info = await Self.exercises(others, account.reads)
        let last = await Self.lastActuals(others, account.reads, excluding: session.id)
        for e in info { exerciseInfo[e.id] = e }
        lastActuals.merge(last) { $1 }
        rebuildEntries()
    }

    private static func exercises(_ ids: [String], _ reads: StrengthSync) async -> [ExerciseInfo] {
        ids.isEmpty ? [] : await reads.exercises(ids: ids)?.value ?? []
    }

    private static func lastActuals(_ ids: [String], _ reads: StrengthSync, excluding: String) async -> [String: LastActual] {
        ids.isEmpty ? [:] : await reads.lastActuals(exerciseIds: ids, excludingSession: excluding)?.value ?? [:]
    }

    /// Sets this phone did not write, whose notes only the server holds.
    private var foreignSets: Set<String> {
        let mine = ((try? account.log.forSession(session.id)) ?? []).filter { $0.name == .logSet }.compactMap(\.entityId)
        return Set(serverSets.map(\.id)).subtracting(mine)
    }

    func readServerNotes() async {
        let ids = foreignSets
        guard !ids.isEmpty, let read = await account.records.setNotes(sessionId: session.id, setIds: ids.sorted()) else { return }
        serverNotes = Dictionary(read.value.map { ($0.setId, $0.note) }, uniquingKeysWith: { _, last in last })
        knowsServerNotes = read.stale == nil
        refreshSets()
    }

    func refreshSets() {
        sets = (try? SessionWrites.liveSets(account.log, sessionId: session.id, serverSets: serverSets,
                                            identityMatches: identityMatches, settled: settled)) ?? sets
        if let mine = try? SessionWrites.localNotes(account.log, sessionId: session.id) {
            notes = serverNotes.merging(mine) { $1 }
        }
        rebuildEntries()
    }

    /// The list, as StrengthCore builds it (entries.ts buildEntries): the
    /// plan's ramps, then the extras, then an entry for any exercise whose
    /// sets have no home, so every logged set is visible somewhere.
    private func rebuildEntries() {
        guard planLoaded else { return }
        // What a stand-in took over from the lift it replaced (this phone's, never the plan's).
        let takenOver = Dictionary(extras.map { ("extra:\($0.id)", $0.scheme ?? []) }, uniquingKeysWith: { a, _ in a })
        let core = Entries.buildEntries(rxRows, extras.map { SessionExtra(exerciseId: $0.id, name: $0.name) }, sets,
                                        exerciseInfo.values.map { (id: $0.id, name: $0.name) })
        let built = core.map { c in
            let rows = takenOver[c.key] ?? c.brackets.compactMap { rxById[$0.id] }
            return Entry(id: c.key, exerciseId: c.exerciseId, name: c.name, brackets: rows,
                         supersetGroup: rows.first?.supersetGroup, section: rows.first?.section,
                         equipment: exerciseInfo[c.exerciseId]?.equipment)
        }
        planned = Self.placed(built, extras)
        entries = inTodaysOrder(planned)
    }

    /// Order only: which sets are whose, and each lift's prescriptions, are the plan's still.
    private func inTodaysOrder(_ planned: [Entry]) -> [Entry] {
        guard let order else { return planned }
        let standIns = Set(extras.filter { !($0.scheme ?? []).isEmpty }.map { "extra:\($0.id)" })
        let keys = SessionOrder.placing(standIns, in: order, planned: planned.map(\.id))
        let byId = Dictionary(planned.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return SessionOrder.reconcileEntryOrder(planned.map(\.core), keys).compactMap { byId[$0.key] }
    }

    /// A stand-in goes right after the lift it replaced, taking its turn in the
    /// round. One done on its own goes after the superset, which it would split.
    private static func placed(_ built: [Entry], _ extras: [ExtraExercise]) -> [Entry] {
        var out = built
        for x in extras where !(x.scheme ?? []).isEmpty {
            guard let from = out.firstIndex(where: { $0.id == "extra:\(x.id)" }) else { continue }
            let mine = out.remove(at: from)
            guard var at = out.firstIndex(where: { $0.id == x.insteadOf }) else {
                out.insert(mine, at: from)
                continue
            }
            if let group = out[at].supersetGroup, group != mine.supersetGroup {
                while at + 1 < out.count, out[at + 1].supersetGroup == group { at += 1 }
            }
            out.insert(mine, at: at + 1)
        }
        return out
    }

    // MARK: per-entry reads

    /// The sets that are `e`'s (Entries.setsForEntry): its brackets' sets,
    /// plus, for the first entry of an exercise, sets whose link is dangling.
    func setsFor(_ e: Entry) -> [LoggedSet] {
        Entries.setsForEntry(e.core, sets, rxRows, knownRxIds)
    }

    /// Done (Entries.entryMet: the target met, one set for an unprescribed
    /// entry), or skipped for today.
    func isFinished(_ e: Entry) -> Bool {
        if skips[e.id]?.scope == .exercise { return true }
        // Warming up for an added lift is not doing it.
        return e.brackets.isEmpty ? count(e, .working) > 0 : Entries.entryMet(e.core, setsFor(e))
    }

    static func kind(of s: LoggedSet) -> BracketKind { s.row.setType == .warmup ? .warmup : .working }

    /// Sets of one kind logged against `e`. Warmups and working sets are
    /// counted apart, each against its own brackets (Session.tsx countFor).
    func count(_ e: Entry, _ kind: BracketKind) -> Int {
        setsFor(e).filter { Self.kind(of: $0) == kind }.count
    }

    func warmupsSkipped(_ e: Entry) -> Bool { skips[e.id]?.scope == .warmups }

    /// The kind of `e`'s next set: the lifter's choice, else what the plan asks for next.
    func nextKind(_ e: Entry) -> BracketKind {
        NextKind.of(chosen: chosenKinds[e.id], warmupsPlanned: e.warmupSets, warmupsDone: count(e, .warmup),
                    workPlanned: Int(Entries.workingSets(e.core)), workDone: count(e, .working), warmupsSkipped: warmupsSkipped(e))
    }

    /// The next set of `e` is a `kind`, until it is logged. It opens with that
    /// kind's own plan, unless the lifter has typed a load.
    func setKind(_ e: Entry, _ kind: BracketKind) {
        guard nextKind(e) != kind else { return }
        let held = drafts[e.id]
        chosenKinds[e.id] = kind
        drafts[e.id] = nil
        guard let held else { return }
        var next = draft(for: e)
        if held.isTyped {
            // The pair it was typed as goes with it: a number only quoted in
            // another unit is never the one stored.
            (next.load, next.carried, next.carriedText) = (held.load, held.carried, held.carriedText)
            (next.isTyped, next.source) = (true, nil)
        }
        if held.repsAreSet { next.setReps(held.reps) }
        if held.secondsAreSet { next.setSeconds(held.durationSeconds) }
        next.rpe = held.rpe
        drafts[e.id] = next
    }

    /// How far along `e` is, counted as its target is (Entries.progressSets).
    func progress(_ e: Entry) -> Int {
        e.brackets.isEmpty ? count(e, .working) : Entries.progressSets(e.core, setsFor(e))
    }

    /// The prescription `e`'s next set stamps.
    func nextBracket(_ e: Entry) -> ResolvedPrescription? {
        let kind = nextKind(e)
        return e.bracket(kind, after: count(e, kind))
    }

    /// The plan's sets still to come for `e`, in order: its owed warmups,
    /// then its working sets. Display only; a set stamps `nextBracket`.
    func upcoming(_ e: Entry) -> [ResolvedPrescription] {
        let warmups = count(e, .warmup)
        let working = count(e, .working)
        let isWarmingUp = nextKind(e) == .warmup
        let owedWarmups = warmupsSkipped(e) || !isWarmingUp ? 0 : max(0, e.warmupSets - warmups)
        let owedWorking = max(0, Int(Entries.workingSets(e.core)) - working)
        return (0..<owedWarmups).compactMap { e.bracket(.warmup, after: warmups + $0) }
            + (0..<owedWorking).compactMap { e.bracket(.working, after: working + $0) }
    }

    /// The ☰ n/m count, as Session.tsx counts it: sets done over sets the plan
    /// asks for. Progress is capped at each entry's target, extras are in
    /// neither number, warmups count only where the plan is all warmups, and a
    /// skipped exercise leaves both.
    var totals: (done: Int, target: Int) {
        entries.filter { skips[$0.id]?.scope != .exercise }.reduce((0, 0)) { acc, e in
            (acc.0 + min(progress(e), e.targetSets), acc.1 + e.targetSets)
        }
    }

    /// "warm-up 2" / "set 3": what `e`'s next set is, for the rest banner.
    func nextSetLabel(_ e: Entry) -> String {
        nextKind(e) == .warmup ? "warm-up \(count(e, .warmup) + 1)" : "set \(progress(e) + 1)"
    }

    /// How far `e` has got in one kind's round, as the round maths counts it
    /// (#101: the PWA counts a log's round in the kind being logged, so a
    /// warmup never advances the working round).
    func roundMember(_ e: Entry, _ kind: BracketKind) -> RoundMember {
        let skipped = skips[e.id]?.scope == .exercise
        switch kind {
        case .warmup:
            let owed = e.warmupSets
            return RoundMember(id: e.id, progress: count(e, .warmup), target: owed,
                               skipped: skipped || warmupsSkipped(e), rule: owed == 0 ? .noneOwed : .byTarget)
        case .working:
            if e.brackets.isEmpty {
                return RoundMember(id: e.id, progress: count(e, .working), target: 0, skipped: skipped, rule: .oneSet)
            }
            let work = Int(Entries.workingSets(e.core))
            return RoundMember(id: e.id, progress: count(e, .working), target: work, skipped: skipped,
                               rule: work == 0 ? .noneOwed : .byTarget)
        }
    }

    /// The superset run `e` belongs to, counted in one kind, and `e`'s place
    /// in it. A straight set is a run of one.
    func round(of e: Entry, _ kind: BracketKind) -> (members: [RoundMember], mine: Int) {
        guard let i = entries.firstIndex(where: { $0.id == e.id }),
              let run = SupersetRounds.run(groups: entries.map(\.supersetGroup), at: i)
        else { return ([roundMember(e, kind)], 0) }
        return (run.map { roundMember(entries[$0], kind) }, i - run.lowerBound)
    }

    func firstUnfinished() -> Entry? { entries.first { !isFinished($0) } }

    /// Every exercise is met or skipped: finishing is what is left.
    var nothingLeft: Bool {
        let open = entries.first { $0.id == openEntryId }
        return SessionWords.nothingLeft(finished: entries.map(isFinished),
                                        openIsPlanned: open.map { !$0.brackets.isEmpty || skips[$0.id] != nil } ?? false)
    }

    /// "Set 2 of 3", for `e`'s next set.
    func step(_ e: Entry) -> String {
        let warm = nextKind(e) == .warmup
        return SessionWords.step(isWarmup: warm, done: warm ? count(e, .warmup) : progress(e), of: warm ? e.warmupSets : e.targetSets)
    }

    func coachNotes(_ e: Entry) -> [String] { SessionWords.coachNotes(e.brackets.map(\.notes)) }

    // MARK: load presentation (ST-153)

    /// This gym, in the unit on screen.
    var gym: GymInventory { GymInventory(settings, unit) }

    func pref(_ e: Entry) -> ExercisePref { prefs[e.exerciseId] ?? ExercisePref() }

    func overrides(_ e: Entry) -> LoadOverrides {
        let p = pref(e)
        return LoadOverrides(loadEntry: p.loadEntry.flatMap(LoadEntryMode.init(rawValue:)),
                             loadStyle: p.loadStyle.flatMap(LoadStyleMode.init(rawValue:)),
                             barKg: p.barKg, stepKg: p.loadStepKg)
    }

    /// How `e`'s load is entered and drawn: the lifter's pref, then the
    /// prescription, then the equipment guess. Never changes `load_kg`.
    func presentation(_ e: Entry) -> LoadPresentation {
        LoadPresentation.resolve(equipment: e.equipment, name: e.name,
                                 prescribed: e.brackets.first?.loadEntry.flatMap(LoadEntryMode.init(rawValue:)),
                                 overrides: overrides(e), unit: unit, gym: gym)
    }

    func loadEntryMode(_ e: Entry) -> LoadEntryMode { presentation(e).mode }

    func offersPerSide(_ e: Entry) -> Bool { presentation(e).canToggleEntry }

    /// The ± step in the unit on screen.
    func stepValue(_ e: Entry) -> Double { Plates.plateDisplayValue(presentation(e).stepKg, unit) }

    /// The gym's fine step in the unit on screen; nil when it is the ± step.
    func fineStepValue(_ e: Entry) -> Double? {
        let fine = Plates.plateDisplayValue(settings.stepKg(unit, fine: true), unit)
        return fine == stepValue(e) ? nil : fine
    }

    /// Rest before the next set: the coach's bracket, then this movement's
    /// own pref, then the device default (settings.ts getExerciseRestSeconds).
    func restSeconds(_ e: Entry, bracket: ResolvedPrescription?) -> Int {
        bracket?.restSeconds ?? pref(e).restSeconds ?? settings[SettingKeys.defaultRest]
    }

    /// Change `e`'s pref and queue its upload (one transaction). Refused while
    /// another account is live, as a set is.
    @discardableResult
    func updatePref(_ e: Entry, _ change: (inout ExercisePref) -> Void) -> Bool {
        guard identityMatches else {
            error = "This workout belongs to a different account than the one signed in, so nothing was changed."
            return false
        }
        do {
            if try account.prefs.update(e.exerciseId, change) { account.flushSoon() }
        } catch {
            self.error = error.localizedDescription
            return false
        }
        prefs = account.prefs.state().prefs
        return true
    }

    func clearPrefs(_ e: Entry) {
        guard identityMatches else { return }
        if (try? account.prefs.clear(e.exerciseId)) == true { account.flushSoon() }
        prefs = account.prefs.state().prefs
        restage(e)
    }

    /// One or two implements. The lifter holding them decides, for every
    /// session from now on (ExercisePref.loadEntry), never just this one.
    func setLoadEntry(_ e: Entry, _ mode: LoadEntryMode) {
        guard updatePref(e, { $0.loadEntry = mode.rawValue }) else { return }
        var d = draft(for: e)
        d.loadEntry = mode
        d.carried = nil
        drafts[e.id] = d
    }

    func setLoadStyle(_ e: Entry, _ style: LoadStyleMode) {
        updatePref(e) { $0.loadStyle = style.rawValue }
    }

    /// The bar or sled weight, kg; nil goes back to the guess.
    func setBaseKg(_ e: Entry, _ kg: Double?) {
        updatePref(e) { $0.barKg = kg.map { ($0 * 100).rounded() / 100 } }
    }

    func setRest(_ e: Entry, _ seconds: Int?) {
        updatePref(e) { $0.restSeconds = seconds }
    }

    /// The coarse step, kg; nil goes back to the gym's.
    func setStep(_ e: Entry, _ kg: Double?) {
        guard updatePref(e, { $0.loadStepKg = kg }) else { return }
        restage(e)
    }

    /// Drop an untouched staged draft so it is staged again on the new grid.
    private func restage(_ e: Entry) {
        if let d = drafts[e.id], d.source != nil { drafts[e.id] = nil }
    }

    /// Superset label (A1, A2…), or nil for a straight set (Entries.supersetInfo).
    /// A label only: which member closes a round depends on what is skipped
    /// and logged, and is decided by SupersetRounds.logDecision, never by position.
    func supersetLabel(_ e: Entry) -> String? {
        // A stand-in takes the turn of the lift it replaced, and its label.
        let turns = entries.filter { $0.supersetGroup == nil || standIn(for: $0)?.supersetGroup != $0.supersetGroup }
        return Entries.supersetInfo(turns.map(\.core)).first { $0.key == e.id }?.tag.tag
    }

    /// "A1 · superset with Face Pull", for the lift on screen.
    func supersetLine(_ e: Entry) -> String? {
        let members = Set(round(of: e, .working).members.filter { !$0.skipped && $0.id != e.id }.map(\.id))
        return supersetLabel(e).map { SessionWords.superset($0, with: entries.filter { members.contains($0.id) }.map(\.name)) }
    }

    // MARK: drafts

    func draft(for e: Entry) -> Draft {
        // Staged as another kind (the warm-ups were skipped or un-skipped
        // since), a draft would log a working set as a warm-up.
        if let d = drafts[e.id], (d.setType == .warmup) == (nextKind(e) == .warmup) { return d }
        // Warmups and working sets walk their own brackets and carry their
        // own numbers: the warmup's 60 is not the top set.
        let kind = nextKind(e)
        let logged = setsFor(e).filter { Self.kind(of: $0) == kind }
        let bracket = e.bracket(kind, after: logged.count)
        let mode = loadEntryMode(e)
        var load = ""
        var source: String?
        var carried: TypedValue?
        // The last set carries forward only within its own bracket: a ramp's
        // next bracket stages its own plan (the warmup's 60 is not the top set).
        // A stand-in's brackets are this phone's own, so its sets name none of them.
        let sameBracket = logged.last.map {
            bracket == nil || (Self.link(bracket) == nil ? e.bracket(kind, after: logged.count - 1)?.id : $0.row.prescriptionId) == bracket?.id
        } ?? false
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
               b.loadEntry == mode.rawValue, b.loadPctTm == nil {
                load = jsNumberText(entered)
            } else if let kg = b.resolvedLoadKg ?? b.loadKg {
                let side = mode == .perSide ? kg / 2 : kg
                let staged = stagedPlanValue(sideKg: side, unit: unit, stepKg: presentation(e).stepKg)
                load = jsNumberText(staged)
                source = PlanWords.source(plannedLine(b), beside: staged, mode, unit)
            }
        }
        // Neither carried nor planned: this exercise's last set here, then last
        // session's, then the lifter's fallback (prefill.ts).
        // A warm-up says nothing about the work after it.
        let last = setsFor(e).last { kind == .warmup || Self.kind(of: $0) == .working }?.row ?? lastActuals[e.exerciseId]?.top
        let planned = bracket.map { $0.resolvedLoadKg != nil || $0.loadKg != nil || $0.enteredLoad != nil } ?? false
        if carryFrom == nil, !planned, !e.isTick {
            let staged = Prefill.field(
                last: last.map { l in
                    (l.loadKg, l.loadEntry.flatMap(LoadEntryMode.init(rawValue:)),
                     l.enteredLoad.flatMap { v in l.enteredUnit.flatMap(LoadUnit.init(rawValue:)).map { TypedValue(value: v, unit: $0) } })
                },
                fallbackKg: settings[SettingKeys.fallbackLoad][unit], equipment: e.equipment, mode: mode, unit: unit,
                stepKg: presentation(e).stepKg)
            load = staged.text
            source = staged.source
        }
        let reps = carryFrom?.reps ?? bracket.map { $0.repsMax > 0 ? $0.repsMax : $0.repsMin } ?? last?.reps
            ?? settings[SettingKeys.fallbackReps]
        // The seconds a hold under way is meant to reach.
        let held = hold.flatMap { $0.entryId == e.id ? $0.target : nil }
        return Draft(load: load, reps: e.isTimed ? 0 : max(reps, 0), rpe: nil,
                     durationSeconds: held ?? Hold.start(here: logged.last?.row.durationSeconds ?? setsFor(e).last?.row.durationSeconds,
                                                         lastTime: lastActuals[e.exerciseId]?.top.durationSeconds),
                     setType: kind == .warmup ? .warmup : (bracket?.setType == .backoff ? .backoff : .working),
                     loadEntry: mode, source: source,
                     carried: carried, carriedText: carried == nil ? nil : load)
    }

    /// The workout is over, and so is any hold, one too old to have been shown too.
    private func forgetHold() {
        hold = nil
        rest.endHold()
        keepHold()
    }

    /// When the hold being timed on `e` began.
    func holdStart(_ e: Entry) -> Date? { hold.flatMap { $0.entryId == e.id ? $0.start : nil } }

    /// The target is the seconds on screen. The rest before it is over: its
    /// alert during the hold would sound like the target.
    func startHold(_ e: Entry) {
        if rest.rest?.sessionId == session.id, !rest.isOver { rest.endEarly() }
        setHold(HoldClock(entryId: e.id, name: e.name, start: Date(), target: draft(for: e).durationSeconds))
    }

    /// Its alert and its saved start go with it.
    private func setHold(_ next: HoldClock?) {
        guard next != hold else { return }
        hold = next
        if let next { rest.announce(next, sound: settings[SettingKeys.restSound]) } else { rest.endHold() }
        keepHold()
    }

    private func keepHold() {
        do {
            try account.log.setValue(hold, for: "session_hold:\(session.id)")
        } catch {
            self.error = "The hold’s timer could not be saved. It may be wrong if the workout is closed."
        }
    }

    /// The seconds were set by hand: the clock has no more to say.
    func dropHold(_ e: Entry) { if holdStart(e) != nil { setHold(nil) } }

    /// Stop the clock: what it says becomes the seconds of the next set.
    func stopHold(_ e: Entry) {
        guard let start = holdStart(e) else { return }
        var d = draft(for: e)
        d.setSeconds(Hold.seconds(from: start, to: Date()))
        setHold(nil)
        drafts[e.id] = d
    }

    func setUnit(_ u: LoadUnit) {
        guard u != unit else { return }
        end.bodyweight.change(from: unit, to: u)
        // A number still the plan's or last time's is staged afresh in the new
        // unit, with what it quotes. Any other keeps the pair it was typed as;
        // the new unit only quotes it.
        let untouched = drafts.filter { $0.value.source != nil }
        for (k, d) in drafts where d.source == nil {
            guard let t = d.typedForWrite(unit), t.value > 0 else { continue }
            var next = d
            next.carried = TypedValue(value: t.value, unit: t.unit)
            next.load = shownText(next.carried!, in: u)
            next.carriedText = next.load
            drafts[k] = next
        }
        unit = u
        for (k, d) in untouched {
            drafts[k] = nil
            guard let e = entries.first(where: { $0.id == k }) else { continue }
            var next = draft(for: e)
            (next.reps, next.repsAreSet, next.rpe) = (d.reps, d.repsAreSet, d.rpe)
            (next.durationSeconds, next.secondsAreSet) = (d.durationSeconds, d.secondsAreSet)
            drafts[k] = next
        }
        try? account.log.setValue(u.rawValue, for: "session_unit:\(session.id)")
        keepEnd() // the weigh-in is read in this unit
    }

    // MARK: writes

    /// Log the next set of `e`. The set is durable (On this phone) when this returns true.
    @discardableResult
    func log(_ e: Entry, draft d: Draft) -> Bool {
        guard ready, tapLock.allows(Date()) else { return false }
        error = nil
        guard identityMatches else {
            error = "This workout belongs to a different account than the one signed in, so nothing was logged."
            return false
        }
        if let blockedReason {
            error = blockedReason
            return false
        }
        let kind: BracketKind = d.setType == .warmup ? .warmup : .working
        let bracket = e.bracket(kind, after: count(e, kind))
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
        // BEFORE this set (ST-147), in the KIND being logged (#101): a warmup
        // is its own round and never advances the working one. A skipped
        // member counts as finished.
        let run = round(of: e, kind)
        let decision = kind == .warmup
            ? SupersetRounds.logDecision(members: run.members, mine: run.mine, working: round(of: e, .working).members)
            : SupersetRounds.logDecision(members: run.members, mine: run.mine)
        // The in-round gap is not a rest: a set logged while another member is
        // already ahead this round records null (AGENTS superset rule).
        let isOwnWarmUp = kind == .warmup && e.warmupSets == 0
        let restBefore: Int? = decision.recordsRest ? rest.elapsed(sessionId: session.id) : nil
        let nextIndex = (sets.filter { $0.row.exerciseId == e.exerciseId }.map(\.row.setIndex).max() ?? -1) + 1
        let row = SetRow(
            id: UUID().uuidString.lowercased(), sessionId: session.id, exerciseId: e.exerciseId,
            prescriptionId: Self.link(bracket), setIndex: nextIndex, setType: d.setType, loadKg: built.loadKg,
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
        tapLock.hold(Date())
        Haptics.setLogged()
        // The staged RPE clears after every log; load and reps carry forward.
        var next = d
        next.rpe = nil
        next.source = nil
        next.isTyped = false
        next.repsAreSet = false
        next.secondsAreSet = false
        chosenKinds[e.id] = nil
        putOff = []
        // A set logged on a skipped exercise means it happened after all
        // (Session.tsx); the decision above already counted it as unskipped.
        if skips[e.id]?.scope == .exercise || (kind == .warmup && warmupsSkipped(e)) { unskip(e) }
        refreshSets()
        // Carry the staged numbers forward within a kind and bracket; a new
        // bracket, or the first working set after the warmups, stages its own.
        let nk = nextKind(e)
        drafts[e.id] = nk == kind && e.bracket(nk, after: count(e, nk))?.id == bracket?.id ? next : nil
        account.flushSoon()
        readHistories()

        if isFinished(e) { drafts[e.id] = nil }
        // Warming up keeps the lifter where they are, with no countdown: the
        // plan asked for no such set, and the plates are what the time goes on.
        if isOwnWarmUp {
            openEntryId = e.id
            rest.start(sessionId: session.id, seconds: restSeconds(e, bracket: bracket), shown: false, sound: false,
                       exerciseName: e.name, next: nil)
            return true
        }
        // Next: the member still owing this round, else the next round's
        // first; once the whole run is finished, the first unfinished entry.
        // A lift with no plan is "met" after one set, but only the lifter knows
        // whether more is coming: it stays open, with "Up next" under it.
        let upNext = decision.next.flatMap { id in entries.first { $0.id == id } }
            ?? (e.brackets.isEmpty ? entries.first { $0.id == e.id } : firstUnfinished())
        openEntryId = upNext?.id ?? openEntryId
        if decision.startsRest {
            // After a superset's own last set, and when nothing is left, the
            // clock only measures: no countdown and no alert (Session.tsx pairFinished).
            let supersetDone = run.members.count > 1 && decision.next == nil
            rest.start(sessionId: session.id, seconds: restSeconds(e, bracket: bracket),
                       shown: settings[SettingKeys.autoStartRest] && !supersetDone && !nothingLeft, sound: settings[SettingKeys.restSound], exerciseName: e.name,
                       next: upNext.map { "\($0.name), \(nextSetLabel($0))" }, nextPlan: upNext.flatMap { nextSetPlan($0) })
        } else {
            // Mid-round: no rest, straight to the member who still owes it.
            rest.stop(cancelNotification: true)
        }
        return true
    }

    /// LAST SET is derived from the live sets (newest by performed_at, then
    /// set_index), never a held copy, so nothing targets a voided row.
    var lastSet: LoggedSet? { sets.last }

    /// The entry a logged set belongs to.
    func entry(holding s: SetRow) -> Entry? {
        entries.first { e in setsFor(e).contains { $0.row.id == s.id } } ?? entries.first { $0.exerciseId == s.exerciseId }
    }

    func entryName(for exerciseId: String) -> String {
        entries.first { $0.exerciseId == exerciseId }?.name ?? "Exercise"
    }

    // MARK: fixing a set (FixableSession)

    var fixer: Account? { account }
    func exerciseName(_ s: SetRow) -> String { entryName(for: s.exerciseId) }
    func exerciseMode(_ s: SetRow) -> LoadEntryMode { entry(holding: s).map(loadEntryMode) ?? .total }
    func knowsMode(_ s: SetRow) -> Bool { true }
    func fixBlockedReason() -> String? { nil }
    func fixed(adding new: SetRow?) { refreshSets() }

    /// The set RPE is for just now, when it is the one just logged (Session.tsx restedSet).
    func ratedSet(_ e: Entry) -> SetRow? {
        guard let last = lastSet?.row else { return nil }
        let isResting = rest.rest?.sessionId == session.id && !rest.isOver
        let run = round(of: e, nextKind(e))
        let isMidRound = run.members.count > 1 && !SupersetRounds.logDecision(members: run.members, mine: run.mine).recordsRest
        let isTicked = last.loadKg == 0 && last.reps == 0 && last.durationSeconds == nil
        return RpeKey.ratesLastSet(isResting: isResting, isMidRound: isMidRound, canRateLast: !isTicked) ? last : nil
    }

    /// Rate a logged set, and nothing else about it: a correction, as every change to one is.
    @discardableResult
    func rate(_ s: SetRow, _ rpe: Double?) -> Bool {
        // Fixed or removed since the question was asked.
        guard sets.contains(where: { $0.row.id == s.id }) else { return false }
        return correct(s, load: fixStart(s).text, reps: s.reps, seconds: s.durationSeconds, rpe: rpe, setType: s.setType)
    }

    /// Take a set back, and what followed from it here.
    func remove(_ s: SetRow) -> Bool {
        // The rest was being measured from this set, which no longer counts.
        let startedTheClock = lastSet?.row.id == s.id
        let holder = entry(holding: s)
        guard void(s) else { return false }
        if startedTheClock { rest.stop() }
        if let holder { drafts[holder.id] = nil }
        return true
    }

    func addExtra(_ x: ExerciseInfo) {
        addExtra(ExtraExercise(id: x.id, name: x.name, equipment: x.equipment))
        openEntryId = entries.first { $0.exerciseId == x.id }?.id
    }

    private func addExtra(_ x: ExtraExercise) {
        var stored = (try? account.log.value([ExtraExercise].self, for: "session_extras:\(session.id)")) ?? extras
        if !stored.contains(where: { $0.id == x.id }) {
            stored.append(x)
            try? account.log.setValue(stored, for: "session_extras:\(session.id)")
        }
        extras = stored
        if exerciseInfo[x.id] == nil { exerciseInfo[x.id] = ExerciseInfo(id: x.id, name: x.name, equipment: x.equipment) }
        rebuildEntries()
        readLastTime(x.id)
        readHistories()
    }

    /// Added today by the lifter, not as a stand-in, and nothing logged on it.
    func canRemove(_ e: Entry) -> Bool {
        extras.contains { $0.id == e.exerciseId && $0.insteadOf == nil } && e.id == "extra:\(e.exerciseId)" && setsFor(e).isEmpty
    }

    /// Take back an exercise added by mistake. The plan and the record never knew of it.
    func removeExtra(_ e: Entry) {
        guard canRemove(e) else { return }
        dropHold(e)
        extras.removeAll { $0.id == e.exerciseId }
        try? account.log.setValue(extras, for: "session_extras:\(session.id)")
        drafts[e.id] = nil
        dropFromOrder(e.id)
        // Added again, it must not arrive skipped.
        if skips[e.id] != nil {
            skips[e.id] = nil
            try? account.log.setValue(skips, for: "session_skips:\(session.id)")
        }
        rebuildEntries()
        if openEntryId == e.id { openEntryId = firstUnfinished()?.id ?? entries.first?.id }
    }

    /// An added lift says what was done last time too, once that is read.
    private func readLastTime(_ id: String) {
        guard lastActuals[id] == nil else { return }
        let reads = account.reads, sessionId = session.id
        Task {
            let last = await Self.lastActuals([id], reads, excluding: sessionId)
            lastActuals.merge(last) { held, _ in held }
        }
    }

    // MARK: doing something else (the rack is taken)

    /// The bracket a set may name: the plan's own row, never one made here.
    static func link(_ b: ResolvedPrescription?) -> String? { Entries.isLocalBracket(b?.id) ? nil : b?.id }

    /// Whether the exercise `id` can be done in place of `e`.
    func swapChoice(_ e: Entry, _ id: String) -> SwapChoice {
        SwapChoice.of(id, replacing: e.exerciseId, goingBackTo: setsFor(e).isEmpty ? replaced(by: e)?.exerciseId : nil,
                      workout: Set(entries.map(\.exerciseId)))
    }

    /// Do `x` in place of `e`: `e` is skipped, `x` is an added exercise, and the
    /// plan is not touched. `x` takes over the sets and reps `e` still owed.
    /// Taken back by `unskip(e)` until a set of `x` is logged.
    @discardableResult
    func swap(_ e: Entry, for x: ExerciseInfo, reason: String?) -> Bool {
        guard ready, swapChoice(e, x.id) == .open else { return false }
        // Changing one's mind about a stand-in replaces it, and leaves no trace of it.
        if let origin = replaced(by: e), setsFor(e).isEmpty {
            let words = (reason ?? "").isEmpty ? skips[origin.id]?.reason : reason
            unskip(origin)
            openEntryId = origin.id
            return x.id == origin.exerciseId || swap(origin, for: x, reason: words)
        }
        addExtra(ExtraExercise(id: x.id, name: x.name, equipment: x.equipment, insteadOf: e.id, scheme: owed(e, by: x)))
        skip(e, scope: .exercise, reason: reason)
        skips[e.id]?.instead = x.id
        persistSkips()
        openEntryId = entries.first { $0.exerciseId == x.id }?.id
        return true
    }

    /// What `x` takes over from `e`: the working sets still to do, their reps
    /// and rest, and no load, which was the other lift's.
    private func owed(_ e: Entry, by x: ExerciseInfo) -> [ResolvedPrescription] {
        guard !e.isTick else { return [] }
        var gone = count(e, .working)
        let isFresh = gone == 0
        return e.brackets.filter { $0.setType != .warmup }.enumerated().compactMap { i, b in
            let left = b.sets - min(gone, b.sets)
            gone -= b.sets - left
            guard left > 0 else { return nil }
            var r = b
            r.id = "\(Entries.localBracket)\(x.id):\(i)"
            r.exerciseId = x.id
            r.exerciseName = x.name
            r.sets = left
            (r.notes, r.loadKg, r.loadPctTm, r.resolvedLoadKg) = (nil, nil, nil, nil)
            (r.loadEntry, r.enteredLoad, r.enteredUnit) = (nil, nil, nil)
            // Part way through a round it cannot catch up with, it is done on its own.
            if !isFresh { r.supersetGroup = nil }
            return r
        }
    }

    /// The exercise done in place of a skipped one.
    func standIn(for e: Entry) -> Entry? {
        skips[e.id]?.instead.flatMap { id in entries.first { $0.exerciseId == id } }
    }

    /// The skipped exercise `e` stands in for.
    func replaced(by e: Entry) -> Entry? {
        entries.first { skips[$0.id]?.instead == e.exerciseId }
    }

    /// Nothing was logged on what `e` was swapped for, so the swap can be taken back.
    func canUndoSwap(_ e: Entry) -> Bool { standIn(for: e).map { setsFor($0).isEmpty } ?? false }

    /// Why the entry `id` was skipped, with what was really done in its place.
    func skipReason(_ id: String) -> String? {
        guard let skip = skips[id] else { return nil }
        let done = skip.instead.flatMap { x in entries.first { $0.exerciseId == x } }.flatMap { setsFor($0).isEmpty ? nil : $0.name }
        return SessionWords.skipReason(did: done, skip.reason)
    }

    /// What else trains what `e` does, what was done before first, each with
    /// its last sets. The past is waited for only a moment: the rack is taken now.
    func alternatives(to e: Entry, in library: [ExerciseInfo]) async -> [Alternative] {
        let target = replaced(by: e) ?? e
        guard let planned = library.first(where: { $0.id == target.exerciseId })?.libraryLift else { return [] }
        let here = Set(entries.map(\.exerciseId)), all = library.map(\.libraryLift)
        let near = Alternatives.suggest(for: planned, from: all, excluding: here, limit: 60)
        guard !near.isEmpty else { return [] }
        let reads = account.reads, sessionId = session.id, ids = near.map(\.id)
        let asked = Task { await Self.lastActuals(ids, reads, excluding: sessionId) }
        let patience = Task {
            // Cancelled, the read answers with what this phone holds.
            if (try? await Task.sleep(for: .seconds(2))) != nil { asked.cancel() }
        }
        let last = await asked.value
        patience.cancel()
        lastActuals.merge(last) { held, _ in held }
        let done = last.sorted { $0.value.top.performedAt > $1.value.top.performedAt }.map(\.key)
        let byId = Dictionary(library.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return Alternatives.suggest(for: planned, from: near, done: done, limit: 5).compactMap { x in
            byId[x.id].map { Alternative(exercise: $0, last: last[x.id].flatMap(lastTimeText)) }
        }
    }

    // MARK: bests, and against last time

    /// One lift at a time, the open one first, behind everything else. One
    /// that could not be read is asked for again when the next set is logged,
    /// and at the finish.
    func readHistories() {
        let ids = [openEntryId.flatMap { id in entries.first { $0.id == id }?.exerciseId }].compactMap { $0 } + entries.map(\.exerciseId)
        var seen: Set<String> = []
        let wanted = ids.filter { past.histories[$0] == nil && !readingHistory.contains($0) && seen.insert($0).inserted }
        guard !wanted.isEmpty else { return }
        readingHistory.formUnion(wanted)
        let records = account.records, sessionId = session.id
        Task {
            let log = (try? account.log.all()) ?? []
            for id in wanted {
                if let got = await WorkoutPast.read(id, besides: sessionId, records: records, log: log) {
                    past.lifts[id] = got.0
                    past.histories[id] = got.1
                }
                readingHistory.remove(id)
                askedHistory.insert(id)
            }
            guard readingHistory.isEmpty else { return }
            let did = Set(past.lifts.values.flatMap(\.sets).map(\.sessionId))
            past.sameWorkout = await WorkoutPast.others(account, online: isOnline(), of: session.plannedWorkoutId, session: sessionId,
                                                        startedAt: session.startedAt, among: did)
            knowsSameWorkout = true
        }
    }

    /// Each lift against its last time; empty until all of their pasts have been
    /// asked for. Asked again at the finish, it stands as it was meanwhile.
    var against: [String: LastTime.Answer] {
        guard knowsSameWorkout, askedHistory.isSuperset(of: sets.map(\.row.exerciseId)) else { return [:] }
        return past.against(sets.map(\.row), unit: unit, today: AppModel.today(), isHandHeld: isHandHeld)
    }

    /// The workout in a line, as its page in the Record will say it.
    func summary(_ against: [String: LastTime.Answer]) -> String? {
        against.isEmpty ? nil : LastTime.summary(against, bests: past.bests(sets.map(\.row), isHandHeld: isHandHeld))
    }

    private func session(of exerciseId: String) -> [PastSet] {
        sets.map(\.row).filter { $0.exerciseId == exerciseId }.compactMap { PastSet($0) }
    }

    private func isHandHeld(_ exerciseId: String) -> Bool {
        Bests.isHandHeld(equipment: exerciseInfo[exerciseId]?.equipment, name: exerciseInfo[exerciseId]?.name ?? "")
    }

    /// "Most you have done for 5", when `s` was.
    func bestText(_ s: SetRow) -> String? {
        guard let set = PastSet(s) else { return nil }
        return Bests.reps(of: set, session: session(of: s.exerciseId), history: past.histories[s.exerciseId], isHandHeld: isHandHeld(s.exerciseId))
            .flatMap { Bests.words([$0]) }
    }

    /// The bests of this session that still stand.
    func bests(_ exerciseId: String) -> [Int] {
        Bests.standing(session: session(of: exerciseId), history: past.histories[exerciseId], isHandHeld: isHandHeld(exerciseId))
    }

    // MARK: warming up

    /// The way up to `e`'s first working set, where the plan names none, on
    /// this gym's bar and plates. Gone once the work has begun.
    func warmUpSteps(_ e: Entry) -> [WarmUpStep] {
        let p = presentation(e)
        guard e.warmupSets == 0, !e.isTick, !e.isTimed, skips[e.id] == nil, count(e, .working) == 0, !p.perSide,
              let total = stagedTotalKg(e) else { return [] }
        switch p.picture {
        case .plates where p.baseKnown:
            return WarmUp.steps(workingKg: total, kit: .plates(baseKg: p.baseKg, inventoryKg: plateInventory), unit: unit)
        case .stack:
            return WarmUp.steps(workingKg: total, kit: .stack(stepKg: p.stepKg), unit: unit)
        default: return []
        }
    }

    func isLogged(_ step: WarmUpStep, for e: Entry) -> Bool {
        setsFor(e).contains { Self.kind(of: $0) == .warmup && abs($0.row.loadKg - step.kg) < 0.02 }
    }

    /// One tap logs the step as an ordinary warm-up set. What is staged for the work stays staged.
    func logWarmUp(_ step: WarmUpStep, for e: Entry) {
        let staged = drafts[e.id]
        log(e, draft: Draft(load: jsNumberText(step.value), reps: step.reps, rpe: nil, durationSeconds: 0, setType: .warmup,
                            loadEntry: .total, source: nil, carried: nil, carriedText: nil))
        drafts[e.id] = staged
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
        await account.flushNow()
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
            end = EndDraft()
            discardAttempt = nil
            discardNotice = nil
            rest.stop(cancelNotification: true)
            forgetHold()
            forgetOrder()
        case .queued:
            discardNotice = "Discard is waiting to sync. The session stays open until the server confirms it."
        case .refused(let hasSets, _):
            discardAttempt = nil
            // No longer an empty session (or not one we can discard): End only.
            endCount = nil
            discardNotice = hasSets
                ? "A set from another device reached this session first. The workout is staying in your history, so finish it instead."
                : "The server refused this discard. The session is still open; check Sync status for details."
        }
        return outcome
    }

    /// The finish, lift by lift, in the order of the workout.
    var finishedLifts: [FinishedLift] {
        var seen: Set<String> = []
        return entries.map { e in
            let own = setsFor(e).map(\.row)
            let isFirst = seen.insert(e.exerciseId).inserted
            let last = isFirst ? (lastActuals[e.exerciseId]?.run ?? []) : []
            return FinishedLift(exerciseId: e.exerciseId, name: e.name,
                                sets: own.filter { $0.setType != .warmup }.map(writtenSet),
                                warmups: own.filter { $0.setType == .warmup }.map(writtenSet),
                                last: last.map(writtenSet), isSkipped: skips[e.id]?.scope == .exercise, reason: skipReason(e.id),
                                bests: isFirst ? bests(e.exerciseId) : [])
        }
    }

    /// Keep what the finish page holds, or nothing once it is blank.
    func keepEnd() {
        try? account.log.setValue(end == EndDraft() ? nil : end, for: "session_end:\(session.id)")
    }

    func finishLead(now: Date) -> String {
        let started = ISOTime.date(session.startedAt) ?? now
        let warmups = sets.filter { $0.row.setType == .warmup }.count
        return SessionWords.lead(seconds: now.timeIntervalSince(started), sets: sets.count - warmups, warmups: warmups)
    }

    var needReview: Int { sets.filter(\.receipt.isReview).count }

    var receiptLine: String? {
        ReceiptWords.line(total: sets.count, saved: sets.filter { $0.receipt == .saved }.count, needReview: needReview)
    }

    /// Ends the session: its row as this phone now knows it, or nil when that was refused.
    func finish(sessionRpe: Double?, bodyweightKg: Double? = nil, note: String? = nil) -> SessionSummary? {
        let endedAt = Date()
        do {
            // One row per entry STILL skipped when Finish is tapped (End.tsx).
            let rows = skips.sorted { $0.value.exerciseId < $1.value.exerciseId }.map { id, skip in
                SessionSkipInsert(sessionId: session.id, prescriptionId: skip.prescriptionId, exerciseId: skip.exerciseId,
                                  scope: skip.scope, reason: skipReason(id))
            }
            try SessionWrites.finish(account.log, sessionId: session.id, endedAt: endedAt, sessionRpe: sessionRpe,
                                     bodyweightKg: bodyweightKg, note: note, skips: rows)
        } catch {
            self.error = error.localizedDescription
            return nil
        }
        end = EndDraft()
        keepEnd()
        forgetHold()
        forgetOrder()
        rest.stop(cancelNotification: true)
        Haptics.finished()
        account.flushSoon()
        AppleHealth.shared.finished(sessionId: session.id, start: ISOTime.date(session.startedAt), end: endedAt)
        return SessionSummary(id: session.id, plannedWorkoutId: session.plannedWorkoutId, startedAt: session.startedAt,
                              endedAt: ISOTime.string(endedAt), sessionRpe: sessionRpe, notes: note)
    }
}

/// What moves as one when the order is changed: a lift with its ramp, or a whole superset.
struct LiftUnit: Identifiable {
    var entries: [Entry]
    /// Its place in the list.
    var place: Int
    /// Done or skipped: it stays where it is.
    var isDone: Bool
    var canMoveUp: Bool
    var canMoveDown: Bool
    var id: String { entries.first?.id ?? "" }
    var names: [String] { entries.map(\.name) }
}

// MARK: - today's order (the rack is taken)

extension SessionModel {
    private var lifts: LiftOrder<RxRow> {
        LiftOrder(planned.map(\.core), shown: entries.map(\.id), finished: Set(entries.filter(isFinished).map(\.id)))
    }

    var canReorder: Bool { ready && lifts.canReorder }

    var liftUnits: [LiftUnit] {
        let lifts = lifts
        let byId = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return lifts.units.enumerated().map { i, unit in
            let key = unit.first?.key ?? ""
            return LiftUnit(entries: unit.compactMap { byId[$0.key] }, place: i, isDone: lifts.isDone[i],
                            canMoveUp: lifts.moved(key, .up) != nil, canMoveDown: lifts.moved(key, .down) != nil)
        }
    }

    /// The heading over `e`: its part of the day, where that differs from what is above it.
    func heading(_ e: Entry) -> String? {
        guard let i = entries.firstIndex(where: { $0.id == e.id }) else { return nil }
        let above = i > 0 ? entries[i - 1].section : nil
        guard e.section != above else { return nil }
        return e.section ?? "Main work"
    }

    /// One place up or down. What was said about it, or nil when it stays.
    func move(_ unit: LiftUnit, _ direction: SessionOrder.Direction) -> String? {
        arrange(lifts.moved(unit.id, direction), saying: unit)
    }

    /// Dropped where the lift at `place` stands.
    func move(from: Int, to place: Int) -> String? {
        let units = liftUnits
        guard units.indices.contains(from) else { return nil }
        return arrange(lifts.moved(from: from, to: place), saying: units[from])
    }

    private func arrange(_ keys: [String]?, saying unit: LiftUnit) -> String? {
        guard ready, let keys else { return nil }
        let was = lifts.current ?? []
        guard setOrder(keys) else { return nil }
        // The lift the workout was at, untouched, gives way to the one now
        // ahead of it. One begun, or with numbers entered, stays open.
        if let open = openEntryId, was.contains(open), let now = lifts.current, !now.contains(open),
           entries.filter({ was.contains($0.id) }).allSatisfy(isUntouched), let first = now.first {
            openTurn(in: first)
        }
        let units = liftUnits
        let place = units.firstIndex { $0.id == unit.id } ?? unit.place
        return SessionWords.moved(unit.names, to: place + 1, of: units.count)
    }

    private func isUntouched(_ e: Entry) -> Bool {
        setsFor(e).isEmpty && drafts[e.id] == nil && chosenKinds[e.id] == nil && holdStart(e) == nil
    }

    func canDoLater(_ e: Entry) -> Bool {
        ready && lifts.puttingOff(e.id, later: putOff) != nil
    }

    /// What goes with `e` when it is put off.
    func unitNames(_ e: Entry) -> [String] {
        liftUnits.first { $0.entries.contains { $0.id == e.id } }?.names ?? [e.name]
    }

    /// The rack is taken: do the next lift now, and `e` after it. Its sets and
    /// staged numbers stay as they are. What was said about it, or nil.
    func doLater(_ e: Entry) -> String? {
        guard ready, let off = lifts.puttingOff(e.id, later: putOff) else { return nil }
        let names = unitNames(e)
        guard off.keys == entries.map(\.id) || setOrder(off.keys) else { return nil }
        putOff = off.later
        dropHold(e)
        openTurn(in: off.next)
        return SessionWords.putOff(names, now: entries.first { $0.id == off.next }.map(unitNames) ?? [])
    }

    private func setOrder(_ keys: [String]) -> Bool {
        guard identityMatches else {
            error = "This workout belongs to a different account than the one signed in, so its order was not changed."
            return false
        }
        error = nil
        order = keys
        rebuildEntries()
        orderChanges += 1
        keepOrder()
        return true
    }

    private func keepOrder() {
        do {
            try account.log.setValue(order, for: "session_order:\(session.id)")
        } catch {
            self.error = "The new order could not be saved. It may be lost if the app closes."
        }
    }

    /// Open the unit `key` begins: in a superset, whoever's turn it is. A rest
    /// that is running goes on, and names what comes after it now.
    private func openTurn(in key: String) {
        guard let e = entries.first(where: { $0.id == key }) else { return }
        openEntryId = SupersetRounds.now(round(of: e, .warmup).members) ?? SupersetRounds.now(round(of: e, .working).members) ?? key
        guard let now = entries.first(where: { $0.id == openEntryId }) else { return }
        rest.rename(sessionId: session.id, next: "\(now.name), \(nextSetLabel(now))", nextPlan: nextSetPlan(now))
    }

    /// Gone from the workout: put back later, it takes its place afresh.
    private func dropFromOrder(_ id: String) {
        guard order?.contains(id) == true else { return }
        order?.removeAll { $0 == id }
        keepOrder()
    }

    /// The workout is over, and its order with it.
    private func forgetOrder() {
        try? account.log.setValue([String]?.none, for: "session_order:\(session.id)")
    }
}

/// A skip held on this phone until Finish writes it.
struct SkipRecord: Codable, Equatable {
    var exerciseId: String
    var prescriptionId: String?
    var scope: SessionSkipInsert.Scope
    var reason: String?
    /// The exercise added in its place, if one was.
    var instead: String?
}

/// Something to do instead, and what was done of it last.
struct Alternative: Identifiable, Equatable {
    var exercise: ExerciseInfo
    var last: String?
    var id: String { exercise.id }
}

extension SessionModel {
    func skip(_ e: Entry, scope: SessionSkipInsert.Scope, reason: String?) {
        let kind = nextKind(e)
        let closesRound = scope == .exercise && closesRoundBySkipping(e, kind)
        let trimmed = reason?.trimmingCharacters(in: .whitespacesAndNewlines)
        skips[e.id] = SkipRecord(exerciseId: e.exerciseId, prescriptionId: Self.link(e.brackets.first), scope: scope,
                                 reason: (trimmed?.isEmpty ?? true) ? nil : String(trimmed!.prefix(200)))
        persistSkips()
        dropHold(e)
        // What was staged was the skipped kind's.
        drafts[e.id] = nil
        chosenKinds[e.id] = nil
        // Skipping the open member moves to whoever is NOW in its superset
        // (SessionFocus, through SupersetRounds), else the first unfinished entry.
        if scope == .exercise, openEntryId == e.id {
            openEntryId = SupersetRounds.now(round(of: e, .warmup).members)
                ?? SupersetRounds.now(round(of: e, .working).members) ?? firstUnfinished()?.id ?? e.id
        }
        if closesRound { startRestAfterSkipping(e, kind) }
        if nothingLeft { rest.endEarly() }
    }

    private func closesRoundBySkipping(_ e: Entry, _ kind: BracketKind) -> Bool {
        let run = round(of: e, kind)
        return SupersetRounds.skipClosesRound(members: run.members, mine: run.mine)
    }

    /// The round waited only for the skipped member, so its rest began with
    /// the newest set of the others (Session.tsx startRestAfterSkippedPartner).
    private func startRestAfterSkipping(_ e: Entry, _ kind: BracketKind) {
        let partners = round(of: e, kind).members.filter { $0.id != e.id && !$0.skipped }.map(\.id)
        var newest: (entry: Entry, row: SetRow)?
        for p in entries where partners.contains(p.id) {
            for s in setsFor(p) where Self.kind(of: s) == kind {
                if let held = newest, SetRow.chronological(s.row, held.row) { continue }
                newest = (entry: p, row: s.row)
            }
        }
        guard let last = newest, let at = ISOTime.date(last.row.performedAt) else { return }
        let bracket = last.entry.brackets.first { $0.id == last.row.prescriptionId }
        rest.start(sessionId: session.id, seconds: restSeconds(last.entry, bracket: bracket),
                   shown: settings[SettingKeys.autoStartRest] && !nothingLeft, sound: settings[SettingKeys.restSound],
                   exerciseName: last.entry.name,
                   next: firstOpen.map { "\($0.name), \(nextSetLabel($0))" }, nextPlan: firstOpen.flatMap { nextSetPlan($0) }, startedAt: at)
    }

    private var firstOpen: Entry? { entries.first { $0.id == openEntryId && !isFinished($0) } ?? firstUnfinished() }

    /// Back to `e`. What was put in its place goes too, unless it was done.
    func unskip(_ e: Entry) {
        let unused = standIn(for: e).flatMap { setsFor($0).isEmpty ? $0 : nil }
        skips[e.id] = nil
        drafts[e.id] = nil
        persistSkips()
        guard let unused else { return }
        dropHold(unused)
        extras.removeAll { $0.id == unused.exerciseId }
        try? account.log.setValue(extras, for: "session_extras:\(session.id)")
        drafts[unused.id] = nil
        dropFromOrder(unused.id)
        rebuildEntries()
        if openEntryId == unused.id { openEntryId = e.id }
    }

    private func persistSkips() {
        try? account.log.setValue(skips, for: "session_skips:\(session.id)")
    }

    /// Note on the LAST set (the Note target is derived from the live sets).
    func saveNote(_ text: String, on set: SetRow) -> Bool {
        error = nil
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return false }
        guard identityMatches else {
            error = "This workout belongs to a different account than the one signed in, so the note was not saved."
            return false
        }
        do {
            try SessionWrites.setNote(account.log, sessionId: session.id, setId: set.id, note: t)
        } catch {
            self.error = error.localizedDescription
            return false
        }
        refreshSets()
        account.flushSoon()
        return true
    }

    /// "Last time 110 kg × 5, 5, 4".
    func lastTimeText(_ e: Entry) -> String? {
        e.isTick ? nil : lastActuals[e.exerciseId].flatMap(lastTimeText)
    }

    private func lastTimeText(_ a: LastActual) -> String? {
        FinishedLift.lastTime((a.run.isEmpty ? [a.top] : a.run).map(writtenSet), unit)
    }

    /// The staged total in kg, for the load picture (presentation only).
    func stagedTotalKg(_ e: Entry) -> Double? {
        let d = draft(for: e)
        guard let t = d.typedForWrite(unit), let b = try? buildSetLoad(typedValue: t.value, typedUnit: t.unit, loadEntry: d.loadEntry)
        else { return nil }
        return b.loadKg
    }

    /// Plates on hand in the unit on screen (this phone's gym).
    var plateInventory: [Double] { gym.platesKg }
}

/// An exercise added mid-session (session-local; it becomes real only through its sets).
struct ExtraExercise: Codable, Equatable {
    var id: String
    var name: String
    var equipment: String?
    /// The entry it was put in place of, and what it took over from it.
    var insteadOf: String?
    var scheme: [ResolvedPrescription]?
}
