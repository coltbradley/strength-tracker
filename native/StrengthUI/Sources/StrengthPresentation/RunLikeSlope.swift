// A long run held against itself on ground of the same slope, which is the only
// fair way to ask whether someone slowed in the hills. Pure numbers; the words
// are RunStory.swift's. The definitions are written down in docs/decisions.md
// (2026-12-28, "How it went"), for anything else that has to agree.
//
// - The run is cut into pieces of 50 m, each with its slope over 100 m.
// - Standing still is no part of a pace. Nor are the first ten minutes, nor a
//   slow line of people early on.
// - What is left is split into thirds of its distance: early, middle, late.
// - Early and late are only compared within the same 5% of slope, and only in
//   slopes both thirds have at least 200 m of. What difference in slope is left
//   within the 5% is evened out by the run's own pace at each slope.

import Foundation
import StrengthReads

struct RunPieces: Sendable {
    static let length = 50.0
    /// Slower than this over ten seconds is standing still, unless the ground rises.
    static let still = 0.3
    /// Ten minutes to warm up in, as the drift test of the server has it.
    static let warmUp = 600.0

    /// 50 m of the run.
    struct Piece: Sendable {
        /// Metres into the run where it begins.
        var at: Double
        /// Metres and seconds on the move.
        var metres = 0.0, seconds = 0.0
        /// Seconds stood still.
        var stood = 0.0
        var walked = 0.0
        /// Rise over distance; nil where it is not known.
        var slope: Double?
        /// Each a sum over the seconds it was known for.
        var heart = (sum: 0.0, n: 0.0), cadence = (sum: 0.0, n: 0.0), contact = (sum: 0.0, n: 0.0), power = (sum: 0.0, n: 0.0)
        /// In the warm-up or in a line of people.
        var isLeftOut = false

        /// The 2.5% of slope it is in.
        var bin: Int? { slope.map { Int((min(0.35, max(-0.35, $0)) / 0.025).rounded(.down)) } }
        var kind: Slope? { slope.map(Slope.of) }
    }

    enum Slope: String, CaseIterable, Sendable {
        case up, flat, down
        /// The app's own bands: 5% is where a run starts to feel uphill.
        static func of(_ grade: Double) -> Slope {
            switch GradeBand.of(grade) {
            case .steepUp, .up: .up
            case .flat: .flat
            case .down, .steepDown: .down
            }
        }
    }

    struct Stop: Equatable, Sendable {
        var metres: Double
        var from: Double
        var seconds: Double
    }

    var pieces: [Piece] = []
    /// A quarter of a minute and longer, in order.
    var stops: [Stop] = []
    /// From the first sample to the last.
    var seconds = 0.0
    var stood = 0.0
    /// Moving, but over a gap in the recording.
    var unrecorded = 0.0
    var knowsSlope: Bool
    var hasCadence = false
    /// A slow line of people that was left out: from, to, and how long it took.
    var queue: (from: Double, to: Double, seconds: Double)?
    /// The marks between early, middle and late, in metres.
    var thirds: (first: Double, second: Double) = (0, 0)
    var metres: Double { pieces.last.map { $0.at + Self.length } ?? 0 }
    let profile: GradeProfile
    /// Pace apart from the slope, or nil when too little is known.
    private(set) var along: Along?
    private var paces: [Int: Double] { along?.slopes ?? [:] }

