// The session-lifecycle writes and local facts behind the End screen's
// Discard, Today's orphan card and the overnight sweep (ST-148, audit A-6).
// Ports of the PWA's discard path (End.tsx, Today.tsx), discardOutcome.ts and
// the outbox's pendingSets / pendingSessionUpdateIds.

import Foundation

/// What became of a queued session discard (discardOutcome.ts). Queued is not
/// accepted: a discard of a session that has sets is refused by Postgres
/// (23514, permanent) and goes dead in the log, so nothing may say "Session
/// discarded" until the log itself says the server took it.
public enum DiscardOutcome: Equatable, Sendable {
    /// acknowledged (or gone from the log): the server took it
    case discarded
    /// still waiting (offline, or held for its owner): applies later
    case queued
    /// the server refused it; it is dead in the log and the session stands.
    /// `hasSets` is the 23514 "contains sets" refusal: a set reached the
    /// session first (another device, or a late upload)
    case refused(hasSets: Bool, message: String)
}

/// How many sets a session has, and whether that number can be trusted
/// (data.ts `resolveSessionSetCount`).
public struct SessionSetCount: Equatable, Sendable {
    public var count: Int
    /// false for a local zero the server has not confirmed
    public var authoritative: Bool

    public init(count: Int, authoritative: Bool) {
        self.count = count
        self.authoritative = authoritative
    }

    /// AGENTS "Empty session": only a server-confirmed zero may lead with
    /// Discard. A local zero can simply mean this phone never had the sets
    /// (an adopted orphan whose server read failed looks exactly like one).
    public var confirmedEmpty: Bool { authoritative && count == 0 }
}

extension SessionWrites {
    /// `local`: the sets this phone can see; `server`: a FRESH server count,
    /// nil when the server could not be asked (offline, refused, cached).
    public static func resolveSessionSetCount(local: Int, server: Int?) -> SessionSetCount {
        if local > 0 { return SessionSetCount(count: local, authoritative: true) }
        guard let server else { return SessionSetCount(count: 0, authoritative: false) }
        return SessionSetCount(count: server, authoritative: true)
    }

    /// Discard: a `discarded_at` patch on its own (the mutation contract sends
    /// it as `discard_session`), queued behind the session's own insert when
    /// this device queued that. Only for a session the lifter chose to throw
    /// away: the End screen offers it on a SERVER-confirmed zero, the orphan
    /// card on an explicit, armed tap. Postgres is the guard either way.
    @discardableResult
    public static func discard(_ log: MutationLog, sessionId: String, at: Date = Date()) throws -> Mutation {
        let patch = SessionPatch(sessionId: sessionId, discardedAt: ISOTime.string(at))
        return try log.append([NewMutation(name: .patchSession, payload: patch,
                                           dependsOn: sessionParent(log, sessionId),
                                           sessionId: sessionId, entityId: sessionId)], now: at)[0]
    }

    /// What the queued discard `mutationId` has come to, from the log alone.
    public static func discardOutcome(_ log: MutationLog, mutationId: String) throws -> DiscardOutcome {
        guard let m = try log.mutation(mutationId) else { return .discarded }
        switch m.state {
        case .acked: return .discarded
        case .pending, .sending, .held: return .queued
        case .dead:
            let message = m.lastErrorMessage ?? "The server refused this discard."
            let hasSets = message.range(of: "contains sets", options: .caseInsensitive) != nil
            return .refused(hasSets: hasSets, message: message)
        }
    }

    /// This session's sets that the server has not acknowledged on this
    /// device: pending, sending or dead (a dead set was still ASKED for). Any
    /// of them means the server's count is not the whole truth.
    public static func queuedSetCount(_ log: MutationLog, sessionId: String) throws -> Int {
        try log.forSession(sessionId).filter { $0.name == .logSet && $0.state != .acked }.count
    }

    /// Sessions with an unacknowledged patch on this device (a finish, a
    /// discard, a rating; dead included). The server has not heard, so the
    /// sweep neither auto-closes nor surfaces them.
    public static func pendingUpdateSessionIds(_ log: MutationLog) throws -> Set<String> {
        Set(try log.all().filter { $0.name == .patchSession && $0.state != .acked }.compactMap(\.sessionId))
    }
}
