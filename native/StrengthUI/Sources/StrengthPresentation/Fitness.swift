// The first part of the Running page: a few separate facts over some months, each from the runs
// that can carry it. No score, and nothing here is added to anything else.
// Rules and how often a sentence is wrong: docs/decisions.md, 2026-12-28.

import Foundation
import StrengthCore
import StrengthReads

public struct Fitness: Equatable, Sendable {
    /// One run.
    public struct Dot: Equatable, Sendable, Identifiable {
        /// The activity.
        public var id: String
        public var day: Int
        public var value: Double
    }

    /// The mean of the first or the last third, as a line over its days.
    public struct Level: Equatable, Sendable, Identifiable {
        public var from: Int
        public var to: Int
        public var value: Double
        public var id: Int { from }
    }

    /// One fact over the months, drawn run by run.
    public struct Trend: Equatable, Sendable {
        /// What the runs say, in a sentence.
        public var sentence: String
        /// What a dot is.
        public var key: String
        public var dots: [Dot]
        /// Drawn only with a sentence that says something changed.
        public var levels: [Level]
        public var axis: MonthAxis
        /// Newest first.
        public var rows: [WeekText]
        public var spoken: String
    }

    /// A best effort, and the run it was in.
    public struct Best: Equatable, Sendable, Identifiable {
        /// "5 km", "30 min".
        public var id: String
        /// "24:10", or "6.2 km".
        public var value: String
        /// "4:50 /km"; empty for one kilometre or mile, which is its own pace.
        public var pace: String
        /// "Sat 5 Dec · Morning run".
        public var when: String
        public var activityId: String
    }

    /// Pace at the top of zone 2, and at threshold where the runs can say; empty when too few can.
    public var held: [Held]
    /// A better number for a zone is waiting for the athlete.
    public var suggestion: String?
    /// Heart rate over long runs.
    public var drift: Trend?
    /// Why a trend is not here.
    public var heldMissing: String
    public var driftMissing: String
    public var distances: [Best]
    public var times: [Best]
    /// Which runs heart rate was taken from.
    public var hearts: String
    public var criticalSpeed: Fact?
    /// What `speed` is made of, for our own VO2 max.
    var steady: OwnVO2Max.Steady?
    /// VO2 max two ways, held against `speed`.
    public var watch: WatchVO2Max?
    /// Watts at the heart rate of `held`, and what hard running gave; nil when no run has power.
    public var power: PowerTrend?
    public var runs: Int

    /// The numbers that hard running gives, and what would make them surer.
    public var criticals: [Fact] { [criticalSpeed, power?.critical].compactMap { $0 } }

    static let fewest = 3

    public static let title = "Are you getting fitter?"
    /// Where pace and power share the card.
    public static let edgeTitle = "At the top of your zone 2", heartTitle = "At the same heart rate", wattsTitle = "Power at the same heart rate"
    public static let driftTitle = "Heart rate over long runs"
    public static let effortsTitle = "Best efforts"
    public static let effortsNote = "The quickest stretch inside any run, stops included. A stretch that ends more than 1% lower than it began was run downhill, and is left out."
    public static let empty = "No runs with a watch file in this time."
    /// Read under "How this is worked out".
    public static let meaning = [
        "Heart rate is only used from runs where a chest strap was worn: you said so, or the file has beat-to-beat times. A watch on the wrist is too far off to compare months by.",
        "Pace at a heart rate is read on ground under 2.5% steep, after the first ten minutes and within the first 70, without stops. Road and trail are never mixed. Heat, and how far into the run it was, are taken off as far as your own runs bear them out. Heat is the temperature, humidity, sun and wind of the hours you ran, from a weather service, or the watch's thermometer where the place is not known. Runs much higher or lower than you mostly run are left out: thin air slows everyone, and how used to it you were is not known.",
        "The heart rate is the top of your zone 2 as it is now, for all the months, so a zone that is moved never looks like a change of pace.",
        "Tired legs, coffee and rough ground move it too, so single dots say little. How much your form comes and goes is learned from your own runs, and the band is as wide as that asks. A change is only said when it is at least 1.5% and more than twice what your runs leave open. In made-up years of runs, someone who does not change heard of one at most 1 or 2 times in 100. A gain of 8% over six months was found in about 9 of 10, one of 5% in half by the end of a year. With less than a year of runs it takes longer, and the size said is on the small side.",
        "Over long runs, the last third is held against the first on slopes that are alike, as on a run's own page, less what a day that grew hotter or cooler explains. A long run is an hour and a half or more.",
        "Over long runs, a change is only said when the first and last third of this time differ by more than your runs usually differ from each other, and by more than chance would give 1 time in 100.",
    ] + WatchVO2Max.meaning

