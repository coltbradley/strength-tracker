// What the Running page and Climbs are made from (docs/decisions.md,
// 2026-12-28, "Fitness"). An hour of samples is about 200 KB, so each run is
// read once, worked down on this device to a few kilobytes (`FitnessDigest`)
// and kept in the account's own cache.
//
// A digest holds no place: a climb is where it was along the run and along the
// stored line, and the line itself stays where it always was (ST-177,
// `RouteMapReads`). Nothing here is sent anywhere.

import Foundation

public protocol FitnessReads: Sendable {
    /// The counted runs that started on or after `since` (YYYY-MM-DD; nil: all), newest first,
    /// without samples, each with what its file and its athlete say of the heart rate.
    func fitnessRuns(since: String?) async -> Cached<[LongRun]>?
    /// One digest for each of `runs` that has samples. `digest` makes one; it is kept.
    /// `progress` hears how many of those still to be read have been.
    func fitnessDigests(of runs: [LongRun], digest: @escaping FitnessDigester, progress: @escaping @Sendable (Int, Int) -> Void) async -> FitnessDigests
    /// The lines of the runs, the ones the map draws and in the same copy.
    func fitnessRoutes() async -> Cached<[RecordedRoute]>?
    /// The thresholds the athlete confirmed.
    func fitnessAnchors() async -> Cached<[RunAnchor]>?
    /// The zones they give, and the changes to them that wait for the athlete.
    func fitnessZones() async -> Cached<RunningZones>?
    /// The watch's running VO2 max on the days it made a new one, on or after `since`; oldest first.
    func fitnessVO2Max(since: String?) async -> Cached<[VO2MaxReading]>?
    /// The athlete's own resting and highest heart rates, as measured.
    func fitnessHeart(today: String) async -> Cached<FitnessHeart>?
}

extension FitnessReads where Self: RunningZonesReads {
    public func fitnessZones() async -> Cached<RunningZones>? { await runningZones() }
}

public struct FitnessHeart: Codable, Sendable, Equatable {
    /// Beats a minute at rest on the nights of the last 90 days.
    public var resting: [Double]
    /// The runs of two years with the highest heart rates, each with what says how it was measured.
    public var peaks: [LongRun]
    public init(resting: [Double], peaks: [LongRun]) {
        self.resting = resting
        self.peaks = peaks
    }
}

/// ml/kg/min, the watch's own estimate.
public struct VO2MaxReading: Codable, Sendable, Equatable {
    public var day: String
    public var value: Double
    public init(day: String, value: Double) {
        self.day = day
        self.value = value
    }
}

/// The run with its samples, and its line where it has one.
public typealias FitnessDigester = @Sendable (LongRun, ActivityRoute?) -> FitnessDigest

public struct FitnessDigests: Sendable, Equatable {
    public var digests: [FitnessDigest]
    /// Runs that could not be read just now, or that nobody has asked for yet.
    public var missing: Int
    public init(digests: [FitnessDigest], missing: Int = 0) {
        self.digests = digests
        self.missing = missing
    }
}

public struct FitnessDigest: Codable, Sendable, Equatable, Identifiable {
    /// Running on the level at about one heart rate.
    public struct Level: Codable, Sendable, Equatable {
        public var bpm: Double
        public var seconds: Double
        public var metres: Double
        /// How far into the run, in minutes.
        public var minute: Double?
        public init(bpm: Double, seconds: Double, metres: Double, minute: Double? = nil) {
            self.bpm = bpm
            self.seconds = seconds
            self.metres = metres
            self.minute = minute
        }
    }

    /// The quickest stretch of one length, or the farthest in one time.
    public struct Effort: Codable, Sendable, Equatable {
        /// What was asked for: one of the two is a round number.
        public var isByTime: Bool
        public var metres: Double
        public var seconds: Double
        /// Whether its heights were known.
        public var knowsHeight: Bool
        public init(isByTime: Bool, metres: Double, seconds: Double, knowsHeight: Bool = true) {
            self.isByTime = isByTime
            self.metres = metres
            self.seconds = seconds
            self.knowsHeight = knowsHeight
        }
    }

