// The strength-session writes, as the PWA makes them, on top of the log:
// start, log a set, correct a set (void held behind its replacement), set
// notes, finish. And the local view of a session's sets with their receipts.

import Foundation
import CoreBridge

public struct SetWriteRefused: Error, LocalizedError, Equatable {
    public let message: String
    public init(_ message: String) { self.message = message }
    public var errorDescription: String? { message }
}

/// What a set's own writes can PROVE (AGENTS "LAST SET claims only
/// receipt-proven state"). Never "already saved" on a guess.
public enum SetReceipt: Equatable, Sendable {
    /// committed to this phone's log, not yet acknowledged
    case onThisPhone
    /// the worker is sending this set's write right now
    case sending
    /// the server acknowledged this exact set UUID
    case saved
    /// a correction whose replacement is saved but whose void is still queued:
    /// the server has BOTH rows live until it lands
    case correctionWaiting
    /// rejected; kept, exportable, maybe retryable
    case needsReview(String)
    /// queued under an account that is not the live one (or identity unknown)
    case held

    public var label: String {
        switch self {
        case .onThisPhone: "On this phone"
        case .sending: "Sending"
        case .saved: "Saved"
        case .correctionWaiting: "Correction waiting to send"
        case .needsReview: "Needs review"
        case .held: "Held"
        }
    }
}

public struct LoggedSet: Identifiable, Equatable, Sendable {
    public var row: SetRow
    public var receipt: SetReceipt
    public var id: String { row.id }
}

public enum SessionWrites {
    /// DB checks: reps 0...100, rest 0...3600, duration 1...7200, rpe 5...10 in halves.
    public static func validate(_ s: SetRow) throws {
        let verdict = isAcceptedAuthoredLoad(loadKg: s.loadKg, loadEntry: s.loadEntry, enteredLoad: s.enteredLoad,
                                             enteredUnit: s.enteredUnit)
        if case let .rejected(_, message) = verdict {
            throw SetWriteRefused("This set's load is inconsistent (\(message)) and was not saved. Re-enter the weight.")
        }
        if !(0...100).contains(s.reps) { throw SetWriteRefused("Reps must be between 0 and 100.") }
        if let r = s.restSecondsActual, !(0...3600).contains(r) {
            throw SetWriteRefused("Rest must be between 0 and 3600 seconds.")
        }
        if let d = s.durationSeconds, !(1...7200).contains(d) {
            throw SetWriteRefused("A timed set needs a duration of 1 to 7200 seconds, so it was not saved.")
        }
        if let rpe = s.rpe, !(rpe >= 5 && rpe <= 10 && (rpe * 2).rounded() == rpe * 2) {
            throw SetWriteRefused("RPE must be 5 to 10 in half points.")
        }
    }

    /// AGENTS: a session bootstrap that FAILED is not an empty log. If the
    /// server's sets for this session could not be read fresh, LOG is refused
    /// (set_index would be computed on top of sets we cannot see, and `sets`
    /// is append-only) unless this device started the session, so every set
    /// of it is in this log. Returns the reason, or nil when logging is safe.
    public static func logBlockedReason(_ log: MutationLog, sessionId: String, serverReadFresh: Bool) throws -> String? {
        if serverReadFresh { return nil }
        if try log.forSession(sessionId).contains(where: { $0.name == .insertSession }) { return nil }
        return "This workout’s sets could not be read, so LOG is unavailable. Pull to reload and try again."
    }

    public static func startSession(_ log: MutationLog, _ s: SessionInsert) throws {
        try log.append([NewMutation(name: .insertSession, payload: s, sessionId: s.id, entityId: s.id)])
    }

    /// The parent session's own insert, when this device queued it: a set waits behind it.
    static func sessionParent(_ log: MutationLog, _ sessionId: String) throws -> [String] {
        try log.forSession(sessionId).filter { $0.name == .insertSession }.map(\.mutationId)
    }

