// The workout's SHAPE, ported from pwa/src/lib/entries.ts and held to
// vectors/entries.json: how prescriptions become the list of exercises a
// session screen renders, and which logged sets belong to which of them.
//
// Every rule here has a permanent consequence (entries.ts says why):
// `groupRamps` defines "one exercise"; `bracketFor` decides the
// `prescription_id` a set is stamped with on an append-only table, walking
// warmups and working sets as two separate runs; `buildEntries` and
// `setsForEntry` keep every logged set visible somewhere.
//
// Rows and sets are generic: the rules read a few fields and hand the rest
// back untouched, so the app keeps its own row types.

import Foundation

/// The fields of a resolved prescription row the entry rules read.
public protocol EntryRow: Equatable, Sendable {
    var id: String { get }
    var exerciseId: String { get }
    var exerciseName: String { get }
    /// the bracket's set count (a JavaScript number: summed and compared)
    var sets: Double { get }
    var supersetGroup: Int? { get }
    /// nil = absent, which reads as working
    var setType: String? { get }
    /// the heading this sits under (nil = absent or null)
    var section: String? { get }
    /// A bracket synthesised from a mid-session declared group.
    init(declared: DeclaredBracket)
}

/// The fields of a logged set the entry rules read.
public protocol EntrySet: Equatable, Sendable {
    var exerciseId: String { get }
    var prescriptionId: String? { get }
    var setType: String? { get }
}

/// What the plan named for a slot whose movement was swapped.
public struct SubstitutedFor: Equatable, Sendable, Hashable {
    public var exerciseId: String
    public var name: String
    public init(exerciseId: String, name: String) {
        self.exerciseId = exerciseId
        self.name = name
    }
}

/// An exercise as the session screen lists it: one accordion item.
public struct ExerciseEntry<Row: EntryRow>: Equatable, Sendable {
    /// first bracket's prescription id, or `extra:<exercise_id>`
    public var key: String
    /// the exercise ACTUALLY performed (a substitution moves it)
    public var exerciseId: String
    public var name: String
    /// consecutive prescriptions for this exercise (a ramp); empty = unprescribed
    public var brackets: [Row]
    /// set when a different movement is done in this slot than the plan named
    public var substitutedFor: SubstitutedFor?

    public init(key: String, exerciseId: String, name: String, brackets: [Row], substitutedFor: SubstitutedFor? = nil) {
        self.key = key
        self.exerciseId = exerciseId
        self.name = name
        self.brackets = brackets
        self.substitutedFor = substitutedFor
    }
}

/// A mid-session substitution for one entry (device-local, session-scoped).
public struct Substitution: Equatable, Sendable {
    public var exerciseId: String
    public var name: String
    public var plannedExerciseId: String
    public var plannedName: String
    public init(exerciseId: String, name: String, plannedExerciseId: String, plannedName: String) {
        self.exerciseId = exerciseId
        self.name = name
        self.plannedExerciseId = plannedExerciseId
        self.plannedName = plannedName
    }
}

/// A set-group declared mid-session for an unprescribed exercise.
public struct DeclaredGroup: Equatable, Sendable {
    public var sets: Double
    public var repsMin: Double
    public var repsMax: Double
    public var loadKg: Double?
    public var setType: String
    public var restSeconds: Double
    /// nil when absent; 0 = not in a superset; 1-4 = A-D
    public var supersetGroup: Double?
    /// nil when absent or null: the main body
    public var section: String?
    /// nil when absent: 'reps'
    public var tracking: String?

    public init(sets: Double, repsMin: Double, repsMax: Double, loadKg: Double?, setType: String, restSeconds: Double,
                supersetGroup: Double? = nil, section: String? = nil, tracking: String? = nil) {
        self.sets = sets
        self.repsMin = repsMin
        self.repsMax = repsMax
        self.loadKg = loadKg
        self.setType = setType
        self.restSeconds = restSeconds
        self.supersetGroup = supersetGroup
        self.section = section
        self.tracking = tracking
    }
}

