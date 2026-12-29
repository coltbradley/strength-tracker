// How steep a run was, from its own altitude and distance (ST-179): the bands
// the full map paints the route in, and the biggest climbs in words. Smoothed
// over about 100 m, so noise in the altitude does not paint stripes. Where the
// altitude or the distance is unknown there is no band, never "flat".

import Foundation
import StrengthCore
import StrengthReads

/// 5% is where a run starts to feel uphill; from about 15% most people hike up
/// and brake going down.
public enum GradeBand: String, CaseIterable, Sendable, Identifiable {
    case steepDown, down, flat, up, steepUp

    public var id: String { rawValue }

    /// `grade` is rise over distance: 0.05 is 5%.
    static func of(_ grade: Double) -> GradeBand {
        switch grade {
        case ..<(-0.15): .steepDown
        case ..<(-0.05): .down
        case ...0.05: .flat
        case ...0.15: .up
        default: .steepUp
        }
    }

    public var label: String {
        switch self {
        case .steepDown: "Steep down"
        case .down: "Down"
        case .flat: "Flat"
        case .up: "Up"
        case .steepUp: "Steep up"
        }
    }

    public var range: String {
        switch self {
        case .steepDown, .steepUp: "over 15%"
        case .down, .up: "5 to 15%"
        case .flat: "under 5%"
        }
    }

    /// The bands' own edge: a look may give the plain route one they do not show on.
    public static func edge(dark: Bool) -> String { dark ? "#0d0f0d" : "#ffffff" }

    /// The line's colour on the light or the dark map. Blue is down and warm
    /// is up, which colour-blind eyes tell apart, no two are equally light, and
    /// none is taken for a trail or a fire road under it (GradeTests).
    public func hex(dark: Bool) -> String {
        switch self {
        case .steepDown: dark ? "#e0f3fd" : "#10105a"
        case .down: dark ? "#209ae8" : "#3386de"
        case .flat: dark ? "#80808c" : "#77707b"
        case .up: dark ? "#a94b00" : "#e37023"
        case .steepUp: dark ? "#deb5d7" : "#541117"
        }
    }
}

/// A piece of the route in one band, in the order it was run.
public struct GradeLine: Equatable, Sendable {
    public var band: GradeBand
    public var line: [RouteDrawing.Point]
    /// Where on the route it is.
    var on: RouteSpan?
}

/// The route's bands and what the legend has to say about them.
public struct RouteGrades: Equatable, Sendable {
    public var lines: [GradeLine]
    public var notes: [String]

    static var smoothed: String { "Smoothed over about \(DistanceUnit.current.about(100))." }
    static let partly = "The rest is drawn plain: how steep it was is not known."
    static let twice = "Where you ran the same ground more than once, the last time shows."
}

// MARK: Distance

/// Metres run at each sample, lined up with the `time` channel; nil where it is
/// not known. The recorded distance when there is one, else speed times time,
/// and either way scaled to the activity's own distance.
struct RunDistance {
    var time: [Double?]
    var metres: [Double?]
    /// Recorded, not added up from speed.
    var recorded: Bool
    /// What the samples' own distance was multiplied by.
    var scale: Double

    init?(_ streams: [ActivityStream], distanceM: Double?) {
        guard let time = streams.first(where: { $0.channel == "time" })?.samples, let distanceM, distanceM > 0 else { return nil }
        self.time = time
        let steps = Self.recorded(streams, time)
        // One that does not add up to the distance cannot place anyone on it.
        if let steps, let end = steps.compactMap({ $0 }).last, end > 0, (0.8...1.25).contains(distanceM / end) {
            metres = steps.map { $0.map { $0 * distanceM / end } }
            recorded = true
            scale = distanceM / end
            return
        }
        let added = Self.fromSpeed(streams, time)
        guard let added, let end = added.compactMap({ $0 }).last, end > 0, (0.8...1.25).contains(distanceM / end) else { return nil }
        metres = added.map { $0.map { $0 * distanceM / end } }
        recorded = false
        scale = distanceM / end
    }

    private static func recorded(_ streams: [ActivityStream], _ time: [Double?]) -> [Double?]? {
        guard let samples = streams.first(where: { $0.channel == "distance" })?.samples, samples.count == time.count else { return nil }
        var last = 0.0
        return zip(time, samples).map { t, v -> Double? in
            // Distance never goes back; a sample that does is not believed.
            guard t != nil, let v, v.isFinite, v >= last else { return nil }
            last = v
            return v
        }
    }

    private static func fromSpeed(_ streams: [ActivityStream], _ time: [Double?]) -> [Double?]? {
        guard let speed = streams.first(where: { $0.channel == "speed" })?.samples else { return nil }
        var last: Double?, m = 0.0
        return zip(time, speed).map { t, v -> Double? in
            guard let t else { return nil }
            defer { last = t }
            guard let v, v.isFinite, v >= 0 else { return nil }
            if let last, t > last { m += v * (t - last) }
            return m
        }
    }
}

