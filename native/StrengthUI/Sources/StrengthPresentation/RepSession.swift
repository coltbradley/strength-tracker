// A run as the workout it was: the fast parts found in the pace, what each one
// most likely was ("200 m"), and how the set held together. A lap press or the
// watch's own steps sharpen the ends where there are any; neither is needed.
//
// Nothing here is recorded: it is read out of the pace again each time, and it
// says so. A run without clear reps gives nothing.

import Foundation
import StrengthCore
import StrengthReads

public struct RepSession: Equatable, Sendable {
    public struct Rep: Equatable, Sendable, Identifiable {
        public var id: Int
        /// Seconds from the start of the run.
        public var start: Double
        public var seconds: Double
        /// As the watch measured it.
        public var metres: Double
        /// What the set is called by: 200 m, or 60 s. nil when it matches neither.
        public var nominal: Int?
        /// The set is so many seconds, not so many metres: `nominal` is in seconds.
        public var isTimed = false
        /// The ends are a lap's, not found in the pace.
        public var isExact: Bool
        public var isStride: Bool
        /// Speed over each 25 m, in order; nil where nothing was recorded.
        public var speeds: [Double?] = []
        /// Highest heart rate from its second half to 10 s after it.
        public var peakHr: Double?
        /// How far it had come down a minute after the end.
        public var hrDrop: Double?
        /// Until the next fast part, when that came within ten minutes.
        public var rest: Double?

        public var end: Double { start + seconds }
        public var speed: Double { metres / seconds }
        /// For its distance. One found in the pace is never cut to the metre, so
        /// its time is that of the distance it is named after.
        public var shownSeconds: Double { isExact || isTimed ? seconds : nominal.map { Double($0) / speed } ?? seconds }
    }

    /// Reps of one length.
    public struct Group: Equatable, Sendable, Identifiable {
        /// "200 m", "1 min", "about 250 m".
        public var label: String
        public var reps: [Rep]
        /// "42 to 43 s · 3:33 /km".
        public var line: String
        /// "The last was 2 s slower than the first."
        public var trend: String?
        public var id: String { label }
    }

    /// "6 × (200 m, 400 m, 200 m)".
    public var title: String
    /// Without the strides, in the order they were run.
    public var reps: [Rep]
    public var strides: [Rep]
    /// Longest first.
    public var groups: [Group]
    /// The pace of the running between.
    public var easy: Double
    /// Speed every five seconds, for the picture.
    public var outline: [Double]
    public var length: Double
    /// Where this comes from, in words.
    public var basis: String

    /// The run at one speed a second.
    struct Trace {
        var speed: [Double]
        /// Metres up to each second; one longer than `speed`.
        var sum: [Double]

        init(_ speed: [Double]) {
            self.speed = speed
            sum = [0]
            sum.reserveCapacity(speed.count + 1)
            for v in speed { sum.append(sum[sum.count - 1] + v) }
        }

        var count: Int { speed.count }

        func metres(_ a: Int, _ b: Int) -> Double { sum[max(0, min(count, b))] - sum[max(0, min(count, a))] }

        func mean(_ a: Int, _ b: Int) -> Double {
            let from = max(0, a), to = min(count, b)
            return to > from ? metres(from, to) / Double(to - from) : 0
        }
    }

    // MARK: Finding them