/// An exercise added mid-session that the plan did not prescribe (the PWA's
/// `ExtraExercise`; renamed because the iPhone app has its own type of that name).
public struct SessionExtra: Equatable, Sendable {
    public var exerciseId: String
    public var name: String
    /// nil = added without a scheme: no brackets, no target
    public var scheme: [DeclaredGroup]?
    public init(exerciseId: String, name: String, scheme: [DeclaredGroup]? = nil) {
        self.exerciseId = exerciseId
        self.name = name
        self.scheme = scheme
    }
}

/// Every field `declaredToBracket` fills: the row shape the session screen
/// reads, with the nulls an unresolved prescription would carry anyway.
public struct DeclaredBracket: Equatable, Sendable {
    public var id: String
    public var plannedWorkoutId: String
    public var exerciseId: String
    public var exerciseName: String
    public var position: Int
    public var sets: Double
    public var repsMin: Double
    public var repsMax: Double
    public var restSeconds: Double
    public var loadKg: Double?
    public var resolvedLoadKg: Double?
    public var plateLoadKg: Double?
    public var supersetGroup: Int?
    public var setType: String
    public var section: String?
    public var tracking: String
    /// Always null for a declared group, as for an unresolved prescription.
    public var notes: String? = nil
    public var loadPctTm: Double? = nil
    public var tmKg: Double? = nil
}

/// A1/A2 tag and bracket-rail position for a supersetted entry.
public struct SupersetTag: Equatable, Sendable {
    public var tag: String
    public var first: Bool
    public var last: Bool
}

public enum BracketKind: String, Sendable {
    case warmup
    case working
}

public enum Entries {
    /// A bracket id that is NOT a real prescription (a declared group's).
    public static let localBracket = "local:"

    public static func isLocalBracket(_ id: String?) -> Bool {
        guard let id else { return false }
        return jsStartsWith(id, localBracket)
    }

    /// The exercise the PLAN named for this slot.
    public static func plannedExerciseId<Row>(_ entry: ExerciseEntry<Row>) -> String {
        entry.substitutedFor?.exerciseId ?? entry.exerciseId
    }

    /// Only `exerciseId` and `name` move, and only when the substitution names
    /// this entry's own exercise as the planned one.
    static func applySubstitution<Row>(_ entry: ExerciseEntry<Row>, _ sub: Substitution?) -> ExerciseEntry<Row> {
        guard let sub, sub.plannedExerciseId == entry.exerciseId else { return entry }
        if sub.exerciseId == entry.exerciseId { return entry }
        var out = entry
        out.exerciseId = sub.exerciseId
        out.name = sub.name
        out.substitutedFor = SubstitutedFor(exerciseId: entry.exerciseId, name: entry.name)
        return out
    }

    /// Both exercise ids an entry answers to.
    static func entryExerciseIds<Row>(_ entry: ExerciseEntry<Row>) -> [String] {
        guard let planned = entry.substitutedFor?.exerciseId, planned != entry.exerciseId else { return [entry.exerciseId] }
        return [entry.exerciseId, planned]
    }

    /// Consecutive prescriptions for the same exercise AND the same superset
    /// group are one ramp; non-consecutive repeats stay distinct.
    public static func groupRamps<Row: EntryRow>(_ rx: [Row]) -> [[Row]] {
        var groups: [[Row]] = []
        for r in rx {
            if let first = groups.last?.first, first.exerciseId == r.exerciseId, first.supersetGroup == r.supersetGroup {
                groups[groups.count - 1].append(r)
            } else {
                groups.append([r])
            }
        }
        return groups
    }

    /// An absent set_type reads as working; backoff counts as work.
    public static func bracketKind<Row: EntryRow>(_ b: Row) -> BracketKind {
        b.setType == "warmup" ? .warmup : .working
    }

    public static func workingSets<Row>(_ entry: ExerciseEntry<Row>) -> Double {
        entry.brackets.reduce(0) { bracketKind($1) == .working ? $0 + $1.sets : $0 }
    }

    public static func warmupSets<Row>(_ entry: ExerciseEntry<Row>) -> Double {
        entry.brackets.reduce(0) { bracketKind($1) == .warmup ? $0 + $1.sets : $0 }
    }

    /// Working sets, unless the plan asks only for warmups.
    public static func targetSets<Row>(_ entry: ExerciseEntry<Row>) -> Double {
        let work = workingSets(entry)
        return work > 0 ? work : warmupSets(entry)
    }

