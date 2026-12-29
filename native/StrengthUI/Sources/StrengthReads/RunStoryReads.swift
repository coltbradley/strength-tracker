// What "How it went" is told from (docs/decisions.md, 2026-12-28): one long run
// with every channel it needs, and the long runs before it. A protocol of its
// own, so a page asks for it beside itself and does without it.

import Foundation

public protocol RunStoryReads: Sendable {
    /// One run, with its samples only when it is long enough to have a story, or a race.
    func longRun(id: String) async -> Cached<LongRun>?
    /// The long runs before a moment, newest first, without samples.
    func longRuns(before: String, limit: Int) async -> Cached<[LongRun]>?
    /// What was worked out about a run before, kept with the account's other reads and gone with them.
    func keptStory(_ key: String) async -> Data?
    func keepStory(_ key: String, _ data: Data) async
}

public struct LongRun: Codable, Sendable, Equatable, Identifiable {
    /// An hour and a half, or any race of half an hour and more.
    public static let seconds = 5_400.0, raceSeconds = 1_800.0
    static let sports = ["run", "trail_run", "treadmill_run", "track"]

    public var id: String
    public var sport: String
    public var name: String?
    public var startedAt: String
    public var elapsedS: Double?
    public var movingS: Double?
    public var distanceM: Double?
    public var isRace = false
    /// What the athlete said: chest_strap, wrist, arm_band, none. nil is "not said".
    public var hrSource: String?
    public var carbsG: Double?
    public var carbsGPerH: Double?
    /// What recorded it, as the file names it; nil when that is not known.
    public var device: String?
    /// Beats in the file's own beat-to-beat series; nil without one.
    public var beats: Int?
    /// Left against right on the ground was measured, which a strap or a pod does and a watch does not.
    public var hasBalance = false
    /// The highest heart rate the file recorded, where it was read.
    public var maxHr: Double?
    /// What the weather cost it; nil where that is not known.
    public var heat: RunHeatCost?
    /// Empty for a run that is too short, or that only has laps.
    public var streams: [ActivityStream] = []

    public init(id: String, sport: String, name: String? = nil, startedAt: String, elapsedS: Double? = nil, movingS: Double? = nil, distanceM: Double? = nil) {
        self.id = id
        self.sport = sport
        self.name = name
        self.startedAt = startedAt
        self.elapsedS = elapsedS
        self.movingS = movingS
        self.distanceM = distanceM
    }

    /// Whether there is something to tell.
    public var isLong: Bool {
        guard Self.sports.contains(sport), let s = elapsedS ?? movingS else { return false }
        return s >= Self.seconds || (isRace && s >= Self.raceSeconds)
    }
}

// MARK: PostgREST

private struct RunRow: Decodable, Sendable {
    var id: String
    var sport: String
    var name: String?
    var startedAt: String
    var elapsedS: Double?
    var movingS: Double?
    var distanceM: Double?

    enum CodingKeys: String, CodingKey { case id, sport, name, startedAt = "started_at", elapsedS = "elapsed_s", movingS = "moving_s", distanceM = "distance_m" }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decode(String.self, forKey: .id)
        sport = try c.decode(String.self, forKey: .sport)
        name = try c.decodeIfPresent(String.self, forKey: .name)
        startedAt = try c.decode(String.self, forKey: .startedAt)
        elapsedS = try c.lossyDouble(.elapsedS)
        movingS = try c.lossyDouble(.movingS)
        distanceM = try c.lossyDouble(.distanceM)
    }

    var run: LongRun { LongRun(id: id, sport: sport, name: name, startedAt: startedAt, elapsedS: elapsedS, movingS: movingS, distanceM: distanceM) }
}

private struct SaidRow: Decodable, Sendable {
    var activityId: String
    var hrSource: String?
    var carbsG: Double?
    var carbsGPerH: Double?