    @discardableResult
    public static func logSet(_ log: MutationLog, _ s: SetRow) throws -> Mutation {
        try validate(s)
        return try log.append([NewMutation(name: .logSet, payload: s, dependsOn: sessionParent(log, s.sessionId),
                                           sessionId: s.sessionId, entityId: s.id)])[0]
    }

    /// AGENTS: load, reps, type and rpe decide a no-op; load_entry does not.
    public static func isNoopCorrection(old: SetRow, loadKg: Double, reps: Int, setType: SetType, rpe: Double?) -> Bool {
        old.loadKg == loadKg && old.reps == reps && old.setType == setType && old.rpe == rpe
    }

    /// A correction: the replacement keeps the old row's place (set_index,
    /// performed_at, rest, prescription), and the void of the original is
    /// HELD behind it (insert before void, never the reverse). One transaction.
    /// Returns nil when the correction changes nothing. `durationSeconds` is a
    /// timed set's; nil leaves the original's.
    @discardableResult
    public static func correct(_ log: MutationLog, original: SetRow, built: BuiltLoad, reps: Int, setType: SetType,
                               rpe: Double?, durationSeconds: Int? = nil, note: String? = nil,
                               now: Date = Date()) throws -> SetRow? {
        let duration = original.durationSeconds == nil ? nil : durationSeconds ?? original.durationSeconds
        if duration == original.durationSeconds,
           isNoopCorrection(old: original, loadKg: built.loadKg, reps: reps, setType: setType, rpe: rpe) {
            return nil
        }
        var next = original
        next.id = UUID().uuidString.lowercased()
        next.loadKg = built.loadKg
        next.reps = reps
        next.setType = setType
        next.rpe = rpe
        next.durationSeconds = duration
        if built.loadKg != original.loadKg {
            next.loadEntry = built.loadEntry.rawValue
            next.enteredLoad = built.enteredLoad
            next.enteredUnit = built.enteredUnit?.rawValue
        }
        try validate(next)
        let insert = try NewMutation(name: .logSet, payload: next, dependsOn: sessionParent(log, next.sessionId),
                                     sessionId: next.sessionId, entityId: next.id)
        let void = try NewMutation(name: .voidSet, payload: SetVoidInsert(setId: original.id), dependsOn: [insert.id],
                                   sessionId: original.sessionId, entityId: original.id)
        var batch = [insert, void]
        if let note, !note.isEmpty {
            batch.append(try NewMutation(name: .setNote,
                                         payload: SetNoteUpsert(setId: next.id, note: note, updatedAt: ISOTime.string(now)),
                                         dependsOn: [insert.id], sessionId: next.sessionId, entityId: next.id))
        }
        try log.append(batch, now: now)
        return next
    }

    /// Take a set back: its void alone, behind the set's own write if this
    /// phone still has it. The row itself is never edited or deleted.
    @discardableResult
    public static func remove(_ log: MutationLog, _ s: SetRow) throws -> Mutation {
        let parents = try log.forSession(s.sessionId).filter { $0.name == .logSet && $0.entityId == s.id }.map(\.mutationId)
        return try log.append([NewMutation(name: .voidSet, payload: SetVoidInsert(setId: s.id), dependsOn: parents,
                                           sessionId: s.sessionId, entityId: s.id)])[0]
    }

    /// `set_notes.note`, in characters as Postgres counts them (setNotes.ts SET_NOTE_MAX_CHARS).
    public static let setNoteMaxChars = 1000

    /// How many characters over the limit `note` is; 0 when it fits.
    public static func setNoteExcess(_ note: String) -> Int { max(0, note.unicodeScalars.count - setNoteMaxChars) }

    public static func setNote(_ log: MutationLog, sessionId: String, setId: String, note: String, now: Date = Date()) throws {
        guard setNoteExcess(note) == 0 else {
            throw SetWriteRefused("A note can be \(setNoteMaxChars) characters. Shorten it to save.")
        }
        let parents = try log.forSession(sessionId).filter { $0.name == .logSet && $0.entityId == setId }.map(\.mutationId)
        try log.append([NewMutation(name: .setNote,
                                    payload: SetNoteUpsert(setId: setId, note: note, updatedAt: ISOTime.string(now)),
                                    dependsOn: parents, sessionId: sessionId, entityId: setId)], now: now)
    }

