// One moment of a recorded route: where the athlete was and what the watch read
// there, for the playhead under every map. A figure the watch does not have at a
// moment is a dash, never a zero and never the neighbour's.

import Foundation
import StrengthReads

public struct RouteMoment: Equatable, Sendable {
    /// "1:12:00", since the start.
    public var elapsed: String
    /// "08:24", where the day has a start.
    public var clock: String?
    /// nil across a gap in the GPS and inside the trimmed ends.
    public var place: RouteDrawing.Point?
    /// "Run 5 · Drop Stone" on a ski day.
    public var title: String?
    /// Set where the same ground was gone over more than once.
    public var pass: RoutePass?
    /// The same ones in the same order at every moment, so they stand still under a moving finger.
    public var facts: [Fact]

    /// Under the time: "Run 5 · Drop Stone · 2nd of 3 times here".
    public var line: String? {
        let parts = [title, pass?.words].compactMap { $0 }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// All of it in a sentence, for VoiceOver.
    public var spoken: String {
        ([title, pass?.words, clock.map { "\(elapsed), at \($0)" } ?? elapsed] + facts.map { "\($0.label) \($0.value == RouteTimeline.unknown ? "unknown" : $0.value)" })
            .compactMap { $0 }.joined(separator: ", ")
    }
}

public struct RouteTimeline: Equatable, Sendable {
    /// A run, lift or climb of a ski day.
    public struct Leg: Equatable, Sendable, Identifiable {
        public var id: Int
        public var kind: SkiKind
        public var span: ClosedRange<Double>
        public var title: String
    }

    /// A moment worth going to.
    public struct Highlight: Equatable, Sendable, Identifiable {
        public var id: String { label }
        public var label: String
        public var value: String
        public var symbol: String
        public var at: Double
    }

    /// A line under the heights, on the same time.
    public struct Track: Equatable, Sendable, Identifiable {
        public var id: String { label }
        /// As the moment's facts call it.
        public var label: String
        /// Higher is faster, or a faster heart.
        public var points: [ChartPoint]
    }

    static let unknown = "–"

    /// Seconds from the start to the last sample.
    public let end: Double
    /// The heights on the same axis; empty where none were recorded.
    public let heights: [ChartPoint]
    /// Pace, or speed on a ski day, then heart rate; only what was recorded.
    public let tracks: [Track]
    public private(set) var legs: [Leg]
    public private(set) var highlights: [Highlight] = []

    let route: RouteDrawing
    /// The older run beside this one, when one was picked.
    public internal(set) var rival: Rival?
    private let started: Date?
    private let timeZone: TimeZone
    public let skis: Bool
    private let grades: GradeProfile
    /// Samples with a time, in order; each channel has one value for each.
    private let time: [Double]
    private let metres: [Double?]
    private let speed: [Double?], heart: [Double?], altitude: [Double?], power: [Double?]
    /// Further than this from any sample there is a gap in the recording.
    private let reach: Double

