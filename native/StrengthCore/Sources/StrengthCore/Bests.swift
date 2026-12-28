// The moment of a best: "Most you have done for 5". A fact read off the sets
// themselves (the heaviest there has been at that many reps or more), never an
// estimate worked out here. Where the past is not known well enough to say it,
// nothing is said.

import Foundation

/// One logged set, with what comparing it needs.
public struct PastSet: Equatable, Sendable, Identifiable {
    public var id: String
    public var sessionId: String
    public var at: Date
    public var type: SetType
    public var set: WrittenSet

    public init(id: String, sessionId: String, at: Date, type: SetType, set: WrittenSet) {
        self.id = id
        self.sessionId = sessionId
        self.at = at
        self.type = type
        self.set = set
    }
}

/// Everything known to have been done of one lift. There is one only when all
/// of it could be read: a hole in the past would make a best out of nothing.
public struct LiftHistory: Equatable, Sendable {
    /// Its live sets, every session's.
    public var sets: [PastSet]
    /// Older than those: the most reps at each load, from the record views,
    /// which do not say how a load was entered.
    public var older: [RepBest]

    public struct RepBest: Equatable, Sendable {
        public var kg: Double
        public var reps: Int
        public init(kg: Double, reps: Int) {
            self.kg = kg
            self.reps = reps
        }
    }

    public init(sets: [PastSet], older: [RepBest] = []) {
        self.sets = sets
        self.older = older
    }
}

public enum Bests {
    /// Two loads nearer than this are the same one, typed in another unit.
    public static let sameKg = 0.2

    /// Whether one hand's load could be mistaken for the pair's, or the other
    /// way round. Not knowing what the lift uses counts as yes.
    public static func isHandHeld(equipment: String?, name: String) -> Bool {
        guard equipment != nil else { return true }
        let input = LoadEntryInput(equipment: equipment, name: name)
        return LoadEntry.offersLoadEntry(input) || LoadEntry.resolveLoadEntry(input) == .perSide
    }

    /// The reps `set` is the most ever for, or nil when it is not, or that
    /// cannot be told. `session` is this lift's live sets in the set's own
    /// session, in the order they were done; its sets count from `history`
    /// only by that list, so a corrected or removed one never does.
    public static func reps(of set: PastSet, session: [PastSet], history: LiftHistory?, isHandHeld: Bool) -> Int? {
        guard let history, set.type == .working, isCounted(set), set.set.kg > 0, set.set.entry != nil else { return nil }
        let before = session.prefix { $0.id != set.id }
        let past = history.sets.filter { $0.sessionId != set.sessionId && $0.at < set.at } + before
        let loads = past.filter { isCounted($0) && $0.set.reps >= set.set.reps }.map { atMost($0.set.kg, $0.set.entry, beside: set, isHandHeld) }
            + history.older.filter { $0.reps >= set.set.reps }.map { atMost($0.kg, nil, beside: set, isHandHeld) }
        // The first time at this many reps has nothing to be the most of.
        guard let heaviest = loads.max(), set.set.kg > heaviest + sameKg else { return nil }
        return set.set.reps
    }

    /// The bests a session leaves standing for one lift: one beaten again in
    /// the same session is not listed.
    public static func standing(session: [PastSet], history: LiftHistory?, isHandHeld: Bool) -> [Int] {
        let found = session.enumerated().compactMap { i, s -> Int? in
            guard let n = reps(of: s, session: session, history: history, isHandHeld: isHandHeld) else { return nil }
            let isBeaten = session[(i + 1)...].contains {
                $0.type == .working && isCounted($0) && $0.set.reps >= n && $0.set.kg > s.set.kg + sameKg
            }
            return isBeaten ? nil : n
        }
        return Array(Set(found)).sorted()
    }

    /// "Most you have done for 5", "Most you have done for 3 and 8".
    public static func words(_ reps: [Int], on lead: String = "Most you have done for ") -> String? {
        guard let last = reps.last else { return nil }
        let first = reps.dropLast().map(String.init).joined(separator: ", ")
        return lead + (first.isEmpty ? "" : "\(first) and ") + "\(last)"
    }

    /// Work done for reps: a warm-up, a hold or a tick is not.
    private static func isCounted(_ s: PastSet) -> Bool { s.type != .warmup && s.set.seconds == nil && s.set.reps > 0 }

    /// The heaviest a past set can have been, on `set`'s terms. Where one of
    /// them may be one hand's and the other both, the doubt goes to the past.
    private static func atMost(_ kg: Double, _ entry: String?, beside set: PastSet, _ isHandHeld: Bool) -> Double {
        if entry == set.set.entry { return kg }
        let isPair = set.set.entry == LoadEntryMode.perSide.rawValue
        if entry == nil { return isPair || isHandHeld ? kg * 2 : kg }
        return isPair ? kg * 2 : kg
    }
}
