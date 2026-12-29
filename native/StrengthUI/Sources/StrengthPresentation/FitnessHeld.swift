// "Pace at the top of your zone 2": one heart rate, the pace held at it, and
// what that was one, three, six and twelve months ago. The heart rate is the
// athlete's own zone edge where enough runs come near it. HeldTrend.swift has
// the sums; every word is here. Threshold is the same reading at another heart
// rate, and another line (power) would be one more `Held`.

import Foundation
import StrengthCore
import StrengthReads

extension Fitness {
    /// Pace at one heart rate over the months.
    public struct Held: Equatable, Sendable, Identifiable {
        public enum Kind: String, Sendable { case easy, threshold }
        /// The level on a day, seconds to a kilometre or mile, and between what it lies nine times in ten.
        public struct Level: Equatable, Sendable, Identifiable {
            public var id: Int { day }
            public var day: Int
            public var value: Double
            public var quick: Double
            public var slow: Double
        }
        public struct Line: Equatable, Sendable, Identifiable {
            public var id: Int
            public var levels: [Level]
        }
        /// "3 months ago", "6:01 /km", "9 s faster now".
        public struct Step: Equatable, Sendable, Identifiable {
            public var id: Int
            public var when: String
            public var pace: String
            public var change: String
            public var isClear: Bool
            /// Seconds from then to now; fewer is faster.
            public var by: Int
        }

        public var kind: Kind
        public var id: String { kind.rawValue }
        public var title: String
        /// Where it is now, and against when it changed.
        public var sentence: String
        /// Why the heart rate is not the zone's edge, or what a change would have to be to show.
        public var note: String?
        public var steps: [Step]
        public var dots: [Dot]
        public var lines: [Line]
        public var axis: MonthAxis
        /// Newest first, as `dots` backwards.
        public var rows: [WeekText]
        public var key: String
        public var spoken: String
        /// Whether a change is spoken of.
        public var saysChange: Bool
        /// Whether the heart rate is the zone's own edge, not the one run at most.
        public var isAtEdge: Bool
        public var bpm: Double
        public var isTrail: Bool
        /// How the athlete takes heat beside the usual runner.
        public var heat: OwnHeat
    }

    /// The pace run lately at the top of a zone: the only pace ever said of a heart-rate zone.
    public struct ZonePace: Equatable, Sendable {
        public var zone: Int
        public var bpm: Double
        /// Metres a second.
        public var speed: Double
        public var isTrail: Bool
        /// "6:01 /km", as on the Running page.
        public var pace: String { DistanceUnit.current.pace(speed) ?? "" }
    }
    /// What the runs say of the zones: a pace at each edge they come near, and the months at the top of zone 2.
    public struct InZones: Equatable, Sendable {
        public var paces: [ZonePace]
        public var held: Held?
    }

    /// The zones' own edges by heart rate.
    struct HeartEdges: Equatable, Sendable {
        var easy: Double?
        var threshold: Double?
        init(easy: Double? = nil, threshold: Double? = nil) {
            self.easy = easy
            self.threshold = threshold
        }
        init(_ zones: AthleteZones?) {
            let bands = zones?.hr.flatMap { $0.outcome == "ok" ? $0.zones : nil } ?? []
            easy = bands.first { $0.zone == 2 }?.high
            threshold = bands.first { $0.zone == 4 }?.high
        }
    }

    public static let heldTitle = "Pace at the top of your zone 2"
    static let heldTitleElse = "Pace at the same heart rate"
    static let heldTitleHard = "Pace at your threshold heart rate"
    /// Days read, whatever is shown: a year ago needs the runs of six weeks around it.
    static let heldDays = 410
    /// Six minutes near the heart rate at least.
    static let enough = 360.0
    /// A beat more is about this much more speed.
    static let beat = 0.01

