// The running zones screen's read: the confirmed thresholds, the zones they
// give, and the proposed updates waiting. Its own protocol, so no strength
// screen can come to need it. Read-only, but for the athlete's answer to a proposal.

import Foundation

public protocol RunningZonesReads: ZoneProposalAnswers {
    func runningZones() async -> Cached<RunningZones>?
}

public protocol ZoneProposalAnswers: Sendable {
    /// Confirms or declines a waiting proposal, in the athlete's own name. One already answered stays as it was, and says so.
    func answerZoneProposal(id: String, isConfirmed: Bool) async throws(ZoneAnswerError)
}

/// Why an answer was not taken, in words to show.
public struct ZoneAnswerError: Error, Equatable, Sendable {
    public var message: String
    public init(_ message: String) { self.message = message }
}

/// One `v_zone_sets` row: a live threshold the athlete confirmed.
public struct ZoneAnchor: Codable, Hashable, Sendable {
    public var id: String
    /// critical_speed (m/s), aet_hr, lthr (bpm) or critical_power (W).
    public var anchor: String
    public var method: String
    public var confidence: String
    @LossyNumber public var value: Double?
    @LossyNumber public var dPrimeM: Double?
    @LossyNumber public var wPrimeJ: Double?
    public var powerSource: String?
    public var inUse: Bool
    public var measuredOn: String
    public var ageDays: Int
    /// Days between counted runs since it was measured, today included.
    public var longestGapDays: Int?
    public var stale: Bool
    /// older_than_12_weeks or running_gap_since.
    public var staleReason: String?
    public var note: String?
    public var proposedBy: String
    public var confirmedAt: String

    enum CodingKeys: String, CodingKey {
        case anchor, method, confidence, value, stale, note
        case id = "zone_set_id", dPrimeM = "d_prime_m", wPrimeJ = "w_prime_j", powerSource = "power_source"
        case inUse = "in_use", measuredOn = "measured_on", ageDays = "age_days", longestGapDays = "longest_gap_days"
        case staleReason = "stale_reason", proposedBy = "proposed_by", confirmedAt = "confirmed_at"
    }
}

/// One `v_zone_set_proposals` row: waiting for the athlete, and used for nothing.
public struct ZoneProposal: Codable, Hashable, Sendable {
    public var id: String
    public var anchor: String
    public var method: String
    public var confidence: String
    @LossyNumber public var value: Double?
    @LossyNumber public var dPrimeM: Double?
    @LossyNumber public var wPrimeJ: Double?
    public var powerSource: String?
    public var measuredOn: String
    public var note: String?
    /// coach or engine.
    public var proposedBy: String
    public var proposedAt: String
    /// The confirmed threshold it would replace; nil when there is none.
    @LossyNumber public var currentValue: Double?
    public var currentMeasuredOn: String?

    enum CodingKeys: String, CodingKey {
        case anchor, method, confidence, value, note
        case id = "zone_set_id", dPrimeM = "d_prime_m", wPrimeJ = "w_prime_j", powerSource = "power_source"
        case measuredOn = "measured_on", proposedBy = "proposed_by", proposedAt = "proposed_at"
        case currentValue = "current_value", currentMeasuredOn = "current_measured_on"
    }
}

public struct RunningZones: Codable, Sendable, Equatable {
    public var zones: AthleteZones
    public var anchors: [ZoneAnchor]
    public var proposals: [ZoneProposal]

    public init(zones: AthleteZones, anchors: [ZoneAnchor], proposals: [ZoneProposal]) {
        self.zones = zones
        self.anchors = anchors
        self.proposals = proposals
    }
}