    public static func build(_ d: ActivityDetail) -> RepSession? {
        guard let a = d.activity, Sport.isRun(a.sport) else { return nil }
        let by = Dictionary(d.streams.map { ($0.channel, $0.samples) }, uniquingKeysWith: { x, _ in x })
        guard let time = by["time"], let speed = by["speed"], let trace = trace(time, speed) else { return nil }
        guard let easy = easyPace(trace) else { return nil }

        let laps = timed(d.laps)
        let steps = laps.flatMap { labelled($0) }
        var found: [(start: Int, end: Int, metres: Double, isExact: Bool, isTimed: Bool)] = steps ?? pressed(laps ?? [], easy)
        let isLabelled = steps != nil
        let exact = found.count
        if !isLabelled {
            found += fast(trace, easy).filter { f in !found.contains { min($0.end, f.end) > max($0.start, f.start) } }
                .map { ($0.start, $0.end, trace.metres($0.start, $0.end), false, false) }
        }
        found = found.filter { $0.end - $0.start >= 15 && $0.metres >= 60 }.sorted { $0.start < $1.start }
        found = clear(found, trace, easy)

        // A lit crossing or a downhill makes one or two of these on any run.
        let isTrack = a.sport == "track"
        guard found.count >= (isTrack ? 2 : isLabelled || exact >= 3 ? 3 : 4) else { return nil }

        var reps = found.enumerated().map { i, f in
            Rep(id: i, start: Double(f.start), seconds: Double(f.end - f.start), metres: f.metres, nominal: nil, isExact: f.isExact,
                isStride: false, speeds: slices(trace, f.start, f.end, f.metres))
        }
        for i in reps.indices.dropLast() {
            let gap = reps[i + 1].start - reps[i].end
            if gap <= 600 { reps[i].rest = max(0, gap) }
        }
        if let hr = by["heart_rate"] { heart(&reps, time, hr) }

        // Short and quick before the first real rep: strides.
        if let first = reps.firstIndex(where: { $0.metres >= 150 }), !found.allSatisfy(\.isTimed) {
            for i in 0..<first where reps[i].metres < 140 { reps[i].isStride = true }
        }
        // Among presses the pace alone adds no rep; nor is one short burst a rep of its own.
        let presses = reps.filter(\.isExact).count
        let all = reps
        reps = all.filter { r in
            r.isStride || r.isExact || (presses < 4 && (r.metres >= 140 || all.filter { abs($0.metres - r.metres) < 30 }.count >= 3))
        }
        let strides = reps.filter(\.isStride)
        var main = reps.filter { !$0.isStride }
        guard main.count >= 2 else { return nil }
        let isTimed = found.filter(\.isTimed).count * 2 > found.count
        let names = name(&main, isTimed: isTimed)
        var byName: [String: [Rep]] = [:]
        for (rep, label) in zip(main, names) { byName[label, default: []].append(rep) }
        let groups: [Group] = byName.map { group($0.key, $0.value, isTimed: isTimed) }
            .sorted { a, b in a.reps[0].metres == b.reps[0].metres ? a.label < b.label : a.reps[0].metres > b.reps[0].metres }

        var outline: [Double] = []
        for t in stride(from: 0, to: trace.count, by: 5) { outline.append(trace.mean(t, t + 5)) }
        return RepSession(title: title(names), reps: main, strides: strides, groups: groups, easy: easy, outline: outline,
                          length: Double(trace.count), basis: basis(main, isLabelled: isLabelled))
    }

    /// One speed for every second. A gap in the recording is standing still.
    static func trace(_ time: [Double?], _ speed: [Double?]) -> Trace? {
        let samples = zip(time, speed).compactMap { t, v in t.map { ($0, max(0, v ?? 0)) } }
        guard let end = samples.last?.0, end >= 300, end <= 6 * 3600 else { return nil }
        var out = [Double](repeating: 0, count: Int(end) + 1)
        for (i, s) in samples.enumerated() where s.0 >= 0 {
            let next = i + 1 < samples.count ? samples[i + 1].0 : s.0 + 1
            let from = Int(s.0), to = min(out.count, next - s.0 <= 15 ? max(from + 1, Int(next)) : from + 1)
            if from < to { for k in from..<to { out[k] = min(s.1, 12) } }
        }
        return Trace(out)
    }

    /// The pace most of the running was at.
    static func easyPace(_ t: Trace) -> Double? {
        var bins = [Int](repeating: 0, count: 70)
        for v in t.speed where v >= 2 && v < 7 { bins[Int((v * 10).rounded(.down))] += 1 }
        guard bins.reduce(0, +) >= 300 else { return nil }
        // The slowest of equals.
        var best = 20, most = -1
        for k in 20..<60 {
            let n = bins[k] + bins[k + 1] + bins[k + 2]
            if n > most { (best, most) = (k, n) }
        }
        return Double(best) / 10 + 0.15
    }