    /// Finish: the still-skipped entries' `session_skips` rows FIRST, then the
    /// close, in one transaction (End.tsx queues skips before the patch).
    public static func finish(_ log: MutationLog, sessionId: String, endedAt: Date, sessionRpe: Double?,
                              bodyweightKg: Double? = nil, note: String? = nil, skips: [SessionSkipInsert] = []) throws {
        // A session's weigh-in is the other home of bodyweight (record.md):
        // it rides on the Finish patch, never bodyweight_log.
        if let kg = bodyweightKg, !Bodyweight.isValid(kg) {
            throw SetWriteRefused("Bodyweight must be between 1 and 400 kg.")
        }
        let parents = try sessionParent(log, sessionId)
        var batch = try skips.map { s -> NewMutation in
            if let r = s.reason, r.count > 200 { throw SetWriteRefused("A skip reason is at most 200 characters.") }
            return try NewMutation(name: .insertSessionSkip, payload: s, dependsOn: parents, sessionId: sessionId, entityId: s.id)
        }
        // `sessions.notes`: the lifter's words on the whole session. Blank is
        // no answer, and an absent field leaves what is there alone.
        let words = note?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        let patch = SessionPatch(sessionId: sessionId, endedAt: ISOTime.string(endedAt), sessionRpe: sessionRpe,
                                 notes: words.isEmpty ? nil : words,
                                 bodyweightKg: bodyweightKg.map { ($0 * 100).rounded() / 100 })
        batch.append(try NewMutation(name: .patchSession, payload: patch, dependsOn: parents, sessionId: sessionId,
                                     entityId: sessionId))
        try log.append(batch, now: endedAt)
    }

    public static func checkIn(_ log: MutationLog, _ c: CheckinInsert) throws {
        guard !c.isEmpty else { throw SetWriteRefused("Say something, pick a tag or an energy to check in.") }
        if let e = c.energy, !(1...5).contains(e) { throw SetWriteRefused("Energy is 1 to 5.") }
        guard c.userId == log.ownerId else { throw SetWriteRefused("This check-in belongs to another account.") }
        try log.append([NewMutation(name: .insertCheckin, payload: c, sessionId: nil, entityId: c.id)])
    }

    /// A check-in with pain: its new episode (when it matches none), the
    /// check-in and how much it hurts, in that order, in one transaction (both
    /// wait for the episode, also for one still queued from before).
    public static func checkIn(_ log: MutationLog, episode: SymptomEpisodeInsert?, checkin c: CheckinInsert,
                               painCheck: PainCheckInsert? = nil) throws {
        guard !c.isEmpty else { throw SetWriteRefused("Say something, pick a tag or an energy to check in.") }
        if let e = c.energy, !(1...5).contains(e) { throw SetWriteRefused("Energy is 1 to 5.") }
        if let p = painCheck?.pain, !(0...10).contains(p) { throw SetWriteRefused("Pain is 0 to 10.") }
        guard c.userId == log.ownerId, episode == nil || episode!.userId == log.ownerId, painCheck == nil || painCheck!.userId == log.ownerId else {
            throw SetWriteRefused("This check-in belongs to another account.")
        }
        var batch: [NewMutation] = []
        if let episode {
            batch.append(try NewMutation(name: .insertEpisode, payload: episode, sessionId: nil, entityId: episode.id))
        }
        let opened = batch.map(\.id)
        batch.append(try NewMutation(name: .insertCheckin, payload: c, dependsOn: opened, sessionId: nil, entityId: c.id))
        if let painCheck {
            let queued = try log.all().filter { $0.name == .insertEpisode && $0.entityId == painCheck.episodeId && $0.state != .acked }.map(\.mutationId)
            batch.append(try NewMutation(name: .recordPainCheck, payload: painCheck, dependsOn: opened + queued, sessionId: nil, entityId: painCheck.id))
        }
        try log.append(batch)
    }

