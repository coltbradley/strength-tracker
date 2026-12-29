// Running power, for the one thing it says that pace does not: what an effort is
// uphill and on broken ground. docs/decisions.md, 2026-12-28, "Running power".
//
// A watch works its watts out from pace, slope and the weight it was told. They
// are not what a laboratory would measure, and two watches do not agree, so
// everything here holds the athlete against themself, from one source and one
// watch, and nothing is compared with anybody else.

import Foundation
import StrengthReads

public enum RunPower {
    /// Heart rate follows an effort with about this delay, in seconds; the watts are evened out alike before the two are paired.
    static let lag = 40.0
    /// Steady running for so long before anything counts: after a stop or a descent the heart is still on its way.
    static let settled = 60.0
    /// Slopes that count, in three kinds: level, up, and steeper up. Downhill a watch's watts say little, and steeper is walked.
    static let slopes = -0.025..<0.125
    static let slopeStep = 0.05
    static let times = RunFitness.times
    /// Level seconds it takes to say how many joules the watch gives a metre.
    static let scaleSeconds = 360.0

    /// Joules to a kilogram and metre on the level, Minetti 2002.
    private static let onLevel = 3.6
    /// What a metre at a slope costs beside a level one: Minetti 2002, floor 0.8, as the server's `hill_cost`.
    static func cost(_ slope: Double) -> Double {
        let i = min(0.45, max(-0.45, slope)), up = 155.4 * pow(i, 5) - 30.4 * pow(i, 4) - 43.3 * pow(i, 3)
        return max(0.8, (up + 46.3 * i * i + 19.5 * i + onLevel) / onLevel)
    }

    // MARK: one run

    static func digest(_ run: LongRun, _ pieces: RunPieces?) -> FitnessDigest.Power? {
        guard !Sport.isIndoor(run.sport), let power = run.streams.first(where: { $0.channel == "power" }), power.samples.contains(where: { ($0 ?? 0) > 0 }),
              let walked = RunDistance(run.streams, distanceM: run.distanceM), walked.time.count == power.samples.count else { return nil }
        func channel(_ name: String) -> [Double?] {
            let s = run.streams.first { $0.channel == name }?.samples ?? []
            return s.count == power.samples.count ? s : []
        }
        let heart = channel("heart_rate"), cadence = channel("cadence")
        var t: [Double] = [], w: [Double?] = [], m: [Double] = [], from: [Int] = []
        for i in power.samples.indices {
            guard let a = walked.time[i], let b = walked.metres[i], a.isFinite, a > t.last ?? -1 else { continue }
            t.append(a)
            m.append(b)
            from.append(i)
            w.append(power.samples[i].flatMap { (0...1_500).contains($0) ? $0 : nil })
        }
        guard t.count > 60 else { return nil }
        let steps = zip(t, t.dropFirst()).map { $1 - $0 }.sorted(), gap = max(15, steps[steps.count / 2] * 3)
        var out = FitnessDigest.Power(source: power.powerSource, hearts: [], bests: bests(t, w, gap))
        guard let pieces, pieces.knowsSlope, !heart.isEmpty else { return out }

        var sums: [[Int]: (s: Double, w: Double, b: Double)] = [:], even: Double?, steady = 0.0, level = (s: 0.0, work: 0.0, metres: 0.0)
        for i in 1..<t.count {
            let dt = t[i] - t[i - 1], p = pieces.pieces[min(pieces.pieces.count - 1, max(0, Int(m[i] / RunPieces.length)))], k = from[i]
            guard dt <= gap, let watts = w[i], watts > 0 else {
                (even, steady) = (nil, 0)
                continue
            }
            even = even.map { $0 + (watts - $0) * (1 - exp(-dt / lag)) } ?? watts
            let isRun = cadence.isEmpty ? (m[i] - m[i - 1]) / dt > 1.6 : (cadence[k] ?? 0) >= 140
            guard isRun, p.stood == 0, let slope = p.slope, slopes.contains(slope) else {
                steady = 0
                continue
            }
            steady += dt
            // The heart has no part in this one, so all of the run counts.
            if steady >= settled, slope < 0.025 {
                level.s += dt
                level.work += w[i]! * dt
                level.metres += (m[i] - m[i - 1]) * cost(slope)
            }
            guard steady >= settled, !p.isLeftOut, t[i] - t[0] < RunFitness.window, let bpm = heart[k], (30...250).contains(bpm), let watts = even else { continue }
            let key = [Int((slope - slopes.lowerBound) / slopeStep), Int((bpm / 5).rounded())]
            sums[key, default: (0, 0, 0)].s += dt
            sums[key]!.w += watts * dt
            sums[key]!.b += bpm * dt
        }
        if level.s >= scaleSeconds, level.metres > 0 { out.perMetre = (level.work / level.metres * 10).rounded() / 10 }
        out.hearts = sums.filter { $0.value.s >= 20 }.sorted { ($0.key[0], $0.key[1]) < ($1.key[0], $1.key[1]) }.map {
            FitnessDigest.Power.Heart(slope: $0.key[0], bpm: ($0.value.b / $0.value.s * 10).rounded() / 10, seconds: $0.value.s.rounded(), watts: ($0.value.w / $0.value.s * 10).rounded() / 10)
        }
        return out
    }

