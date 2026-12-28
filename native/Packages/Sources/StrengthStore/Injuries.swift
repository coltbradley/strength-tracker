// Pain in a check-in, and the injury episodes it threads onto
// (pwa/src/lib/checkins.ts: buildCheckinOps, matchEpisode, stillThere,
// withPending). An episode the ATHLETE opens through a pain check-in is a fact;
// one the coach proposes is not, until the athlete confirms it (ST-108).

import Foundation

public enum EpisodeSide: String, Codable, Sendable, CaseIterable {
    case left, right, bilateral
    case na = "n/a"
}

public enum TrainingImpact: String, Codable, Sendable, CaseIterable {
    /// "none" in the database. Not named `.none`, which an Optional would swallow.
    case noChange = "none"
    case modified, stopped
    public var label: String {
        switch self {
        case .noChange: "No"
        case .modified: "Modified"
        case .stopped: "Stopped"
        }
    }
}

/// A short fixed list so an episode can be MATCHED ("left knee" and "L knee"
/// would otherwise be two injuries).
public let bodyRegions = ["Knee", "Ankle", "Shin", "Foot", "Hip", "Thigh", "Lower back", "Upper back", "Shoulder",
                          "Elbow", "Wrist/hand", "Neck", "Other"]

/// One row of v_injury_state (confirmed episodes only).
public struct InjuryState: Codable, Equatable, Sendable, Identifiable {
    public var episodeId: String
    public var bodyRegion: String
    public var side: EpisodeSide?
    public var openedOn: String
    public var closedOn: String?
    public var lastReportedAt: String?
    public var lastReportedOn: String?
    public var reports: Int
    public var state: String
    public var id: String { episodeId }

    public init(episodeId: String, bodyRegion: String, side: EpisodeSide?, openedOn: String, closedOn: String?,
                lastReportedAt: String?, lastReportedOn: String?, reports: Int, state: String) {
        self.episodeId = episodeId
        self.bodyRegion = bodyRegion
        self.side = side
        self.openedOn = openedOn
        self.closedOn = closedOn
        self.lastReportedAt = lastReportedAt
        self.lastReportedOn = lastReportedOn
        self.reports = reports
        self.state = state
    }

    enum CodingKeys: String, CodingKey {
        case side, reports, state
        case episodeId = "episode_id", bodyRegion = "body_region", openedOn = "opened_on", closedOn = "closed_on"
        case lastReportedAt = "last_reported_at", lastReportedOn = "last_reported_on"
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        episodeId = try c.decode(String.self, forKey: .episodeId)
        bodyRegion = try c.decode(String.self, forKey: .bodyRegion)
        side = try? c.decodeIfPresent(EpisodeSide.self, forKey: .side)
        openedOn = try c.decode(String.self, forKey: .openedOn)
        closedOn = try c.decodeIfPresent(String.self, forKey: .closedOn)
        lastReportedAt = try c.decodeIfPresent(String.self, forKey: .lastReportedAt)
        lastReportedOn = try c.decodeIfPresent(String.self, forKey: .lastReportedOn)
        // PostgREST serialises bigint counts as numbers or strings.
        if let n = try? c.decode(Int.self, forKey: .reports) { reports = n }
        else { reports = Int((try? c.decode(String.self, forKey: .reports)) ?? "0") ?? 0 }
        state = (try? c.decode(String.self, forKey: .state)) ?? "active"
    }

    /// "left knee", "knee (both sides)", "knee".
    public var label: String {
        let region = bodyRegion.lowercased()
        switch side {
        case .left, .right: return "\(side!.rawValue) \(region)"
        case .bilateral: return "\(region) (both sides)"
        default: return region
        }
    }
}

/// `symptom_episodes` insert from a pain check-in: every column, the athlete's own.
/// confirmed_at is left to its default (now()): an athlete's episode is confirmed.
public struct SymptomEpisodeInsert: Codable, Equatable, Sendable {
    public var id: String
    public var userId: String
    public var bodyRegion: String
    public var side: EpisodeSide
    public var openedOn: String
    enum CodingKeys: String, CodingKey {
        case id, side
        case userId = "user_id", bodyRegion = "body_region", openedOn = "opened_on"
    }
}

/// `symptom_episodes` update: "cleared up" closes it on that day.
public struct EpisodeClose: Codable, Equatable, Sendable {
    public var id: String
    public var closedOn: String
    enum CodingKeys: String, CodingKey { case id, closedOn = "closed_on" }
}

/// When a pain was rated (`pain_checks.phase`). "Pain now" at any time is `post`.
public enum PainPhase: String, Codable, Sendable {
    case post
    /// The answer to "How does it feel this morning?", which is asked once after a `post`.
    case nextMorning = "next_morning"
}