    /// "Cleared up": close the episode today. Waits behind its own insert if that is still queued.
    public static func closeEpisode(_ log: MutationLog, id: String, on day: String) throws {
        let parents = try log.all().filter { $0.name == .insertEpisode && $0.entityId == id && $0.state != .acked }.map(\.mutationId)
        try log.append([NewMutation(name: .closeEpisode, payload: EpisodeClose(id: id, closedOn: day), dependsOn: parents,
                                    sessionId: nil, entityId: id)])
    }

    /// The newest note this log holds for each set (set_notes is last-write-wins).
    public static func localNotes(_ log: MutationLog, sessionId: String) throws -> [String: String] {
        var out: [String: String] = [:]
        for m in try log.forSession(sessionId) where m.name == .setNote {
            if let n = try? m.decodeArgs(SetNoteUpsert.self) { out[n.setId] = n.note }
        }
        return out
    }

    /// The session's live sets: the server's live rows ∪ this log's sets, minus
    /// every void (server or local), each with its proven receipt.
    ///
    /// From the local store, whose rows are no fresh read: `serverVoids` are the
    /// voids it holds for this log's sets, and `settled` the mutations its rows
    /// already include. A set in either that is not among `serverSets` was taken
    /// away on the server, and the log's copy must not bring it back.
    public static func liveSets(_ log: MutationLog, sessionId: String, serverSets: [SetRow], identityMatches: Bool,
                                serverVoids: Set<String> = [], settled: Set<String> = []) throws -> [LoggedSet] {
        let mutations = try log.forSession(sessionId)
        var rows: [String: SetRow] = [:]
        for s in serverSets { rows[s.id] = s }
        var setWrite: [String: Mutation] = [:]
        var voidWrite: [String: Mutation] = [:] // original set id -> its void
        var replacementOf: [String: String] = [:] // replacement id -> original id
        for m in mutations {
            switch m.name {
            case .logSet:
                if let s = try? m.decodeArgs(SetRow.self) {
                    let takenAway = serverVoids.contains(s.id) || settled.contains(m.mutationId)
                    rows[s.id] = rows[s.id] ?? (takenAway ? nil : s)
                    setWrite[s.id] = m
                }
            case .voidSet:
                if let target = m.entityId { voidWrite[target] = m }
            default: break
            }
        }
        for (original, v) in voidWrite {
            if let parent = v.dependencies.first,
               let replacement = mutations.first(where: { $0.mutationId == parent })?.entityId {
                replacementOf[replacement] = original
            }
        }
        let serverIds = Set(serverSets.map(\.id))
        var out: [LoggedSet] = []
        for row in rows.values where voidWrite[row.id] == nil {
            out.append(LoggedSet(row: row, receipt: receipt(
                setWrite: setWrite[row.id], onServer: serverIds.contains(row.id),
                pendingVoid: replacementOf[row.id].flatMap { voidWrite[$0] }, identityMatches: identityMatches)))
        }
        return out.sorted { SetRow.chronological($0.row, $1.row) }
    }

    static func receipt(setWrite: Mutation?, onServer: Bool, pendingVoid: Mutation?, identityMatches: Bool) -> SetReceipt {
        if let w = setWrite, w.state == .dead { return .needsReview(w.lastErrorMessage ?? "The set was rejected.") }
        if let v = pendingVoid, v.state == .dead {
            return .needsReview("The corrected set is saved, but the void of the original was rejected. Both are live on the server until it is retried.")
        }
        let saved = onServer || setWrite?.state == .acked
        if saved {
            if let v = pendingVoid, v.state != .acked { return .correctionWaiting }
            return .saved
        }
        guard let w = setWrite else { return .needsReview("No exact server or queued operation confirms this set.") }
        // Held for its owner, or held because the server will not take this
        // write yet (unsupported): safe here, not sent.
        if !identityMatches || w.state == .held { return .held }
        return w.state == .sending ? .sending : .onThisPhone
    }
}
