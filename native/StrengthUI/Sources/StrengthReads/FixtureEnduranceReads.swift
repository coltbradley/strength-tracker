// Made-up activities and nights for the Mac shell, previews and tests. The
// route is an invented run joined up from public paths on Mount Tamalpais
// (OpenStreetMap), so the map has something to draw. No real person's data.

import Foundation

extension FixtureReads: EnduranceReads {
    public func activities(limit: Int) async -> Cached<ActivityPage>? {
        var all = Self.efforts + [skiEffort]
        #if DEBUG
        if Self.hasCity { all.append(Self.cityRun) }
        #endif
        all.sort { $0.startedAt > $1.startedAt }
        return wrap(ActivityPage(activities: Array(all.prefix(limit)), copies: Self.effortCopies, weeks: Self.effortWeeks, hasOlder: all.count > limit))
    }

    public func runStatus(id: String?) async -> Cached<RunStatus?>? {
        let runs = Self.efforts.filter { ["run", "trail_run", "treadmill_run", "track"].contains($0.sport) }.sorted { $0.startedAt > $1.startedAt }
        guard let run = id.map({ id in runs.first { $0.id == id } }) ?? runs.first else { return wrap(nil) }
        let on = String(run.startedAt.prefix(10))
        guard run.sport == "trail_run" else { return wrap(RunStatus(activityId: run.id, on: on, headline: run.sport == "track" ? "Run, as usual. 48 min." : "Easy run, as expected. 38 min.")) }
        return wrap(RunStatus(activityId: run.id, on: on, code: "height", headline: "Most descending in 12 weeks: {m:1240}.", support: "The race has {m:2100} down."))
    }

    public func activity(id: String) async -> Cached<ActivityDetail>? {
        #if DEBUG
        if id == Self.cityRun.id { return wrap(Self.cityDetail) }
        #endif
        if id == skiEffort.id { return wrap(skiDetail) }
        if let day = skiSeason.first(where: { $0.activity.id == id }) { return wrap(ActivityDetail(activity: day.activity)) }
        if id.hasPrefix("fit-"), let made = Self.fitnessDetail(id) { return wrap(made) }
        guard let a = (Self.efforts + Self.routeEfforts + Self.yearEfforts).first(where: { $0.id == id }) else { return wrap(ActivityDetail(activity: nil)) }
        if id == Self.longDay.id { return wrap(ActivityDetail(activity: a, streams: Self.dressed(Self.longDay).streams)) }
        if a.sport == "track" { return wrap(Self.trackDetail(a)) }
        if id == "r-1" {
            return wrap(ActivityDetail(activity: a, streams: Self.streams(5_400, hilly: true, metres: 13_100),
                                       route: ActivityRoute(segments: [Self.line(of: id)], kmMarkers: Array(Self.demoKm.prefix(12)), trimRadiusM: 200)))
        }
        guard id == "a-trail" else {
            let indoor = a.sport == "treadmill_run"
            return wrap(ActivityDetail(
                activity: a, streams: indoor ? Self.streams(2_400, hilly: false) : [],
                hrZones: indoor ? Self.zoneTime(2_400, 0, [0, 0, 1_800, 600, 0])
                    : HRZoneTime(outcome: "no_heart_rate", totalS: Int(a.elapsedS ?? 0), uncoveredS: Int(a.elapsedS ?? 0))
            ))
        }
        return wrap(ActivityDetail(
            activity: a, copies: Self.effortCopies, laps: Self.effortLaps, streams: Self.streams(9_612, hilly: true),
            descent: ActivityDescent(computedAscentM: 1_342, computedDescentM: 1_365),
            domains: RunDomainTime(moderateS: 7_320, heavyS: 2_040, severeS: 240, notEvaluableS: 0, lowerBasis: "aet_hr", upperBasis: "power"),
            hrZones: Self.zoneTime(9_612, 492, [1_428, 2_292, 4_260, 1_140, 0]),
            note: ActivityNote(carbsG: 180, carbsGPerH: 71.2, sodiumMg: 900, fluidMl: 1_500, giSymptoms: 1,
                               gearId: "g-1", gearName: "Trail shoes", hrSource: "chest_strap", note: "Felt strong on the last climb."),
            gear: GearMileage(distanceKm: 412, withoutDistance: 0),
            route: ActivityRoute(segments: [Self.demoRun], kmMarkers: Self.demoKm, trimRadiusM: 200)
        ))
    }

