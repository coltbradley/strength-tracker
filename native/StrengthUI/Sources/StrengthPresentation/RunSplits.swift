// A run split up by the kilometre or the mile, worked out from its own samples:
// how long each took, what it climbed and how hard the heart worked. The watch's
// laps are not needed. Nothing here is stored, and what was not recorded is said.

import Foundation
import StrengthCore
import StrengthReads

public struct RunSplits: Equatable, Sendable {
    public enum Mark: String, Sendable { case fastest = "Fastest", slowest = "Slowest" }

    public struct Row: Equatable, Sendable, Identifiable {
        public var id: Int
        /// "3", or for the last part its own length, "0.32".
        public var label: String
        /// Seconds from the start of the run, on the playhead's clock.
        public var start: Double
        /// "5:32"; nil where part of it was not recorded.
        public var pace: String?
        /// The bar's length: longer took longer. nil without a pace.
        public var fill: Double?
        /// "↑42 ↓10 m · 142 bpm", or that part of it is missing.
        public var detail: String
        public var mark: Mark?
        /// All of it in a sentence, for VoiceOver.
        public var spoken: String
    }

    public var rows: [Row]
    /// Over the first two columns: "km", "/km".
    public var heads: [String]
    /// Which time this is, and how the bars read.
    public var basis: String

    /// Of a longer run only the first ten show, unless that would hide just a few.
    public static let shown = 10
    public func visible(all: Bool) -> [Row] { all || rows.count <= Self.shown + 2 ? rows : Array(rows.prefix(Self.shown)) }

    /// Which time is counted: the one the page's own pace is made of.
    private enum Clock { case moving, timer, elapsed }

    /// Slower than this is standing still, as it is under the playhead.
    static let still = 0.5
    /// More than this between two samples far apart in time was run and not recorded.
    static let lost = 30.0

    // MARK: From the samples

