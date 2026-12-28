// A session whose logged sets can be fixed or removed: the live workout, and a
// finished session's page. One editor (CorrectionSheet) and one write path
// (SetFixes, SessionWrites) serve both.

import CoreBridge
import Foundation
import Observation
import StrengthStore
import StrengthSync

@MainActor
protocol FixableSession: AnyObject, Observable {
    /// The account whose log takes the writes; nil before it is known.
    var fixer: Account? { get }
    var sets: [LoggedSet] { get }
    var notes: [String: String] { get }
    /// The server's notes on this session's sets have been read.
    var knowsServerNotes: Bool { get }
    /// The unit a set logged at no load is fixed in.
    var unit: LoadUnit { get }
    var error: String? { get set }

    func exerciseName(_ s: SetRow) -> String
    /// How this set's lift is typed, for one logged at no load.
    func exerciseMode(_ s: SetRow) -> LoadEntryMode
    /// That is known, and not a guess made without the lift's equipment.
    func knowsMode(_ s: SetRow) -> Bool
    /// Why nothing here can be fixed now, or nil.
    func fixBlockedReason() -> String?
    func readServerNotes() async
    /// The log has changed: show it. `new`: the row a fix wrote.
    func fixed(adding new: SetRow?)
    func remove(_ s: SetRow) -> Bool
}

extension FixableSession {
    func fixStart(_ s: SetRow) -> SetFixStart { SetFixes.start(s, exercise: exerciseMode(s), unit: unit) }

    /// "Barbell Squat · Set 2 · 112.5 kg × 5": a set, for the sheets about it.
    /// Warm-ups and sets are numbered apart, as everywhere else.
    func describe(_ s: SetRow) -> String {
        let warm = s.setType == .warmup
        let same = sets.map(\.row).filter { $0.exerciseId == s.exerciseId && ($0.setType == .warmup) == warm }
        let number = (same.firstIndex { $0.id == s.id } ?? same.count) + 1
        return [exerciseName(s), SessionWords.place(isWarmup: warm, number: number),
                formatSet(s, unit: unit, namesWarmup: false)].joined(separator: " · ")
    }

    func correct(_ original: SetRow, load: String, reps: Int, seconds: Int?, rpe: Double?, setType: SetType) -> Bool {
        guard let account = ready(for: original, "so nothing was changed.") else { return false }
        // The fixed set is a new row, and its note has to come along.
        if notes[original.id] == nil, !knowsServerNotes, (try? SetFixes.wasLoggedHere(account.log, original)) != true {
            error = "This set’s note could not be read yet, and fixing it now could lose it. Try again in a moment."
            Task { await readServerNotes() }
            return false
        }
        let start = fixStart(original)
        if original.loadKg == 0, load != start.text, !knowsMode(original) {
            error = "This lift could not be read, so a weight typed here could be one hand’s or both. Try again with a connection."
            return false
        }
        do {
            let new = try SetFixes.save(account.log, original: original, start: start, load: load, reps: reps,
                                        seconds: seconds, rpe: rpe, setType: setType, note: notes[original.id])
            fixed(adding: new)
        } catch {
            self.error = error.localizedDescription
            return false
        }
        account.flushSoon()
        return true
    }

    /// Take a set back (Session.tsx voidSet): a void, never a delete.
    func void(_ s: SetRow) -> Bool {
        guard let account = ready(for: s, "so nothing was removed.") else { return false }
        do {
            try SessionWrites.remove(account.log, s)
        } catch {
            self.error = error.localizedDescription
            return false
        }
        fixed(adding: nil)
        account.flushSoon()
        return true
    }

    func remove(_ s: SetRow) -> Bool { void(s) }

    private func ready(for s: SetRow, _ outcome: String) -> Account? {
        error = nil
        guard let account = fixer, account.worker.identityMatches() else {
            error = "This workout belongs to a different account than the one signed in, \(outcome)"
            return nil
        }
        if let why = fixBlockedReason() {
            error = why
            return nil
        }
        // Fixed or removed since the sheet was opened: a second fix would leave two of it.
        guard sets.contains(where: { $0.id == s.id }) else {
            error = "This set has changed since. Close this and open it again."
            return nil
        }
        return account
    }
}

/// A finished session's sets and notes, as its page shows them and fixes them.
@MainActor @Observable
final class FinishedSession: FixableSession {
    let id: String
    var fixer: Account?
    var sets: [LoggedSet] = []
    var notes: [String: String] = [:]
    var knowsServerNotes = false
    /// The sets are what the server has now, not a saved copy.
    var isFresh = false {
        didSet { canFix = fixer?.worker.identityMatches() == true && fixBlockedReason() == nil }
    }
    /// Whether the page offers it; each fix asks again.
    private(set) var canFix = false
    var unit: LoadUnit = .kg
    var error: String?
    var names: [String: String] = [:]
    /// What each lift uses.
    var kits: [String: ExerciseInfo] = [:]
    /// Counts the fixes, so a read begun before one does not undo it on screen.
    private(set) var changes = 0

    init(id: String) { self.id = id }

    func exerciseName(_ s: SetRow) -> String { names[s.exerciseId] ?? "Exercise" }

    func exerciseMode(_ s: SetRow) -> LoadEntryMode {
        guard let kit = kits[s.exerciseId] else { return .total }
        let own = fixer?.prefs.state().prefs[s.exerciseId]?.loadEntry.flatMap(LoadEntryMode.init(rawValue:))
        return LoadEntry.resolveLoadEntry(LoadEntryInput(override: own, equipment: kit.equipment, name: kit.name))
    }

    func knowsMode(_ s: SetRow) -> Bool { kits[s.exerciseId] != nil }

    func fixBlockedReason() -> String? {
        guard let log = fixer?.log else { return nil }
        return try? SetFixes.blockedReason(log, sessionId: id, readFresh: isFresh)
    }

    func readServerNotes() async {
        guard let account = fixer, let read = await account.records.setNotes(sessionId: id, setIds: sets.map(\.id).sorted()) else { return }
        notes.merge(read.value.map { ($0.setId, $0.note) }) { mine, _ in mine }
        knowsServerNotes = read.stale == nil
    }

    func fixed(adding new: SetRow?) {
        guard let account = fixer else { return }
        changes += 1
        sets = (try? SetFixes.refreshed(account.log, sessionId: id, shown: sets, adding: new,
                                        identityMatches: account.worker.identityMatches())) ?? sets
        notes.merge((try? SessionWrites.localNotes(account.log, sessionId: id)) ?? [:]) { $1 }
    }
}