    public func skiDays() async -> Cached<[SkiDayRecord]>? { wrap(skiSeason) }

    public func skiLines(season: String, days: [String]) async -> Cached<[SkiDayLine]>? {
        wrap(["a-ski", "s-two"].filter(days.contains).map {
            SkiDayLine(activityId: $0, segments: [Self.skiRoute], legs: Self.skiLegs.filter { $0.kind != "climb" })
        })
    }

    public func wellness(since: String, weighedSince: String) async -> Cached<WellnessSnapshot>? {
        wrap(WellnessSnapshot(signals: Self.signals, nights: (Self.earlierNights + Self.nights).filter { $0.day >= since }, weighIns: Self.earlierWeighIns + Self.weighIns))
    }

    /// Made up: one short night, and a harder day every fifth.
    public func bodyContext(since: String) async -> Cached<BodyContext>? {
        let days = Self.nights.map(\.day)
        let load = days.enumerated().compactMap { i, day -> DayLoad? in
            i % 5 == 1 ? DayLoad(localDate: day, sessions: 1, ratedSessions: 1, loadAu: 700)
                : i % 5 > 2 ? DayLoad(localDate: day, sessions: 1, ratedSessions: 1, loadAu: 300) : nil
        }
        return wrap(BodyContext(checkIns: [DayTags(localDate: days[25], tags: ["slept_badly"])].filter { $0.localDate >= since },
                                load: load.filter { $0.localDate >= since }))
    }

    static let demoRun = "k|jfFv~dkV`DbBp@uCcBcB|Ip@q@cBbB?p@cBp@p@p@gEbB?q@fE?bBbBp@cBxFp@p@bByFp@?q@uCp@cBfEuCp@yFbB?uC|Ip@p@q@p@p@p@?xFyFdPbBxFcBtC?xFuCbB?nKp@p@q@p@bB?p@gEp@??tCuCtCp@p@gEfE?bByFbBcBfEcBp@?bBuCp@cBtCq@q@q@tC?bBfEjHq@bBbB?p@xFjHbBfExFyF?gEuCbBbBp@cBbBbBbBq@?bB|IxFq@?q@fEcBp@?fEq@?q@fEcBp@q@nKuCfEtCp@?tCtCq@bBuCfEtC?tCbBbBq@bBp@jHuCbBp@bBtC?q@xFbBq@bBbBq@p@oKbBuCgEkHuC?gEgEcBcBrN?|Ip@p@kHp@kHkHyFp@q@gEcB?q@cB?cBjHkH?yFq@??uCuCtCq@cBq@p@q@yF}IgEbBuCq@yFcB?q@bBgEcBkHbByFfEyF?gEgEoKgEq@oKgEgEcB?uCfEuCcBq@p@q@q@p@cBoKgE?yFcBcBuCq@q@tCgEp@}Iq@?cBfE??cBq@?p@kHxF?bBcBp@gEnK}Iq@gEq@?fEkH?yFbBgE?uCfEgEfE?fEgEfEp@q@p@p@tCfEyFfEcBtCfEp@xFhSfEp@tCgEjHnKtCyF`M?bBbB?q@jHfE?tCcBp@tCbB?q@fEp@??|IfEcBbBbBp@kHbBcBfEp@bB`MxFcBxFp@bBcB`M?fEbBp@yFxFgEp@??fEtCp@bBkHbB?tCgEfEcBq@cBbBkH?uCgEkH?gEcBq@p@cBuCcB?cBuCcBq@uCp@uCbBq@kAyF"
    static let demoKm: [[Double]] = [
        [1, 37.90475, -122.581], [2, 37.90225, -122.57968], [3, 37.90325, -122.58731], [4, 37.90404, -122.59329], [5, 37.9081,
        -122.5995], [6, 37.90675, -122.60325], [7, 37.90522, -122.60847], [8, 37.90325, -122.61329], [9, 37.90362, -122.61875],
        [10, 37.908, -122.61947], [11, 37.91275, -122.6169], [12, 37.91476, -122.61175], [13, 37.92013, -122.61125], [14,
        37.9262, -122.60725], [15, 37.93164, -122.60425], [16, 37.92995, -122.5997], [17, 37.92633, -122.592], [18, 37.92075,
        -122.59086], [19, 37.91665, -122.596], [20, 37.91426, -122.601], [21, 37.91075, -122.60319], [22, 37.90425, -122.6035],
        [23, 37.89921, -122.6], [24, 37.90132, -122.59268]
    ]