    static func build(_ d: ActivityDetail) -> RunSplits? {
        guard let a = d.activity, Sport.isOnFoot(a.sport), let run = RunDistance(d.streams, distanceM: a.distanceM), let whole = a.distanceM else { return nil }
        let indoor = Sport.isIndoor(a.sport), unit = DistanceUnit.current
        // The samples are stretched to the run's own distance. A treadmill's is put right
        // afterwards; outdoors, more than a little of that would be a wrong pace.
        guard indoor || abs(run.scale - 1) <= 0.03 else { return nil }

        // Every sample with a time and a distance, from the start.
        var time = [0.0], metres = [0.0], from = [-1], last = -1.0, steps: [Double] = []
        for (i, t) in run.time.enumerated() {
            guard let t, t.isFinite, t >= 0, t > last else { continue }
            if last >= 0 { steps.append(t - last) }
            last = t
            guard let m = run.metres[i] else { continue }
            if t == 0 { (metres[0], from[0]) = (0, i) } else {
                time.append(t)
                metres.append(m)
                from.append(i)
            }
        }
        guard time.count > 2, !steps.isEmpty else { return nil }
        steps.sort()
        let reach = max(10, steps[steps.count / 2] * 3), n = time.count
        /// Between two samples: a stretch that was run and not recorded.
        func isLost(_ i: Int) -> Bool { time[i] - time[i - 1] > reach && metres[i] - metres[i - 1] > lost }
        // Added up from speed, nothing is known of what came after a gap.
        if !run.recorded, (1..<n).contains(where: { time[$0] - time[$0 - 1] > reach }) { return nil }

        let moves = moving(time, metres)
        /// Seconds counted between a sample and the one before it.
        func counted(_ i: Int, _ clock: Clock) -> Double {
            let dt = time[i] - time[i - 1]
            switch clock {
            case .elapsed: return dt
            case .timer: return dt > reach && !moves[i] ? 0 : dt
            case .moving: return moves[i] ? dt : 0
            }
        }
        // The source's moving time is the watch's own, which on some stands still at a crossing
        // and on others runs on: whichever of the two adds up to it.
        var clock = Clock.elapsed
        if let theirs = a.movingS {
            let sums = [Clock.moving, .timer].map { c in (c, (1..<n).reduce(0) { $0 + counted($1, c) }) }
            clock = abs(sums[0].1 - theirs) <= abs(sums[1].1 - theirs) ? .moving : .timer
        }

        let count = Int((whole + 1) / unit.metres), rest = whole - Double(count) * unit.metres
        guard count > 0 else { return nil }
        // A few steps past the last full one are no split.
        let hasPart = rest >= unit.metres * 0.05
        guard count > 1 || hasPart else { return nil }
        let edges = (0...count).map { min(whole, Double($0) * unit.metres) } + (hasPart ? [whole] : [])
        let splits = edges.count - 1
        func split(_ m: Double) -> Int { min(splits - 1, max(0, Int(m / unit.metres))) }

        // One pass: the times at the edges, the heart rate, and what was lost.
        let beats = d.streams.first { $0.channel == "heart_rate" }?.samples ?? []
        var starts = [0.0], clocks = [0.0], sum = 0.0
        var gaps = [Bool](repeating: false, count: splits), beat = [Double](repeating: 0, count: splits), beaten = beat
        for i in 1..<n {
            let w = counted(i, clock), dm = metres[i] - metres[i - 1]
            while starts.count < edges.count, edges[starts.count] <= metres[i] + 1e-6 {
                let part = dm > 0 ? min(1, max(0, (edges[starts.count] - metres[i - 1]) / dm)) : 1
                starts.append(time[i - 1] + (time[i] - time[i - 1]) * part)
                clocks.append(sum + w * part)
            }
            sum += w
            if isLost(i) { for s in split(metres[i - 1])...split(metres[i] - 1e-6) { gaps[s] = true } }
            if w > 0, beats.indices.contains(from[i]), let b = beats[from[i]], b.isFinite, b > 0 {
                let s = split((metres[i] + metres[i - 1]) / 2)
                beat[s] += b * w
                beaten[s] += w
            }
        }
        guard starts.count == edges.count else { return nil }
        let climb = indoor ? nil : climbs(d.streams, metres, from, whole, splits, split)

        // MARK: In words

        let speeds = (0..<splits).map { i -> Double? in
            let s = clocks[i + 1] - clocks[i]
            return gaps[i] || s <= 0 ? nil : (edges[i + 1] - edges[i]) / s
        }
        let paces = speeds.map { $0.flatMap(unit.paceNumber) }
        let full = (0..<count).filter { paces[$0] != nil }.map { (id: $0, seconds: unit.seconds(speeds[$0]!)) }
        guard let low = full.min(by: { $0.seconds < $1.seconds }), let high = full.max(by: { $0.seconds < $1.seconds }) else { return nil }
        // From a little under the fastest, or every bar would look the same; but a steady run stays a steady one.
        let floor = max(0, high.seconds - max((high.seconds - low.seconds) * 1.4, high.seconds * 0.25))
        let tells = full.count > 2 && paces[low.id] != paces[high.id]

        let rows = (0..<splits).map { i -> Row in
            let isPart = i >= count, mark: Mark? = !tells ? nil : i == low.id ? .fastest : i == high.id ? .slowest : nil
            // Cut, not rounded: a last 0.998 is not a whole one.
            let label = isPart ? PlanImportText.number((unit.far(rest) * 100 + 1e-6).rounded(.down) / 100, 2) : "\(i + 1)"
            let time = clocks[i + 1] - clocks[i]
            let hr = beaten[i] > 0 && beaten[i] >= time / 2 ? "\(EnduranceText.whole(beat[i] / beaten[i])) bpm" : nil
            // Not one word of climbs where no height was ever recorded.
            let hill = climb.map { $0[i] }
            let seen = gaps[i] ? ["Part of it was not recorded"]
                : [hill.map { h in h.map { "↑\(unit.heightNumber($0.up)) ↓\(unit.height($0.down))" } ?? "climb unknown" }, hr].compactMap { $0 }
            let said = gaps[i] ? ["part of it was not recorded"]
                : [hill.map { h in h.map { "up \(unit.height($0.up)), down \(unit.height($0.down))" } ?? "climb unknown" }, hr].compactMap { $0 }
            let name = isPart ? "The last \(label) \(unit.symbol)" : "\(unit.placeWord.prefix(1).uppercased())\(unit.placeWord.dropFirst()) \(label)"
            return Row(id: i, label: label, start: starts[i], pace: paces[i],
                       fill: speeds[i].flatMap { paces[i] == nil ? nil : min(1, max(0.04, (unit.seconds($0) - floor) / (high.seconds - floor))) },
                       detail: seen.joined(separator: " · "), mark: mark,
                       spoken: ([name, paces[i].map { "\($0) \(unit.paceSymbol)" }, mark?.rawValue.lowercased()] + said).compactMap { $0 }.joined(separator: ", "))
        }
        return RunSplits(rows: rows, heads: [unit.symbol, unit.paceSymbol], basis: "\(basis(clock)) A longer bar is slower.")
    }