    init?(_ run: LongRun) {
        let isIndoor = Sport.isIndoor(run.sport)
        profile = GradeProfile(isIndoor ? [] : run.streams, distanceM: run.distanceM)
        // A belt has one slope and a track has none; anywhere else a missing height is not flat.
        knowsSlope = !profile.steps.isEmpty || isIndoor || run.sport == "track"
        guard let walked = RunDistance(run.streams, distanceM: run.distanceM) else { return nil }
        func channel(_ name: String) -> [Double?] {
            let s = run.streams.first { $0.channel == name }?.samples ?? []
            return s.count == walked.time.count ? s : []
        }
        let heart = channel("heart_rate"), cadence = channel("cadence"), contact = channel("gct"), power = channel("power")
        hasCadence = cadence.contains { ($0 ?? 0) > 0 }

        // Samples with a time and a place, in order.
        var t: [Double] = [], m: [Double] = [], from: [Int] = []
        t.reserveCapacity(walked.time.count)
        m.reserveCapacity(walked.time.count)
        from.reserveCapacity(walked.time.count)
        for i in walked.time.indices {
            guard let a = walked.time[i], let b = walked.metres[i], a.isFinite, b.isFinite, a > t.last ?? -1 else { continue }
            t.append(a)
            m.append(b)
            from.append(i)
        }
        guard t.count > 60, let end = t.last, let far = m.last, far >= 3_000 else { return nil }
        seconds = end - t[0]
        let steps = zip(t, t.dropFirst()).map { $1 - $0 }.sorted()
        let gap = max(15, steps[steps.count / 2] * 3)

        // The speed over ten seconds around every step from one sample to the next.
        var isStill = [Bool](repeating: false, count: t.count - 1), a = 0, b = 0
        for i in isStill.indices {
            let mid = (t[i] + t[i + 1]) / 2
            while a < i, t[a + 1] <= mid - 5 { a += 1 }
            b = max(b, i + 1)
            while b + 1 < t.count, t[b] < mid + 5 { b += 1 }
            // Across a gap only the step itself says anything.
            let wide = t[i + 1] - t[i] > gap || t[b] - t[a] > gap * 2
            let x = wide ? i : a, y = wide ? i + 1 : b
            isStill[i] = (m[y] - m[x]) / (t[y] - t[x]) < Self.still
        }

        pieces = (0...Int(far / Self.length)).map { Piece(at: Double($0) * Self.length) }
        if profile.steps.isEmpty {
            if knowsSlope { for i in pieces.indices { pieces[i].slope = 0 } }
        } else {
            var s = 0
            for i in pieces.indices {
                let middle = pieces[i].at + Self.length / 2
                while s + 1 < profile.steps.count, abs(profile.steps[s + 1].metres - middle) <= abs(profile.steps[s].metres - middle) { s += 1 }
                if abs(profile.steps[s].metres - middle) <= Self.length / 2 { pieces[i].slope = profile.grade(s) }
            }
        }

        var i = 0
        while i < isStill.count {
            // Everything stood still in one go.
            if isStill[i] {
                var j = i
                while j + 1 < isStill.count, isStill[j + 1] { j += 1 }
                let long = t[j + 1] - t[i], gone = m[j + 1] - m[i]
                let slope = pieces[Int(m[i] / Self.length)].slope ?? 0
                // Up a wall of rock one hardly moves forward: 5 m up a minute is not standing.
                if long >= 10, gone * max(0, slope) / long < 0.08 {
                    stood += long
                    pieces[Int(m[i] / Self.length)].stood += long
                    // Twenty steps to the next table are the same stop.
                    if let last = stops.last, m[i] - last.metres < 30, t[i] - last.from - last.seconds < 60 {
                        stops[stops.count - 1].seconds += long
                    } else {
                        stops.append(Stop(metres: m[i], from: t[i], seconds: long))
                    }
                    i = j + 1
                    continue
                }
                for k in i...j { isStill[k] = false }
            }
            let dt = t[i + 1] - t[i], dm = m[i + 1] - m[i]
            if dt > gap {
                unrecorded += dt
                i += 1
                continue
            }
            let p = Int(m[i] / Self.length), k = from[i]
            pieces[p].seconds += dt
            pieces[p].metres += dm
            func add(_ value: [Double?], _ into: WritableKeyPath<Piece, (sum: Double, n: Double)>, _ range: ClosedRange<Double>) -> Double? {
                guard !value.isEmpty, let v = value[k], range.contains(v) else { return nil }
                pieces[p][keyPath: into].sum += v * dt
                pieces[p][keyPath: into].n += dt
                return v
            }
            let steps = add(cadence, \.cadence, 40...260)
            if steps.map({ $0 < 140 }) ?? (dt > 0 && dm / dt < 1.9) { pieces[p].walked += dt }
            _ = add(heart, \.heart, 30...250)
            _ = add(contact, \.contact, 100...600)
            _ = add(power, \.power, 1...2_000)
            i += 1
        }
        stops.removeAll { $0.seconds < 15 }
        // The warm-up, but never more than a tenth.
        var gone = 0.0
        for i in pieces.indices where gone < Self.warmUp && pieces[i].at < far / 10 {
            gone += pieces[i].seconds + pieces[i].stood
            pieces[i].isLeftOut = true
        }
        leaveOutQueue()
        let kept = pieces.filter { !$0.isLeftOut }
        let all = kept.reduce(0) { $0 + $1.metres }
        var sum = 0.0
        for p in kept {
            sum += p.metres
            if thirds.first == 0, sum >= all / 3 { thirds.first = p.at + Self.length }
            if thirds.second == 0, sum >= all * 2 / 3 { thirds.second = p.at + Self.length }
        }
        along = fit()
    }