    /// `runs` are those of the range, `digests` what is known of them.
    public static func build(_ digests: [FitnessDigest], runs: [LongRun], anchors: [RunAnchor] = [], zones: AthleteZones? = nil, range: LookBack, today: String, timeZone: TimeZone) -> Fitness {
        let since = range.since(today).flatMap(Dates.dayNumber) ?? .min, known = known(digests, runs, timeZone)
        let all = known.filter { $0.day >= since }, straps = all.filter(\.isStrap)
        let hearts = straps.isEmpty ? "None of these \(TrendsText.count(all.count, "run")) shows a chest strap, so nothing is made of their heart rate."
            : "Heart rate from the \(straps.count) of \(TrendsText.count(all.count, "run")) with a chest strap."
        var out = Fitness(held: held(known.filter(\.isStrap), edges: HeartEdges(zones), since: since, today: Dates.dayNumber(today) ?? .max, today),
                          heldMissing: straps.isEmpty ? hearts : "It takes \(fewest) runs with a chest strap and a few minutes on level ground near one heart rate.",
                          driftMissing: straps.isEmpty ? hearts : "It takes \(fewest) runs of an hour and a half or more with a chest strap, on ground that is alike early and late.",
                          distances: [], times: [], hearts: hearts, runs: all.count)
        // On a trail the ground, and not the lungs, decides how fast one runs.
        if let h = out.held.first, !h.isTrail {
            let metres = DistanceUnit.current.metres
            out.steady = .init(bpm: h.bpm, runs: h.dots.map { .init(day: $0.day, speed: metres / $0.value) },
                               lines: h.lines.map { $0.levels.map { .init(day: $0.day, speed: metres / $0.value) } })
        }
        let long = straps.compactMap { r in r.digest.perBeat.map { (r, $0 - (r.run.heat?.lateSlower ?? 0)) } }
        if long.count >= fewest { out.drift = drift(long, today, timeZone) }
        (out.distances, out.times) = bests(all, today)
        out.criticalSpeed = RunIntensityModel.anchorFacts(anchors.filter { $0.anchor == "critical_speed" }).0.first
        out.power = PowerTrend.build(all.map(\.digest), runs: all.map(\.run), known: known, anchors: anchors, held: out.held.first, today: today, timeZone: timeZone)
        return out
    }

