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

    /// Speed at one heart rate; nil when too few runs can say.
    public var speed: Trend?
    /// "145 bpm".
    public var bpm: String?
    /// Heart rate over long runs.
    public var drift: Trend?
    /// Why a trend is not here.
    public var speedMissing: String
    public var driftMissing: String
    public var distances: [Best]
    public var times: [Best]
    /// Which runs heart rate was taken from.
    public var hearts: String
    public var criticalSpeed: Fact?
    /// nil when no run has power.
    public var power: PowerTrend?
    /// "Waiting for your answer: critical power."
    public var waiting: String?
    public var runs: Int

    /// The parts of the first card that have something to say.
    public var atHeart: [Trend] { [speed, power?.trend].compactMap { $0 } }
    /// The numbers that hard running gives, and what would make them surer.
    public var criticals: [Fact] { [criticalSpeed, power?.critical].compactMap { $0 } }

    static let fewest = 3
    /// Six minutes on the level near that heart rate, and how near.
    static let enough = 360.0, near = 7.5

    public static let title = "Are you getting fitter?"
    public static let heartTitle = "At the same heart rate"
    public static let speedTitle = "Speed at the same heart rate"
    public static let driftTitle = "Heart rate over long runs"
    public static let effortsTitle = "Best efforts"
    public static let effortsNote = "The quickest stretch inside any run, stops included. A stretch that ends more than 1% lower than it began was run downhill, and is left out."
    public static let empty = "No runs with a watch file in this time."
    /// Read under "How this is worked out".
    public static let meaning = [
        "Heart rate is only used from runs where a chest strap was worn: you said so, or the file has beat-to-beat times. A watch on the wrist is too far off to compare months by.",
        "Speed at the same heart rate is read on ground under 2.5% steep, after the first ten minutes and within the first 70, without stops. The heart rate is the one you run most at in this time. Road and trail are never mixed.",
        "Heat, tired legs, coffee and rough ground move it too, so single dots say little.",
        "Over long runs, the last third is held against the first on slopes that are alike, as on a run's own page. A long run is an hour and a half or more.",
        "A change is only said when the first and last third of this time differ by more than your runs usually differ from each other, and by more than chance would give 1 time in 100.",
        "Your watch's VO2 max is not here: it is not among what is saved from it.",
    ]

    /// `runs` are those of the range, `digests` what is known of them.
    public static func build(_ digests: [FitnessDigest], runs: [LongRun], anchors: [RunAnchor] = [], waiting: [String] = [], range: LookBack, today: String, timeZone: TimeZone) -> Fitness {
        let made = Dictionary(digests.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let since = range.since(today).flatMap(Dates.dayNumber) ?? .min
        let all = runs.compactMap { r -> Run? in
            guard let d = made[r.id], let at = Dates.instant(r.startedAt) else { return nil }
            let day = Dates.localDay(at, timeZone)
            return day >= since ? Run(run: r, digest: d, day: day, isStrap: HeartSource.of(r).isStrap) : nil
        }.sorted { ($0.day, $0.run.startedAt, $0.run.id) < ($1.day, $1.run.startedAt, $1.run.id) }

        let straps = all.filter(\.isStrap)
        let hearts = straps.isEmpty ? "None of these \(TrendsText.count(all.count, "run")) shows a chest strap, so nothing is made of their heart rate."
            : "Heart rate from the \(straps.count) of \(TrendsText.count(all.count, "run")) with a chest strap."
        // The kind of ground with the most to say.
        let kinds = Dictionary(grouping: straps.filter { !Sport.isIndoor($0.run.sport) }) { $0.run.sport == "trail_run" }
        let found = [false, true].compactMap { trail in kinds[trail].flatMap { speeds($0) }.map { (trail, $0) } }.max { $0.1.runs.count < $1.1.runs.count }
        var out = Fitness(speedMissing: straps.isEmpty ? hearts : "It takes \(fewest) runs with a chest strap and a few minutes on level ground at one heart rate.",
                          driftMissing: straps.isEmpty ? hearts : "It takes \(fewest) runs of an hour and a half or more with a chest strap, on ground that is alike early and late.",
                          distances: [], times: [], hearts: hearts, runs: all.count)
        if let (trail, s) = found, s.runs.count >= fewest {
            out.bpm = "\(s.bpm) bpm"
            out.speed = speed(s, isTrail: trail, today, timeZone)
        }
        let long = straps.compactMap { r in r.digest.perBeat.map { (r, $0) } }
        if long.count >= fewest { out.drift = drift(long, today, timeZone) }
        (out.distances, out.times) = bests(all, today)
        out.criticalSpeed = RunIntensityModel.anchorFacts(anchors.filter { $0.anchor == "critical_speed" }).0.first
        out.power = PowerTrend.build(all.map(\.digest), runs: all.map(\.run), anchors: anchors, today: today, timeZone: timeZone)
        let names = RunningZonesModel.order.filter(waiting.contains).map { RunningZonesModel.name($0).lowercased() }
        out.waiting = names.isEmpty ? nil : "Waiting for your answer: \(names.joined(separator: ", "))."
        return out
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

    // MARK: speed at one heart rate

    /// Metres a second in each run at `bpm`.
    static func speeds(_ runs: [Run]) -> (bpm: Int, runs: [(run: Run, speed: Double)])? {
        // The one run most at: the middle of all the level minutes.
        let all = runs.flatMap(\.digest.level).sorted { $0.bpm < $1.bpm }, whole = all.reduce(0) { $0 + $1.seconds }
        guard whole > 0 else { return nil }
        var sum = 0.0, middle = 0.0
        for l in all where sum < whole / 2 {
            sum += l.seconds
            middle = l.bpm
        }
        let bpm = Int((middle / 5).rounded()) * 5, at = Double(bpm)
        func some(_ r: Run) -> [FitnessDigest.Level] { r.digest.level.filter { abs($0.bpm - at) <= near && $0.metres > 0 } }
        // How much quicker a beat more is, within a run and over all of them; little to go on leans on proportion.
        var up = 0.0, across = 0.0
        for r in runs {
            let l = some(r), n = l.reduce(0) { $0 + $1.seconds }
            guard l.count > 1 else { continue }
            let b = l.reduce(0) { $0 + $1.bpm * $1.seconds } / n, v = l.reduce(0) { $0 + $1.metres } / n
            for x in l {
                up += x.seconds * (x.bpm - b) * (x.metres / x.seconds - v)
                across += x.seconds * (x.bpm - b) * (x.bpm - b)
            }
        }
        let usual = all.reduce(0) { $0 + $1.metres } / whole / at, lean = 60_000.0
        let slope = min(2 * usual, max(0, (up + lean * usual) / (across + lean)))
        let found = runs.compactMap { r -> (Run, Double)? in
            let l = some(r), n = l.reduce(0) { $0 + $1.seconds }
            guard n >= enough else { return nil }
            return (r, l.reduce(0) { $0 + $1.metres - slope * ($1.bpm - at) * $1.seconds } / n)
        }
        return (bpm, found)
    }

    private static func speed(_ s: (bpm: Int, runs: [(run: Run, speed: Double)]), isTrail: Bool, _ today: String, _ zone: TimeZone) -> Trend {
        let unit = DistanceUnit.current
        let dots = s.runs.map { Dot(id: $0.run.run.id, day: $0.run.day, value: unit.seconds($0.speed)) }
        let usual = dots.reduce(0) { $0 + $1.value } / Double(dots.count)
        let change = MonthsChange.of(dots.map { .init(day: $0.day, value: $0.value) }, least: usual * 0.02)
        let sentence: String
        if let c = change {
            // As the two paces are written, so the difference is theirs.
            let by = Int(c.late.mean.rounded()) - Int(c.early.mean.rounded())
            sentence = c.isClear ? "At \(s.bpm) bpm you run about \(abs(by)) s\(unit.paceSymbol) \(by < 0 ? "quicker" : "slower") than at the start of this time: \(unit.pace(seconds: c.early.mean)) then, \(unit.pace(seconds: c.late.mean)) now."
                : "At \(s.bpm) bpm, no clear change: \(unit.pace(seconds: usual)) on average, and one run differs from the next by about \(Int(c.scatter.rounded())) s."
        } else {
            sentence = "At \(s.bpm) bpm you run \(unit.pace(seconds: usual)) on average. Too few runs yet to say whether it changes."
        }
        let rows = s.runs.reversed().enumerated().map { WeekText(monday: $0, title: $1.run.when(today), text: unit.pace($1.speed) ?? "") }
        return Trend(sentence: sentence, key: "Each dot is one \(isTrail ? "trail run" : "road run"): its pace at \(s.bpm) bpm. Higher is quicker.",
                     dots: dots, levels: levels(change), axis: MonthAxis(dots.map(\.day)), rows: rows,
                     spoken: "\(speedTitle), \(TrendsText.count(dots.count, "run")). \(sentence)")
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