    /// Two and a half minutes or more in the first fifth at 0.6 of the usual speed for the slope, stops included.
    private mutating func leaveOutQueue() {
        let usual = usualPace(), last = metres / 5
        var i = 0, found: [(Range<Int>, Double)] = []
        func isSlow(_ p: Piece) -> Bool {
            guard let bin = p.bin, let pace = usual[bin], p.metres > 0 else { return p.stood > 0 }
            return (p.seconds + p.stood) / p.metres > pace / 0.6
        }
        while i < pieces.count, pieces[i].at < last {
            guard !pieces[i].isLeftOut, isSlow(pieces[i]) else { i += 1; continue }
            var j = i + 1
            while j < pieces.count, isSlow(pieces[j]) || (j + 1 < pieces.count && isSlow(pieces[j + 1])) { j += 1 }
            let took = pieces[i..<j].reduce(0) { $0 + $1.seconds + $1.stood }
            // One stop at one place is a stop, and is already left out.
            if j - i >= 3, took >= 150 { found.append((i..<j, took)) }
            i = j
        }
        for (range, _) in found { for k in range { pieces[k].isLeftOut = true } }
        if let first = found.first, let end = found.last {
            queue = (pieces[first.0.lowerBound].at, pieces[end.0.upperBound - 1].at + Self.length, found.reduce(0) { $0 + $1.1 })
        }
    }

    /// Seconds a metre in each 2.5% of slope, over the whole run.
    func usualPace() -> [Int: Double] {
        var sums: [Int: (t: Double, m: Double)] = [:]
        for p in pieces where !p.isLeftOut {
            guard let bin = p.bin else { continue }
            sums[bin, default: (0, 0)].t += p.seconds
            sums[bin, default: (0, 0)].m += p.metres
        }
        return sums.compactMapValues { $0.m >= 100 ? $0.t / $0.m : nil }
    }

    // MARK: early against late

    /// What is measured, as a sum over a sum: seconds over metres, beats over metres.
    enum Measure: Sendable {
        case pace, beats, heart, cadence, contact, power
        /// A few kilometres that happen to be alike prove little: this much each is what ground and footing do.
        var least: Double {
            switch self {
            case .pace, .power: 0.07
            case .beats: 0.04
            case .heart, .cadence, .contact: 0.015
            }
        }
        var isByMetre: Bool { self == .pace || self == .beats }
        func of(_ p: Piece) -> (over: Double, under: Double) {
            func mean(_ v: (sum: Double, n: Double)) -> (Double, Double) { (v.sum, v.n) }
            switch self {
            case .pace: return (p.seconds, p.metres)
            // Only pieces whose heart rate is nearly all there.
            case .beats: return p.heart.n >= p.seconds * 0.8 && p.heart.n > 0 ? (p.heart.sum / p.heart.n / 60 * p.seconds, p.metres) : (0, 0)
            case .heart: return mean(p.heart)
            // How one runs, so not where one walks.
            case .cadence: return p.walked < p.seconds / 2 ? mean(p.cadence) : (0, 0)
            case .contact: return p.walked < p.seconds / 2 ? mean(p.contact) : (0, 0)
            case .power: return p.walked < p.seconds / 2 ? mean(p.power) : (0, 0)
            }
        }
    }

