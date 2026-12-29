// Made-up months of running for the Running page and Climbs: one path
// round a hill that is not on any map (the middle of an ocean), and roads.

import Foundation

extension FixtureReads: FitnessReads {
    public func fitnessRuns(since: String?) async -> Cached<[LongRun]>? {
        wrap(Self.fitness.map(\.run).filter { r in since.map { r.startedAt.prefix(10) >= $0 } ?? true }.sorted { $0.startedAt > $1.startedAt }.map {
            var r = $0
            r.streams = []
            return r
        })
    }

    public func fitnessDigests(of runs: [LongRun], digest: @escaping FitnessDigester, progress: @escaping @Sendable (Int, Int) -> Void) async -> FitnessDigests {
        FitnessDigests(digests: runs.compactMap { r in Self.fitness.first { $0.run.id == r.id }.map { digest($0.run, $0.route) } })
    }

    public func fitnessRoutes() async -> Cached<[RecordedRoute]>? {
        wrap(Self.fitness.compactMap { f in
            f.route.map { RecordedRoute(id: f.run.id, sport: f.run.sport, name: f.run.name, startedAt: f.run.startedAt, distanceM: f.run.distanceM, segments: $0.segments) }
        })
    }

    public func fitnessAnchors() async -> Cached<[RunAnchor]>? {
        await runIntensity(TrendWindow(weeks: 9, since: "2026-10-12", today: "2026-12-08")).map { wrap($0.value.anchors) }
    }

    /// Better by about four over the same months, with a hot spell in the middle.
    public func fitnessVO2Max(since: String?) async -> Cached<[VO2MaxReading]>? {
        let wobble: [Double] = [0.3, -0.4, 0.1, 0.5, -0.2, -0.3, 0]
        var out: [VO2MaxReading] = []
        for ago in stride(from: 177, through: 1, by: -3) {
            let share: Double = Double(177 - ago) / 176
            let hot: Double = 1.6 * max(0, 1 - abs(Double(ago) - 120) / 18)
            let value: Double = 47.6 + 5.6 * share - hot + wobble[(ago / 3) % 7]
            let day = PostgRESTAnalysisReads.day("2026-12-07", minus: ago)
            if let since, day < since { continue }
            out.append(VO2MaxReading(day: day, value: (value * 10).rounded() / 10))
        }
        return wrap(out)
    }

    public func fitnessHeart(today: String) async -> Cached<FitnessHeart>? {
        let peaks = [186.0, 184, 183, 181].enumerated().map { i, bpm -> LongRun in
            var run = LongRun(id: "fit-peak-\(i)", sport: "run", startedAt: "2026-10-0\(i + 1)T06:40:00+00:00")
            run.hrSource = "chest_strap"
            run.maxHr = bpm
            return run
        }
        return wrap(FitnessHeart(resting: (0..<30).map { Double(49 + $0 % 3) }, peaks: peaks))
    }

    /// One of those runs, for its own page.
    static func fitnessDetail(_ id: String) -> ActivityDetail? {
        fitness.first { $0.run.id == id }.map { f in
            ActivityDetail(activity: Activity(id: id, sport: f.run.sport, name: f.run.name, startedAt: f.run.startedAt, elapsedS: f.run.elapsedS, movingS: f.run.movingS, distanceM: f.run.distanceM),
                           streams: f.run.streams, route: f.route)
        }
    }

    /// Made once. Oldest first.
    static let fitness: [(run: LongRun, route: ActivityRoute?)] = {
        var out: [(LongRun, ActivityRoute?)] = []
        func add(_ id: String, _ sport: String, _ name: String, daysAgo: Int, _ made: MadeUpRun, strap: Bool = true, route: ActivityRoute? = nil) {
            let streams = made.streams
            func last(_ c: String) -> Double? { streams.first { $0.channel == c }?.samples.last ?? nil }
            var run = LongRun(id: id, sport: sport, name: name, startedAt: "\(PostgRESTAnalysisReads.day("2026-12-07", minus: daysAgo))T06:40:00+00:00",
                              elapsedS: last("time"), movingS: last("time"), distanceM: last("distance"))
            run.hrSource = strap ? "chest_strap" : nil
            run.streams = streams
            out.append((run, route))
        }
        for k in 0..<30 {
            let ago = 178 - k * 6, share = Double(k) / 29, off = [0.02, -0.03, 0.01, 0.03, -0.01, -0.02][k % 6]
            let ground: MadeUpRun.Ground = (0..<(k % 7 == 3 ? 12 : 8)).map { ($0 % 2 == 0 ? 700 : 600, $0 % 3 == 2 ? 0.03 : $0 % 3 == 1 ? -0.03 : 0.002) }
            add("fit-road-\(k)", "run", k % 7 == 3 ? "River path" : "Before work", daysAgo: ago,
                MadeUpRun(ground: ground, pace: (2.62 + 0.2 * share) * (1 + off), rough: 0.04, stony: 0.02, every: 5, seed: UInt64(100 + k)), strap: k % 9 != 5)
        }
        // The half year before, all at one pace.
        for k in 0..<24 {
            let off = [0.01, -0.02, 0.02, -0.01][k % 4], ground: MadeUpRun.Ground = (0..<6).map { ($0 % 2 == 0 ? 900 : 500, $0 % 3 == 2 ? 0.03 : $0 % 3 == 1 ? -0.03 : 0.002) }
            add("fit-before-\(k)", "run", "Before work", daysAgo: 186 + k * 8, MadeUpRun(ground: ground, pace: 2.6 * (1 + off), rough: 0.04, stony: 0.02, every: 5, seed: UInt64(500 + k)), strap: true)
        }
        for k in 0..<12 {
            let share = Double(k) / 11, approach = 3_600.0 + Double(k * 5 % 4) * 400, both = k % 3 != 1
            let way = Hill.way(approach: approach, turn: Double(k * 7 % 5) * 0.12 - 0.24, both: both)
            let fade = 0.17 - 0.1 * share + [0.01, -0.02, 0.02, -0.01][k % 4]
            let made = MadeUpRun(ground: way.ground, pace: (2.5 + 0.16 * share) * (k == 7 ? 0.94 : 1), fadeUp: fade, fadeFlat: fade, fadeDown: fade, turn: 0.35,
                                 heartDrift: 0, rough: 0.05, stony: 0.02, every: 5, seed: UInt64(300 + k))
            add("fit-hill-\(k)", "trail_run", both ? "Ridge loop" : "Ridge, short way", daysAgo: 176 - k * 15, made, route: way.route)
        }
        return out
    }()

