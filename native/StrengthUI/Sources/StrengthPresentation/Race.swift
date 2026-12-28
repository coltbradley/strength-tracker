// The same ground, run before: which older runs went the same way as this one,
// how long each took over the stretch they all share, and where an older run
// would be beside this one. Found from the lines alone; nobody marks a course.
//
// All of it is worked out on this device from the account's own routes (ST-177).
// Times are the watch's, stops included, and a difference is only ever between
// two of them. It is no score.

import Foundation
import StrengthReads

/// A run as the ground passes under it: a step every 20 m, with the time where it is known.
struct GroundTrack: Sendable {
    static let step = 20.0

    struct Step: Sendable {
        var lat, lon: Double
        /// Metres along this track, gaps left out.
        var metres: Double
        /// Seconds since the start; 0 where only the line is known.
        var t: Double
    }

    var steps: [Step] = []

    static func metres(_ a: (lat: Double, lon: Double), _ b: (lat: Double, lon: Double)) -> Double {
        let k = 6_371_008.8 * Double.pi / 180
        return hypot((b.lat - a.lat) * k, (b.lon - a.lon) * k * cos(a.lat * .pi / 180))
    }

    /// From a stored line, without times.
    init(segments: [String]) {
        for segment in segments {
            var last: (lat: Double, lon: Double)?
            for p in RouteDrawing.decode(segment) {
                if let from = last {
                    let length = Self.metres(from, p), n = Int((length / Self.step).rounded(.up))
                    for i in 1...max(1, n) {
                        let f = Double(i) / Double(max(1, n))
                        add((from.lat + (p.lat - from.lat) * f, from.lon + (p.lon - from.lon) * f), length / Double(max(1, n)), 0)
                    }
                } else {
                    add(p, 0, 0)
                }
                last = p
            }
        }
    }

    init(_ timeline: RouteTimeline) {
        var last: (lat: Double, lon: Double)?, since = 0.0
        for (t, point) in timeline.places() {
            guard let point else { last = nil; continue }
            let place = timeline.route.place(point), here = (lat: place.lat, lon: place.lon)
            guard let from = last else {
                add(here, 0, t)
                (last, since) = (here, t)
                continue
            }
            let gone = Self.metres(from, here)
            guard gone >= Self.step else { continue }
            let n = Int((gone / Self.step).rounded(.up))
            for i in 1...n {
                let f = Double(i) / Double(n)
                add((from.lat + (here.lat - from.lat) * f, from.lon + (here.lon - from.lon) * f), gone / Double(n), since + (t - since) * f)
            }
            (last, since) = (here, t)
        }
    }

    private mutating func add(_ p: (lat: Double, lon: Double), _ gone: Double, _ t: Double) {
        steps.append(Step(lat: p.lat, lon: p.lon, metres: (steps.last?.metres ?? 0) + gone, t: t))
    }

    /// When this one was level with a place, near its step `j`.
    func time(at p: Step, near j: Int) -> Double {
        let k = cos(p.lat * .pi / 180)
        var best = (away: Double.infinity, t: steps[j].t)
        for i in [j - 1, j] where i >= 0 && i + 1 < steps.count {
            let a = steps[i], b = steps[i + 1], dx = (b.lon - a.lon) * k, dy = b.lat - a.lat, square = dx * dx + dy * dy
            let f = square > 0 ? min(1, max(0, ((p.lon - a.lon) * k * dx + (p.lat - a.lat) * dy) / square)) : 0
            let away = hypot((p.lon - a.lon) * k - dx * f, p.lat - a.lat - dy * f)
            if away < best.away { best = (away, a.t + (b.t - a.t) * f) }
        }
        return best.t
    }