    init?(_ a: Activity, _ d: ActivityDetail, route: RouteDrawing, charts: [ChannelChart], timeZone: TimeZone) {
        guard let times = d.streams.first(where: { $0.channel == "time" })?.samples else { return nil }
        var kept: [Int] = [], last = -1.0
        for (i, t) in times.enumerated() {
            if let t, t.isFinite, t >= 0, t > last {
                kept.append(i)
                last = t
            }
        }
        guard kept.count > 1, last > 0 else { return nil }
        func channel(_ name: String) -> [Double?] {
            let samples = d.streams.first { $0.channel == name }?.samples ?? []
            return kept.map { i in samples.indices.contains(i) ? samples[i].flatMap { $0.isFinite ? $0 : nil } : nil }
        }
        self.route = route
        self.timeZone = timeZone
        end = last
        started = Dates.instant(a.startedAt)
        skis = a.sport == "ski"
        time = kept.map { times[$0]! }
        let walked = RunDistance(d.streams, distanceM: a.distanceM)?.metres ?? []
        metres = kept.map { walked.indices.contains($0) ? walked[$0] : nil }
        let recorded = channel("speed")
        speed = recorded.contains { $0 != nil } ? recorded : Self.speed(time, metres)
        heart = channel("heart_rate")
        altitude = channel("altitude")
        power = channel("power")
        grades = GradeProfile(d.streams, distanceM: a.distanceM)
        heights = charts.first { $0.kind == .elevation }?.points ?? []
        tracks = [(ChannelChart.Kind.pace, a.sport == "ski" ? "Speed" : "Pace"), (.heartRate, "Heart rate")].compactMap { kind, label in
            charts.first { $0.kind == kind && !$0.points.isEmpty }.map { Track(label: label, points: $0.points) }
        }
        // Long days are stored thinned out: a gap is several usual steps, and at least ten seconds.
        let steps = zip(time, time.dropFirst()).map { $1 - $0 }.sorted()
        reach = max(10, steps[steps.count / 2] * 3)
        legs = []
        if skis { legs = Self.legs(SkiDay.build(a, d, route: route, charts: charts), places: [:]) }
        // Without a single place there is nothing to mark on a map.
        guard stride(from: 0, through: 1, by: 0.01).contains(where: { place(at: $0 * last) != nil }) else { return nil }
        highlights = found()
    }

    private static func legs(_ day: SkiDay, places: [Int: SkiPlace]) -> [Leg] {
        day.rows.compactMap { row in row.span.map { Leg(id: row.id, kind: row.kind, span: $0, title: row.title(places[row.id])) } }
    }

    /// The same with the names of the runs and lifts, once the map has given them.
    public func named(_ day: SkiDay, _ places: [Int: SkiPlace]) -> RouteTimeline {
        var out = self
        out.legs = Self.legs(day, places: places)
        out.highlights = out.found()
        return out
    }

    /// Where an arrow key takes the playhead: a hundredth of the way, or a tenth.
    public func step(from t: Double?, back: Bool, far: Bool) -> Double {
        guard let t else { return back ? end : 0 }
        return min(end, max(0, t + end / (far ? 10 : 100) * (back ? -1 : 1)))
    }

    public func leg(at t: Double) -> Leg? { legs.first { $0.span.contains(t) } }

    public func moment(at t: Double) -> RouteMoment {
        let t = min(max(0, t), end), leg = leg(at: t), here = distance(at: t)
        var facts: [Fact] = []
        func add(_ label: String, _ samples: [Double?], _ within: Double, _ text: (Double) -> String?) {
            guard samples.contains(where: { $0 != nil }) else { return }
            facts.append(Fact(label: label, value: mean(samples, t, within).flatMap(text) ?? Self.unknown, detail: nil))
        }
        // Distance on a ski day is partly lifts, and pace means nothing there.
        if !skis {
            if metres.contains(where: { $0 != nil }) { facts.append(Fact(label: "Distance", value: here.map(EnduranceText.distance) ?? Self.unknown, detail: nil)) }
            add("Pace", speed, 10) { $0 < 0.5 ? "Stopped" : EnduranceText.pace($0) }
        } else {
            add("Speed", speed, 3, EnduranceText.speed)
        }
        add("Heart rate", heart, 5) { "\(EnduranceText.whole($0)) bpm" }
        if altitude.contains(where: { $0 != nil }) {
            facts.append(Fact(label: "Height", value: between(altitude, t).map(EnduranceText.height) ?? Self.unknown, detail: nil))
        }
        if !grades.steps.isEmpty {
            facts.append(Fact(label: "Steepness", value: leg?.kind == .lift ? Self.unknown : here.flatMap(grade) ?? Self.unknown, detail: nil))
        }
        add("Power", power, 10) { "\(EnduranceText.whole($0)) W" }
        if let rivalFact { facts.append(rivalFact(t)) }
        return RouteMoment(elapsed: EnduranceText.duration(t), clock: started.map { EnduranceText.clock($0.addingTimeInterval(t), timeZone) },
                           place: here.flatMap(route.point), title: leg?.title, pass: here.flatMap(route.pass), facts: facts)
    }