    /// The ground's height under that line every 150 m of the run, read from the
    /// demo map's own terrain (Mapterhorn).
    static let demoAltitude: [Double] = [
        242, 242, 242, 220, 207, 190, 172, 153, 155, 150, 133, 131, 118, 121, 109, 99, 82, 66, 68, 80, 85, 92, 115, 153,
        173, 182, 187, 204, 231, 255, 278, 311, 338, 348, 386, 406, 427, 448, 463, 474, 463, 462, 471, 461, 458, 456,
        451, 440, 445, 450, 468, 477, 478, 476, 480, 484, 479, 483, 476, 484, 503, 537, 564, 577, 599, 633, 632, 632,
        626, 629, 629, 615, 595, 579, 581, 589, 596, 599, 617, 620, 632, 634, 648, 645, 661, 680, 677, 686, 669, 648,
        638, 636, 630, 626, 622, 610, 591, 570, 564, 559, 557, 555, 564, 583, 598, 621, 631, 633, 640, 677, 686, 686,
        694, 674, 655, 637, 617, 612, 604, 591, 591, 585, 573, 571, 552, 535, 537, 523, 525, 531, 528, 520, 522, 513,
        511, 500, 493, 493, 486, 483, 483, 479, 499, 500, 478, 464, 463, 469, 446, 426, 403, 355, 335, 333, 313, 308,
        285, 268, 248, 237, 229, 218, 207, 203, 203
    ]

    static let madeUp = [
        Activity(id: "a-tread", sport: "treadmill_run", startedAt: "2026-12-07T06:40:00+00:00", elapsedS: 2_400, movingS: 2_400,
                 distanceM: 7_100, avgHr: 136, maxHr: 151, perceivedRpe: 3, rpeRecordedAt: "2026-12-07T07:48:00+00:00",
                 origin: "garmin_api", sourceDevice: "fenix 7 Pro Solar"),
        Activity(id: "a-trail", sport: "trail_run", name: "Long trail run", startedAt: "2026-12-05T07:12:00+00:00", elapsedS: 9_612, movingS: 9_100,
                 distanceM: 24_600, ascentM: 1_330, descentM: 1_350, avgHr: 141, maxHr: 168, avgPowerW: 248, powerSource: "developer",
                 perceivedRpe: 5, rpeRecordedAt: "2026-12-05T10:21:12+00:00", source: "fit_upload", origin: "athlete_file", sourceDevice: "fenix 7 Pro Solar"),
        Activity(id: "a-file", sport: "run", startedAt: "2026-12-01T18:05:00+00:00", elapsedS: 3_735, movingS: 3_648,
                 distanceM: 10_300, ascentM: 35, source: "fit_upload", origin: "athlete_file"),
        Activity(id: "a-hike", sport: "hike", startedAt: "2026-11-29T09:00:00+00:00", elapsedS: 5_405, movingS: 5_100,
                 distanceM: 5_200, ascentM: 410, descentM: 405, avgHr: 112, maxHr: 139, origin: "garmin_api", sourceDevice: "fenix 7 Pro Solar"),
    ] + trackDays