    /// The best average over each time. Stops, and seconds without a reading, count as nothing: none is higher than it was.
    static func bests(_ t: [Double], _ w: [Double?], _ gap: Double) -> [FitnessDigest.Power.Best] {
        var work = [0.0]
        for i in 1..<t.count {
            let dt = t[i] - t[i - 1]
            work.append(work[i - 1] + (dt <= gap ? (w[i] ?? 0) * dt : 0))
        }
        return times.compactMap { size in
            guard t[t.count - 1] - t[0] >= size else { return nil }
            var a = 0, best = 0.0
            for b in t.indices {
                let start = t[b] - size
                guard start >= t[0] else { continue }
                while a + 1 < b, t[a + 1] <= start { a += 1 }
                best = max(best, work[b] - work[a] - (work[a + 1] - work[a]) * (start - t[a]) / (t[a + 1] - t[a]))
            }
            return best > 0 ? .init(seconds: size, watts: (best / size).rounded()) : nil
        }
    }

    // MARK: many runs

    /// Watts at one heart rate, run by run, as if all of it were on the level and on a cool day.
    public struct AtHeart: Equatable, Sendable {
        public struct Point: Equatable, Sendable, Identifiable {
            /// The activity.
            public var id: String
            /// Its local day, `Dates.dayNumber`.
            public var day: Int
            public var watts: Double
            /// Share the heat costs a usual runner (`RunHeat`), taken off already; nil where nothing says how warm it was.
            public var heat: Double?
        }
        public var bpm: Int
        /// Oldest first. Trail runs or road runs, never both.
        public var points: [Point]
        public var isTrail: Bool
        /// What to add to the watts on a climb of 2.5 to 12.5%, by these runs; near nought when they have little level running to hold it against, nil when they hardly climb.
        public var uphill: Double?
        /// The mean of the six weeks up to the newest run. nil when that run is more than six weeks old, or fewer than three lie in them: `HeldTrend.now`'s rule.
        public func now(_ today: Int) -> Double? {
            guard let last = points.last?.day, today - last <= HeldTrend.near else { return nil }
            let some = points.filter { last - $0.day <= HeldTrend.near }
            return some.count >= HeldTrend.fewest ? some.reduce(0) { $0 + $1.watts } / Double(some.count) : nil
        }
    }

    /// The watts these runs were run with at `bpm`: the top of zone 2, say. nil for `bpm` means the heart rate they were run most at.
    /// Only runs with a chest strap and power from the newest run's watch count. nil when none can say.
    /// `runs` and `digests` are what `FitnessReads` gives; a range is the caller's to cut. `own`: how the athlete takes heat, `Fitness.Held.heat`.
    public static func atHeart(_ bpm: Double?, _ digests: [FitnessDigest], runs: [LongRun], timeZone: TimeZone, own: OwnHeat? = nil) -> AtHeart? {
        atHeart(bpm, level(same(digests, runs, timeZone), of: Fitness.known(digests, runs, timeZone)), own)
    }

    /// Those with a chest strap and near the height this athlete mostly runs at, by the pace's own rule. `known`: every run that says what is usual.
    static func level(_ runs: [One], of known: [Fitness.Run]) -> [One] {
        let usual = Set(Fitness.atUsualHeight(known.filter { $0.isStrap && !Sport.isIndoor($0.run.sport) }).map(\.run.id))
        return runs.filter { usual.contains($0.run.id) }
    }

