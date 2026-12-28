// What the injury page shows (docs/decisions.md, 2026-12-28, "Fitness"): the
// athlete's confirmed injuries, what was said and scored about them, and the
// weekly load of the same weeks. Nothing is derived here.
//
// `v_injury_state` leaves out what the coach proposed and nobody confirmed. The
// scores, pain checks and red flags do not, so theirs are only read for the
// episodes that view gave.

import Foundation

public protocol InjuryTimelineReads: Sendable {
    /// nil when nothing could be read and nothing was saved.
    func injuryTimeline(_ window: TrendWindow) async -> Cached<InjuryTimelineData>?
}

public struct InjuryEpisode: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    public var bodyRegion: String
    /// left, right, bilateral or n/a.
    public var side: String?
    public var openedOn: String
    public var closedOn: String?
    enum CodingKeys: String, CodingKey { case side, id = "episode_id", bodyRegion = "body_region", openedOn = "opened_on", closedOn = "closed_on" }
    public init(id: String, bodyRegion: String, side: String?, openedOn: String, closedOn: String?) {
        self.id = id
        self.bodyRegion = bodyRegion
        self.side = side
        self.openedOn = openedOn
        self.closedOn = closedOn
    }
}

/// A check-in that was about an injury.
public struct InjuryCheckin: Codable, Hashable, Sendable {
    public var episodeId: String
    public var localDate: String
    /// none, modified or stopped; nil when it was not said.
    public var impact: String?
    enum CodingKeys: String, CodingKey { case episodeId = "episode_id", localDate = "local_date", impact = "training_impact" }
    public init(episodeId: String, localDate: String, impact: String?) {
        self.episodeId = episodeId
        self.localDate = localDate
        self.impact = impact
    }
}

/// One weekly questionnaire, scored by the server for its own version.
public struct InjuryScore: Codable, Hashable, Sendable {
    public var episodeId: String
    /// ostrc_o1, ostrc_o2 or ostrc_h2.
    public var instrument: String
    /// The last of the seven days it asks about.
    public var recallEnd: String
    public var severity: Int
    enum CodingKeys: String, CodingKey { case instrument, severity, episodeId = "episode_id", recallEnd = "recall_end" }
    public init(episodeId: String, instrument: String, recallEnd: String, severity: Int) {
        self.episodeId = episodeId
        self.instrument = instrument
        self.recallEnd = recallEnd
        self.severity = severity
    }
}

/// Pain from 0 to 10, once.
public struct InjuryPain: Codable, Hashable, Sendable {
    public var episodeId: String
    public var phase: String
    public var pain: Int
    public var capturedAt: String
    enum CodingKeys: String, CodingKey { case phase, episodeId = "episode_id", pain = "nrs_0_10", capturedAt = "captured_at" }
    public init(episodeId: String, phase: String, pain: Int, capturedAt: String) {
        self.episodeId = episodeId
        self.phase = phase
        self.pain = pain
        self.capturedAt = capturedAt
    }
}

/// The checks about one pain that were answered yes. Never counted or scored.
public struct InjuryFlag: Codable, Hashable, Sendable, Identifiable {
    public var id: String
    /// nil when it was not about one injury.
    public var episodeId: String?
    public var reportedAt: String
    public var focalBoneTenderness: Bool
    public var nightOrRestPain: Bool
    public var painOnSingleLegHop: Bool
    public var painEarlierInRun: Bool
    public var painInDailyActivity: Bool
    enum CodingKeys: String, CodingKey {
        case id, episodeId = "episode_id", reportedAt = "reported_at", focalBoneTenderness = "focal_bone_tenderness", nightOrRestPain = "night_or_rest_pain",
             painOnSingleLegHop = "pain_on_single_leg_hop", painEarlierInRun = "pain_earlier_in_run", painInDailyActivity = "pain_in_daily_activity"
    }
    public init(id: String, episodeId: String?, reportedAt: String, focalBoneTenderness: Bool = false, nightOrRestPain: Bool = false,
                painOnSingleLegHop: Bool = false, painEarlierInRun: Bool = false, painInDailyActivity: Bool = false) {
        self.id = id
        self.episodeId = episodeId
        self.reportedAt = reportedAt
        self.focalBoneTenderness = focalBoneTenderness
        self.nightOrRestPain = nightOrRestPain
        self.painOnSingleLegHop = painOnSingleLegHop
        self.painEarlierInRun = painEarlierInRun
        self.painInDailyActivity = painInDailyActivity
    }
}

public struct InjuryTimelineData: Codable, Sendable, Equatable {
    public var window: TrendWindow
    /// Every confirmed one, whenever it was; newest first.
    public var episodes: [InjuryEpisode]
    public var checkins: [InjuryCheckin]
    public var scores: [InjuryScore]
    public var pains: [InjuryPain]
    public var flags: [InjuryFlag]
    public var load: [LoadWeek]
    public init(window: TrendWindow, episodes: [InjuryEpisode], checkins: [InjuryCheckin], scores: [InjuryScore], pains: [InjuryPain], flags: [InjuryFlag], load: [LoadWeek]) {
        self.window = window
        self.episodes = episodes
        self.checkins = checkins
        self.scores = scores
        self.pains = pains
        self.flags = flags
        self.load = load
    }
}