    /// An aerobic threshold of 140 bpm and a lactate threshold of 165.
    static func zoneTime(_ total: Int, _ uncovered: Int, _ seconds: [Int]) -> HRZoneTime {
        let low: [Double] = [0, 126, 140, 157, 165]
        return HRZoneTime(
            outcome: "ok", totalS: total, uncoveredS: uncovered,
            zones: seconds.indices.map { HRZone(zone: $0 + 1, low: low[$0], high: $0 < 4 ? low[$0 + 1] : nil, seconds: seconds[$0]) },
            boundaryEstimated: false, aetBpm: 140, aetMethod: "hr_drift", aetMeasuredOn: "2026-11-21",
            lthrBpm: 165, lthrMethod: "race_effort", lthrMeasuredOn: "2026-10-24"
        )
    }

    /// Six runs on made-up pistes (`FixtureSkiDay.swift`). The fourth is between
    /// them, and its top speed was not recorded; for the fifth the skier climbed
    /// back up on skins.
    var skiEffort: Activity {
        Activity(id: "a-ski", sport: "ski", startedAt: "\(skiDay)T09:05:00+00:00", elapsedS: Self.skiSeconds, distanceM: Self.skiMetres,
                 descentM: Self.skiDescent, avgHr: 108, maxHr: 149, origin: "garmin_api", sourceDevice: "fenix 7 Pro Solar", ski: Self.skiTotals)
    }

    /// The ski day, and made-up ones around it: another on the same runs, one
    /// whose file was never read, a tour, and one the winter before.
    var skiSeason: [SkiDayRecord] {
        // Days before it, or after it in the first week of a season, so they stay in one.
        let way = skiDay.dropFirst(5) >= "09-01" && skiDay.dropFirst(5) <= "09-07" ? -1 : 1
        func day(_ id: String, _ name: String?, back: Int, raw: String? = nil, ski: SkiTotals) -> SkiDayRecord {
            var ski = ski
            ski.activityId = id
            return SkiDayRecord(activity: Activity(id: id, sport: "ski", sportRaw: raw, name: name, startedAt: "\(Self.day(skiDay, minus: back * way))T09:20:00+00:00",
                                                   elapsedS: 14_400, origin: "garmin_api", sourceDevice: "fenix 7 Pro Solar", ski: ski), isSouthern: false)
        }
        var again = Self.skiTotals, tour = SkiTotals(activityId: "", descentM: 910, descentSource: "watch", ascentM: 900, ascentSource: "watch", runs: 2, lifts: 0, climbs: 2)
        again.descentM = 2_300
        again.maxSpeedMps = 18.9
        tour.maxSpeedMps = 12.5
        return [SkiDayRecord(activity: skiEffort, isSouthern: false)] + [
            day("s-two", "Second day", back: 1, ski: again),
            day("s-bare", nil, back: 2, ski: SkiTotals(activityId: "")),
            day("s-tour", "Up the old road", back: 3, raw: "backcountry_skiing", ski: tour),
            day("s-last", "Last winter", back: 365 * way, ski: SkiTotals(activityId: "", descentM: 1_850, descentSource: "watch", runs: 5, lifts: 5, climbs: 0, maxSpeedMps: 15)),
        ].sorted { $0.activity.startedAt > $1.activity.startedAt }
    }

    private static func day(_ day: String, minus days: Int) -> String { PostgRESTAnalysisReads.day(day, minus: days) }