    static func atHeart(_ bpm: Double?, _ runs: [One], _ own: OwnHeat?) -> AtHeart? {
        let all = runs.filter { !$0.power.hearts.isEmpty }
        return Dictionary(grouping: all) { $0.run.sport == "trail_run" }.sorted { !$0.key && $1.key }
            .compactMap { trail, some in some.isEmpty ? nil : fit(bpm, some, isTrail: trail, own) }.max { $0.points.count < $1.points.count }
    }

    /// How much more the watch gives for the same level running now than at the start, as a share; nil when that has not clearly changed.
    /// Our own count of the ground is the yardstick: another weight typed into the watch, or new software, moves the watts and not the runner.
    static func scaled(_ runs: [One]) -> Double? {
        let p = runs.compactMap { r in r.power.perMetre.map { MonthsChange.Point(day: r.day, value: $0) } }
        guard !p.isEmpty, let c = MonthsChange.of(p, least: p.reduce(0) { $0 + $1.value } / Double(p.count) * 0.02), c.isClear else { return nil }
        return c.late.mean / c.early.mean - 1
    }

    struct One {
        var run: LongRun
        var day: Int
        var power: FitnessDigest.Power
        var heat: Double?
    }

    /// The runs whose watts are the newest run's kind: another source or another watch is another scale.
    static func same(_ digests: [FitnessDigest], _ runs: [LongRun], _ zone: TimeZone) -> [One] {
        let made = Dictionary(digests.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        let all = runs.compactMap { r -> One? in
            guard let d = made[r.id], let p = d.power, let at = Dates.instant(r.startedAt) else { return nil }
            return One(run: r, day: Dates.localDay(at, zone), power: p, heat: RunHeat.share(r.heat, watch: d.air))
        }.sorted { ($0.day, $0.run.startedAt, $0.run.id) < ($1.day, $1.run.startedAt, $1.run.id) }
        guard let last = all.last else { return [] }
        return all.filter { $0.power.source == last.power.source && $0.run.device == last.run.device }
    }

    private static func fit(_ asked: Double?, _ runs: [One], isTrail: Bool, _ own: OwnHeat?) -> AtHeart? {
        let all = runs.flatMap(\.power.hearts).sorted { $0.bpm < $1.bpm }, whole = all.reduce(0) { $0 + $1.seconds }
        var sum = 0.0, middle = 0.0
        for h in all where sum < whole / 2 {
            sum += h.seconds
            middle = h.bpm
        }
        let bpm = asked.map { Int($0.rounded()) } ?? Int((middle / 5).rounded()) * 5, at = Double(bpm)
        func some(_ r: One) -> [FitnessDigest.Power.Heart] { r.power.hearts.filter { abs($0.bpm - at) <= Fitness.near } }
        func total(_ h: [FitnessDigest.Power.Heart]) -> Double { h.reduce(0) { $0 + $1.seconds } }
        let kept = runs.filter { total(some($0)) >= Fitness.enough }
        guard !kept.isEmpty, whole > 0 else { return nil }

        // What a beat more and a climb do to the watts within a run, over all of them. The watch may read
        // hills high or low; found here and taken out, a hilly month and a flat one can be compared.
        // Little to go on leans on proportion, and on no difference.
        let usual = all.reduce(0) { $0 + $1.watts * $1.seconds } / whole
        var a = [[Double]](repeating: [0, 0, 0], count: 3), b = [0.0, 0, 0], climbed = 0.0
        for r in kept {
            let h = some(r), n = total(h)
            func row(_ x: FitnessDigest.Power.Heart) -> [Double] { [x.bpm - at, x.slope == 1 ? 1 : 0, x.slope >= 2 ? 1 : 0] }
            let means = (0..<3).map { i in h.reduce(0) { $0 + row($1)[i] * $1.seconds } / n }, mean = h.reduce(0) { $0 + $1.watts * $1.seconds } / n
            for x in h {
                let d = zip(row(x), means).map { $0 - $1 }
                for i in 0..<3 {
                    b[i] += x.seconds * d[i] * (x.watts - mean)
                    for j in 0..<3 { a[i][j] += x.seconds * d[i] * d[j] }
                }
                if x.slope > 0 { climbed += x.seconds }
            }
        }
        let lean = 60_000.0, perBeat = usual / at
        a[0][0] += lean
        b[0] += lean * perBeat
        for i in 1...2 { a[i][i] += 300 }
        let x = solve(a, b), slope = min(4 * perBeat, max(0, x[0]))
        // On one stretch watts go with speed, so heat takes the same share of both.
        let times = own?.times ?? HeldTrend.heat
        let points = kept.map { r -> AtHeart.Point in
            let h = some(r)
            let watts = h.reduce(0) { $0 + ($1.watts - slope * ($1.bpm - at) - ($1.slope == 1 ? x[1] : $1.slope >= 2 ? x[2] : 0)) * $1.seconds } / total(h)
            return .init(id: r.run.id, day: r.day, watts: watts * exp((r.heat ?? 0) * times), heat: r.heat)
        }
        return AtHeart(bpm: bpm, points: points, isTrail: isTrail, uphill: climbed >= 600 ? (x[1] + x[2]) / 2 : nil)
    }

    private static func solve(_ m: [[Double]], _ v: [Double]) -> [Double] {
        var a = m, b = v
        for i in 0..<3 {
            for j in (i + 1)..<3 {
                let f = a[j][i] / a[i][i]
                for k in i..<3 { a[j][k] -= f * a[i][k] }
                b[j] -= f * b[i]
            }
        }
        for i in stride(from: 2, through: 0, by: -1) {
            for k in (i + 1)..<3 { b[i] -= a[i][k] * b[k] }
            b[i] /= a[i][i]
        }
        return b
    }
}

/// What the Running page says of power.
public struct PowerTrend: Equatable, Sendable {
    /// Watts at one heart rate; nil when too few runs can say.
    public var trend: Fitness.Trend?
    /// "On an easy climb, stay under about 235 W."
    public var act: String?
    /// The best averages, each with what the last six weeks had.
    public var bests: [Fitness.Best]
    public var critical: Fact?
    /// What would make critical power surer, or give one.
    public var criticalAct: String?