    /// How far along the entry is, counted the same way as `targetSets`.
    public static func progressSets<Row, S: EntrySet>(_ entry: ExerciseEntry<Row>, _ own: [S]) -> Int {
        if entry.brackets.isEmpty { return own.count }
        return workingSets(entry) > 0
            ? own.filter { $0.setType != "warmup" }.count
            : own.filter { $0.setType == "warmup" }.count
    }

    /// Met what the plan asked for; an unprescribed entry needs one set.
    public static func entryMet<Row, S: EntrySet>(_ entry: ExerciseEntry<Row>, _ own: [S]) -> Bool {
        entry.brackets.isEmpty ? !own.isEmpty : Double(progressSets(entry, own)) >= targetSets(entry)
    }

    /// The bracket the (n+1)th set of `kind` falls into, walking that kind's
    /// brackets only (all of them when the entry has none of that kind).
    public static func bracketFor<Row>(_ entry: ExerciseEntry<Row>, _ n: Double, _ kind: BracketKind = .working) -> Row? {
        let matching = entry.brackets.filter { bracketKind($0) == kind }
        let pool = matching.isEmpty ? entry.brackets : matching
        var acc = 0.0
        for b in pool {
            acc += b.sets
            if n < acc { return b }
        }
        return pool.last
    }

    /// A set whose prescription link points at nothing in this snapshot.
    public static func isOrphanSet<S: EntrySet>(_ s: S, _ knownRxIds: Set<String>) -> Bool {
        guard let id = s.prescriptionId else { return true }
        return !knownRxIds.contains(id)
    }

    /// A declared group as the row shape the session screen reads.
    static func declaredToBracket(_ g: DeclaredGroup, _ e: SessionExtra, _ i: Int) -> DeclaredBracket {
        DeclaredBracket(
            id: "\(localBracket)\(e.exerciseId):\(i)", plannedWorkoutId: "", exerciseId: e.exerciseId,
            exerciseName: e.name, position: i, sets: g.sets, repsMin: g.repsMin, repsMax: g.repsMax,
            restSeconds: g.restSeconds, loadKg: g.loadKg, resolvedLoadKg: g.loadKg, plateLoadKg: g.loadKg,
            supersetGroup: g.supersetGroup.flatMap { $0 > 0 ? Int(exactly: $0) : nil },
            setType: g.setType, section: g.section, tracking: g.tracking ?? "reps")
    }

    /// The accordion list: prescribed entries (ramps collapsed), then extras,
    /// then an entry for any exercise with orphan sets and no home yet.
    /// Substitutions are applied to entries already built, so a swap never
    /// moves a slot, splits its ramp or takes it out of its superset.
    public static func buildEntries<Row: EntryRow, S: EntrySet>(
        _ rx: [Row], _ extras: [SessionExtra], _ sets: [S], _ exercises: [(id: String, name: String)],
        _ subs: [String: Substitution] = [:]
    ) -> [ExerciseEntry<Row>] {
        let fromRx = groupRamps(rx).map { brackets in
            applySubstitution(ExerciseEntry(key: brackets[0].id, exerciseId: brackets[0].exerciseId,
                                            name: brackets[0].exerciseName, brackets: brackets),
                              subs[brackets[0].id])
        }
        var covered = Set(fromRx.flatMap(entryExerciseIds))
        let extraEntries = extras.filter { !covered.contains($0.exerciseId) }.map { e in
            applySubstitution(ExerciseEntry(
                key: "extra:\(e.exerciseId)", exerciseId: e.exerciseId, name: e.name,
                brackets: (e.scheme ?? []).enumerated().map { Row(declared: declaredToBracket($1, e, $0)) }),
                subs["extra:\(e.exerciseId)"])
        }
        for e in extraEntries { for id in entryExerciseIds(e) { covered.insert(id) } }
        let knownRxIds = Set(rx.map(\.id))
        var orphanIds: [String] = []
        for s in sets where !covered.contains(s.exerciseId) && isOrphanSet(s, knownRxIds)
            && !orphanIds.contains(s.exerciseId) {
            orphanIds.append(s.exerciseId)
        }
        let fallback = orphanIds.map { id in
            ExerciseEntry<Row>(key: "extra:\(id)", exerciseId: id,
                               name: exercises.first { $0.id == id }?.name ?? id.replacingOccurrences(of: "_", with: " "),
                               brackets: [])
        }
        return fromRx + extraEntries + fallback
    }