    /// The longest stretch both went over the same way round, as pairs of steps.
    func shared(with other: GroundTrack) -> [(mine: Int, theirs: Int)] {
        guard steps.count > 1, other.steps.count > 1 else { return [] }
        // Two recordings of one trail lie a few metres apart; under trees, more.
        let near = 35.0, lost = 200.0
        let perLat = 6_371_008.8 * Double.pi / 180, perLon = perLat * cos(steps[0].lat * .pi / 180)
        struct Cell: Hashable { var x, y: Int }
        func cell(_ s: Step) -> Cell { Cell(x: Int((s.lon * perLon / near).rounded(.down)), y: Int((s.lat * perLat / near).rounded(.down))) }
        var grid: [Cell: [Int]] = [:]
        for (j, s) in other.steps.enumerated() { grid[cell(s), default: []].append(j) }

        func way(_ all: [Step], _ i: Int) -> (x: Double, y: Double) {
            let a = all[max(0, i - 1)], b = all[min(all.count - 1, i + 1)]
            let x = (b.lon - a.lon) * perLon, y = (b.lat - a.lat) * perLat, d = hypot(x, y)
            return d > 0 ? (x / d, y / d) : (0, 0)
        }

        var open: [[(mine: Int, theirs: Int)]] = [], best: [(mine: Int, theirs: Int)] = []
        func length(_ track: [(mine: Int, theirs: Int)]) -> Double { track.isEmpty ? 0 : steps[track.last!.mine].metres - steps[track[0].mine].metres }
        func close(_ track: [(mine: Int, theirs: Int)]) { if length(track) > length(best) { best = track } }
        for i in steps.indices {
            let s = steps[i], c = cell(s), mine = way(steps, i)
            var candidates: [(j: Int, away: Double)] = []
            for x in (c.x - 1)...(c.x + 1) {
                for y in (c.y - 1)...(c.y + 1) {
                    for j in grid[Cell(x: x, y: y)] ?? [] {
                        let o = other.steps[j], away = hypot((o.lon - s.lon) * perLon, (o.lat - s.lat) * perLat), theirs = way(other.steps, j)
                        if away <= near, mine.x * theirs.x + mine.y * theirs.y > 0.4 { candidates.append((j, away)) }
                    }
                }
            }
            var taken = Set<Int>(), still: [[(mine: Int, theirs: Int)]] = []
            for var track in open {
                let last = track.last!, from = other.steps[last.theirs].metres
                // Onwards on the other one too, about as far as on this one.
                let gone = s.metres - steps[last.mine].metres
                let next = candidates.filter { $0.j >= last.theirs && abs(other.steps[$0.j].metres - from - gone) < 60 + gone }.min { $0.away < $1.away }
                if let next, !taken.contains(next.j) {
                    // Each step of the other one once: standing still on it says nothing.
                    if next.j > last.theirs { track.append((i, next.j)) }
                    taken.insert(next.j)
                    still.append(track)
                } else if gone <= lost, next == nil {
                    still.append(track)
                } else {
                    close(track)
                }
            }
            for c in candidates where !taken.contains(where: { abs($0 - c.j) <= 5 }) {
                still.append([(i, c.j)])
                taken.insert(c.j)
            }
            open = still
        }
        open.forEach(close)
        return best
    }
}

/// An older run over the same ground.
public struct Rival: Equatable, Sendable, Identifiable {
    /// The activity.
    public var id: String
    /// "Sat 12 Nov".
    public var day: String
    /// Seconds from the start of this run at which it reached the shared stretch and left it.
    var mine: ClosedRange<Double>
    /// The same moments of the older one.
    var theirs: ClosedRange<Double>
    /// Pairs of moments at the same place, in order.
    var pairs: [Pair]
    /// Where the older one was, by its own clock.
    var course: [Step]

    struct Pair: Equatable, Sendable { var mine, theirs: Double }
    struct Step: Equatable, Sendable { var t, lat, lon: Double }

    /// How much longer it took over the same ground: negative is faster.
    var later: Double { (theirs.upperBound - theirs.lowerBound) - (mine.upperBound - mine.lowerBound) }