    /// Each run at `bpm`, from its level running within `reach` beats of it.
    static func points(_ runs: [Run], at bpm: Double, reach: Double) -> [HeldTrend.Point] {
        runs.compactMap { r in
            let near = r.digest.level.filter { abs($0.bpm - bpm) <= reach && $0.metres > 0 && $0.seconds > 0 }, n = near.reduce(0) { $0 + $1.seconds }
            guard n >= enough else { return nil }
            func mean(_ x: (FitnessDigest.Level) -> Double) -> Double { near.reduce(0) { $0 + $1.seconds * x($1) } / n }
            let off = mean { $0.bpm } - bpm
            return .init(id: r.run.id, day: r.day, speed: near.reduce(0) { $0 + $1.metres } / n * exp(-beat * off), seconds: n, heat: RunHeat.share(r.run.heat, watch: r.digest.air), off: off, minute: mean { $0.minute ?? 30 })
        }
    }

    /// The heart rate most run at: the middle of all the level minutes, to 5 beats.
    static func usual(_ runs: [Run]) -> Double? {
        let all = runs.flatMap(\.digest.level).sorted { $0.bpm < $1.bpm }, whole = all.reduce(0) { $0 + $1.seconds }
        var sum = 0.0
        for l in all {
            sum += l.seconds
            if sum >= whole / 2 { return (l.bpm / 5).rounded() * 5 }
        }
        return nil
    }

    /// Thin air costs about 6% a kilometre up, less once one is used to it, and no run says how used: a run over 500 m
    /// above or below where this athlete mostly runs says nothing here.
    static func atUsualHeight(_ runs: [Run]) -> [Run] {
        let known = runs.compactMap(\.run.heat?.height).sorted()
        guard known.count >= fewest else { return runs }
        let usual = known[known.count / 2]
        return runs.filter { abs(($0.run.heat?.height ?? usual) - usual) <= 500 }
    }

    /// The runs by the ground they were on: road and trail are never mixed.
    struct Grounds {
        var kinds: [Bool: [Run]]
        init(_ straps: [Run]) { kinds = Dictionary(grouping: Fitness.atUsualHeight(straps.filter { !Sport.isIndoor($0.run.sport) })) { $0.run.sport == "trail_run" } }
        var all: [Run] { (kinds[false] ?? []) + (kinds[true] ?? []) }
        func at(_ bpm: Double, _ reach: Double, isTrail: Bool) -> [HeldTrend.Point] { points(kinds[isTrail] ?? [], at: bpm, reach: reach) }
        /// The kind of ground with the most to say.
        func most(at bpm: Double, _ reach: Double) -> Found {
            let two = [false, true].map { Found(bpm: bpm, reach: reach, isTrail: $0, points: at(bpm, reach, isTrail: $0)) }
            return two[1].points.count > two[0].points.count ? two[1] : two[0]
        }
        /// The top of zone 2, or the heart rate run at most where few runs come near it.
        func easy(_ edge: Double?) -> (found: Found, isAtEdge: Bool)? {
            guard let usual = usual(all) else { return nil }
            let other = most(at: usual, 12)
            guard let edge else { return (other, false) }
            let own = most(at: edge, 12)
            return own.points.count < fewest || own.points.count * 2 < other.points.count ? (other, false) : (own, true)
        }
    }
    struct Found {
        var bpm: Double
        var reach: Double
        var isTrail: Bool
        var points: [HeldTrend.Point]
    }
    /// How near a run has to come to the harder edges.
    static let near = 7.5

    /// What is said rests on the same days whatever range is shown, so one number is the same everywhere.
    private static func said(_ straps: [Run], _ today: Int) -> [Run] {
        let recent = straps.filter { $0.day >= today - heldDays }
        return recent.count >= fewest ? recent : straps
    }