    /// Metres into the run, and metres up.
    public struct Climb: Codable, Sendable, Equatable {
        public var from: Double
        public var to: Double
        public var gain: Double
        public init(from: Double, to: Double, gain: Double) {
            self.from = from
            self.to = to
            self.gain = gain
        }
    }

    /// How metres along the stored line, whose ends are cut off, answer to metres run.
    public struct Line: Codable, Sendable, Equatable {
        /// Where each unbroken stretch ends, in metres along all of them.
        public var ends: [Double]
        /// [metres along the line, metres run] each, in order.
        public var marks: [[Double]]
        public init(ends: [Double], marks: [[Double]]) {
            self.ends = ends
            self.marks = marks
        }
    }

    /// What a run says of power. One that has none, or a treadmill's, has none of this.
    public struct Power: Codable, Sendable, Equatable {
        /// Steady running at about one heart rate, on one kind of slope.
        public struct Heart: Codable, Sendable, Equatable {
            /// 0 level, 1 up to 7.5% uphill, 2 up to 12.5%.
            public var slope: Int
            public var bpm: Double
            public var seconds: Double
            public var watts: Double
            public init(slope: Int, bpm: Double, seconds: Double, watts: Double) {
                self.slope = slope
                self.bpm = bpm
                self.seconds = seconds
                self.watts = watts
            }
        }
        public struct Best: Codable, Sendable, Equatable {
            public var seconds: Double
            public var watts: Double
            public init(seconds: Double, watts: Double) {
                self.seconds = seconds
                self.watts = watts
            }
        }
        /// native or developer; nil when the file does not say.
        public var source: String?
        public var hearts: [Heart]
        public var bests: [Best]
        /// The watch's joules to a level metre of the run, by our own count of what a slope costs; nil with too little level running.
        public var perMetre: Double?
        public init(source: String?, hearts: [Heart], bests: [Best], perMetre: Double? = nil) {
            self.source = source
            self.hearts = hearts
            self.bests = bests
            self.perMetre = perMetre
        }
    }

    public var id: String
    public var level: [Level]
    /// Degrees on the watch while it ran on the level.
    public var air: Double?
    /// How much less far a beat took one late in a long run, as a share of early; nil where it could not be told.
    public var perBeat: Double?
    public var efforts: [Effort]
    public var climbs: [Climb]
    public var power: Power?
    /// Seconds since the start every 50 m, for a run with a line.
    public var clock: [Int]
    public var line: Line?
    /// When the server made the line that was read, whatever could be made of it; nil without one. Another line needs another digest.
    public var lineMade: String?

    public static let clockStep = 50.0

    public init(id: String, level: [Level] = [], perBeat: Double? = nil, efforts: [Effort] = [], climbs: [Climb] = [], clock: [Int] = [], line: Line? = nil) {
        self.id = id
        self.level = level
        self.perBeat = perBeat
        self.efforts = efforts
        self.climbs = climbs
        self.clock = clock
        self.line = line
    }
}

// MARK: PostgREST

private struct FitnessVO2MaxRow: Decodable, Sendable {
    var day: String
    @LossyNumber var value: Double?
    enum CodingKeys: String, CodingKey { case day, value = "vo2max_running" }
}

private struct FitnessRestRow: Decodable, Sendable {
    @LossyNumber var restingHr: Double?
    enum CodingKeys: String, CodingKey { case restingHr = "resting_hr" }
}

private struct FitnessPeakRow: Decodable, Sendable {
    var id: String
    var sport: String
    var startedAt: String
    @LossyNumber var maxHr: Double?
    enum CodingKeys: String, CodingKey { case id, sport, startedAt = "started_at", maxHr = "max_hr" }
}