extension PostgRESTAnalysisReads: InjuryTimelineReads {
    public func injuryTimeline(_ window: TrendWindow) async -> Cached<InjuryTimelineData>? {
        await cached("injury_timeline", "mac:injury-timeline:\(window.weeks)") {
            // A day early in UTC holds the first local day in every zone.
            let since = "gte.\(Self.day(window.since, minus: 1))T00:00:00Z"
            async let load = pages([LoadWeek].self, "v_weekly_load_vs_usual", [
                ("select", "week_start,in_progress,sessions,rated_sessions,estimated_sessions,withheld_sessions,load_au,load_au_est,coverage_met,usual_weeks,usual_min_au,usual_median_au,usual_max_au"),
                ("week_start", "gte.\(window.since)"), ("order", "week_start.asc"),
            ])
            let episodes = try await pages([InjuryEpisode].self, "v_injury_state", [
                ("select", "episode_id,body_region,side,opened_on,closed_on"), ("order", "opened_on.desc,episode_id.desc"),
            ])
            let ids = episodes.map(\.id)
            async let checkins = getByIds(ids) { ids in
                try await self.pages([InjuryCheckin].self, "v_checkins_local", [
                    ("select", "episode_id,local_date,training_impact"), ("episode_id", ids),
                    ("local_date", "gte.\(window.since)"), ("order", "local_date.asc,id.asc"),
                ])
            }
            async let scores = getByIds(ids) { ids in
                try await self.pages([InjuryScore].self, "v_ostrc_severity", [
                    ("select", "episode_id,instrument,recall_end,severity"), ("episode_id", ids),
                    ("recall_end", "gte.\(window.since)"), ("order", "recall_end.asc,id.asc"),
                ])
            }
            async let pains = getByIds(ids) { ids in
                try await self.pages([InjuryPain].self, "pain_checks", [
                    ("select", "episode_id,phase,nrs_0_10,captured_at"), ("episode_id", ids),
                    ("captured_at", since), ("order", "captured_at.asc,id.asc"),
                ])
            }
            // The athlete's own answers, so all of them; one on a proposed episode is dropped here.
            let flags = try await pages([InjuryFlag].self, "red_flags", [
                ("select", "id,episode_id,reported_at,focal_bone_tenderness,night_or_rest_pain,pain_on_single_leg_hop,pain_earlier_in_run,pain_in_daily_activity"),
                ("reported_at", since), ("order", "reported_at.desc,id.desc"),
            ]).filter { f in f.episodeId.map(ids.contains) ?? true }
            return try await InjuryTimelineData(window: window, episodes: episodes, checkins: checkins, scores: scores, pains: pains, flags: flags, load: load)
        }
    }
}

extension FixtureReads: InjuryTimelineReads {
    /// Made up: a calf through the autumn, and an older knee.
    public func injuryTimeline(_ window: TrendWindow) async -> Cached<InjuryTimelineData>? {
        guard let load = await loadTrend(window)?.value else { return nil }
        let last = load.weeks.last?.weekStart ?? window.since
        func day(_ week: Int, _ n: Int) -> String { PostgRESTAnalysisReads.day(last, minus: week * 7 - n) }
        let calf = "demo-calf", knee = "demo-knee"
        var checkins: [InjuryCheckin] = [], scores: [InjuryScore] = [], pains: [InjuryPain] = []
        // Weeks ago, what training was like, pain, score.
        for (week, impact, pain, score) in [(9, "modified", 5, 48), (8, "stopped", 6, 67), (7, "modified", 4, 42), (6, "modified", 3, 33), (5, "none", 2, 17), (3, "none", 1, 8)] {
            checkins.append(InjuryCheckin(episodeId: calf, localDate: day(week, 1), impact: impact))
            checkins.append(InjuryCheckin(episodeId: calf, localDate: day(week, 4), impact: "none"))
            pains.append(InjuryPain(episodeId: calf, phase: "during", pain: pain, capturedAt: "\(day(week, 1))T17:30:00Z"))
            pains.append(InjuryPain(episodeId: calf, phase: "next_morning", pain: max(0, pain - 2), capturedAt: "\(day(week, 2))T07:10:00Z"))
            scores.append(InjuryScore(episodeId: calf, instrument: "ostrc_o2", recallEnd: day(week, 6), severity: score))
        }
        checkins.append(InjuryCheckin(episodeId: knee, localDate: day(20, 2), impact: "modified"))
        checkins.append(InjuryCheckin(episodeId: knee, localDate: day(19, 3), impact: "none"))
        return wrap(InjuryTimelineData(
            window: load.window,
            episodes: [InjuryEpisode(id: calf, bodyRegion: "Calf", side: "left", openedOn: day(9, 1), closedOn: day(2, 3)),
                       InjuryEpisode(id: knee, bodyRegion: "Knee", side: "right", openedOn: day(20, 2), closedOn: day(18, 0))],
            checkins: checkins.sorted { $0.localDate < $1.localDate }.filter { $0.localDate >= load.window.since }, scores: scores.sorted { $0.recallEnd < $1.recallEnd }, pains: pains,
            flags: [InjuryFlag(id: "demo-flag", episodeId: calf, reportedAt: "\(day(8, 1))T18:00:00Z", painEarlierInRun: true)], load: load.weeks))
    }
}