    var skiDetail: ActivityDetail {
        let time = Self.skiDistance.indices.map { Double($0) * 15 }
        let start = "\(skiDay)T09:05:00Z"
        return ActivityDetail(
            activity: skiEffort,
            streams: [ActivityStream(channel: "time", samples: time), ActivityStream(channel: "distance", samples: Self.skiDistance),
                      ActivityStream(channel: "altitude", samples: Self.skiAltitude)],
            route: ActivityRoute(segments: [Self.skiRoute], kmMarkers: Self.skiKm, trimRadiusM: 200),
            skiLegs: Self.skiLegs.map { leg in
                var leg = leg
                leg.startedAt = Self.after(start, seconds: Double(leg.startedAt))
                leg.endedAt = leg.endedAt.map { Self.after(start, seconds: Double($0)) }
                return leg
            }
        )
    }

    /// A leg whose times are still seconds from the start.
    static func demoLeg(_ index: Int, _ kind: String, _ from: Int, _ to: Int, _ vertical: Double, _ along: Double, _ top: Double?,
                        _ start: Double, _ end: Double) -> SkiLeg {
        SkiLeg(legIndex: index, kind: kind, startedAt: String(from), endedAt: String(to), verticalM: vertical, distanceM: along,
               maxSpeedMps: top, startFraction: start, endFraction: end)
    }

    private static func after(_ start: String, seconds: Double?) -> String {
        let f = ISO8601DateFormatter()
        return f.date(from: start).map { f.string(from: $0.addingTimeInterval(seconds ?? 0)) } ?? start
    }

    static let effortCopies = [ActivityCopy(id: "a-trail-2", duplicateOf: "a-trail", source: "garmin", origin: "garmin_api")]

    static let effortWeeks = [
        EnduranceWeek(weekStart: "2026-12-07", activities: 1, runs: 1, movingS: 2_400, distanceM: 7_100, ascentM: nil, descentM: nil),
        EnduranceWeek(weekStart: "2026-11-30", activities: 3, runs: 3, movingS: 15_448, distanceM: 43_200, ascentM: 1_365, descentM: 1_350, withoutAscent: 1, withoutDescent: 2),
        EnduranceWeek(weekStart: "2026-11-23", activities: 2, runs: 1, movingS: 7_700, distanceM: 13_100, ascentM: 410, descentM: 405, withoutAscent: 1, withoutDescent: 1),
        EnduranceWeek(weekStart: "2026-11-09", activities: 1, runs: 1, movingS: 16_400, distanceM: 34_400, ascentM: 1_600, descentM: 1_600),
    ]

    static let effortLaps = [
        ActivityLap(lapIndex: 0, elapsedS: 1_812, movingS: 1_800, distanceM: 5_000, ascentM: 210, descentM: 140, avgHr: 132, avgSpeedMps: 2.76),
        ActivityLap(lapIndex: 1, elapsedS: 2_080, movingS: 2_050, distanceM: 5_000, ascentM: 380, descentM: 250, avgHr: 146, avgSpeedMps: 2.40),
        ActivityLap(lapIndex: 2, elapsedS: 1_865, movingS: 1_850, distanceM: 5_000, ascentM: 180, descentM: 330, avgHr: 139, avgSpeedMps: 2.68),
    ]

    static func streams(_ seconds: Int, hilly: Bool, metres whole: Double = 24_600) -> [ActivityStream] {
        let time = stride(from: 0, through: seconds, by: 12).map(Double.init)
        func wave(_ base: Double, _ size: Double, _ period: Double) -> [Double?] { time.map { base + size * sin($0 / period) } }
        var out = [
            ActivityStream(channel: "time", samples: time.map { $0 }),
            ActivityStream(channel: "heart_rate", samples: wave(140, 18, 900)),
            ActivityStream(channel: "speed", samples: wave(2.6, 0.5, 700)),
        ]
        if hilly {
            // The run's own distance at that speed, and the ground at each point.
            var metres: [Double] = [0]
            for v in out[2].samples.dropFirst() { metres.append(metres[metres.count - 1] + (v ?? 0) * 12) }
            let distance = metres.map { $0 * whole / metres[metres.count - 1] }
            out.append(ActivityStream(channel: "distance", samples: distance.map { $0 }))
            out.append(ActivityStream(channel: "altitude", samples: distance.map { m in
                let i = min(Self.demoAltitude.count - 2, Int(m / 150)), f = m / 150 - Double(i)
                return Self.demoAltitude[i] + (Self.demoAltitude[i + 1] - Self.demoAltitude[i]) * f
            }))
            out.append(ActivityStream(channel: "power", samples: wave(248, 60, 500), powerSource: "developer"))
        }
        return out
    }