    public func place(at t: Double) -> RouteDrawing.Point? { distance(at: t).flatMap(route.point) }

    /// Where every sample was; nil where that is not known.
    func places() -> [(t: Double, at: RouteDrawing.Point?)] { time.map { ($0, place(at: $0)) } }

    // MARK: between samples

    /// The first sample at or after `t`.
    private func index(_ t: Double) -> Int {
        var low = 0, high = time.count
        while low < high {
            let mid = (low + high) / 2
            if time[mid] < t { low = mid + 1 } else { high = mid }
        }
        return low
    }

    func distance(at t: Double) -> Double? { between(metres, t) }

    /// On the straight line between the samples before and after `t`; nil across a gap.
    private func between(_ samples: [Double?], _ t: Double) -> Double? {
        let i = index(t)
        // Samples without a value are passed over, as long as it is not far.
        var after: Int?, before: Int?, j = i
        while j < time.count, time[j] - t <= reach, after == nil {
            if samples[j] != nil { after = j }
            j += 1
        }
        if let after, time[after] == t { return samples[after] }
        j = i - 1
        while j >= 0, t - time[j] <= reach, before == nil {
            if samples[j] != nil { before = j }
            j -= 1
        }
        guard let after, let before, let a = samples[before], let b = samples[after] else {
            // Up to the very ends, where there is a sample on one side only.
            return [after, before].compactMap { $0 }.first { abs(time[$0] - t) <= 1 }.flatMap { samples[$0] }
        }
        return a + (b - a) * (t - time[before]) / (time[after] - time[before])
    }

    /// For a file with distances and no speeds: how far in the ten seconds or so around each sample.
    private static func speed(_ time: [Double], _ metres: [Double?]) -> [Double?] {
        time.indices.map { i in
            var a = i, b = i
            while a > 0, time[i] - time[a] < 5 { a -= 1 }
            while b + 1 < time.count, time[b] - time[i] < 5 { b += 1 }
            guard let from = metres[a], let to = metres[b], time[b] > time[a], time[b] - time[a] <= 60 else { return nil }
            return max(0, (to - from) / (time[b] - time[a]))
        }
    }

    /// The mean of the samples around `t`, or the nearest one of a thinned out day.
    private func mean(_ samples: [Double?], _ t: Double, _ within: Double) -> Double? {
        var sum = 0.0, n = 0.0, nearest: (away: Double, value: Double)?
        var i = index(t - max(within, reach))
        while i < time.count, time[i] <= t + max(within, reach) {
            if let v = samples[i] {
                let away = abs(time[i] - t)
                if away <= within {
                    sum += v
                    n += 1
                }
                if nearest == nil || away < nearest!.away { nearest = (away, v) }
            }
            i += 1
        }
        return n > 0 ? sum / n : nearest?.value
    }

    func speed(at t: Double) -> Double? { mean(speed, t, skis ? 3 : 10) }
    func heart(at t: Double) -> Double? { mean(heart, t, 5) }

    /// A value at every sample whose place is known; none on a lift.
    func along(_ value: (Double, Double) -> Double?) -> [(metres: Double, value: Double?)] {
        var out: [(metres: Double, value: Double?)] = [], leg = 0
        let lifts = legs.filter { $0.kind == .lift }.map(\.span)
        for i in time.indices {
            guard let m = metres[i] else { continue }
            while leg < lifts.count, lifts[leg].upperBound < time[i] { leg += 1 }
            let rides = leg < lifts.count && lifts[leg].contains(time[i])
            // Across a gap nothing is known, though both ends are.
            if i > 0, time[i] - time[i - 1] > reach { out.append((m, nil)) }
            out.append((m, rides ? nil : value(time[i], m)))
        }
        return out
    }

    // MARK: highlights