private struct FitnessRunRow: Decodable, Sendable {
    var id: String
    var sport: String
    var name: String?
    var startedAt: String
    @LossyNumber var elapsedS: Double?
    @LossyNumber var movingS: Double?
    @LossyNumber var distanceM: Double?
    var sourceDevice: String?
    enum CodingKeys: String, CodingKey { case id, sport, name, sourceDevice = "source_device", startedAt = "started_at", elapsedS = "elapsed_s", movingS = "moving_s", distanceM = "distance_m" }
}

private struct FitnessSaid: Decodable, Sendable {
    var activityId: String
    var hrSource: String?
    enum CodingKeys: String, CodingKey { case activityId = "activity_id", hrSource = "hr_source" }
}

private struct FitnessChannel: Decodable, Sendable {
    var activityId: String
    var channel: String
    var sampleCount: Int
    enum CodingKeys: String, CodingKey { case channel, activityId = "activity_id", sampleCount = "sample_count" }
}


private struct FitnessLine: Decodable, Sendable {
    var activityId: String
    var derivedAt: String
    enum CodingKeys: String, CodingKey { case activityId = "activity_id", derivedAt = "derived_at" }
}

private struct FitnessRoute: Decodable, Sendable {
    var derivedAt: String
    var route: ActivityRoute
    enum CodingKeys: String, CodingKey { case derivedAt = "derived_at" }
    init(from decoder: Decoder) throws {
        derivedAt = try decoder.container(keyedBy: CodingKeys.self).decode(String.self, forKey: .derivedAt)
        route = try ActivityRoute(from: decoder)
    }
}

extension PostgRESTAnalysisReads: FitnessReads {
    /// Another way of making digests needs another number, or old ones are kept.
    static let fitnessKey = "mac:fitness-digests:3"
    /// Several years of runs. Past that, some are read again when they are asked for.
    static let fitnessKept = 1_200

    public func fitnessRuns(since: String?) async -> Cached<[LongRun]>? {
        // By month, so that a saved shorter time never answers for a longer one.
        await cached("fitness_runs", "mac:fitness-runs:\(since?.prefix(7) ?? "all")") {
            // A day early in UTC holds the first local day in every zone.
            let from = since.map { [("started_at", "gte.\(Self.day($0, minus: 1))T00:00:00Z")] } ?? []
            let rows = try await pages([FitnessRunRow].self, "v_live_activities", [
                ("select", "id,sport,name,started_at,elapsed_s,moving_s,distance_m,source_device"),
                ("sport", "in.(\(LongRun.sports.joined(separator: ",")))"), ("order", "started_at.desc,id.desc"),
            ] + from)
            var seen = Set<String>()
            let runs = rows.filter { seen.insert($0.id).inserted }
            // Only which channels are there and how long they are: no sample is read for a list.
            async let found = getByIds(runs.map(\.id)) { ids in
                try await self.pages([FitnessChannel].self, "activity_streams", [
                    ("select", "activity_id,channel,sample_count"), ("activity_id", ids), ("channel", "in.(time,rr,gct_balance)"),
                    ("order", "activity_id.asc,channel.asc"),
                ])
            }
            async let said = getByIds(runs.map(\.id)) { ids in
                try await self.get([FitnessSaid].self, "v_activity_annotations", [
                    ("select", "activity_id,hr_source"), ("activity_id", ids), ("hr_source", "not.is.null"),
                ])
            }
            async let heat = heatCosts(runs.map(\.id))
            let channels = Dictionary(grouping: try await found, by: \.activityId)
            let source = Dictionary(try await said.map { ($0.activityId, $0.hrSource) }, uniquingKeysWith: { a, _ in a })
            let cost = try await heat
            return runs.compactMap { r in
                // One without a watch file has nothing more to say.
                guard let has = channels[r.id], has.contains(where: { $0.channel == "time" }) else { return nil }
                var run = LongRun(id: r.id, sport: r.sport, name: r.name, startedAt: r.startedAt, elapsedS: r.elapsedS, movingS: r.movingS, distanceM: r.distanceM)
                run.device = r.sourceDevice
                run.hrSource = source[r.id] ?? nil
                run.heat = cost[r.id]
                run.beats = has.first { $0.channel == "rr" }?.sampleCount
                run.hasBalance = has.contains { $0.channel == "gct_balance" && $0.sampleCount > 0 }
                return run
            }
        }
    }

