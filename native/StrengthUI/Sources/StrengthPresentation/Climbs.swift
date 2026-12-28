// "Your climbs": the climbs the athlete went up more than once, found from
// their own runs (docs/decisions.md, 2026-12-28, "Fitness"). A climb is
// RunGrade.swift's. The first and largest of those on one piece of ground
// stands for it, and every run that went the same way from its foot to its top
// is timed over exactly that piece.
//
// All of it is worked out on this device from the account's own routes, which
// go nowhere (ST-177), and what is found holds no place.

import Foundation
import StrengthCore
import StrengthReads

public struct Climbs: Equatable, Sendable {
    /// Once up it.
    public struct Pass: Equatable, Sendable, Identifiable {
        public var id: String
        public var activityId: String
        public var day: Int
        /// Stops included.
        public var seconds: Double
        /// "Sat 5 Dec · Ridge loop".
        public var when: String
        /// "18:40".
        public var time: String
        /// "770 m/h".
        public var rate: String
        /// "1:15 slower than your best"; nil for the best.
        public var against: String?
        public var isBest: Bool { against == nil }
    }

    public struct Climb: Equatable, Sendable, Identifiable {
        public var id: String
        /// "240 m up in 2.1 km".
        public var title: String
        /// "11% on average · on Ridge loop".
        public var about: String
        /// "6 times on 5 days".
        public var count: String
        /// Newest first.
        public var passes: [Pass]
        public var best: Pass
        public var latest: Pass
        public var spoken: String
        public var axis: MonthAxis
    }

    /// Most often first.
    public var climbs: [Climb]
    /// What was looked through, in a sentence.
    public var note: String

    public static let title = "Your climbs"
    public static var empty: String { "No climb gone up more than once in this time. A climb is at least \(DistanceUnit.current.about(RunFitness.climbGain)) up, on a run with a recorded route." }
    public static var meaning: [String] { [
        "A climb is at least \(DistanceUnit.current.about(RunFitness.climbGain)) up and 3% steep on average, and may dip a little on the way. You went up it again when a later run followed the same ground from its foot to its top.",
        "Times are the watch's, stops included. Vertical speed is the climb's height over that time.",
        "Height is measured once for each climb, so times on it can be compared. Between climbs, steeper ones usually give a higher vertical speed.",
        "Worked out on this device from your own routes. The parts near where a run starts and ends are cut off, so a climb there may be missing.",
    ] }

    /// Metres off the first one's line that still are the same path (`GroundTrack.shared`), and how far apart it is looked for.
    static let near = 35.0, gate = 100.0

    /// Off the main thread: it goes over every line there is.
    public static func build(_ digests: [FitnessDigest], runs: [LongRun], routes: [RecordedRoute], range: FitnessRange, today: String, timeZone: TimeZone) -> Climbs {
        let made = Dictionary(digests.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }), lines = Dictionary(routes.map { ($0.id, $0.segments) }, uniquingKeysWith: { a, _ in a })
        let since = range.since(today).flatMap(Dates.dayNumber) ?? .min
        let grounds = runs.compactMap { r -> Ground? in
            guard let d = made[r.id], let line = d.line, !d.clock.isEmpty, let segments = lines[r.id], let at = Dates.instant(r.startedAt) else { return nil }
            let day = Dates.localDay(at, timeZone)
            return day >= since ? Ground(run: r, day: day, digest: d, line: line, steps: GroundTrack(segments: segments).steps) : nil
        }.sorted { ($0.day, $0.run.startedAt, $0.run.id) < ($1.day, $1.run.startedAt, $1.run.id) }

