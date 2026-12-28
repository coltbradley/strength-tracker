// Correcting a logged set. Port of the pure rule in
// pwa/src/lib/corrections.ts. `sets` is append-only, so a correction is a
// void plus a new row in the old one's place; `correctedSet` (which mints
// the new row's id) arrives with the mutation catalogue.

import Foundation

/// `sets.set_type`.
public enum SetType: String, Sendable, Hashable, CaseIterable, Codable {
    case warmup
    case working
    case backoff
}

/// The facts of a logged set a correction is compared against.
public struct LoggedSetFacts: Equatable, Sendable {
    /// ALWAYS the total system load, like the column
    public var loadKg: Double
    public var reps: Int
    public var setType: SetType
    /// nil when unrated AND when the row predates the column (absent):
    /// the TypeScript's `old.rpe ?? null` normalisation, by construction.
    public var rpe: Double?

    public init(loadKg: Double, reps: Int, setType: SetType, rpe: Double?) {
        self.loadKg = loadKg
        self.reps = reps
        self.setType = setType
        self.rpe = rpe
    }
}

/// What the lifter changed a set to.
public struct Correction: Equatable, Sendable {
    /// ALWAYS the total system load, like the column
    public var loadKg: Double
    public var reps: Int
    public var setType: SetType
    public var loadEntry: LoadEntryMode?
    /// New authored provenance when the physical load changes in the editor.
    public var enteredLoad: Double?
    public var enteredUnit: LoadUnit?
    /// how hard it felt, or nil for unrated, which is an answer, not a gap
    public var rpe: Double?

    public init(
        loadKg: Double, reps: Int, setType: SetType, loadEntry: LoadEntryMode?,
        enteredLoad: Double? = nil, enteredUnit: LoadUnit? = nil, rpe: Double?
    ) {
        self.loadKg = loadKg
        self.reps = reps
        self.setType = setType
        self.loadEntry = loadEntry
        self.enteredLoad = enteredLoad
        self.enteredUnit = enteredUnit
        self.rpe = rpe
    }
}

public enum Corrections {
    /// A correction that changes nothing writes nothing. `load_entry` is not
    /// compared (retyping the same total the other way is not a different
    /// set); `rpe` is, with an absent old rating read as unrated.
    public static func isNoopCorrection(old: LoggedSetFacts, next: Correction) -> Bool {
        old.loadKg == next.loadKg
            && old.reps == next.reps
            && old.setType == next.setType
            && old.rpe == next.rpe
    }

    /// How the number typed in a correction is meant. A set keeps its own
    /// convention, but one logged at no load never had one ("total" is only
    /// what a zero is stored as), so the exercise's speaks: 30 typed for a
    /// pair of dumbbells is 60 (Session.tsx conventionForSet).
    public static func entryMode(loadKg: Double, stored: String?, exercise: LoadEntryMode) -> LoadEntryMode {
        loadKg == 0 ? exercise : stored.flatMap(LoadEntryMode.init(rawValue:)) ?? .total
    }
}
