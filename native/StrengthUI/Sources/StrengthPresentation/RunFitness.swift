// One past run worked down to what the Running page and Climbs ask of it
// (docs/decisions.md, 2026-12-28, "Fitness"). Like slopes, what is standing
// still and what is left out are RunLikeSlope.swift's; a climb is
// RunGrade.swift's; where metres run lie on the line is Endurance.swift's.

import Foundation
import StrengthReads

public enum RunFitness {
    /// Level ground: the two bins of slope around nought, under 2.5% either way.
    static let level = -1...0
    /// Minutes of a long run are not those of a short one: only its first 70 count, as in the server's drift test.
    static let window = 4_200.0
    /// Lower at its end than at its start by more than this, a stretch was run downhill: 10 m a kilometre.
    static let drop = 0.01
    /// A best speed over this is a jump of the GPS (`v_run_best_efforts`).
    static let fastest = 7.5
    static let mile = 1_609.344
    static let distances = [1_000, mile, 5_000, 10_000, 21_097.5, 42_195, 50_000]
    static let times = [300.0, 600, 1_800, 3_600]
    /// Less than this up is no climb to go back to.
    static let climbGain = 50.0

    /// Goes through every sample: off the main thread.
    public static func digest(_ run: LongRun, _ route: ActivityRoute?) -> FitnessDigest {
        var out = FitnessDigest(id: run.id)
        guard let walked = RunDistance(run.streams, distanceM: run.distanceM) else { return out }
        let pieces = RunPieces(run)
        out.power = RunPower.digest(run, pieces)
        if let pieces {
            if !Sport.isIndoor(run.sport) {
                out.level = levels(pieces)
                if !out.level.isEmpty { out.air = air(run) }
            }
            if run.isLong { out.perBeat = pieces.change(.beats).map { short(1 - 1 / $0.ratio, 10_000) } }
        }
        guard !Sport.isIndoor(run.sport) else { return out }
        var t: [Double] = [], m: [Double] = [], from: [Int] = []
        for i in walked.time.indices {
            guard let a = walked.time[i], let b = walked.metres[i], a.isFinite, a > t.last ?? -1 else { continue }
            t.append(a)
            m.append(b)
            from.append(i)
        }
        guard t.count > 1 else { return out }
        let heights = run.streams.first { $0.channel == "altitude" }.flatMap { $0.samples.count == walked.time.count ? $0.samples : nil }
        out.efforts = efforts(t, m, heights.map { h in from.map { h[$0] } }, isTrack: run.sport == "track")

        guard let route, let line = line(route) else { return out }
        out.line = line
        out.climbs = GradeProfile(run.streams, distanceM: run.distanceM).climbs().filter { $0.gain >= climbGain }
            .map { FitnessDigest.Climb(from: $0.from.rounded(), to: $0.to.rounded(), gain: $0.gain.rounded()) }
        var i = 0
        out.clock = (0...Int(m[m.count - 1] / FitnessDigest.clockStep)).map { n in
            let at = Double(n) * FitnessDigest.clockStep
            while i + 1 < m.count, m[i + 1] < at { i += 1 }
            guard i + 1 < m.count, m[i + 1] > m[i] else { return Int(t[i].rounded()) }
            return Int((t[i] + (t[i + 1] - t[i]) * min(1, max(0, (at - m[i]) / (m[i + 1] - m[i])))).rounded())
        }
        return out
    }

    private static func short(_ x: Double, _ to: Double) -> Double { (x * to).rounded() / to }

    /// The level running by heart rate, in steps of 5 beats.
    static func levels(_ p: RunPieces) -> [FitnessDigest.Level] {
        var sums: [Int: (beats: Double, s: Double, m: Double, at: Double)] = [:], gone = 0.0
        for x in p.pieces {
            gone += x.seconds + x.stood
            guard gone < window else { break }
            // After a stop the heart is still catching up.
            guard !x.isLeftOut, x.stood == 0, x.metres > 0, let bin = x.bin, level.contains(bin), x.walked < x.seconds / 2,
                  x.heart.n > 0, x.heart.n >= x.seconds * 0.8 else { continue }
            let bpm = x.heart.sum / x.heart.n, key = Int((bpm / 5).rounded())
            sums[key, default: (0, 0, 0, 0)].beats += bpm * x.seconds
            sums[key]!.s += x.seconds
            sums[key]!.m += x.metres
            sums[key]!.at += gone * x.seconds
        }
        return sums.sorted { $0.key < $1.key }.filter { $0.value.s >= 20 }.map {
            FitnessDigest.Level(bpm: short($0.value.beats / $0.value.s, 10), seconds: $0.value.s.rounded(), metres: $0.value.m.rounded(), minute: ($0.value.at / $0.value.s / 60).rounded())
        }
    }

    /// Degrees on the watch, the middle of what it showed over the time `levels` is read in.
    static func air(_ run: LongRun) -> Double? {
        func channel(_ name: String) -> [Double?]? { run.streams.first { $0.channel == name }?.samples }
        guard let time = channel("time"), let shown = channel("temperature"), shown.count == time.count, let start = time.lazy.compactMap({ $0 }).first else { return nil }
        // It has been on a warm wrist: the first ten minutes are the hallway's.
        let known = zip(time, shown).compactMap { t, c -> Double? in
            guard let t, let c, t - start >= RunPieces.warmUp, t - start < window, (-40...55).contains(c) else { return nil }
            return c
        }.sorted()
        return known.isEmpty ? nil : known[known.count / 2].rounded()
    }