    struct Change: Equatable, Sendable {
        var early: Double
        /// nil when the middle has too little of the same slopes.
        var middle: Double?
        var late: Double
        /// Metres of each third that were compared.
        var metres: Double
        /// How far `ratio` may be off through this run's own ups and downs, one standard error.
        var error: Double
        /// 1.1: a tenth more late than early.
        var ratio: Double { late / early }
        var isClear: Bool { abs(log(ratio)) >= 3 * error }
    }

    /// Early against late at like slopes; nil when there is too little to compare.
    func change(_ measure: Measure, _ slope: Slope? = nil) -> Change? {
        struct Sum { var over = 0.0, under = 0.0, metres = 0.0 }
        func third(_ p: Piece) -> Int { p.at < thirds.first ? 0 : p.at < thirds.second ? 1 : 2 }
        /// 5% of slope, so with its edges on the app's own.
        func band(_ p: Piece) -> Int { Int((Double(p.bin!) / 2).rounded(.down)) }
        var used: [(piece: Piece, band: Int, third: Int, over: Double, under: Double, curve: Double)] = []
        for p in pieces where !p.isLeftOut && p.kind != nil && (slope == nil || p.kind == slope) {
            let v = measure.of(p)
            // What is counted by the metre takes longer on the steeper side of a band.
            let curve = measure.isByMetre ? paces[p.bin!] ?? 0 : 1
            if v.under > 0, curve > 0 { used.append((p, band(p), third(p), v.over, v.under, curve)) }
        }
        var middleOf: [Int: Sum] = [:]
        for u in used where u.third != 1 {
            middleOf[u.band, default: Sum()].over += u.curve * u.piece.metres
            middleOf[u.band, default: Sum()].metres += u.piece.metres
        }
        for i in used.indices {
            guard let c = middleOf[used[i].band] else { continue }
            used[i].under *= used[i].curve * c.metres / c.over
        }
        var sums: [[Int: Sum]] = [[:], [:], [:]]
        for u in used {
            sums[u.third][u.band, default: Sum()].over += u.over
            sums[u.third][u.band, default: Sum()].under += u.under
            sums[u.third][u.band, default: Sum()].metres += u.piece.metres
        }
        var weights: [Int: Double] = [:]
        for (band, a) in sums[0] { if let b = sums[2][band], min(a.metres, b.metres) >= 200 { weights[band] = min(a.metres, b.metres) } }
        let all = weights.values.reduce(0, +)
        guard all >= (slope == nil ? 2_000 : 1_000) else { return nil }
        func level(_ i: Int, _ bands: [Int]) -> Double {
            let w = bands.reduce(0) { $0 + weights[$1]! }
            return bands.reduce(0) { $0 + weights[$1]! * sums[i][$1]!.over / sums[i][$1]!.under } / w
        }
        let bands = weights.keys.sorted(), early = level(0, bands), late = level(2, bands)
        guard early > 0, late > 0 else { return nil }
        // Over the slopes the middle has too, carried over to the rest.
        let shared = bands.filter { (sums[1][$0]?.metres ?? 0) >= 200 }
        let middle = shared.reduce(0) { $0 + weights[$1]! } >= all / 2 ? early * level(1, shared) / level(0, shared) : nil

        // How much the kilometres differ from their own third.
        func variance(_ i: Int) -> Double? {
            var blocks: [Int: (over: Double, usual: Double)] = [:]
            for u in used where u.third == i && weights[u.band] != nil {
                let s = sums[i][u.band]!, km = Int(u.piece.at / 1_000)
                blocks[km, default: (0, 0)].over += u.over
                blocks[km, default: (0, 0)].usual += u.under * s.over / s.under
            }
            let n = Double(blocks.count), usual = blocks.values.reduce(0) { $0 + $1.usual }
            guard n >= 3, usual > 0 else { return nil }
            let seen = blocks.values.reduce(0) { $0 + ($1.over - $1.usual) * ($1.over - $1.usual) } / (usual * usual) * n / (n - 1)
            return max(seen, measure.least * measure.least / n)
        }
        guard let a = variance(0), let b = variance(2) else { return nil }
        return Change(early: early, middle: middle, late: late, metres: all, error: (a + b).squareRoot())
    }