    /// The pace lately at the top of each zone, where enough runs came near it in the last six weeks. All on one kind of ground.
    static func paces(_ straps: [Run], zones: AthleteZones?, today: Int) -> [ZonePace] {
        let bands = zones?.hr.flatMap { $0.outcome == "ok" ? $0.zones : nil } ?? [], ground = Grounds(said(straps, today))
        guard let edge = HeartEdges(zones).easy, let easy = ground.easy(edge) else { return [] }
        func now(_ zone: Int, _ bpm: Double, _ points: [HeldTrend.Point]) -> ZonePace? {
            HeldTrend(points, today: today)?.now.map { ZonePace(zone: zone, bpm: bpm, speed: $0.speed, isTrail: easy.found.isTrail) }
        }
        let two = easy.isAtEdge ? now(2, edge, easy.found.points) : nil
        let others = bands.compactMap { z in z.zone == 2 ? nil : z.high.flatMap { now(z.zone, $0, ground.at($0, near, isTrail: easy.found.isTrail)) } }
        // A harder zone run slower comes from too few or too odd runs, and says nothing.
        var out = two.map { [$0] } ?? []
        for p in others.sorted(by: { abs($0.zone - 2) < abs($1.zone - 2) }) where out.allSatisfy({ ($0.zone < p.zone) == ($0.speed < p.speed) }) { out.append(p) }
        return out.sorted { $0.zone < $1.zone }
    }

    /// The same for the zones page and a planned run. `since`: the first day of the picture.
    static func inZones(_ digests: [FitnessDigest], runs: [LongRun], zones: AthleteZones?, since: Int, today: String, timeZone: TimeZone) -> InZones {
        let straps = known(digests, runs, timeZone).filter(\.isStrap), day = Dates.dayNumber(today) ?? .max
        return InZones(paces: paces(straps, zones: zones, today: day),
                       held: held(straps, edges: HeartEdges(zones), since: since, today: day, today).first { $0.kind == .easy && $0.isAtEdge })
    }

    /// `since`: the first day shown. Older runs still count for what is said.
    static func held(_ straps: [Run], edges: HeartEdges, since: Int, today: Int, _ todayText: String) -> [Held] {
        let ground = Grounds(said(straps, today)), every = Grounds(straps)
        guard let easy = ground.easy(edges.easy) else { return [] }
        let title = edges.easy == nil || !easy.isAtEdge ? heldTitleElse : heldTitle
        let note = edges.easy.flatMap { easy.isAtEdge ? nil : "Few of your runs come near the top of your zone 2, \(Int($0.rounded())) bpm, so this is where you run most." }
        var out: [Held] = []
        if let h = one(.easy, title, easy.found, every, note, easy.isAtEdge, since, today, todayText) { out.append(h) }
        if let hard = edges.threshold, hard > easy.found.bpm + 5 {
            // Said only where it says something: enough runs, and one lately.
            if let h = one(.threshold, heldTitleHard, ground.most(at: hard, near), every, nil, true, since, today, todayText), !h.steps.isEmpty { out.append(h) }
        }
        return out
    }

