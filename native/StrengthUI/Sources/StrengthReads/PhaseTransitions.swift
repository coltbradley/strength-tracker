// The recorded moves between a season's phases (`phase_transitions`), the only
// source of which phase the athlete is in. A row nobody has confirmed is the
// coach's proposal, not a move.

import Foundation

public struct PhaseTransition: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    /// start, advance, extend, repeat, drop_back, restart or skip.
    public var kind: String
    public var fromPhaseId: String?
    public var toPhaseId: String
    public var effectiveOn: String
    public var revisedEndsOn: String?
    public var reason: String?
    /// athlete or coach.
    public var proposedBy: String
    public var createdAt: String
    public var confirmedAt: String?
    public var snapshot: TransitionSnapshot?

    public init(
        id: String, kind: String, fromPhaseId: String?, toPhaseId: String, effectiveOn: String,
        revisedEndsOn: String? = nil, reason: String?, proposedBy: String, createdAt: String,
        confirmedAt: String?, snapshot: TransitionSnapshot? = nil
    ) {
        self.id = id
        self.kind = kind
        self.fromPhaseId = fromPhaseId
        self.toPhaseId = toPhaseId
        self.effectiveOn = effectiveOn
        self.revisedEndsOn = revisedEndsOn
        self.reason = reason
        self.proposedBy = proposedBy
        self.createdAt = createdAt
        self.confirmedAt = confirmedAt
        self.snapshot = snapshot
    }

    enum CodingKeys: String, CodingKey {
        case id, kind, reason, snapshot
        case fromPhaseId = "from_phase_id", toPhaseId = "to_phase_id", effectiveOn = "effective_on"
        case revisedEndsOn = "revised_ends_on", proposedBy = "proposed_by", createdAt = "created_at", confirmedAt = "confirmed_at"
    }
}

/// What the conditions of the phase being left said when the move was
/// proposed: a memory with its own date, never today's state. The rest of the
/// stored snapshot is not read.
public struct TransitionSnapshot: Codable, Hashable, Sendable {
    public var gates: PhaseGates?
    public init(gates: PhaseGates?) { self.gates = gates }
    enum CodingKeys: String, CodingKey { case gates }

    /// Free-form JSON written by several versions of the server: one that does
    /// not hold an evaluation has none to show, and must not cost the season.
    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        gates = try? c.decodeIfPresent(PhaseGates.self, forKey: .gates)
    }
}