// MARK: Profile

/// Altitude against distance in steps of about 10 m, broken where either is
/// missing.
struct GradeProfile: Equatable {
    struct Step: Equatable {
        var metres: Double
        var altitude: Double
        /// Steps either side of a break have different parts.
        var part: Int
    }

    /// A stretch of the run in one band; nil where it is not known.
    struct Stretch: Equatable {
        var from: Double
        var to: Double
        var band: GradeBand?
        var part: Int
        var length: Double { to - from }
    }

    var steps: [Step]

    /// Half of the 100 m.
    static let reach = 50.0
    /// Steeper than this over 100 m is a fault in the altitude, not a hill.
    static let steepest = 0.8

    init(_ streams: [ActivityStream], distanceM: Double?) {
        steps = []
        guard let run = RunDistance(streams, distanceM: distanceM),
              let altitude = streams.first(where: { $0.channel == "altitude" })?.samples, altitude.count == run.time.count else { return }
        var part = 0, cell = -1, sumM = 0.0, sumA = 0.0, n = 0.0
        var last: (t: Double, m: Double)?
        func close() {
            if n > 0 { steps.append(Step(metres: sumM / n, altitude: sumA / n, part: part)) }
            (sumM, sumA, n) = (0, 0, 0)
        }
        for i in altitude.indices {
            guard let t = run.time[i], let m = run.metres[i], let a = altitude[i], a.isFinite else { continue }
            // Added up from speed, a pause has no distance that can be trusted.
            if let last, m - last.m > Self.reach || (!run.recorded && t - last.t > 30) {
                close()
                part += 1
                cell = -1
            }
            last = (t, m)
            let here = Int(m / 10)
            if here != cell { close() }
            cell = here
            sumM += m
            sumA += a
            n += 1
        }
        close()
    }

    /// The steps within `reach` of step `i`, in the same part.
    private func near(_ i: Int, _ reach: Double) -> ClosedRange<Int> {
        var a = i, b = i
        while a > 0, steps[a - 1].part == steps[i].part, steps[i].metres - steps[a - 1].metres <= reach { a -= 1 }
        while b + 1 < steps.count, steps[b + 1].part == steps[i].part, steps[b + 1].metres - steps[i].metres <= reach { b += 1 }
        return a...b
    }

    /// The slope of the straight line that fits the 100 m around step `i` best,
    /// or nil when too little of it is known.
    func grade(_ i: Int) -> Double? {
        let around = steps[near(i, Self.reach)]
        guard let first = around.first, let last = around.last, last.metres - first.metres >= Self.reach * 0.8 else { return nil }
        let n = Double(around.count)
        let mid = around.reduce(0) { $0 + $1.metres } / n, level = around.reduce(0) { $0 + $1.altitude } / n
        let across = around.reduce(0) { $0 + ($1.metres - mid) * ($1.metres - mid) }
        let up = around.reduce(0) { $0 + ($1.metres - mid) * ($1.altitude - level) }
        guard across > 0, abs(up / across) <= Self.steepest else { return nil }
        return up / across
    }

    /// The run in bands. A stretch shorter than `reach` takes the band of the
    /// longer one beside it.
    func stretches() -> [Stretch] {
        var out: [Stretch] = []
        for i in steps.indices {
            let s = steps[i], band = grade(i).map(GradeBand.of)
            let before = i > 0 && steps[i - 1].part == s.part ? (steps[i - 1].metres + s.metres) / 2 : s.metres
            let after = i + 1 < steps.count && steps[i + 1].part == s.part ? (s.metres + steps[i + 1].metres) / 2 : s.metres
            if let last = out.last, last.part == s.part, last.band == band {
                out[out.count - 1].to = after
            } else {
                out.append(Stretch(from: before, to: after, band: band, part: s.part))
            }
        }
        func joins(_ i: Int, _ j: Int) -> Bool {
            out.indices.contains(j) && out[j].part == out[i].part && out[j].band != nil
        }
        while let i = out.indices.filter({ out[$0].band != nil && out[$0].length < Self.reach && (joins($0, $0 - 1) || joins($0, $0 + 1)) })
            .min(by: { out[$0].length < out[$1].length }) {
            let before = joins(i, i - 1) ? out[i - 1].length : -1, after = joins(i, i + 1) ? out[i + 1].length : -1
            out[i].band = before >= after ? out[i - 1].band : out[i + 1].band
            // Now of one band with a neighbour, or with both.
            if joins(i, i + 1), out[i + 1].band == out[i].band {
                out[i].to = out[i + 1].to
                out.remove(at: i + 1)
            }
            if joins(i, i - 1), out[i - 1].band == out[i].band {
                out[i - 1].to = out[i].to
                out.remove(at: i)
            }
        }
        return out
    }