    static let nights: [WellnessNight] = (0..<28).map { i in
        let day = i < 20 ? String(format: "2026-11-%02d", i + 11) : String(format: "2026-12-%02d", i - 19)
        let swing = Double((i * 7) % 5) - 2
        return WellnessNight(day: day, origin: "garmin_api", restingHr: 52 + swing, hrvOvernightMs: i == 24 ? nil : 61 - 2 * swing, sleepS: 25_900 + 900 * swing)
    }

    /// A year before those, for the long ranges: a slow rise and fall, some
    /// harder weeks, and a night now and then without the watch.
    static let earlierNights: [WellnessNight] = (1...350).reversed().compactMap { back -> WellnessNight? in
        guard back % 23 != 0 else { return nil }
        let swing = Double((back * 7) % 5) - 2, season = sin(Double(back) / 58), hard = back % 61 < 9 ? 1.0 : 0
        return WellnessNight(day: Self.day("2026-11-11", minus: back), origin: "garmin_api", restingHr: 53 + swing + season + 2 * hard,
                             hrvOvernightMs: 58 - 2 * swing - 3 * season - 6 * hard, sleepS: 25_600 + 900 * swing + 700 * season)
    }

    static let earlierWeighIns = [
        WeighIn(measuredAt: "2026-02-03T07:00:00+00:00", weightKg: 80.6, origin: "garmin_api"),
        WeighIn(measuredAt: "2026-04-14T07:00:00+00:00", weightKg: 80.1, origin: "garmin_api"),
        WeighIn(measuredAt: "2026-06-22T07:00:00+00:00", weightKg: 79.2, origin: "manual"),
        WeighIn(measuredAt: "2026-08-30T07:00:00+00:00", weightKg: 79.6, origin: "garmin_api"),
        WeighIn(measuredAt: "2026-10-05T07:00:00+00:00", weightKg: 79.3, origin: "garmin_api"),
    ]

    static let signals = [
        WellnessSignal(item: "sleep_h", origin: "garmin_api", attribution: "Garmin", today: "2026-12-08", recentMean: 7.2, recentN: 7,
                       baselineN: 27, bandLow: 6.68, bandHigh: 7.48, historyDays: 377, evaluable: true, position: "within"),
        WellnessSignal(item: "resting_hr_bpm", origin: "garmin_api", attribution: "Garmin", today: "2026-12-08", recentMean: 52, recentN: 7,
                       baselineN: 28, bandLow: 50, bandHigh: 54, historyDays: 377, evaluable: true, position: "within"),
        WellnessSignal(item: "hrv_overnight_ms", origin: "garmin_api", attribution: "Garmin", today: "2026-12-08", recentMean: 61, recentN: 6,
                       baselineN: 25, bandLow: 55, bandHigh: 66, historyDays: 377, evaluable: true, position: "within"),
    ]

    static let weighIns = [
        WeighIn(measuredAt: "2026-11-20T07:00:00+00:00", weightKg: 78.9, origin: "garmin_api"),
        WeighIn(measuredAt: "2026-11-28T07:00:00+00:00", weightKg: 78.6, origin: "manual"),
        WeighIn(measuredAt: "2026-12-07T07:00:00+00:00", weightKg: 78.4, origin: "garmin_api"),
    ]
}