    /// The sets that belong to one entry. The FIRST prescribed entry for an
    /// exercise also claims its orphan sets; an unprescribed or locally
    /// declared entry claims by exercise; a swapped entry answers to both ids.
    public static func setsForEntry<Row: EntryRow, S: EntrySet>(
        _ entry: ExerciseEntry<Row>, _ sets: [S], _ rx: [Row], _ knownRxIds: Set<String>
    ) -> [S] {
        let ours = entryExerciseIds(entry)
        let declaredLocally = !entry.brackets.isEmpty && entry.brackets.allSatisfy { isLocalBracket($0.id) }
        if !entry.brackets.isEmpty && !declaredLocally {
            let ids = Set(entry.brackets.map(\.id))
            let claimsOrphans = rx.first { $0.exerciseId == plannedExerciseId(entry) }?.id == entry.key
            return sets.filter { s in
                (s.prescriptionId.map(ids.contains) ?? false)
                    || (claimsOrphans && ours.contains(s.exerciseId) && isOrphanSet(s, knownRxIds))
            }
        }
        return sets.filter { ours.contains($0.exerciseId) && isOrphanSet($0, knownRxIds) }
    }

    /// 1 -> "A", 2 -> "B" (String.fromCharCode(64 + group)).
    public static func supersetLetter(_ group: Int) -> String {
        String(decoding: [UInt16(truncatingIfNeeded: 64 + group)], as: UTF16.self)
    }

    /// The run of consecutive entries sharing the entry's superset group, or
    /// nil when it is in none or is the only member.
    static func supersetRun<Row>(_ entries: [ExerciseEntry<Row>], _ index: Int) -> ArraySlice<ExerciseEntry<Row>>? {
        func groupOf(_ i: Int) -> Int? { entries.indices.contains(i) ? entries[i].brackets.first?.supersetGroup : nil }
        guard let group = groupOf(index) else { return nil }
        var start = index
        var end = index
        while start > 0 && groupOf(start - 1) == group { start -= 1 }
        while end < entries.count - 1 && groupOf(end + 1) == group { end += 1 }
        return end > start ? entries[start...end] : nil
    }

    /// Mid-superset, the next member that is not finished, wrapping past the
    /// end of the run; nil when every other member is finished.
    public static func supersetPartner<Row>(
        _ entries: [ExerciseEntry<Row>], _ openKey: String?, _ isDone: (ExerciseEntry<Row>) -> Bool
    ) -> ExerciseEntry<Row>? {
        guard let openKey, let index = entries.firstIndex(where: { $0.key == openKey }),
              let run = supersetRun(entries, index).map(Array.init),
              let here = run.firstIndex(where: { $0.key == openKey })
        else { return nil }
        for step in 1..<run.count {
            let candidate = run[(here + step) % run.count]
            if !isDone(candidate) { return candidate }
        }
        return nil
    }

    /// Tags for consecutive entries sharing a group, in list order. A group
    /// of one is not a superset and gets no tag.
    public static func supersetInfo<Row>(_ entries: [ExerciseEntry<Row>]) -> [(key: String, tag: SupersetTag)] {
        var out: [(key: String, tag: SupersetTag)] = []
        var i = 0
        while i < entries.count {
            guard let group = entries[i].brackets.first?.supersetGroup else {
                i += 1
                continue
            }
            var j = i
            while j < entries.count && entries[j].brackets.first?.supersetGroup == group { j += 1 }
            if j - i > 1 {
                let letter = supersetLetter(group)
                for k in i..<j {
                    let tag = SupersetTag(tag: "\(letter)\(k - i + 1)", first: k == i, last: k == j - 1)
                    // Map.set: a repeated key keeps its first place, takes the new value.
                    if let at = out.firstIndex(where: { $0.key == entries[k].key }) {
                        out[at].tag = tag
                    } else {
                        out.append((entries[k].key, tag))
                    }
                }
            }
            i = j
        }
        return out
    }
}