    public func fitnessVO2Max(since: String?) async -> Cached<[VO2MaxReading]>? {
        await cached("fitness_vo2max", "mac:fitness-vo2max:\(since?.prefix(7) ?? "all")") {
            do {
                return try await pages([FitnessVO2MaxRow].self, "wellness_daily", [
                    // Garmin's alone: another maker's estimate would be another line.
                    ("select", "day,vo2max_running"), ("source", "eq.garmin"), ("vo2max_running", "not.is.null"), ("order", "day.asc"),
                ] + (since.map { [("day", "gte.\($0)")] } ?? [])).compactMap { r in r.value.map { VO2MaxReading(day: r.day, value: $0) } }
            } catch ReadError.refused(_, _, let code, _) where code == "42703" {
                return [] // a server from before it kept any
            }
        }
    }

    public func fitnessHeart(today: String) async -> Cached<FitnessHeart>? {
        await cached("fitness_heart", "mac:fitness-heart") {
            async let nights = get([FitnessRestRow].self, "wellness_daily", [
                ("select", "resting_hr"), ("source", "eq.garmin"), ("resting_hr", "not.is.null"),
                ("day", "gte.\(Self.day(today, minus: 90))"), ("order", "day.desc"),
            ])
            let rows = try await get([FitnessPeakRow].self, "v_live_activities", [
                ("select", "id,sport,started_at,max_hr"), ("sport", "in.(\(LongRun.sports.joined(separator: ",")))"), ("max_hr", "not.is.null"),
                ("started_at", "gte.\(Self.day(today, minus: 730))T00:00:00Z"), ("order", "max_hr.desc,id.desc"), ("limit", "60"),
            ])
            async let found = getByIds(rows.map(\.id)) { ids in
                try await self.get([FitnessChannel].self, "activity_streams", [
                    ("select", "activity_id,channel,sample_count"), ("activity_id", ids), ("channel", "in.(rr,gct_balance)"),
                ])
            }
            async let said = getByIds(rows.map(\.id)) { ids in
                try await self.get([FitnessSaid].self, "v_activity_annotations", [
                    ("select", "activity_id,hr_source"), ("activity_id", ids), ("hr_source", "not.is.null"),
                ])
            }
            let channels = Dictionary(grouping: try await found, by: \.activityId)
            let source = Dictionary(try await said.map { ($0.activityId, $0.hrSource) }, uniquingKeysWith: { a, _ in a })
            let peaks = rows.map { r -> LongRun in
                var run = LongRun(id: r.id, sport: r.sport, startedAt: r.startedAt)
                run.maxHr = r.maxHr
                run.hrSource = source[r.id] ?? nil
                run.beats = channels[r.id]?.first { $0.channel == "rr" }?.sampleCount
                run.hasBalance = channels[r.id]?.contains { $0.channel == "gct_balance" && $0.sampleCount > 0 } ?? false
                return run
            }
            return FitnessHeart(resting: try await nights.compactMap(\.restingHr), peaks: peaks)
        }
    }