    /// One path over a hill: a way to its foot that differs, a long climb, down the far side, a short steep climb and home.
    private enum Hill {
        static let climb: MadeUpRun.Ground = [(300, 0.09), (400, 0.13), (300, 0.08), (500, 0.13), (300, 0.12), (300, 0.12)]
        static let between: MadeUpRun.Ground = [(700, 0.0), (900, -0.12), (500, -0.02), (900, -0.10), (600, 0)]
        static let short: MadeUpRun.Ground = [(300, 0.14), (300, 0.17), (300, 0.13)]
        static let home: MadeUpRun.Ground = [(400, 0.0), (900, -0.13), (1_000, -0.01), (1_300, -0.02), (1_200, 0.01)]
        static let flat: MadeUpRun.Ground = [(1_500, 0.0), (1_800, -0.01)]

        static func way(approach: Double, turn: Double, both: Bool) -> (ground: MadeUpRun.Ground, route: ActivityRoute) {
            let ground: MadeUpRun.Ground = [(approach, 0.004)] + climb + between + (both ? short + home : []) + flat
            // Metres east and north of the foot of the climb, every 10 m.
            var points: [(Double, Double)] = []
            var x = 0.0, y = 0.0
            for i in 0..<Int(approach / 10) {
                let bearing = Double.pi + turn + 0.2 * sin(Double(i) / 25)
                (x, y) = (x + 10 * cos(bearing), y + 10 * sin(bearing))
                points.append((x, y))
            }
            points = points.reversed() + [(0, 0)]
            (x, y) = (0, 0)
            var bearing = 0.4
            for i in 0..<Int(ground.dropFirst().reduce(0) { $0 + $1.length } / 10) {
                let m = Double(i) * 10
                bearing = 0.4 + m / 2_600 + 0.5 * sin(m / 230) + (m > 5_700 && !both ? 1.2 : 0)
                (x, y) = (x + 10 * cos(bearing), y + 10 * sin(bearing))
                points.append((x, y))
            }
            let degree = 111_195.0, across = degree * cos(45 * Double.pi / 180)
            let places: [(Double, Double)] = points.map { (45 + $0.1 / degree, -30 + $0.0 / across) }
            let kept = places.dropFirst(20).dropLast(20).enumerated().filter { $0.offset % 2 == 0 }.map(\.element)
            // Every whole kilometre, but not in the 200 m cut off at each end.
            var marks: [[Double]] = []
            var at = 100
            while at < points.count - 20 {
                marks.append([Double(at / 100), places[at].0, places[at].1])
                at += 100
            }
            return (ground, ActivityRoute(segments: [encoded(kept)], kmMarkers: marks, trimRadiusM: 200))
        }

        private static func encoded(_ points: [(Double, Double)]) -> String {
            var out = "", before = (0, 0)
            func add(_ n: Int) {
                var v = n < 0 ? ~(n << 1) : n << 1
                while v >= 0x20 {
                    out.unicodeScalars.append(UnicodeScalar(UInt8((0x20 | (v & 0x1f)) + 63)))
                    v >>= 5
                }
                out.unicodeScalars.append(UnicodeScalar(UInt8(v + 63)))
            }
            for p in points {
                let now = (Int((p.0 * 1e5).rounded()), Int((p.1 * 1e5).rounded()))
                add(now.0 - before.0)
                add(now.1 - before.1)
                before = now
            }
            return out
        }
    }
}