    private func found() -> [Highlight] {
        var out: [Highlight] = []
        let lifts = legs.filter { $0.kind == .lift }.map(\.span)
        /// The best moment that has a place on the map, off the lifts.
        func best(_ value: (Int) -> Double?) -> (t: Double, value: Double)? {
            var all: [(t: Double, value: Double)] = []
            for i in time.indices {
                if let v = value(i) { all.append((time[i], v)) }
            }
            return all.sorted { $0.value > $1.value }.first { b in !lifts.contains { $0.contains(b.t) } && place(at: b.t) != nil }
        }
        if skis {
            if let b = best({ self.mean(speed, time[$0], 3) }), b.value > 2 { out.append(Highlight(label: "Fastest", value: EnduranceText.speed(b.value), symbol: "hare", at: b.t)) }
            if let b = best({ metres[$0].flatMap(self.slope).map { -$0 } }), b.value >= 0.05 { out.append(Highlight(label: "Steepest", value: "\(Int((b.value * 100).rounded()))% down", symbol: "arrow.down.right", at: b.t)) }
            let runs = legs.filter { $0.kind == .run }.compactMap { l -> (Leg, Double)? in
                guard let a = between(altitude, l.span.lowerBound), let b = between(altitude, l.span.upperBound), a > b else { return nil }
                return (l, a - b)
            }
            if runs.count > 1, let long = runs.max(by: { $0.1 < $1.1 }) {
                out.append(Highlight(label: "Biggest run", value: "\(EnduranceText.height(long.1)) down", symbol: "mountain.2", at: long.0.span.lowerBound))
            }
        } else {
            // Over a whole minute: a single sample of a watch is easily wrong.
            let minute = best { i in
                let t = self.time[i]
                guard let a = self.between(self.metres, t - 30), let b = self.between(self.metres, t + 30) else { return nil }
                return (b - a) / 60
            }
            if let minute, let pace = EnduranceText.pace(minute.value) { out.append(Highlight(label: "Fastest minute", value: pace, symbol: "hare", at: minute.t)) }
            if let b = best({ metres[$0].flatMap(self.slope) }), b.value >= 0.05 { out.append(Highlight(label: "Steepest climb", value: "\(Int((b.value * 100).rounded()))% up", symbol: "arrow.up.right", at: b.t)) }
            if let climb = grades.climbs().max(by: { $0.gain < $1.gain }), let i = time.indices.first(where: { i in
                // From where it is on the map, when it began in the part that is left out.
                metres[i].map { $0 >= climb.from && $0 <= climb.to } == true && place(at: time[i]) != nil
            }) {
                out.append(Highlight(label: "Biggest climb", value: "\(EnduranceText.height(climb.gain)) up", symbol: "mountain.2", at: time[i]))
            }
        }
        if let b = best({ self.mean(heart, time[$0], 5) }) { out.append(Highlight(label: "Highest heart rate", value: "\(EnduranceText.whole(b.value)) bpm", symbol: "heart", at: b.t)) }
        if let low = heights.map(\.value).min(), let b = best({ altitude[$0] }), b.value - low >= 20 {
            out.append(Highlight(label: "Highest point", value: EnduranceText.height(b.value), symbol: "flag", at: b.t))
        }
        return out
    }

    private func grade(_ metres: Double) -> String? {
        guard let g = slope(at: metres) else { return nil }
        let percent = Int((g * 100).rounded())
        return percent == 0 ? "Flat" : "\(abs(percent))% \(percent > 0 ? "up" : "down")"
    }

    /// Rise over distance, over about 100 m.
    func slope(at metres: Double) -> Double? {
        let steps = grades.steps
        var low = 0, high = steps.count
        while low < high {
            let mid = (low + high) / 2
            if steps[mid].metres < metres { low = mid + 1 } else { high = mid }
        }
        guard let i = [low - 1, low].filter(steps.indices.contains).min(by: { abs(steps[$0].metres - metres) < abs(steps[$1].metres - metres) }),
              abs(steps[i].metres - metres) <= GradeProfile.reach, let g = grades.grade(i) else { return nil }
        return g
    }
}