    /// Stretches well above the easy pace. One goes on until it is nearly back to it.
    static func fast(_ t: Trace, _ easy: Double) -> [(start: Int, end: Int)] {
        var out: [(Int, Int)] = [], i = 0
        while i < t.count {
            if t.speed[i] >= easy * 1.14 {
                var j = i + 1
                while j < t.count, t.speed[j] >= easy * 1.06 || t.mean(j, j + 5) >= easy * 1.1 { j += 1 }
                out.append((i, j))
                i = j
            }
            i += 1
        }
        return out
    }

    struct Lap {
        var start: Int
        var end: Int
        var metres: Double
        var trigger: String?
        var intensity: String?
        var speed: Double { metres / Double(max(1, end - start)) }
        var isAutomatic: Bool { trigger == nil || trigger == "distance" || trigger == "sessionEnd" }
    }

    /// The laps on the run's clock; nil when one has no time to place it by.
    static func timed(_ laps: [ActivityLap]) -> [Lap]? {
        var out: [Lap] = [], at = 0.0
        for l in laps {
            guard let s = l.elapsedS, let m = l.distanceM else { return nil }
            out.append(Lap(start: Int(at.rounded()), end: Int((at + s).rounded()), metres: m, trigger: l.lapTrigger, intensity: l.intensity))
            at += s
        }
        return out.isEmpty ? nil : out
    }

    typealias Found = (start: Int, end: Int, metres: Double, isExact: Bool, isTimed: Bool)

    /// The steps of a workout the watch was guiding, when its words fit the pace: every
    /// rest slower than the work around it. One missed press shifts all that follow.
    static func labelled(_ laps: [Lap]) -> [Found]? {
        func isRest(_ l: Lap) -> Bool { l.intensity == "rest" || l.intensity == "recovery" }
        func isWork(_ l: Lap) -> Bool { l.intensity == "active" || l.intensity == "interval" }
        guard laps.filter(isRest).count >= 2, laps.contains(where: isWork) else { return nil }
        var out: [Found] = [], open: Found?, rests: [Lap] = [], before: Double?
        for l in laps {
            if isWork(l) {
                // An automatic lap inside one step splits nothing.
                if let o = open { open = (o.start, l.end, o.metres + l.metres, true, false) } else { open = (l.start, l.end, l.metres, true, l.trigger == "time") }
            } else {
                if let o = open {
                    out.append(o)
                    before = o.metres / Double(max(1, o.end - o.start))
                }
                open = nil
                if isRest(l) {
                    if let before, l.speed >= before { return nil }
                    rests.append(l)
                }
            }
        }
        if let open { out.append(open) }
        return out.count >= 3 && rests.count >= 2 ? out : nil
    }

    /// Laps pressed around the fast parts, told by their pace beside their neighbours'.
    static func pressed(_ laps: [Lap], _ easy: Double) -> [Found] {
        guard laps.filter({ !$0.isAutomatic }).count >= 4 else { return [] }
        return laps.indices.compactMap { i in
            let l = laps[i], near = [i - 1, i + 1].filter(laps.indices.contains).map { laps[$0].speed }
            guard l.end - l.start >= 15, l.end - l.start <= 1_200, l.trigger != "sessionEnd", l.speed >= easy * 1.06,
                  let slow = near.min(), l.speed >= slow * 1.12 else { return nil }
            return (l.start, l.end, l.metres, true, l.trigger == "time")
        }
    }

