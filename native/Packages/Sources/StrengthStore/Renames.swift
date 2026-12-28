// A person's own name for a run, a ski day or a workout, queued like every
// other write: kept on this phone first, sent under one id, safe to send
// twice (server: mutations.rename_activity_v1 and rename_session_v1). There is
// no table path: a server that will not take the mutation holds it here.
//
// Of two renames of one thing the later stands: the log sends in order.

import Foundation

/// What the log keeps. Only the id and the name are sent.
public struct Rename: Codable, Equatable, Sendable {
    public var id: String
    /// nil goes back to the original.
    public var name: String?
    /// What this phone says meanwhile: the name, or the original where it is known.
    public var shows: String?
    /// The title it replaced: a page read before the rename still has it.
    public var was: String

    public init(id: String, name: String?, shows: String?, was: String) {
        self.id = id
        self.name = name
        self.shows = shows
        self.was = was
    }
}

extension SessionWrites {
    public static func renameActivity(_ log: MutationLog, _ r: Rename) throws {
        try log.append([NewMutation(name: .renameActivity, payload: r, sessionId: nil, entityId: r.id)])
    }

    /// Waits behind the workout's own start, where this phone queued it.
    public static func renameSession(_ log: MutationLog, _ r: Rename) throws {
        try log.append([NewMutation(name: .renameSession, payload: r, dependsOn: sessionParent(log, r.id),
                                    sessionId: r.id, entityId: r.id)])
    }
}