    private static func one(_ kind: Held.Kind, _ title: String, _ found: Found, _ every: Grounds, _ note: String?, _ isAtEdge: Bool,
                            _ since: Int, _ today: Int, _ todayText: String) -> Held? {
        guard let t = HeldTrend(found.points, today: today) else { return nil }
        // More than a year is drawn from all of it.
        let all = every.at(found.bpm, found.reach, isTrail: found.isTrail), drawn = all.count > found.points.count ? HeldTrend(all, today: today) ?? t : t
        let unit = DistanceUnit.current, heart = "\(Int(found.bpm.rounded())) bpm", byId = Dictionary(every.all.map { ($0.run.id, $0) }, uniquingKeysWith: { a, _ in a })
        func pace(_ s: Double) -> String { unit.pace(s) ?? "" }
        /// As the two paces are written, so the difference is theirs. Fewer seconds is quicker.
        func gone(_ from: Double, _ to: Double) -> Int { Int(unit.seconds(to).rounded()) - Int(unit.seconds(from).rounded()) }
        func words(_ by: Int) -> String { "\(abs(by)) s \(by < 0 ? "faster" : "slower")" }

        var steps: [Held.Step] = [], clear: [(HeldTrend.Change, Int)] = [], far: HeldTrend.Change?
        for (ago, c) in zip(HeldTrend.asked, t.changes) {
            guard let now = t.now, let c else { continue }
            let by = gone(c.then.speed, now.speed), isClear = c.isClear && by != 0
            if isClear { clear.append((c, by)) }
            // Four weeks seldom show anything; an empty row there would only be noise.
            if ago == 30, !isClear { continue }
            far = c
            steps.append(.init(id: ago, when: ago == 365 ? "A year ago" : ago == 30 ? "A month ago" : "\(ago == 91 ? 3 : 6) months ago", pace: pace(c.then.speed),
                               change: isClear ? "\(words(by)) now" : "no clear change", isClear: isClear, by: by))
        }
        func when(_ c: HeldTrend.Change) -> String {
            switch c.ago {
            case 365: "a year ago"
            case 30: "a month ago"
            default: "in \(month(today - c.ago))"
            }
        }
        var more = note.map { [$0] } ?? [], sentence: String
        if let now = t.now {
            if let (c, by) = clear.last {
                sentence = "At \(heart) you now run \(pace(now.speed)), \(words(by)) than \(when(c))."
                // Up over the year and down since the summer are both true.
                if let (d, other) = clear.first(where: { ($0.1 < 0) != (by < 0) }) { sentence += " It is \(words(other)) than \(when(d))." }
            } else {
                sentence = "At \(heart) you run about \(pace(now.speed))."
                if let far {
                    let least = max(1, Int((unit.seconds(now.speed) * far.least).rounded()))
                    sentence += " No clear change since \(far.ago == 365 ? "a year ago" : month(today - far.ago))."
                    more.append("A change of less than about \(least) s would not show yet.")
                } else {
                    sentence += " It takes about three months of runs to say whether it changes."
                }
            }
        } else {
            let last = found.points.map(\.day).max() ?? today
            sentence = today - last > HeldTrend.near ? "Your last run that can say was \(Dates.day(Dates.day(fromNumber: last), today: todayText)), so where you are now is not known."
                : "It takes \(HeldTrend.fewest) runs with a chest strap in six weeks to say where you are now."
        }
        let dots = drawn.dots.filter { $0.day >= since }.map { Dot(id: $0.id, day: $0.day, value: unit.seconds($0.speed)) }
        guard !dots.isEmpty else { return nil }
        let lines = drawn.lines.enumerated().compactMap { i, line -> Held.Line? in
            let l = line.filter { $0.day >= since }.map { Held.Level(day: $0.day, value: unit.seconds($0.speed), quick: unit.seconds($0.high), slow: unit.seconds($0.low)) }
            return l.count > 1 ? Held.Line(id: i, levels: l) : nil
        }
        let rows = dots.reversed().enumerated().map { i, d in WeekText(monday: i, title: byId[d.id]?.when(todayText) ?? "", text: unit.pace(seconds: d.value)) }
        return Held(kind: kind, title: title, sentence: sentence, note: more.isEmpty ? nil : more.joined(separator: " "), steps: steps, dots: dots, lines: lines,
                    axis: MonthAxis(dots.map(\.day)), rows: rows,
                    key: "Each dot is one \(found.isTrail ? "trail run" : "road run") at \(heart), evened out for the heat. The band is where your pace most likely was. Higher is faster.",
                    spoken: "\(title), \(TrendsText.count(dots.count, "run")). \(sentence)", saysChange: !clear.isEmpty, isAtEdge: isAtEdge, bpm: found.bpm, isTrail: found.isTrail, heat: t.ownHeat)
    }

    /// "June".
    static func month(_ day: Int) -> String {
        ["January", "February", "March", "April", "May", "June", "July", "August", "September", "October", "November", "December"][Dates.civil(day).month - 1]
    }
}