    /// Without what only looked fast: near the easy pace, at the very start, or
    /// no quicker than what was run around it.
    static func clear(_ found: [Found], _ t: Trace, _ easy: Double) -> [Found] {
        let speeds = found.map { $0.metres / Double($0.end - $0.start) }.sorted()
        guard !speeds.isEmpty else { return [] }
        let top = speeds[Int(0.75 * Double(speeds.count - 1))]
        return found.filter { f in
            if f.isExact { return true }
            let v = f.metres / Double(f.end - f.start)
            return f.start >= 30 && v >= easy * 1.12 && v >= easy + 0.25 * (top - easy)
                && max(t.mean(f.start - 25, f.start - 5), t.mean(f.end + 5, f.end + 25)) <= v * 0.93
        }
    }

    static func slices(_ t: Trace, _ a: Int, _ b: Int, _ metres: Double) -> [Double?] {
        let n = max(2, min(80, Int((metres / 25).rounded()))), whole = t.metres(a, b)
        guard whole > 0 else { return [] }
        var out: [Double?] = [], k = a, from = a
        for i in 1...n {
            let goal = t.sum[a] + whole * Double(i) / Double(n)
            while k < b, t.sum[min(k, t.count)] < goal { k += 1 }
            out.append(k > from ? t.mean(from, k) : out.last ?? nil)
            from = k
        }
        return out
    }

    static func heart(_ reps: inout [Rep], _ time: [Double?], _ hr: [Double?]) {
        let beats = zip(time, hr).compactMap { t, h in t.flatMap { t in h.map { (t, $0) } } }
        for i in reps.indices {
            let r = reps[i]
            let peak = beats.filter { $0.0 >= r.start + r.seconds / 2 && $0.0 <= r.end + 10 }.map(\.1).max()
            reps[i].peakHr = peak
            // Only when the whole minute was rest.
            guard let peak, r.rest.map({ $0 >= 60 }) ?? true else { continue }
            let after = beats.filter { $0.0 >= r.end + 55 && $0.0 <= r.end + 65 }.map(\.1)
            if !after.isEmpty { reps[i].hrDrop = max(0, peak - after.reduce(0, +) / Double(after.count)) }
        }
    }

    // MARK: Naming them

    static let lengths = [100, 150, 200, 300, 400, 500, 600, 800, 1_000, 1_200, 1_500, 1_600, 2_000, 2_400, 3_000, 4_000, 5_000]
    static let times = [15, 20, 30, 45, 60, 75, 90, 120, 180, 240, 300, 360, 480, 600, 720, 900, 1_200]

    /// One name for the reps of about one size, by the middle one of them.
    static func name(_ reps: inout [Rep], isTimed: Bool) -> [String] {
        let sizes = reps.map { isTimed ? $0.seconds : $0.metres }
        var names = [String](repeating: "", count: reps.count)
        let order = sizes.indices.sorted { (sizes[$0], $0) < (sizes[$1], $1) }
        var from = 0
        for i in order.indices {
            // The next is a tenth or more longer, or the spread is a quarter by now: another size.
            if i + 1 < order.count, sizes[order[i + 1]] <= sizes[order[i]] * 1.12, sizes[order[i + 1]] <= sizes[order[from]] * 1.25 { continue }
            let same = Array(order[from...i]), middle = (sizes[same[(same.count - 1) / 2]] + sizes[same[same.count / 2]]) / 2
            let table = isTimed ? times : lengths
            let known = table.min { (a: Int, b: Int) -> Bool in abs(Double(a) - middle) < abs(Double(b) - middle) }!
            let fits = abs(Double(known) - middle) <= Double(known) * (isTimed ? 0.06 : 0.085)
            let label = fits ? (isTimed ? timeLabel(known) : lengthLabel(Double(known)))
                : isTimed ? "about \(EnduranceText.duration((middle / 5).rounded() * 5))" : "about \(lengthLabel((middle / 10).rounded() * 10))"
            for k in same {
                names[k] = label
                reps[k].nominal = fits ? known : nil
                reps[k].isTimed = isTimed
            }
            from = i + 1
        }
        return names
    }

    /// Metres whatever is chosen, as every track is (`DistanceUnit.track`).
    static func lengthLabel(_ m: Double) -> String { m >= 2_000 || m == 1_000 ? DistanceUnit.km.trimmedDistance(m, 1) : DistanceUnit.track(m) }