    /// How far ahead of it this run was at a moment, in seconds: negative is behind. nil off the stretch.
    public func ahead(at t: Double) -> Double? {
        guard mine.contains(t), let i = pairs.lastIndex(where: { $0.mine <= t }) else { return nil }
        let a = pairs[i], b = pairs[min(i + 1, pairs.count - 1)]
        let there = b.mine > a.mine ? a.theirs + (b.theirs - a.theirs) * (t - a.mine) / (b.mine - a.mine) : a.theirs
        return (there - theirs.lowerBound) - (t - mine.lowerBound)
    }

    /// Where it was when both had been as long on the stretch.
    public func place(at t: Double) -> RouteDrawing.Place? {
        guard mine.contains(t) else { return nil }
        let then = min(theirs.upperBound, theirs.lowerBound + t - mine.lowerBound)
        guard let i = course.lastIndex(where: { $0.t <= then }) else { return nil }
        let a = course[i], b = course[min(i + 1, course.count - 1)], f = b.t > a.t ? min(1, (then - a.t) / (b.t - a.t)) : 0
        return RouteDrawing.Place(lat: a.lat + (b.lat - a.lat) * f, lon: a.lon + (b.lon - a.lon) * f)
    }
}

public struct SameGround: Equatable, Sendable {
    public struct Row: Equatable, Sendable, Identifiable {
        public var id: String
        /// "This run" or "Sat 12 Nov".
        public var title: String
        /// "42:10".
        public var time: String
        /// "1:05 slower than this"; nil for this run.
        public var against: String?
        public var isThis: Bool
        public var isFastest: Bool
        /// Of the slowest, for a bar.
        public var fill: Double
    }

    /// "8.2 km of this, run 4 times".
    public var title: String
    /// Newest first, this run on top.
    public var rows: [Row]
    public var rivals: [Rival]

    // MARK: finding them

    /// Shorter than this a shared stretch is a coincidence, or the way out of the door.
    static let least = 1_000.0
    /// This much is worth timing on a run of any length; of a shorter one, half of it.
    static let plenty = 5_000.0
    /// Older ones read in full: each is a whole recording.
    public static let most = 5

    /// The older runs that went over a good part of this one the same way, newest first. From the lines alone.
    public static func candidates(for id: String, among routes: [RecordedRoute]) -> [RecordedRoute] {
        guard let this = routes.first(where: { $0.id == id }), Sport.isRun(this.sport), !Sport.isIndoor(this.sport) else { return [] }
        let mine = GroundTrack(segments: this.segments), whole = mine.steps.last?.metres ?? 0
        guard whole >= least else { return [] }
        let box = Box(mine)
        return routes.filter { $0.id != id && Sport.isRun($0.sport) && $0.startedAt < this.startedAt }
            .sorted { $0.startedAt > $1.startedAt }
            .lazy.filter { r in
                let theirs = GroundTrack(segments: r.segments)
                guard box.touches(Box(theirs)) else { return false }
                let both = mine.shared(with: theirs)
                guard let a = both.first, let b = both.last else { return false }
                let far = mine.steps[b.mine].metres - mine.steps[a.mine].metres
                return far >= min(plenty, max(least, whole * 0.5))
            }
            .prefix(most).map { $0 }
    }

    private struct Box {
        var south = 90.0, north = -90.0, west = 180.0, east = -180.0
        init(_ t: GroundTrack) {
            for s in t.steps {
                south = min(south, s.lat); north = max(north, s.lat)
                west = min(west, s.lon); east = max(east, s.lon)
            }
        }
        func touches(_ b: Box) -> Bool { south <= b.north && b.south <= north && west <= b.east && b.west <= east }
    }

    // MARK: comparing them

