// Injury history the COACH proposed from something the athlete said in chat
// (propose_injury_episode, ST-108). A proposal is not a fact: it is left out
// of v_injury_state until the athlete says yes here. The decision is the
// PWA's direct, online update (lib/injuryProposals.ts), guarded to rows still
// waiting; the trigger stamps the time and refuses anyone but the owner.

import Foundation
import StrengthStore
import Supabase

public struct InjuryProposal: Codable, Equatable, Sendable, Identifiable {
    public var episodeId: String
    public var bodyRegion: String
    public var side: EpisodeSide?
    public var openedOn: String
    public var closedOn: String?
    public var status: String
    public var note: String?
    public var proposedAt: String
    public var id: String { episodeId }

    public init(episodeId: String, bodyRegion: String, side: EpisodeSide?, openedOn: String, closedOn: String?,
                status: String, note: String?, proposedAt: String) {
        self.episodeId = episodeId
        self.bodyRegion = bodyRegion
        self.side = side
        self.openedOn = openedOn
        self.closedOn = closedOn
        self.status = status
        self.note = note
        self.proposedAt = proposedAt
    }

    enum CodingKeys: String, CodingKey {
        case side, status, note
        case episodeId = "episode_id", bodyRegion = "body_region", openedOn = "opened_on", closedOn = "closed_on"
        case proposedAt = "proposed_at"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        episodeId = try c.decode(String.self, forKey: .episodeId)
        bodyRegion = try c.decode(String.self, forKey: .bodyRegion)
        side = try? c.decodeIfPresent(EpisodeSide.self, forKey: .side)
        openedOn = try c.decode(String.self, forKey: .openedOn)
        closedOn = try c.decodeIfPresent(String.self, forKey: .closedOn)
        status = (try? c.decode(String.self, forKey: .status)) ?? "active"
        note = try c.decodeIfPresent(String.self, forKey: .note)
        proposedAt = try c.decode(String.self, forKey: .proposedAt)
    }

    public var label: String {
        InjuryState(episodeId: episodeId, bodyRegion: bodyRegion, side: side, openedOn: openedOn, closedOn: closedOn,
                    lastReportedAt: nil, lastReportedOn: nil, reports: 0, state: status).label
    }
}

public final class InjuryProposalService: @unchecked Sendable {
    let drafts: CoachDraftService

    public init(config: SupabaseConfig, auth: AuthClient) {
        drafts = CoachDraftService(config: config, auth: auth)
    }

    public func proposals(ownerId: String) async throws -> [InjuryProposal] {
        let data = try await drafts.request("v_injury_proposals", [
            ("select", "episode_id,body_region,side,opened_on,closed_on,status,note,proposed_at"),
            ("user_id", "eq.\(ownerId)"), ("order", "proposed_at.desc"),
        ])
        return try JSONDecoder().decode([InjuryProposal].self, from: data)
    }

    public func confirm(_ id: String) async throws { try await decide(id, "confirmed_at") }
    public func dismiss(_ id: String) async throws { try await decide(id, "dismissed_at") }

    func decide(_ id: String, _ column: String) async throws {
        let body = try JSONSerialization.data(withJSONObject: [column: ISOTime.string(Date())])
        let data = try await drafts.request("symptom_episodes", [
            ("id", "eq.\(id)"), ("confirmed_at", "is.null"), ("dismissed_at", "is.null"), ("select", "id"),
        ], method: "PATCH", body: body, prefer: "return=representation")
        if ((try? JSONSerialization.jsonObject(with: data)) as? [Any] ?? []).isEmpty {
            throw CoachDraftError.notAsReviewed("That injury proposal is no longer waiting for an answer")
        }
    }
}
