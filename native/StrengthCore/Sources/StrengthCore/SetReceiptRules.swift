// A logged set's receipt, ported from pwa/src/lib/setReceipt.ts and held to
// vectors/setReceipt.json. AGENTS "LAST SET claims only receipt-proven
// state": a set is `synced` only on the server's own evidence for that exact
// UUID (and, for a correction, its void too); `local` only while a write for
// it is queued here; everything else is `review`, with the reason.
//
// Named `SetReceiptRules`, not `SetReceipt`: the iPhone's StrengthStore already
// has a `SetReceipt` (its log-backed receipt), and the app imports both.

import Foundation

/// One queued write, as the receipt reads it (the PWA's OutboxEntry).
public struct ReceiptQueueEntry: Equatable, Sendable {
    /// The write itself; nil for a HELD entry, whose payload is private.
    public struct Op: Equatable, Sendable {
        public var kind: String
        public var table: String
        /// `payload.id` (a set insert's set UUID)
        public var payloadId: String?
        /// `payload.set_id` (a void's ORIGINAL set UUID)
        public var payloadSetId: String?
        public init(kind: String, table: String, payloadId: String? = nil, payloadSetId: String? = nil) {
            self.kind = kind
            self.table = table
            self.payloadId = payloadId
            self.payloadSetId = payloadSetId
        }
    }

    /// Who queued it: three states, and "unknown" is never claimed.
    public enum Owner: Equatable, Sendable {
        /// queued before multi-user (undefined): compatible with the signed-in owner
        case legacy
        /// no identity was known at enqueue (null)
        case unknown
        case user(String)
    }

    public enum State: String, Sendable {
        case waiting, held, dead
    }

    public var op: Op?
    public var owner: Owner
    /// the durable replacement -> original join of a correction
    public var correctionReplacementId: String?
    public var correctionOriginalId: String?
    public var state: State
    public var lastError: String?

    public init(op: Op?, owner: Owner, correctionReplacementId: String? = nil, correctionOriginalId: String? = nil,
                state: State, lastError: String? = nil) {
        self.op = op
        self.owner = owner
        self.correctionReplacementId = correctionReplacementId
        self.correctionOriginalId = correctionOriginalId
        self.state = state
        self.lastError = lastError
    }
}

public struct SetReceiptProjection: Equatable, Sendable {
    public enum State: String, Sendable {
        case local, synced, review
    }

    public var state: State
    /// set for `review` only
    public var reason: String?

    public init(state: State, reason: String? = nil) {
        self.state = state
        self.reason = reason
    }
}

public enum SetReceiptRules {
    static func ownerMatches(_ entry: ReceiptQueueEntry, _ ownerId: String) -> Bool {
        switch entry.owner {
        case .legacy: true
        case .unknown: false
        case .user(let id): jsStringEquals(id, ownerId)
        }
    }

    static func isOwnedByOther(_ entry: ReceiptQueueEntry, _ ownerId: String) -> Bool {
        // `user_id !== undefined && user_id !== ownerId`: null counts as other.
        switch entry.owner {
        case .legacy: false
        case .unknown: true
        case .user(let id): !jsStringEquals(id, ownerId)
        }
    }

    static func opMatchesSet(_ entry: ReceiptQueueEntry, _ setId: String) -> Bool {
        guard let op = entry.op, op.kind == "insert", op.table == "sets", let id = op.payloadId else { return false }
        return jsStringEquals(id, setId)
    }

    /// set_voids is keyed by the ORIGINAL set's UUID in payload.set_id.
    static func opMatchesVoid(_ entry: ReceiptQueueEntry, _ setId: String) -> Bool {
        guard let op = entry.op, op.kind == "insert", op.table == "set_voids", let id = op.payloadSetId else { return false }
        return jsStringEquals(id, setId)
    }

    static func replaces(_ entry: ReceiptQueueEntry, _ setId: String) -> Bool {
        entry.correctionReplacementId.map { jsStringEquals($0, setId) } ?? false
    }

    static func review(_ reason: String) -> SetReceiptProjection { SetReceiptProjection(state: .review, reason: reason) }

    /// What this set's receipt may claim, from the server's readback and this
    /// device's queue. `correctionOf` is the original's UUID when the set is a
    /// correction's replacement.
    public static func projectSetReceipt(
        setId: String, ownerId: String, serverSetIds: Set<String>, serverVoidIds: Set<String>,
        entries: [ReceiptQueueEntry], correctionOf: String? = nil
    ) -> SetReceiptProjection {
        let relevant = entries.filter {
            opMatchesSet($0, setId) || opMatchesVoid($0, correctionOf ?? setId) || replaces($0, setId)
        }
        if relevant.contains(where: { $0.owner == .unknown }) { return review("The queued write has no known owner.") }
        if relevant.contains(where: { replaces($0, setId) && isOwnedByOther($0, ownerId) }) {
            return review("Correction metadata belongs to another owner.")
        }
        let own = relevant.filter { ownerMatches($0, ownerId) }
        let original = correctionOf ?? own.first { replaces($0, setId) }?.correctionOriginalId
        let setOps = own.filter { opMatchesSet($0, setId) }
        let voidOps = own.filter { opMatchesVoid($0, original ?? setId) }
        let rejected = (setOps + voidOps).first { $0.state == .dead }
        let replacementOnServer = serverSetIds.contains(setId)
        let voidOnServer = serverVoidIds.contains(original ?? setId)

        if let original {
            if replacementOnServer && voidOnServer { return SetReceiptProjection(state: .synced) }
            if let rejected {
                // The replacement is on the server but the void of the original
                // was refused: both rows are live there until it is retried.
                if replacementOnServer && opMatchesVoid(rejected, original) {
                    let detail = rejected.lastError.map { $0.isEmpty ? "" : " \($0)" } ?? ""
                    return review("The corrected set is saved, but the void of the original was rejected. Both are live on the server until it is retried.\(detail)")
                }
                return review(rejected.lastError ?? "A correction write was rejected.")
            }
            if !setOps.isEmpty || !voidOps.isEmpty { return SetReceiptProjection(state: .local) }
            return review("Exact replacement and original void evidence is incomplete.")
        }

        if serverVoidIds.contains(setId) {
            return serverSetIds.contains(setId)
                ? SetReceiptProjection(state: .synced)
                : review("The void is confirmed, but the set row was not read back.")
        }
        if let rejected { return review(rejected.lastError ?? "A set write was rejected.") }
        if !voidOps.isEmpty { return SetReceiptProjection(state: .local) }
        if replacementOnServer { return SetReceiptProjection(state: .synced) }
        if !setOps.isEmpty { return SetReceiptProjection(state: .local) }
        return review("No exact server or queued operation confirms this set.")
    }

    /// Whether this set's queued writes are HELD: on the phone and healthy,
    /// but not sending, and the receipt says so.
    public static func setQueueHeld(_ entries: [ReceiptQueueEntry], _ setId: String, _ correctionOf: String? = nil) -> Bool {
        entries.contains {
            $0.state == .held
                && (opMatchesSet($0, setId) || opMatchesVoid($0, correctionOf ?? setId) || replaces($0, setId))
        }
    }

    /// A correction is TWO live rows on the server until its void lands: while
    /// the replacement's receipt is still `local`, this names the original.
    public static func correctionWaiting(
        _ receipt: SetReceiptProjection, _ correctionLinks: [String: String], _ setId: String
    ) -> String? {
        guard let originalId = correctionLinks[setId], receipt.state == .local else { return nil }
        return originalId
    }
}
