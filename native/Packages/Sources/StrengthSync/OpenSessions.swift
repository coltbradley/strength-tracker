// Open sessions and the calendar (ST-148, audit A-6): the overnight sweep, the
// orphan for Today's card, and the gate that keeps the sweep off a live
// session at midnight. A port of pwa/src/lib/data.ts `syncOpenSessions` and
// Today.tsx's re-run rule, with the same injected port, so the whole matrix is
// a table test with no database (OpenSessionsTests).
//
// AGENTS "Empty session" (docs/rules/record.md):
//   - A session left open past its calendar day auto-completes at its last
//     live set (ended_at clamped to started_at). Any device may complete.
//   - It is discarded only when the server has no set for it, this device has
//     none queued, AND this device holds its active pointer. "Empty" is a
//     server-confirmed zero, and only the device that started a session can
//     know that its own empty queue is the whole truth.
//   - Someone else's open session that looks empty stays OPEN: an open session
//     is a card on Today; a wrong discard is training only SQL can find again.
//   - A session with a queued update or queued sets on this device is left
//     alone until the queue has drained.

import Foundation
import StrengthStore

/// An open (not ended, not discarded) session, as the server lists it.
public struct OpenSessionRow: Codable, Equatable, Sendable, Identifiable {
    public var id: String
    public var plannedWorkoutId: String?
    public var startedAt: String

    public init(id: String, plannedWorkoutId: String?, startedAt: String) {
        self.id = id
        self.plannedWorkoutId = plannedWorkoutId
        self.startedAt = startedAt
    }

    enum CodingKeys: String, CodingKey {
        case id
        case plannedWorkoutId = "planned_workout_id"
        case startedAt = "started_at"
    }
}

/// One session row's closed state, as the server has it.
public struct SessionClosedState: Codable, Equatable, Sendable {
    public var endedAt: String?
    public var discardedAt: String?

    public init(endedAt: String?, discardedAt: String?) {
        self.endedAt = endedAt
        self.discardedAt = discardedAt
    }

    enum CodingKeys: String, CodingKey {
        case endedAt = "ended_at"
        case discardedAt = "discarded_at"
    }
}

/// What the sweep asks. Everything is the server's answer except
/// `queuedSetCount`, which is this device's log on purpose: the server cannot
/// see what has not finished uploading.
public protocol OpenSessionPort: Sendable {
    /// open sessions, oldest first
    func listOpen() async throws -> [OpenSessionRow]
    /// when the session's newest live set was performed, nil if it has none
    func lastSetAt(_ sessionId: String) async throws -> String?
    /// when the session's newest set of ANY kind was performed, voided ones
    /// included (`sets`, not `v_live_sets`); nil if it has none
    func lastAnySetAt(_ sessionId: String) async throws -> String?
    /// close a session that is still open (no-op if it closed meanwhile)
    func complete(_ sessionId: String, endedAt: String) async throws
    /// discard a session that is STILL OPEN (throws `OpenSessionError` with
    /// code "23514" when Postgres refuses it because the session has sets);
    /// false when it had already been
    /// ended or discarded elsewhere, in which case nothing changed
    func discard(_ sessionId: String, discardedAt: String) async throws -> Bool
    /// nil when the server has never seen the row (its insert may be queued)
    func closedState(_ sessionId: String) async throws -> SessionClosedState?
    /// this session's sets still queued on THIS device
    func queuedSetCount(_ sessionId: String) async throws -> Int
}

public struct OpenSessionSync: Equatable, Sendable {
    /// sessions auto-completed this pass
    public var autoCompleted = 0
    /// empty stale sessions this device held, discarded this pass
    public var autoDiscarded = 0
    /// the active pointer named a session that is now closed: clear it
    public var clearedActive = false
    /// a same-day open session this device does not hold (Today's card:
    /// resume, finish or discard)
    public var orphan: OpenSessionRow?

    public init(autoCompleted: Int = 0, autoDiscarded: Int = 0, clearedActive: Bool = false,
                orphan: OpenSessionRow? = nil) {
        self.autoCompleted = autoCompleted
        self.autoDiscarded = autoDiscarded
        self.clearedActive = clearedActive
        self.orphan = orphan
    }
}

/// When the sweep runs (Today.tsx). The first run after launch always goes:
/// an active pointer at yesterday's session is exactly what a fresh launch has
/// to clear. A later re-run (the day changed under a running app) stands down
/// while this device holds a live session: crossing midnight mid-workout is
/// ordinary (a 23:50 start), and the sweep would see a session "started
/// yesterday", auto-complete it and clear the pointer under someone still
/// lifting. A genuinely abandoned session is caught on the next launch, or the
/// next run with no session in progress.
public struct SweepGate: Sendable {
    public private(set) var hasRun = false
    public init() {}