    enum CodingKeys: String, CodingKey { case activityId = "activity_id", hrSource = "hr_source", carbsG = "carbs_g", carbsGPerH = "carbs_g_per_h" }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        activityId = try c.decode(String.self, forKey: .activityId)
        hrSource = try c.decodeIfPresent(String.self, forKey: .hrSource)
        carbsG = try c.lossyDouble(.carbsG)
        carbsGPerH = try c.lossyDouble(.carbsGPerH)
    }
}

private struct RaceRow: Decodable, Sendable { var id: String }

/// That a channel is there and how long it is, without its samples.
private struct ChannelRow: Decodable, Sendable {
    var channel: String
    var sampleCount: Int
    enum CodingKeys: String, CodingKey { case channel, sampleCount = "sample_count" }
}

extension PostgRESTAnalysisReads: RunStoryReads {
    public func longRun(id: String) async -> Cached<LongRun>? {
        await cached("long_run", "mac:long-run:\(id)") {
            async let rows = get([RunRow].self, "v_live_activities", [
                ("select", "id,sport,name,started_at,elapsed_s,moving_s,distance_m"), ("id", "eq.\(id)"), ("limit", "1"),
            ])
            async let races = get([RaceRow].self, "events", [
                ("select", "id"), ("activity_id", "eq.\(id)"), ("kind", "eq.race"), ("discarded_at", "is.null"), ("limit", "1"),
            ])
            var run = try await rows.first?.run ?? LongRun(id: id, sport: "", startedAt: "")
            run.isRace = try await !races.isEmpty
            guard run.isLong else { return run }
            async let said = get([SaidRow].self, "v_activity_annotations", [
                ("select", "activity_id,hr_source,carbs_g,carbs_g_per_h"), ("activity_id", "eq.\(id)"),
            ])
            async let streams = get([ActivityStream].self, "activity_streams", [
                ("select", "channel,samples,power_source"), ("activity_id", "eq.\(id)"),
                ("channel", "in.(time,distance,speed,altitude,heart_rate,cadence,gct,power)"),
            ])
            // Only whether they are there: the beats of a long run are as many as all the rest.
            async let signs = get([ChannelRow].self, "activity_streams", [
                ("select", "channel,sample_count"), ("activity_id", "eq.\(id)"), ("channel", "in.(rr,gct_balance)"),
            ])
            async let heat = heatCosts([id])
            let note = try await said.first, found = try await signs
            run.hrSource = note?.hrSource
            run.carbsG = note?.carbsG
            run.carbsGPerH = note?.carbsGPerH
            run.beats = found.first { $0.channel == "rr" }?.sampleCount
            run.hasBalance = found.contains { $0.channel == "gct_balance" && $0.sampleCount > 0 }
            run.heat = try await heat[id]
            run.streams = try await streams
            return run
        }
    }

    public func longRuns(before: String, limit: Int) async -> Cached<[LongRun]>? {
        await cached("long_runs", "mac:long-runs:\(before)") {
            let rows = try await get([RunRow].self, "v_live_activities", [
                ("select", "id,sport,name,started_at,elapsed_s,moving_s,distance_m"),
                ("sport", "in.(\(LongRun.sports.joined(separator: ",")))"), ("elapsed_s", "gte.\(Int(LongRun.seconds))"),
                ("started_at", "lt.\(before)"), ("order", "started_at.desc,id.desc"), ("limit", String(limit)),
            ])
            guard !rows.isEmpty else { return [] }
            // What was said about them can change after the rest was kept.
            let said = try await getByIds(rows.map(\.id)) { ids in
                try await self.get([SaidRow].self, "v_activity_annotations", [
                    ("select", "activity_id,hr_source,carbs_g,carbs_g_per_h"), ("activity_id", ids),
                ])
            }
            let by = Dictionary(said.map { ($0.activityId, $0) }, uniquingKeysWith: { a, _ in a })
            return rows.map { row in
                var run = row.run
                run.hrSource = by[row.id]?.hrSource
                return run
            }
        }
    }

    public func keptStory(_ key: String) async -> Data? { (try? cache.get("mac:run-story:\(key)"))?.0 }
    public func keepStory(_ key: String, _ data: Data) async { try? cache.put("mac:run-story:\(key)", data, at: now()) }
}

// MARK: The demo