    private static func basis(_ clock: Clock) -> String {
        switch clock {
        case .moving: "Moving time: stops are left out."
        case .timer: "The watch's own time: its pauses are left out."
        case .elapsed: "Stops are counted."
        }
    }

    /// Whether the athlete was moving up to each sample. A watch may write the same distance
    /// twice and then make up for it, so standing still takes more than a step or two of that:
    /// a second without a metre counts as moving when there was moving just before and just after.
    private static func moving(_ time: [Double], _ metres: [Double]) -> [Bool] {
        let n = time.count
        var own = [Bool](repeating: true, count: n)
        for i in 1..<n { own[i] = metres[i] - metres[i - 1] >= still * (time[i] - time[i - 1]) }
        var out = own
        for i in 1..<n where !own[i] && time[i] - time[i - 1] < 5 {
            var a = i - 1, b = i + 1
            while a > 0, !own[a], time[i] - time[a - 1] < 5 { a -= 1 }
            while b < n, !own[b], time[b] - time[i - 1] < 5 { b += 1 }
            out[i] = a > 0 && b < n && own[a] && own[b] && time[b - 1] - time[a] < 5
        }
        return out
    }

    /// Up and down in each split; nil for one whose heights are not all known, and nil when none
    /// were recorded. The middle of five samples and every step of it, as the page's own smoothed
    /// climb is (`v_activity_descent`), so the splits add up to that.
    private static func climbs(_ streams: [ActivityStream], _ metres: [Double], _ from: [Int], _ whole: Double, _ splits: Int,
                               _ split: (Double) -> Int) -> [(up: Double, down: Double)?]? {
        let heights = streams.first { $0.channel == "altitude" }?.samples ?? []
        let known = from.indices.compactMap { i -> (m: Double, h: Double)? in
            guard heights.indices.contains(from[i]), let h = heights[from[i]], h.isFinite else { return nil }
            return (metres[i], h)
        }
        guard known.count > 4 else { return nil }
        var out = [(up: Double, down: Double)?](repeating: (0, 0), count: splits)
        func forget(_ a: Double, _ b: Double) {
            guard b - a > GradeProfile.reach else { return }
            for s in split(a)...split(b - 1e-6) { out[s] = nil }
        }
        func level(_ i: Int) -> Double {
            let around = max(0, i - 2)...min(known.count - 1, i + 2)
            return around.reduce(0) { $0 + known[$1].h } / Double(around.count)
        }
        forget(0, known[0].m)
        var before = level(0)
        for i in known.indices.dropFirst() {
            let now = level(i), s = split((known[i - 1].m + known[i].m) / 2)
            if now > before { out[s]?.up += now - before } else { out[s]?.down += before - now }
            before = now
            forget(known[i - 1].m, known[i].m)
        }
        forget(known[known.count - 1].m, whole)
        return out
    }

    // MARK: Beside the laps

    /// Laps that only say what the splits say: the whole run as one, or one every kilometre or mile by itself.
    static func replace(_ laps: [ActivityLap]) -> Bool {
        guard laps.count > 1 else { return true }
        // A button, a clock or a step of a workout ended it.
        let automatic = laps.allSatisfy { l in
            [nil, "distance", "sessionend"].contains(l.lapTrigger?.lowercased()) && [nil, "active"].contains(l.intensity?.lowercased())
        }
        guard automatic else { return false }
        return DistanceUnit.allCases.contains { unit in
            laps.dropLast().allSatisfy { l in l.distanceM.map { abs($0 - unit.metres) <= unit.metres * 0.01 } ?? false }
                && laps[laps.count - 1].distanceM.map { $0 <= unit.metres * 1.01 } ?? true
        }
    }
}