    public func fitnessDigests(of runs: [LongRun], digest: @escaping FitnessDigester, progress: @escaping @Sendable (Int, Int) -> Void) async -> FitnessDigests {
        let saved = savedFitness()
        guard !SavedCopy.isOn else {
            let kept = runs.compactMap { saved[$0.id] }
            return FitnessDigests(digests: kept, missing: runs.count - kept.count)
        }
        // Another privacy radius makes another line, and the digest on the old one is no use.
        let lines = await cached("fitness_lines", "mac:fitness-lines") {
            Dictionary(try await pages([FitnessLine].self, "activity_routes", [("select", "activity_id,derived_at"), ("order", "activity_id.asc")])
                .map { ($0.activityId, $0.derivedAt) }, uniquingKeysWith: { _, new in new })
        }?.value
        func holds(_ d: FitnessDigest) -> Bool { lines.map { $0[d.id] == d.lineMade } ?? true }
        let missing = runs.filter { r in saved[r.id].map { !holds($0) } ?? true }
        var made: [String: FitnessDigest] = [:], done = 0
        await withTaskGroup(of: FitnessDigest?.self) { group in
            var next = missing.makeIterator()
            func start() {
                guard !Task.isCancelled, let run = next.next() else { return }
                group.addTask { await self.readFitness(run, hasLine: lines?[run.id] != nil, digest) }
            }
            // A few at a time, each kept soon after it is made: leaving the page loses little.
            for _ in 0..<3 { start() }
            var unsaved = 0
            while let answer = await group.next() {
                done += 1
                progress(done, missing.count)
                // Without an answer the rest would only wait for theirs.
                guard let answer else { continue }
                made[answer.id] = answer
                unsaved += 1
                if unsaved == 10 {
                    keepFitness(made)
                    unsaved = 0
                }
                start()
            }
        }
        if !made.isEmpty { keepFitness(made) }
        // Over, also where it stopped early.
        if done < missing.count { progress(missing.count, missing.count) }
        let digests = runs.compactMap { made[$0.id] ?? saved[$0.id] }
        return FitnessDigests(digests: digests, missing: runs.count - digests.count)
    }

    public func fitnessRoutes() async -> Cached<[RecordedRoute]>? { await recordedRoutes() }

    public func fitnessAnchors() async -> Cached<[RunAnchor]>? {
        await cached("fitness_anchors", "mac:fitness-anchors") {
            try await get([RunAnchor].self, "v_zone_sets", [("select", "anchor,method,confidence,value,power_source,in_use,measured_on,stale,stale_reason")])
        }
    }

    private func readFitness(_ run: LongRun, hasLine: Bool, _ digest: FitnessDigester) async -> FitnessDigest? {
        do {
            async let streams = get([ActivityStream].self, "activity_streams", [
                ("select", "channel,samples,power_source"), ("activity_id", "eq.\(run.id)"), ("channel", "in.(time,distance,speed,altitude,heart_rate,cadence,temperature,power)"),
            ])
            let route = hasLine ? try await get([FitnessRoute].self, "activity_routes", [
                ("select", "derived_at,segments,km_markers,trim_radius_m"), ("activity_id", "eq.\(run.id)"), ("limit", "1"),
            ]).first : nil
            var full = run
            full.streams = try await streams
            var out = digest(full, route?.route)
            out.lineMade = route?.derivedAt
            return out
        } catch {
            return nil // counted as missing, and said on the page
        }
    }

    private func savedFitness() -> [String: FitnessDigest] {
        guard let (data, _) = try? cache.get(Self.fitnessKey), let all = try? JSONDecoder().decode([FitnessDigest].self, from: data) else { return [:] }
        return Dictionary(all.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
    }

    private func keepFitness(_ made: [String: FitnessDigest]) {
        // Read again: another page may have kept some meanwhile.
        let old = savedFitness().filter { made[$0.key] == nil }.values
        let all = made.values.sorted { $0.id < $1.id } + old.sorted { $0.id < $1.id }
        if let data = try? JSONEncoder().encode(Array(all.prefix(Self.fitnessKept))) { try? cache.put(Self.fitnessKey, data, at: now()) }
    }
}