extension FixtureReads: RunStoryReads {
    /// A long day in made-up hills with a chest strap: steady, then slower, the most of it downhill.
    static let longDay = LongRun(id: "a-long", sport: "trail_run", name: "Long day in the hills", startedAt: "2026-11-15T07:05:00+00:00")

    private static let longDays: [String: MadeUpRun] = {
        var day = MadeUpRun(ground: MadeUpRun.hills(33_000, steep: 0.17, seed: 55), fadeUp: 0.06, fadeFlat: 0.12, fadeDown: 0.55, turn: 0.52, heartDrift: 1, every: 4, seed: 3)
        day.stops = [(9_400, 95), (16_800, 210), (21_500, 45), (24_900, 260), (29_300, 150)]
        day.queue = 1_900...2_300
        var out = ["a-long": day]
        // Older ones, each holding a little better than the one before.
        for (i, fade) in [0.05, 0.03, 0.16, 0.12, 0.24, 0.21].enumerated() {
            var run = MadeUpRun(ground: MadeUpRun.hills(22_000 + Double(i % 3) * 2_500, steep: 0.14, seed: UInt64(20 + i)), fadeUp: fade * 0.6, fadeFlat: fade,
                                fadeDown: fade * 1.4, heartDrift: 0, every: 5, seed: UInt64(40 + i))
            run.stops = [(8_000, 60 + 30 * Double(i)), (15_000, 90)]
            out["l-\(i)"] = run
        }
        return out
    }()

    /// Ten to sixteen thousand steps each; worked out once.
    private static let longStreams = longDays.mapValues(\.streams)

    static func dressed(_ run: LongRun) -> LongRun {
        var run = run
        run.streams = longStreams[run.id] ?? []
        run.elapsedS = run.streams.first?.samples.last ?? nil
        run.distanceM = run.streams.first { $0.channel == "distance" }?.samples.last ?? nil
        // Some with a strap and some without, as it is.
        if run.id != "l-1", run.id != "l-4" { run.beats = 20_000 }
        return run
    }

    static let longEffort: Activity = {
        let run = dressed(longDay)
        return Activity(id: run.id, sport: run.sport, name: run.name, startedAt: run.startedAt, elapsedS: run.elapsedS, movingS: run.elapsedS.map { $0 - 760 },
                        distanceM: run.distanceM, ascentM: 1_600, descentM: 1_600, avgHr: 141, maxHr: 163, origin: "garmin_api", sourceDevice: "fenix 7 Pro Solar")
    }()

    public func longRun(id: String) async -> Cached<LongRun>? {
        if id == Self.longDay.id { return wrap(Self.dressed(Self.longDay)) }
        if let older = Self.older.first(where: { $0.id == id }) { return wrap(Self.dressed(older)) }
        guard let detail = await activity(id: id)?.value, let a = detail.activity else { return nil }
        var run = LongRun(id: a.id, sport: a.sport, name: a.name, startedAt: a.startedAt, elapsedS: a.elapsedS, movingS: a.movingS, distanceM: a.distanceM)
        run.hrSource = detail.note?.hrSource
        run.carbsG = detail.note?.carbsG
        run.carbsGPerH = detail.note?.carbsGPerH
        if run.isLong { run.streams = detail.streams }
        return wrap(run)
    }

    private static let older = [("l-0", "2026-10-25"), ("l-1", "2026-10-04"), ("l-2", "2026-09-13"), ("l-3", "2026-08-23"), ("l-4", "2026-08-02"), ("l-5", "2026-07-12")].map {
        LongRun(id: $0.0, sport: "trail_run", name: "Long run", startedAt: "\($0.1)T07:00:00+00:00")
    }

    public func longRuns(before: String, limit: Int) async -> Cached<[LongRun]>? {
        wrap(Array(Self.older.filter { $0.startedAt < before }.map(Self.dressed).prefix(limit)).map { run in
            var run = run
            run.streams = []
            return run
        })
    }

    public func keptStory(_ key: String) async -> Data? { nil }
    public func keepStory(_ key: String, _ data: Data) async {}
}