/// `pain_checks` insert: how much a tracked injury hurts, 0 for none and 10
/// for the worst. Written only when a number was given; a 0 given is a 0.
public struct PainCheckInsert: Codable, Equatable, Sendable {
    public var id: String
    public var userId: String
    public var episodeId: String
    public var phase: PainPhase
    public var pain: Int
    public var capturedAt: String
    enum CodingKeys: String, CodingKey {
        case id, phase
        case userId = "user_id", episodeId = "episode_id", pain = "nrs_0_10", capturedAt = "captured_at"
    }
}

public struct PainAnswer: Equatable, Sendable {
    public var region: String?
    public var side: EpisodeSide?
    public var impact: TrainingImpact?
    /// 0 for none to 10 for the worst; nil when not said, which is never a 0.
    public var number: Int?
    public init(region: String? = nil, side: EpisodeSide? = nil, impact: TrainingImpact? = nil, number: Int? = nil) {
        self.region = region
        self.side = side
        self.impact = impact
        self.number = number
    }
}

public enum Injuries {
    /// The open episode a pain answer belongs to: exact region and side, the
    /// most recently opened when several match.
    public static func match(_ injuries: [InjuryState], region: String, side: EpisodeSide) -> InjuryState? {
        injuries.filter { $0.closedOn == nil && $0.bodyRegion == region && ($0.side ?? .na) == side }
            .max { $0.openedOn < $1.openedOn }
    }

    /// Open episodes worth asking "still there?" about today: last reported
    /// (or, never reported, opened) on an earlier day. Three at most, newest first.
    public static func stillThere(_ injuries: [InjuryState], today: String) -> [InjuryState] {
        func last(_ e: InjuryState) -> String { e.lastReportedOn ?? e.openedOn }
        return Array(injuries.filter { $0.closedOn == nil && last($0) < today }.sorted { last($0) > last($1) }.prefix(3))
    }

    /// The server's episodes plus what this phone has queued but not sent:
    /// new episodes, their latest report and any close.
    public static func withPending(_ injuries: [InjuryState], log: MutationLog) -> [InjuryState] {
        var byId = Dictionary(uniqueKeysWithValues: injuries.map { ($0.episodeId, $0) })
        var order = injuries.map(\.episodeId)
        let pending = ((try? log.all()) ?? []).filter { $0.state != .acked }
        for m in pending where m.name == .insertEpisode {
            guard let p = try? m.decodeArgs(SymptomEpisodeInsert.self), byId[p.id] == nil else { continue }
            byId[p.id] = InjuryState(episodeId: p.id, bodyRegion: p.bodyRegion, side: p.side, openedOn: p.openedOn,
                                     closedOn: nil, lastReportedAt: nil, lastReportedOn: nil, reports: 0, state: "active")
            order.insert(p.id, at: 0)
        }
        for m in pending {
            if m.name == .insertCheckin, let c = try? m.decodeArgs(CheckinInsert.self), let e = c.episodeId, var ep = byId[e],
               ep.lastReportedAt == nil || ep.lastReportedAt! < c.recordedAt {
                ep.lastReportedAt = c.recordedAt
                ep.lastReportedOn = String(c.recordedAt.prefix(10))
                ep.reports += 1
                byId[e] = ep
            }
            if m.name == .closeEpisode, let c = try? m.decodeArgs(EpisodeClose.self), var ep = byId[c.id] {
                ep.closedOn = c.closedOn
                byId[c.id] = ep
            }
        }
        return order.compactMap { byId[$0] }
    }

    /// buildCheckinOps: a new episode first when the pain matches none, then
    /// the check-in threaded onto it. Pain without a region records the pain
    /// tag and impact with no episode, and no number: that is kept only of a
    /// pain that has a place to be followed in.
    public static func checkinWrites(ownerId: String, now: String, today: String, note: String?, tags: [String],
                                     energy: Int?, pain: PainAnswer, phase: PainPhase = .post, injuries: [InjuryState],
                                     newId: () -> String = { UUID().uuidString.lowercased() })
        -> (episode: SymptomEpisodeInsert?, checkin: CheckinInsert, painCheck: PainCheckInsert?) {
        let painOn = tags.contains("pain")
        var episode: SymptomEpisodeInsert?
        var episodeId: String?
        if painOn, let region = pain.region {
            let side = pain.side ?? .na
            if let m = match(injuries, region: region, side: side) {
                episodeId = m.episodeId
            } else {
                let e = SymptomEpisodeInsert(id: newId(), userId: ownerId, bodyRegion: region, side: side, openedOn: today)
                episode = e
                episodeId = e.id
            }
        }
        var c = CheckinInsert(id: newId(), userId: ownerId, recordedAt: now, note: note, energy: energy, tags: tags)
        c.episodeId = painOn ? episodeId : nil
        c.trainingImpact = painOn ? pain.impact?.rawValue : nil
        let check = c.episodeId.flatMap { e in
            pain.number.map { PainCheckInsert(id: newId(), userId: ownerId, episodeId: e, phase: phase, pain: $0, capturedAt: now) }
        }
        return (episode, c, check)
    }
}