    static func timeLabel(_ s: Int) -> String { s < 60 ? "\(s) s" : s % 60 == 0 ? "\(s / 60) min" : EnduranceText.duration(Double(s)) }

    /// "4 × 200 m", "6 × (200 m, 400 m, 200 m)", "2 × 800 m, 2 × 400 m, 4 × 200 m".
    static func title(_ names: [String]) -> String {
        for size in 2..<max(3, names.count / 2 + 1) where size <= names.count / 2 && names.count % size == 0 {
            let unit = Array(names[0..<size])
            guard Set(unit).count > 1, names.indices.allSatisfy({ names[$0] == unit[$0 % size] }) else { continue }
            return "\(names.count / size) × (\(unit.joined(separator: ", ")))"
        }
        var runs: [(String, Int)] = []
        for n in names {
            if let last = runs.last, last.0 == n { runs[runs.count - 1].1 += 1 } else { runs.append((n, 1)) }
        }
        // Too mixed to read as a list: how many of each instead.
        if runs.count > 5 {
            runs = []
            for n in names { if let i = runs.firstIndex(where: { $0.0 == n }) { runs[i].1 += 1 } else { runs.append((n, 1)) } }
        }
        return runs.map { $0.1 == 1 ? $0.0 : "\($0.1) × \($0.0)" }.joined(separator: ", ")
    }

    /// "43 s", "1:29".
    public static func clock(_ s: Double) -> String { s < 60 ? "\(Int(s.rounded())) s" : EnduranceText.duration(s) }

    static func group(_ label: String, _ reps: [Rep], isTimed: Bool) -> Group {
        let pace = EnduranceText.pace(reps.map(\.metres).reduce(0, +) / reps.map(\.seconds).reduce(0, +)) ?? ""
        func span(_ v: [Double], _ word: (Double) -> String) -> String {
            let a = word(v.min()!), b = word(v.max()!)
            guard a != b else { return a }
            // "46 to 47 s": the unit once.
            let unit = a.split(separator: " ").last, isSame = a.contains(" ") && unit == b.split(separator: " ").last
            return "\(isSame ? String(a.split(separator: " ")[0]) : a) to \(b)"
        }
        let what = isTimed ? span(reps.map(\.metres)) { DistanceUnit.track(($0 / 5).rounded() * 5) } : span(reps.map(\.shownSeconds), clock)
        var trend: String?
        if reps.count >= 3, let first = reps.first, let last = reps.last {
            // Reps of no known length are compared over the first one's.
            let took = { (r: Rep) in r.isExact || r.nominal != nil ? r.shownSeconds : first.metres / r.speed }
            let change = took(last) - took(first)
            if !isTimed {
                trend = abs(change) < 1 ? "The last was as fast as the first."
                    : "The last was \(Int(abs(change).rounded())) s \(change > 0 ? "slower" : "faster") than the first."
            }
        }
        return Group(label: label, reps: reps, line: "\(what) · \(pace)", trend: trend)
    }

    static func basis(_ reps: [Rep], isLabelled: Bool) -> String {
        let exact = reps.filter(\.isExact).count
        if isLabelled { return "From the workout steps on your watch." }
        if exact == reps.count { return "Worked out from your pace, timed by your lap presses." }
        if exact == 0 { return "Worked out from your pace. Each time can be a few seconds off." }
        return "Worked out from your pace. \(exact) of \(reps.count) are timed by your lap presses; the others can be a few seconds off."
    }

    // MARK: Beside an earlier session

    /// "43 s on 14 Mar, 2 reps": the latest earlier session with reps of this length.
    public static func before(_ label: String, in earlier: [(day: String, session: RepSession)]) -> String? {
        for e in earlier {
            guard let g = e.session.groups.first(where: { $0.label == label }), g.reps[0].nominal != nil else { continue }
            return "\(e.day): \(g.line), \(g.reps.count) \(g.reps.count == 1 ? "rep" : "reps")"
        }
        return nil
    }
}