    /// `others`: an older run and its recording. nil when none shares a stretch worth timing.
    public static func build(_ timeline: RouteTimeline, others: [(id: String, startedAt: String, timeline: RouteTimeline)], today: String, timeZone: TimeZone) -> SameGround? {
        let mine = GroundTrack(timeline)
        var found: [(id: String, day: String, track: GroundTrack, both: [(mine: Int, theirs: Int)])] = []
        for o in others {
            guard let started = Dates.instant(o.startedAt) else { continue }
            let track = GroundTrack(o.timeline), both = mine.shared(with: track)
            guard let a = both.first, let b = both.last, mine.steps[b.mine].metres - mine.steps[a.mine].metres >= least else { continue }
            found.append((o.id, Dates.day(Dates.localDate(started, timeZone), today: today), track, both))
        }
        // One stretch for all of them, or the times would not be of the same thing.
        func span(_ b: [(mine: Int, theirs: Int)]) -> Double { mine.steps[b.last!.mine].metres - mine.steps[b[0].mine].metres }
        guard let longest = found.map({ span($0.both) }).max() else { return nil }
        found.removeAll { span($0.both) < longest * 0.8 }
        let from = found.map { $0.both[0].mine }.max()!, to = found.map { $0.both.last!.mine }.min()!
        guard to > from, mine.steps[to].metres - mine.steps[from].metres >= least else { return nil }

        let rivals = found.compactMap { f -> Rival? in
            let inside = f.both.filter { $0.mine >= from && $0.mine <= to }
            // Both ends must be close to the stretch's own, so every time is of the same length.
            guard let first = inside.first, let last = inside.last, mine.steps[first.mine].metres - mine.steps[from].metres < 60,
                  mine.steps[to].metres - mine.steps[last.mine].metres < 60 else { return nil }
            var pairs: [Rival.Pair] = []
            for p in inside {
                let here = mine.steps[p.mine], there = f.track.time(at: here, near: p.theirs)
                if there >= pairs.last?.theirs ?? 0 { pairs.append(Rival.Pair(mine: here.t, theirs: there)) }
            }
            guard let a = pairs.first, let b = pairs.last, b.mine > a.mine, b.theirs > a.theirs else { return nil }
            return Rival(id: f.id, day: f.day, mine: a.mine...b.mine, theirs: a.theirs...b.theirs, pairs: pairs,
                         course: f.track.steps.map { Rival.Step(t: $0.t, lat: $0.lat, lon: $0.lon) })
        }
        guard !rivals.isEmpty else { return nil }
        let own = mine.steps[to].t - mine.steps[from].t
        // A recording may miss a few metres of an end: the difference is of what both have.
        let times = [own] + rivals.map { own + $0.later }, slowest = times.max()!, fastest = times.min()!
        var rows = [Row(id: "this", title: "This run", time: EnduranceText.duration(own), against: nil, isThis: true, isFastest: own <= fastest, fill: own / slowest)]
        for (r, time) in zip(rivals, times.dropFirst()) {
            rows.append(Row(id: r.id, title: r.day, time: EnduranceText.duration(time), against: against(r.later), isThis: false,
                            isFastest: own > fastest && time <= fastest, fill: time / slowest))
        }
        let km = EnduranceText.distance(mine.steps[to].metres - mine.steps[from].metres)
        return SameGround(title: "The same \(km), \(rows.count) times", rows: rows, rivals: rivals)
    }

    static func against(_ later: Double) -> String {
        let s = Int(later.rounded())
        return s == 0 ? "The same time" : "\(EnduranceText.duration(Double(abs(s)))) \(s > 0 ? "slower" : "faster")"
    }
}

extension RouteTimeline {
    /// With an older run beside this one: its place, and how far ahead or behind.
    public func racing(_ rival: Rival?) -> RouteTimeline {
        var out = self
        out.rival = rival
        return out
    }

    public func rivalPlace(at t: Double) -> RouteDrawing.Place? { rival?.place(at: t) }

    /// "12 s ahead": this run, of the older one.
    var rivalFact: ((Double) -> Fact)? {
        guard let rival else { return nil }
        return { t in
            let gap = rival.ahead(at: t).map { Int($0.rounded()) }
            let value = gap.map { $0 == 0 ? "Level" : "\(EnduranceText.duration(Double(abs($0)))) \($0 > 0 ? "ahead" : "behind")" }
            return Fact(label: "Of \(rival.day)", value: value ?? Self.unknown, detail: nil)
        }
    }
}