    // MARK: Climbs

    struct Rise: Equatable {
        var from: Double
        var to: Double
        var gain: Double
    }

    /// At least this much up, and this steep on average, to be named.
    static let climbGain = 30.0, climbGrade = 0.03

    /// The climbs, in the order they were run. One goes on over a dip of up to
    /// 15 m, or a tenth of what was climbed.
    func climbs() -> [Rise] {
        let level = steps.indices.map { i -> Double in
            // Even on both sides, so the ends are not tilted.
            let s = steps[i]
            let wide = near(i, Self.reach)
            let reach = min(s.metres - steps[wide.lowerBound].metres, steps[wide.upperBound].metres - s.metres)
            let around = steps[near(i, reach)]
            return around.reduce(0) { $0 + $1.altitude } / Double(around.count)
        }
        var out: [Rise] = [], low = 0, high = 0
        func close() {
            if let rise = steepest(level, low, high) { out.append(rise) }
        }
        for i in steps.indices.dropFirst() {
            if steps[i].part != steps[i - 1].part {
                close()
                (low, high) = (i, i)
                continue
            }
            if level[i] > level[high] { high = i }
            if level[high] - level[i] > max(15, (level[high] - level[low]) / 10) {
                close()
                (low, high) = (i, i)
            } else if level[i] < level[low] {
                (low, high) = (i, i)
            }
        }
        if !steps.isEmpty { close() }
        return out
    }

    /// The climb inside `low...high` without the nearly flat ground before and after it.
    private func steepest(_ level: [Double], _ low: Int, _ high: Int) -> Rise? {
        guard high > low else { return nil }
        func height(_ i: Int) -> Double { level[i] - Self.climbGrade * steps[i].metres }
        var start = low, best: (a: Int, b: Int, score: Double)?
        for i in low...high {
            if height(i) < height(start) { start = i }
            let score = height(i) - height(start)
            if score > best?.score ?? 0 { best = (start, i, score) }
        }
        guard let best, level[best.b] - level[best.a] >= Self.climbGain else { return nil }
        return Rise(from: steps[best.a].metres, to: steps[best.b].metres, gain: level[best.b] - level[best.a])
    }

    /// The three with the most climbing, in the order they were run: "From km
    /// 4.2", "240 m up in 3.1 km", "8% on average".
    func biggestClimbs() -> [Fact] {
        climbs().sorted { $0.gain > $1.gain }.prefix(3).sorted { $0.from < $1.from }.map { r in
            Fact(label: "From \(DistanceUnit.current.placeWord) \(DistanceUnit.current.distanceNumber(r.from))",
                 value: "\(EnduranceText.height(r.gain)) up in \(EnduranceText.distance(r.to - r.from))",
                 detail: "\(EnduranceText.whole(r.gain / (r.to - r.from) * 100))% on average")
        }
    }
}

// MARK: On the route

extension RouteGrades {
    /// nil when no part of the route has a known grade.
    static func build(_ route: RouteDrawing, _ profile: GradeProfile) -> RouteGrades? {
        let lengths = route.lengths.map { $0.last ?? 0 }
        var lines: [GradeLine] = [], drawn = 0.0
        // Squares of 25 m and when each was last passed, to notice ground run twice.
        var seen: [[Int]: Double] = [:], again = 0
        for s in profile.stretches() {
            guard let band = s.band, s.length > 0 else { continue }
            var open: (line: Int, from: Double, to: Double)?
            func close() {
                if let o = open, o.to > o.from {
                    lines.append(GradeLine(band: band, line: route.piece(o.line, o.from, o.to), on: RouteSpan(line: o.line, from: o.from, to: o.to)))
                    drawn += o.to - o.from
                }
                open = nil
            }
            for m in Array(stride(from: s.from, to: s.to, by: 10)) + [s.to] {
                guard let at = route.position(atMetres: m), at.along <= lengths[at.line] else { close(); continue }
                if let o = open, o.line == at.line, at.along >= o.to {
                    open?.to = at.along
                } else {
                    close()
                    open = (at.line, at.along, at.along)
                }
                if let p = route.point(atMetres: m) {
                    let square = [Int(p.x * route.metresPerUnit / 25), Int(p.y * route.metresPerUnit / 25)]
                    if let before = seen[square], m - before > 300 { again += 1 }
                    seen[square] = m
                }
            }
            close()
        }
        guard !lines.isEmpty else { return nil }
        var notes = [smoothed]
        if drawn < lengths.reduce(0, +) * 0.97 { notes.append(partly) }
        // 200 m of it: crossing the way out is not running it twice.
        if again >= 20 { notes.append(twice) }
        return RouteGrades(lines: lines, notes: notes)
    }
}
