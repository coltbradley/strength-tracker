// Fixing a logged set, the same from the live workout and from a finished
// session's page: what the editor starts from, what its number means, and the
// one write it makes (SessionWrites.correct: the new row, then the void held
// behind it).

import CoreBridge
import Foundation

/// What a correction's load field starts from, in the set's own convention.
public struct SetFixStart: Equatable, Sendable {
    public var unit: LoadUnit
    public var mode: LoadEntryMode
    public var text: String
}

public enum SetFixes {
    /// The set's own typed pair, else its stored kg total at two decimals
    /// (exact for numeric(6,2)). `exercise`: how this lift's loads are typed,
    /// for a set that was logged at none; `unit`: the screen's, for the same.
    public static func start(_ s: SetRow, exercise: LoadEntryMode, unit: LoadUnit) -> SetFixStart {
        let mode = Corrections.entryMode(loadKg: s.loadKg, stored: s.loadEntry, exercise: exercise)
        // No load was lifted, so there is no typed pair to keep.
        if s.loadKg == 0 { return SetFixStart(unit: unit, mode: mode, text: "0") }
        if let el = s.enteredLoad, let u = s.enteredUnit.flatMap(LoadUnit.init(rawValue:)) {
            return SetFixStart(unit: u, mode: mode, text: jsNumberText(el))
        }
        return SetFixStart(unit: .kg, mode: mode, text: jsNumberText(toTypedDisplay(mode == .perSide ? s.loadKg / 2 : s.loadKg, .kg)))
    }

    /// Write the fix. nil when it changes nothing.
    @discardableResult
    public static func save(_ log: MutationLog, original: SetRow, start: SetFixStart, load: String, reps: Int, seconds: Int?,
                            rpe: Double?, setType: SetType, note: String?) throws -> SetRow? {
        let built: BuiltLoad
        if load == start.text {
            // The load was not touched: keep it exactly, so a reps- or
            // RPE-only fix never rewrites what was lifted.
            built = BuiltLoad(loadKg: original.loadKg, loadEntry: LoadEntryMode(rawValue: original.loadEntry ?? "total") ?? .total,
                              enteredLoad: original.enteredLoad,
                              enteredUnit: original.enteredUnit.flatMap(LoadUnit.init(rawValue:)))
        } else {
            let text = load.replacingOccurrences(of: ",", with: ".").trimmingCharacters(in: .whitespaces)
            guard let typed = Double(text.isEmpty ? "0" : text) else { throw SetWriteRefused("Enter the weight as a number.") }
            built = try buildSetLoad(typedValue: typed, typedUnit: start.unit, loadEntry: typed == 0 ? .total : start.mode, maxTotalKg: 999)
        }
        return try SessionWrites.correct(log, original: original, built: built, reps: reps, setType: setType, rpe: rpe,
                                         durationSeconds: seconds, note: note)
    }

    /// Whether this phone wrote the set, so its note, if it has one, is in this log.
    public static func wasLoggedHere(_ log: MutationLog, _ s: SetRow) throws -> Bool {
        try log.forSession(s.sessionId).contains { $0.name == .logSet && $0.entityId == s.id }
    }

    /// Why a finished session's sets cannot be fixed now, or nil. A set read
    /// from a saved copy may already have been fixed on another device, and a
    /// second fix would leave two of it (as `logBlockedReason`, for LOG).
    public static func blockedReason(_ log: MutationLog, sessionId: String, readFresh: Bool) throws -> String? {
        if try readFresh || log.forSession(sessionId).contains(where: { $0.name == .insertSession }) { return nil }
        return "This session could not be read just now, so nothing was changed. Try again with a connection."
    }

    /// The sets on screen after a fix or a removal, before the next read: the
    /// saved ones as they were read, the rest as this log has them.
    public static func refreshed(_ log: MutationLog, sessionId: String, shown: [LoggedSet], adding new: SetRow?,
                                 identityMatches: Bool) throws -> [LoggedSet] {
        let known = Set(shown.map(\.id) + [new?.id].compactMap { $0 })
        return try SessionWrites.liveSets(log, sessionId: sessionId, serverSets: shown.filter { $0.receipt == .saved }.map(\.row),
                                          identityMatches: identityMatches).filter { known.contains($0.id) }
    }
}