    public mutating func shouldRun(holdingLiveSession: Bool) -> Bool {
        if hasRun && holdingLiveSession { return false }
        hasRun = true
        return true
    }
}

public enum OpenSessions {
    /// The local calendar day of a timestamp, as "yyyy-MM-dd" in `timeZone`.
    public static func localDay(of iso: String, timeZone: TimeZone = .current) -> String? {
        guard let d = ISOTime.date(iso) else { return nil }
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = timeZone
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: d)
    }

    /// Reconcile open sessions with the calendar. Online only: a throw means
    /// "offline, try on the next run". `localDayOf` maps a timestamp to the
    /// local calendar date (nil when unreadable: left alone, as today's);
    /// `today` is that date now. `pendingUpdateIds` are sessions with a queued
    /// update on this device (flush first, then ask): neither auto-closed nor
    /// surfaced.
    public static func sync(
        activeId: String?,
        today: String,
        localDayOf: (String) -> String? = { localDay(of: $0) },
        pendingUpdateIds: Set<String> = [],
        port: OpenSessionPort,
        now: () -> Date = Date.init
    ) async throws -> OpenSessionSync {
        let open = try await port.listOpen().filter { !pendingUpdateIds.contains($0.id) }
        var out = OpenSessionSync()
        func isPast(_ s: OpenSessionRow) -> Bool { localDayOf(s.startedAt).map { $0 < today } ?? false }

        for s in open where isPast(s) {
            // Sets still in this device's queue: the server's answer is not the
            // whole truth. Completing would stamp an ended_at earlier than the
            // real last set; discarding would soft-delete a workout mid-upload.
            if try await port.queuedSetCount(s.id) > 0 { continue }
            if let last = try await port.lastSetAt(s.id) {
                // Complete at the last live set, clamped (ended_at >= started_at).
                try await port.complete(s.id, endedAt: later(last, s.startedAt))
                out.autoCompleted += 1
                if activeId == s.id { out.clearedActive = true }
            } else if s.id == activeId {
                // Only the device holding the pointer may discard: its absent
                // queue is the one piece of evidence that "no sets" is true.
                do {
                    if try await port.discard(s.id, discardedAt: ISOTime.string(now())) { out.autoDiscarded += 1 }
                } catch let refused as OpenSessionError where refused.code == "23514" {
                    // Postgres refused: the session HAS sets. The discard guard
                    // counts every `sets` row, voided ones included, while
                    // "empty" above was read off `v_live_sets`, so a session
                    // whose sets were all voided lands here (#108). It has
                    // history: complete it at its last set, of any kind,
                    // clamped, instead of failing the whole sweep on every
                    // launch.
                    let last = try await port.lastAnySetAt(s.id) ?? s.startedAt
                    try await port.complete(s.id, endedAt: later(last, s.startedAt))
                    out.autoCompleted += 1
                }
                // false: closed elsewhere since the listing. Closed either way.
                out.clearedActive = true
            }
            // else: someone else's open session that looks empty. Left OPEN.
        }

        // The pointer can also name a session finished or discarded elsewhere.
        // A row MISSING from the server is different (its insert may still be
        // queued), so only a row that exists and is closed clears it.
        if let activeId, !out.clearedActive,
           let row = try await port.closedState(activeId), row.endedAt != nil || row.discardedAt != nil {
            out.clearedActive = true
        }

        let holdsValidActive = activeId != nil && !out.clearedActive
        out.orphan = open.first { !isPast($0) && (!holdsValidActive || $0.id != activeId) }
        return out
    }

    /// The orphan to show once the sweep has answered. A workout can start on
    /// this phone while it is asking, and the server then lists that one too:
    /// what this phone holds now, began since (`startedSince`), or has an
    /// unsent finish or discard for is not a session it lost track of. One it
    /// began earlier and holds no pointer to still is.
    public static func unclaimed(_ orphan: OpenSessionRow?, activeId: String?, startedSince: Set<String>,
                                 pendingUpdateIds: Set<String>) -> OpenSessionRow? {
        guard let orphan, orphan.id != activeId, !startedSince.contains(orphan.id), !pendingUpdateIds.contains(orphan.id) else { return nil }
        return orphan
    }

    /// The later of two timestamps (parsed when both parse, else as text).
    static func later(_ a: String, _ b: String) -> String {
        if let da = ISOTime.date(a), let db = ISOTime.date(b) { return da >= db ? a : b }
        return a > b ? a : b
    }
}