    // MARK: pace apart from the slope, along the run

    /// Two things at once: how long each slope takes this runner, and how much
    /// longer everything took in each kilometre. Slopes that only one part of the
    /// run has stay with the slope, so a climb out and a descent home is no fade.
    struct Along: Sendable {
        /// Seconds a metre by slope.
        var slopes: [Int: Double]
        /// For each kilometre: its middle in metres, how much longer it took than its slopes do, and its metres.
        var blocks: [(at: Double, ratio: Double, metres: Double)]
        /// Seconds a metre on the flat.
        var flat: Double
    }

    private func fit() -> Along? {
        let kept = pieces.filter { !$0.isLeftOut && $0.bin != nil && $0.metres > 0 }
        guard kept.count >= 20 else { return nil }
        var slopes = usualPace(), blocks: [Int: Double] = [:]
        for _ in 0..<12 {
            var over: [Int: Double] = [:], usual: [Int: Double] = [:]
            for p in kept {
                guard let pace = slopes[p.bin!] else { continue }
                over[Int(p.at / 1_000), default: 0] += p.seconds
                usual[Int(p.at / 1_000), default: 0] += pace * p.metres
            }
            blocks = over.reduce(into: [:]) { if let u = usual[$1.key], u > 0 { $0[$1.key] = $1.value / u } }
            var t: [Int: Double] = [:], m: [Int: Double] = [:]
            for p in kept where slopes[p.bin!] != nil {
                t[p.bin!, default: 0] += p.seconds
                m[p.bin!, default: 0] += p.metres * (blocks[Int(p.at / 1_000)] ?? 1)
            }
            slopes = t.reduce(into: [:]) { if let under = m[$1.key], under > 0 { $0[$1.key] = $1.value / under } }
        }
        let near = slopes.filter { $0.key == 0 || $0.key == -1 }
        guard let flat = near.isEmpty ? slopes.min(by: { abs($0.key) < abs($1.key) })?.value : near.values.reduce(0, +) / Double(near.count) else { return nil }
        let metres = kept.reduce(into: [Int: Double]()) { $0[Int($1.at / 1_000), default: 0] += $1.metres }
        return Along(slopes: slopes, blocks: blocks.sorted { $0.key < $1.key }.map { (Double($0.key) * 1_000 + 500, $0.value, metres[$0.key] ?? 0) }, flat: flat)
    }

    /// Where the slowing began: level before it, a straight line after it. nil when
    /// that could be almost anywhere.
    static func turn(_ along: Along) -> Double? {
        let b = along.blocks.filter { $0.metres >= 300 }
        guard b.count >= 8, let first = b.first?.at, let last = b.last?.at else { return nil }
        let w = b.reduce(0) { $0 + $1.metres }, mean = b.reduce(0) { $0 + $1.metres * $1.ratio } / w
        func rest(_ knot: Double) -> Double {
            let x = b.map { max(0, $0.at - knot) }
            let mx = zip(b, x).reduce(0) { $0 + $1.0.metres * $1.1 } / w
            let xx = zip(b, x).reduce(0) { $0 + $1.0.metres * ($1.1 - mx) * ($1.1 - mx) }
            let xy = zip(b, x).reduce(0) { $0 + $1.0.metres * ($1.1 - mx) * ($1.0.ratio - mean) }
            let yy = b.reduce(0) { $0 + $1.metres * ($1.ratio - mean) * ($1.ratio - mean) }
            return xx > 0 && xy > 0 ? yy - xy * xy / xx : yy
        }
        let knots = stride(from: first, through: last - (last - first) * 0.15, by: 500).map { ($0, rest($0)) }
        guard let best = knots.min(by: { $0.1 < $1.1 }) else { return nil }
        // Everywhere nearly as good as the best one is where it may have been.
        let near = knots.filter { $0.1 <= best.1 * (1 + 4 / Double(b.count)) }.map(\.0)
        guard let a = near.min(), let z = near.max(), z - a <= (last - first) * 0.2 else { return nil }
        return best.0
    }
}