    public static let choice = "Power, hills too"
    static let recent = 42

    /// `known`: every run read, also those before the range, for they say what height is usual.
    static func build(_ digests: [FitnessDigest], runs: [LongRun], known: [Fitness.Run], anchors: [RunAnchor], held: Fitness.Held?, today: String, timeZone: TimeZone) -> PowerTrend? {
        let all = RunPower.same(digests, runs, timeZone), level = RunPower.level(all, of: known), day = Dates.dayNumber(today) ?? .max
        let cp = anchors.first { $0.anchor == "critical_power" && $0.inUse }
        guard !all.isEmpty || cp != nil else { return nil }
        // The page's pace and these watts are of one heart rate, the top of zone 2 where enough runs reach it. Without a pace the watts look for it alone, for climbs count for them.
        let top = anchors.first { $0.anchor == "aet_hr" && $0.inUse }?.value.map { HeartZone.top(2, $0) }
        let alone = held == nil ? top.flatMap { RunPower.atHeart($0, level, nil) }.flatMap { $0.points.count >= Fitness.fewest ? $0 : nil } : nil
        let isTop = held?.isAtEdge == true || alone != nil
        let found = alone ?? RunPower.atHeart(held?.bpm, level, held?.heat)
        var out = PowerTrend(bests: bests(all, today), critical: RunIntensityModel.anchorFacts(anchors.filter { $0.anchor == "critical_power" }).0.first)
        if let found, found.points.count >= Fitness.fewest {
            out.trend = trend(found, isTop: isTop, Dictionary(all.map { ($0.run.id, $0) }, uniquingKeysWith: { a, _ in a }), today)
            let now = found.now(day)
            if isTop, top != nil, let now, let up = found.uphill {
                out.act = "On an easy climb, stay under about \(Int(((now + up) / 5).rounded(.down)) * 5) W, and less on a hot day. Your heart takes a minute or more to show what the watts show at once."
            } else if top == nil, now != nil {
                out.act = "The top of your zone 2 is still an estimate. Set it under Your zones, and this can say what watts to stay under on an easy climb."
            }
        }
        if !all.isEmpty, cp == nil || ["cp_floor", "cp_bests"].contains(cp?.method) {
            out.criticalAct = "\(cp == nil ? "To find your critical power" : "To make it surer"): 3 to 5 minutes as hard as you can on one day, and 10 to 12 on another, on one steady climb."
        }
        return out
    }

