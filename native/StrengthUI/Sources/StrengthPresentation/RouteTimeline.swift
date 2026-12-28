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
    /// The same ones in the same order at every moment, so they stand still under a moving finger.
    public var facts: [Fact]

    /// All of it in a sentence, for VoiceOver.
    public var spoken: String {
        ([title, clock.map { "\(elapsed), at \($0)" } ?? elapsed] + facts.map { "\($0.label) \($0.value == RouteTimeline.unknown ? "unknown" : $0.value)" })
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

    static let unknown = "–"

    /// Seconds from the start to the last sample.
    public let end: Double
    /// The heights on the same axis; empty where none were recorded.
    public let heights: [ChartPoint]
    public private(set) var legs: [Leg]

    private let route: RouteDrawing
    private let started: Date?
    private let timeZone: TimeZone
    private let skis: Bool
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
        // Long days are stored thinned out: a gap is several usual steps, and at least ten seconds.
        let steps = zip(time, time.dropFirst()).map { $1 - $0 }.sorted()
        reach = max(10, steps[steps.count / 2] * 3)
        legs = []
        if skis { legs = Self.legs(SkiDay.build(a, d, route: route, charts: charts), places: [:]) }
        // Without a single place there is nothing to mark on a map.
        guard stride(from: 0, through: 1, by: 0.01).contains(where: { place(at: $0 * last) != nil }) else { return nil }
    }

    private static func legs(_ day: SkiDay, places: [Int: SkiPlace]) -> [Leg] {
        day.rows.compactMap { row in row.span.map { Leg(id: row.id, kind: row.kind, span: $0, title: row.title(places[row.id])) } }
    }

    /// The same with the names of the runs and lifts, once the map has given them.
    public func named(_ day: SkiDay, _ places: [Int: SkiPlace]) -> RouteTimeline {
        var out = self
        out.legs = Self.legs(day, places: places)
        return out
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
            if metres.contains(where: { $0 != nil }) { facts.append(Fact(label: "Distance", value: here.map(EnduranceText.km) ?? Self.unknown, detail: nil)) }
            add("Pace", speed, 10) { $0 < 0.5 ? "Stopped" : EnduranceText.pace($0) }
        } else {
            add("Speed", speed, 3) { "\(EnduranceText.whole($0 * 3.6)) km/h" }
        }
        add("Heart rate", heart, 5) { "\(EnduranceText.whole($0)) bpm" }
        if altitude.contains(where: { $0 != nil }) {
            facts.append(Fact(label: "Height", value: between(altitude, t).map { "\(EnduranceText.whole($0)) m" } ?? Self.unknown, detail: nil))
        }
        if !grades.steps.isEmpty {
            facts.append(Fact(label: "Steepness", value: leg?.kind == .lift ? Self.unknown : here.flatMap(grade) ?? Self.unknown, detail: nil))
        }
        add("Power", power, 10) { "\(EnduranceText.whole($0)) W" }
        return RouteMoment(elapsed: EnduranceText.duration(t), clock: started.map { EnduranceText.clock($0.addingTimeInterval(t), timeZone) },
                           place: here.flatMap(route.point), title: leg?.title, facts: facts)
    }

    public func place(at t: Double) -> RouteDrawing.Point? { distance(at: t).flatMap(route.point) }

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

    private func distance(at t: Double) -> Double? { between(metres, t) }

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

    private func grade(_ metres: Double) -> String? {
        let steps = grades.steps
        var low = 0, high = steps.count
        while low < high {
            let mid = (low + high) / 2
            if steps[mid].metres < metres { low = mid + 1 } else { high = mid }
        }
        guard let i = [low - 1, low].filter(steps.indices.contains).min(by: { abs(steps[$0].metres - metres) < abs(steps[$1].metres - metres) }),
              abs(steps[i].metres - metres) <= GradeProfile.reach, let g = grades.grade(i) else { return nil }
        let percent = Int((g * 100).rounded())
        return percent == 0 ? "Flat" : "\(abs(percent))% \(percent > 0 ? "up" : "down")"
    }
}