    /// The quickest stretch of each length and the farthest in each time. Stops count as time, so none is
    /// quicker than it was; one that ends well below where it began is left out.
    static func efforts(_ t: [Double], _ m: [Double], _ heights: [Double?]?, isTrack: Bool) -> [FitnessDigest.Effort] {
        // Evened out over seven samples: one bad reading of the height is no hill.
        var sum = [0.0], n = [0.0]
        for h in heights ?? [] {
            sum.append(sum.last! + (h ?? 0))
            n.append(n.last! + (h == nil ? 0 : 1))
        }
        func height(_ i: Int) -> Double? {
            guard sum.count > t.count else { return nil }
            let a = max(0, i - 3), b = min(t.count, i + 4)
            return n[b] > n[a] ? (sum[b] - sum[a]) / (n[b] - n[a]) : nil
        }
        /// `by` is what is a round number, `other` what is looked for.
        func best(_ size: Double, _ by: [Double], _ other: [Double], isByTime: Bool) -> FitnessDigest.Effort? {
            guard by[by.count - 1] - by[0] >= size else { return nil }
            var a = 0, found: (value: Double, knows: Bool)?
            for b in by.indices {
                let start = by[b] - size
                guard start >= by[0] else { continue }
                while a + 1 < b, by[a + 1] <= start { a += 1 }
                let step = by[a + 1] - by[a]
                let value = other[b] - (other[a] + (step > 0 ? (other[a + 1] - other[a]) * (start - by[a]) / step : 0))
                guard value > 0, isByTime ? value > found?.value ?? 0 : value < found?.value ?? .infinity else { continue }
                let metres = isByTime ? value : size, seconds = isByTime ? size : value
                guard metres / seconds <= fastest else { continue }
                var knows = isTrack
                if !isTrack, let from = height(a), let to = height(b) {
                    guard from - to <= metres * drop else { continue }
                    knows = true
                }
                found = (value, knows)
            }
            return found.map { FitnessDigest.Effort(isByTime: isByTime, metres: isByTime ? $0.value.rounded() : size, seconds: isByTime ? size : $0.value.rounded(), knowsHeight: $0.knows) }
        }
        return distances.compactMap { best($0, m, t, isByTime: false) } + times.compactMap { best($0, t, m, isByTime: true) }
    }

    /// Metres along the line against metres run, from the server's kilometre marks. No place is kept.
    static func line(_ route: ActivityRoute) -> FitnessDigest.Line? {
        guard let drawing = RouteDrawing(route), !drawing.anchors.isEmpty else { return nil }
        var ends: [Double] = []
        for l in drawing.lines { ends.append((ends.last ?? 0) + drawing.metres(l)) }
        return FitnessDigest.Line(ends: ends.map { $0.rounded() },
                                  marks: drawing.anchors.map { [(($0.line > 0 ? ends[$0.line - 1] : 0) + $0.along).rounded(), $0.metres] })
    }
}

extension FitnessDigest.Line {
    /// Metres run at a place on the line; nil more than a kilometre from the nearest mark, or across a gap from it.
    func run(at along: Double) -> Double? {
        func stretch(_ x: Double) -> Int { ends.firstIndex { x <= $0 } ?? ends.count - 1 }
        let own = stretch(along), here = marks.filter { stretch($0[0]) == own }
        guard let after = here.first(where: { $0[0] >= along }) else {
            guard let last = here.last, along - last[0] <= 1_050 else { return nil }
            return last[1] + along - last[0]
        }
        guard let before = here.last(where: { $0[0] <= along }) else {
            guard after[0] - along <= 1_050 else { return nil }
            return max(0, after[1] - after[0] + along)
        }
        return after[0] > before[0] ? before[1] + (after[1] - before[1]) * (along - before[0]) / (after[0] - before[0]) : before[1]
    }

    /// And back.
    func along(at run: Double) -> Double? {
        func stretch(_ x: Double) -> Int { ends.firstIndex { x <= $0 } ?? ends.count - 1 }
        let before = marks.last { $0[1] <= run }, after = marks.first { $0[1] >= run }
        switch (before, after) {
        case let (b?, a?):
            guard stretch(a[0]) == stretch(b[0]) else { return nil }
            return a[1] > b[1] ? b[0] + (a[0] - b[0]) * (run - b[1]) / (a[1] - b[1]) : b[0]
        case let (b?, nil): return run - b[1] <= 1_050 && b[0] + run - b[1] <= ends[stretch(b[0])] + 1 ? b[0] + run - b[1] : nil
        case let (nil, a?): return a[1] - run <= 1_050 && a[0] - (a[1] - run) >= 0 ? a[0] - (a[1] - run) : nil
        case (nil, nil): return nil
        }
    }
}

extension FitnessDigest {
    /// Seconds since the start after so many metres, stops included.
    func seconds(at metres: Double) -> Double? {
        let x = metres / Self.clockStep, i = Int(x)
        guard x >= 0, clock.indices.contains(i) else { return nil }
        guard clock.indices.contains(i + 1) else { return Double(clock[i]) }
        return Double(clock[i]) + Double(clock[i + 1] - clock[i]) * (x - Double(i))
    }
}