    static func known(_ digests: [FitnessDigest], _ runs: [LongRun], _ timeZone: TimeZone) -> [Run] {
        let made = Dictionary(digests.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        return runs.compactMap { r -> Run? in
            guard let d = made[r.id], let at = Dates.instant(r.startedAt) else { return nil }
            return Run(run: r, digest: d, day: Dates.localDay(at, timeZone), isStrap: HeartSource.of(r).isStrap)
        }.sorted { ($0.day, $0.run.startedAt, $0.run.id) < ($1.day, $1.run.startedAt, $1.run.id) }
    }

    struct Run {
        var run: LongRun
        var digest: FitnessDigest
        var day: Int
        var isStrap: Bool
        func when(_ today: String) -> String {
            Fitness.when(run, day, today)
        }
    }

    static func when(_ run: LongRun, _ day: Int, _ today: String) -> String {
        let at = Dates.day(Dates.day(fromNumber: day), today: today), name = run.name?.trimmingCharacters(in: .whitespaces) ?? ""
        return "\(at) · \(name.isEmpty ? Sport.label(run.sport) : name)"
    }

    static func levels(_ c: MonthsChange?) -> [Level] {
        guard let c, c.isClear else { return [] }
        return [c.early, c.late].map { Level(from: $0.days.lowerBound, to: $0.days.upperBound, value: $0.mean) }
    }

    // MARK: long runs

    /// "4% harder": fewer metres to a heartbeat late than early, for the same speed on slopes that are alike.
    static func harder(_ share: Double) -> String {
        let n = Int((abs(share) * 100).rounded())
        return n == 0 ? "as hard" : "\(n)% \(share > 0 ? "harder" : "less hard")"
    }
    private static func worked(_ share: Double) -> String {
        let words = harder(share)
        return words == "as hard" ? "as hard late on as early, for the same speed" : "\(words) for the same speed late on"
    }

    private static func drift(_ long: [(run: Run, value: Double)], _ today: String, _ zone: TimeZone) -> Trend {
        let dots = long.map { Dot(id: $0.run.run.id, day: $0.run.day, value: $0.value * 100) }
        let usual = dots.reduce(0) { $0 + $1.value } / Double(dots.count)
        let change = MonthsChange.of(dots.map { .init(day: $0.day, value: $0.value) }, least: 3)
        let sentence: String
        if let c = change, c.isClear {
            sentence = "In your latest long runs your heart worked about \(worked(c.late.mean / 100)). At the start of this time it was about \(harder(c.early.mean / 100))."
        } else {
            sentence = "Your heart worked about \(worked(usual / 100)), on average over \(TrendsText.count(dots.count, "long run"))."
                + (change == nil ? "" : " No clear change over this time.")
        }
        let rows = long.reversed().enumerated().map { WeekText(monday: $0, title: $1.run.when(today), text: "\(harder($1.value)), \(EnduranceText.distance($1.run.run.distanceM ?? 0))") }
        return Trend(sentence: sentence, key: "Each dot is one long run: how much harder your heart worked in its last third than in its first, for the same speed on slopes that are alike. Nearer to 0 held better.",
                     dots: dots, levels: levels(change), axis: MonthAxis(dots.map(\.day)), rows: rows,
                     spoken: "\(driftTitle), \(TrendsText.count(dots.count, "run")). \(sentence)")
    }

    // MARK: best efforts

    static func name(_ metres: Double) -> String {
        switch metres {
        case RunFitness.mile: "1 mile"
        case 21_097.5: "Half marathon"
        case 42_195: "Marathon"
        default: DistanceUnit.km.trimmedDistance(metres, 0) // a race's name, whatever the unit
        }
    }

    private static func bests(_ all: [Run], _ today: String) -> ([Best], [Best]) {
        let isMiles = DistanceUnit.current == .mi
        func best(_ isByTime: Bool, _ size: Double) -> Best? {
            let found = all.compactMap { r in r.digest.efforts.first { $0.isByTime == isByTime && (isByTime ? $0.seconds : $0.metres) == size }.map { (r, $0) } }
            guard let (r, e) = found.max(by: { $0.1.metres / $0.1.seconds < $1.1.metres / $1.1.seconds }) else { return nil }
            return Best(id: isByTime ? EnduranceText.minutes(Int(size)) : name(size), value: isByTime ? EnduranceText.distance(e.metres) : EnduranceText.duration(e.seconds),
                        pace: !isByTime && size == DistanceUnit.current.metres ? "" : EnduranceText.pace(e.metres / e.seconds) ?? "", when: r.when(today) + (e.knowsHeight ? "" : " · heights unknown"), activityId: r.run.id)
        }
        return (RunFitness.distances.filter { $0 != (isMiles ? 1_000 : RunFitness.mile) }.compactMap { best(false, $0) }, RunFitness.times.compactMap { best(true, $0) })
    }
}

/// Every month of any span of days; which names have room is AxisLabels'.
public struct MonthAxis: Equatable, Sendable {
    public var domain: ClosedRange<Double>
    public var ticks: [WeekAxis.Tick]

    init(_ days: [Int]) {
        let first = days.min() ?? 0, last = max(days.max() ?? 0, first + 14), pad = Double(last - first) * 0.03
        domain = Double(first) - pad...Double(last) + 1 + pad
        var firsts: [Int] = [], c = Dates.civil(first)
        while true {
            (c.month, c.year) = c.month == 12 ? (1, c.year + 1) : (c.month + 1, c.year)
            guard let n = Dates.dayNumber(String(format: "%04d-%02d-01", c.year, c.month)), Double(n) < domain.upperBound else { break }
            firsts.append(n)
        }
        ticks = firsts.map {
            let m = Dates.civil($0), name = String(Dates.shortDay(Dates.day(fromNumber: $0)).suffix(3))
            return WeekAxis.Tick(day: $0, label: m.month == 1 ? "\(m.year)" : name)
        }
    }
}