    private static func trend(_ f: RunPower.AtHeart, isTop: Bool, _ runs: [String: RunPower.One], _ today: String) -> Fitness.Trend {
        let dots = f.points.map { Fitness.Dot(id: $0.id, day: $0.day, value: $0.watts) }
        let usual = dots.reduce(0) { $0 + $1.value } / Double(dots.count)
        let change = MonthsChange.of(dots.map { .init(day: $0.day, value: $0.value) }, least: usual * 0.03)
        let last = f.points.last?.day ?? 0, day = Dates.dayNumber(today) ?? .max, isNow = f.now(day) != nil
        let byId = Set(dots.map(\.id)), scaled = RunPower.scaled(runs.values.filter { byId.contains($0.run.id) })
        let blind = f.points.filter { $0.heat == nil }.count
        let unsure = blind == 0 ? "" : " How warm it was is not known for \(blind) of these \(dots.count) runs, so heat may be part of it."
        let at = "At \(f.bpm) bpm" + (isTop ? ", the top of your zone 2," : "")
        let sentence: String
        if !isNow {
            // As the pace says it.
            sentence = day - last > HeldTrend.near ? "Your last run that can say was \(Dates.day(Dates.day(fromNumber: last), today: today)), so where you are now is not known."
                : "It takes \(HeldTrend.fewest) runs with a chest strap in six weeks to say where you are now."
        } else if let c = change {
            let from = Int(c.early.mean.rounded()), to = Int(c.late.mean.rounded())
            sentence = scaled.map { "\(at) \(Int(usual.rounded())) W on average. Your watch now gives about \(max(1, Int((abs($0) * 100).rounded())))% \($0 > 0 ? "more" : "less") for the same level running than at the start of this time, so the watts are not compared. A new weight in the watch or new software does that." }
                ?? (c.isClear ? "\(at) you run with about \(abs(to - from)) W \(to > from ? "more" : "less") than at the start of this time: \(from) W then, \(to) W now.\(unsure)"
                : "\(at) no clear change: \(Int(usual.rounded())) W on average, and one run differs from the next by about \(Int(c.scatter.rounded())) W.")
        } else {
            sentence = "\(at) you run with \(Int(usual.rounded())) W on average. Too few runs yet to say whether it changes."
        }
        let rows = f.points.reversed().enumerated().map { i, p in
            WeekText(monday: i, title: runs[p.id].map { Fitness.when($0.run, $0.day, today) } ?? "", text: "\(Int(p.watts.rounded())) W")
        }
        return Fitness.Trend(sentence: sentence, key: "Each dot is one \(f.isTrail ? "trail run" : "road run"): its watts at \(f.bpm) bpm, level and uphill, evened out for the heat. Higher is more for the same heart rate.",
                             dots: dots, levels: isNow && scaled == nil ? Fitness.levels(change) : [], axis: MonthAxis(dots.map(\.day)), rows: rows,
                             spoken: "Power at the same heart rate, \(TrendsText.count(dots.count, "run")). \(sentence)")
    }

    private static func bests(_ all: [RunPower.One], _ today: String) -> [Fitness.Best] {
        let since = (Dates.dayNumber(today) ?? .max) - recent + 1
        return RunPower.times.compactMap { size in
            func best(_ some: [RunPower.One]) -> (run: RunPower.One, watts: Double)? {
                some.compactMap { r in r.power.bests.first { $0.seconds == size }.map { (r, $0.watts) } }.max { $0.1 < $1.1 }
            }
            guard let b = best(all) else { return nil }
            let late = best(all.filter { $0.day >= since })
            return Fitness.Best(id: EnduranceText.minutes(Int(size)), value: "\(Int(b.watts)) W",
                                pace: b.run.day >= since ? "in the last 6 weeks" : late.map { "last 6 weeks: \(Int($0.watts)) W" } ?? "none in the last 6 weeks",
                                when: Fitness.when(b.run.run, b.run.day, today), activityId: b.run.run.id)
        }
    }

    public static let bestsNote = "The highest average inside any run, stops counted as nothing, from the watch of your newest run. Steep descents can read high."
    /// Read under "How this is worked out".
    public static let meaning = [
        "Power is your watch's own estimate, from pace, slope and the weight it was told. It is not exact, so it is only held against your own, from one watch and one source. With another watch the line starts again.",
        "A check of our own stands beside it: how much work the watch counts for the same level ground, with small slopes counted by what they cost. When that has changed over this time, the watch has changed and not you, and the watts are not compared.",
        "Power at the same heart rate is read after the first ten minutes and within the first 70, from level ground up to 12.5% uphill, on steady running. What your own runs show hills to add or take away is taken out. Downhill, walking and treadmills are left out: there the watts say little.",
        "Heat is taken off these watts by the same figure as for pace, and runs much higher or lower than you mostly run are left out too. The best averages, and the critical power made of them, are what the watch gave on the day, hot or not, so after a hot spell they are likely low.",
    ]
}