        let map = Map(grounds)
        // The largest first: a smaller one inside it is only another when others turned back on it.
        var all: [(run: Int, climb: FitnessDigest.Climb)] = []
        for (i, g) in grounds.enumerated() { all += g.digest.climbs.map { (i, $0) } }
        all.sort { ($0.climb.gain, grounds[$0.run].run.startedAt) > ($1.climb.gain, grounds[$1.run].run.startedAt) }
        var taken: [Int: [ClosedRange<Double>]] = [:], out: [Climb] = []
        for (i, c) in all {
            let span = c.from...max(c.to, c.from)
            guard !(taken[i] ?? []).contains(where: { alike($0, span) }) else { continue }
            let found = map.passes(of: c, in: i)
            for f in found { taken[f.run, default: []].append(f.span) }
            guard found.count > 1 else { continue }
            out.append(climb(c, grounds[i], found.map { (grounds[$0.run], $0.span, $0.seconds) }, today))
        }
        out.sort { ($0.passes.count, $0.latest.day, $1.id) > ($1.passes.count, $1.latest.day, $0.id) }
        return Climbs(climbs: out, note: "Looked through \(TrendsText.count(grounds.count, "run")) with a route.")
    }

    /// Mostly one piece of ground: what both cover is 60% of what either does.
    private static func alike(_ a: ClosedRange<Double>, _ b: ClosedRange<Double>) -> Bool {
        let both = min(a.upperBound, b.upperBound) - max(a.lowerBound, b.lowerBound)
        return both >= 0.6 * (max(a.upperBound, b.upperBound) - min(a.lowerBound, b.lowerBound))
    }

    private static func climb(_ c: FitnessDigest.Climb, _ first: Ground, _ found: [(ground: Ground, span: ClosedRange<Double>, seconds: Double)], _ today: String) -> Climb {
        let quickest = found.map(\.seconds).min()!, length = c.to - c.from
        let best = found.lastIndex { $0.seconds == quickest }!
        let passes = found.enumerated().map { i, f -> Pass in
            let title = f.ground.run.name?.trimmingCharacters(in: .whitespaces) ?? "", more = Int(f.seconds.rounded()) - Int(quickest.rounded())
            return Pass(id: "\(f.ground.run.id)-\(Int(f.span.lowerBound))", activityId: f.ground.run.id, day: f.ground.day, seconds: f.seconds,
                        when: "\(Dates.day(Dates.day(fromNumber: f.ground.day), today: today)) · \(title.isEmpty ? Sport.label(f.ground.run.sport) : title)",
                        time: EnduranceText.duration(f.seconds), rate: rate(c.gain, f.seconds),
                        against: i == best ? nil : more == 0 ? "the same time as your best" : "\(EnduranceText.duration(Double(more))) slower than your best")
        }
        let latest = passes[passes.count - 1], days = Set(passes.map(\.day)).count
        // The name most of those runs had, for that is what it is known by.
        let names = Dictionary(grouping: found.compactMap { $0.ground.run.name?.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }, by: { $0 })
        let name = names.max { ($0.value.count, $1.key) < ($1.value.count, $0.key) }?.key
        let title = "\(EnduranceText.height(c.gain)) up in \(EnduranceText.distance(length))"
        let count = "\(passes.count) times" + (days == passes.count ? "" : days == 1 ? " on one day" : " on \(days) days")
        return Climb(id: "\(first.run.id)-\(Int(c.from))", title: title,
                     about: ["\(EnduranceText.whole(c.gain / max(1, length) * 100))% on average", name.map { "on \($0)" }].compactMap { $0 }.joined(separator: " · "),
                     count: count, passes: passes.reversed(), best: passes[best], latest: latest,
                     spoken: "\(title)\(name.map { ", on \($0)" } ?? ""), \(count). Best \(passes[best].time), \(passes[best].when). Latest \(latest.time), \(latest.when).",
                     axis: MonthAxis(passes.map(\.day)))
    }

    /// "770 m/h", "2,530 ft/h": height gained in an hour at that rate, to the nearest ten.
    static func rate(_ gain: Double, _ seconds: Double) -> String {
        let unit = DistanceUnit.current
        return "\(EnduranceText.whole((unit.high(gain) / max(1, seconds) * 360).rounded() * 10)) \(unit.heightSymbol)/h"
    }

    // MARK: the same ground

    struct Ground: Sendable {
        var run: LongRun
        var day: Int
        var digest: FitnessDigest
        var line: FitnessDigest.Line
        /// Every 20 m of the stored line.
        var steps: [GroundTrack.Step]
    }

    /// Every step of every line, by where it is.
    struct Map {
        struct Cell: Hashable { var x, y: Int }
        let grounds: [Ground]
        private var cells: [Cell: [(run: Int, step: Int)]] = [:]
        /// Metres to a degree: of latitude everywhere, of longitude at each line's own place.
        static let degree = 6_371_008.8 * Double.pi / 180

        /// Cells of about `near`, in degrees; those of longitude are as wide as the row's latitude asks.
        private static func cell(_ lat: Double, _ lon: Double) -> Cell {
            let y = Int((lat * degree / near).rounded(.down))
            return Cell(x: Int((lon * wide(y) / near).rounded(.down)), y: y)
        }
        /// Metres to a degree of longitude in a row of cells.
        private static func wide(_ y: Int) -> Double { degree * max(0.05, cos(Double(y) * near / degree * .pi / 180)) }

        init(_ grounds: [Ground]) {
            self.grounds = grounds
            for (r, g) in grounds.enumerated() {
                for (i, s) in g.steps.enumerated() { cells[Self.cell(s.lat, s.lon), default: []].append((r, i)) }
            }
        }

        /// The steps within `near` of a place, with how far off each is.
        private func around(_ s: GroundTrack.Step) -> [(run: Int, step: Int, off: Double)] {
            var out: [(Int, Int, Double)] = []
            let y = Int((s.lat * Self.degree / near).rounded(.down))
            for row in (y - 1)...(y + 1) {
                let x = Int((s.lon * Self.wide(row) / near).rounded(.down))
                for column in (x - 1)...(x + 1) {
                    for (r, i) in cells[Cell(x: column, y: row)] ?? [] {
                        let o = grounds[r].steps[i], off = GroundTrack.metres((s.lat, s.lon), (o.lat, o.lon))
                        if off <= near { out.append((r, i, off)) }
                    }
                }
            }
            return out
        }

        /// Every time any run went up the ground of `c`: past a place every hundred metres of it, in order. Oldest first.
        func passes(of c: FitnessDigest.Climb, in run: Int) -> [(run: Int, span: ClosedRange<Double>, seconds: Double)] {
            let own = grounds[run]
            guard let from = own.line.along(at: c.from), let to = own.line.along(at: c.to), to > from else { return [] }
            guard let first = own.steps.firstIndex(where: { $0.metres >= from }), let last = own.steps.lastIndex(where: { $0.metres <= to }), last > first else { return [] }
            let parts = max(2, Int(((to - from) / gate).rounded()))
            let gates = (0...parts).map { own.steps[first + (last - first) * $0 / parts] }
            // Where each run was near each gate.
            let near = gates.map { g in Dictionary(grouping: around(g), by: \.run) }
            var out: [(Int, ClosedRange<Double>, Double)] = []
            for (r, foot) in near[0] where near[near.count - 1][r] != nil {
                let steps = grounds[r].steps
                // One foot for each time by it: the nearest step of those that follow each other.
                var feet: [(step: Int, off: Double)] = [], before = -10
                for f in foot.sorted(by: { $0.step < $1.step }) {
                    if f.step - before <= 5, let l = feet.last {
                        if f.off < l.off { feet[feet.count - 1] = (f.step, f.off) }
                    } else { feet.append((f.step, f.off)) }
                    before = f.step
                }
                var done = -1
                for f in feet where f.step > done {
                    var at = f.step, missed = 0, passed = 0
                    for k in 1..<gates.count {
                        // About as far on as the first one went, or a bend cut or walked round.
                        let gone = gates[k].metres - gates[passed].metres
                        let next = (near[k][r] ?? []).filter { $0.step > at && abs(steps[$0.step].metres - steps[at].metres - gone) <= gone * 0.4 + 40 }.min { $0.off < $1.off }
                        if let next { (at, passed) = (next.step, k) } else { missed += 1 }
                    }
                    guard passed == gates.count - 1, missed * 10 <= gates.count else { continue }
                    let far = steps[at].metres - steps[f.step].metres
                    guard abs(far - (to - from)) <= (to - from) * 0.1 + 60 else { continue }
                    guard let a = grounds[r].line.run(at: steps[f.step].metres), let b = grounds[r].line.run(at: steps[at].metres), b > a,
                          let s = grounds[r].digest.seconds(at: a), let e = grounds[r].digest.seconds(at: b), e > s else { continue }
                    out.append((r, a...b, e - s))
                    done = at
                }
            }
            return out.sorted { ($0.0, $0.1.lowerBound) < ($1.0, $1.1.lowerBound) }
        }
    }
}
