// A ski day's own page: how far down, how many runs, and each of them. What is
// not known is left out, never shown as zero. Skiing is not running: nothing
// here has a pace, a distance on foot or a running zone.

import Foundation
import StrengthReads

/// One run or lift in the list.
public struct SkiRow: Identifiable, Equatable, Sendable {
    /// The leg's index in the day, as on the route (`RouteLeg`).
    public var id: Int
    public var kind: SkiKind
    /// Runs are counted from 1; a lift has no number.
    public var number: Int?
    /// "564 m".
    public var vertical: String?
    /// "3:20 · 1.6 km · top 57 km/h".
    public var detail: String?
    /// Seconds since the start of the day.
    public var span: ClosedRange<Double>?
    /// It has a place on the route, so it can be brought out there.
    public var isPlaced: Bool

    /// "Run 4 · Iron Horse · 564 m", or "Lift · 440 m" with no name for it.
    public func title(_ place: SkiPlace?) -> String {
        [number.map { "Run \($0)" } ?? "Lift", place?.name, vertical].compactMap { $0 }.joined(separator: " · ")
    }

    public func spoken(_ place: SkiPlace?) -> String {
        [number.map { "Run \($0)" } ?? "Lift", place?.name, place?.difficulty?.label,
         vertical.map { "\($0) \(kind == .run ? "down" : "up")" }, detail].compactMap { $0 }.joined(separator: ", ")
    }
}

public struct SkiDay: Equatable, Sendable {
    /// The day's total descent, or nil when nothing says.
    public var headline: Fact?
    public var facts: [Fact]
    /// Runs and the lifts between them, in order. Empty when the server has not
    /// told them apart.
    public var rows: [SkiRow]
    /// The day's heights on the chart's time axis.
    public var profile: ChannelChart?

    /// How high the skier was at a moment of the chart; nil where that is not known.
    public func height(at t: Double, of end: Double) -> String? {
        guard let p = profile?.points.min(by: { abs($0.t - t) < abs($1.t - t) }),
              abs(p.t - t) <= end / Double(ActivityCharts.maxPoints) * 2 else { return nil }
        return "\(EnduranceText.duration(p.t)) · \(EnduranceText.whole(p.value)) m"
    }

    static func build(_ a: Activity, _ d: ActivityDetail, route: RouteDrawing?, charts: [ChannelChart]) -> SkiDay {
        let legs = (d.skiLegs ?? []).sorted { $0.legIndex < $1.legIndex }.compactMap { leg in SkiKind(rawValue: leg.kind).map { ($0, leg) } }
        let start = Dates.instant(a.startedAt), placed = Set((route?.legs ?? []).map(\.id))
        var number = 0
        let rows = legs.map { kind, leg -> SkiRow in
            if kind == .run { number += 1 }
            let from = Dates.instant(leg.startedAt), to = leg.endedAt.flatMap(Dates.instant)
            var span: ClosedRange<Double>?
            if let start, let from, let to, to > from { span = from.timeIntervalSince(start)...to.timeIntervalSince(start) }
            let detail = [
                seconds(leg).map(EnduranceText.duration),
                kind == .run ? leg.distanceM.map(EnduranceText.km) : nil,
                kind == .run ? leg.maxSpeedMps.map { "top \(speed($0))" } : nil,
            ].compactMap { $0 }
            return SkiRow(id: leg.legIndex, kind: kind, number: kind == .run ? number : nil,
                          vertical: leg.verticalM.map { "\(EnduranceText.whole($0)) m" },
                          detail: detail.isEmpty ? nil : detail.joined(separator: " · "), span: span, isPlaced: placed.contains(leg.legIndex))
        }
        return SkiDay(headline: descent(a, d, legs), facts: facts(a, legs), rows: rows,
                      profile: charts.first { $0.kind == .elevation && !$0.points.isEmpty })
    }

    /// The source's own figure, as in the list; else the one from the altitude;
    /// else the runs added up, when every one of them is known.
    private static func descent(_ a: Activity, _ d: ActivityDetail, _ legs: [(SkiKind, SkiLeg)]) -> Fact? {
        let label = "Total descent"
        if let m = a.descentM { return Fact(label: label, value: "\(EnduranceText.whole(m)) m", detail: nil) }
        if let m = d.descent?.computedDescentM { return Fact(label: label, value: "\(EnduranceText.whole(m)) m", detail: "from altitude, smoothed") }
        return sum(legs, .run, \.verticalM).map { Fact(label: label, value: "\(EnduranceText.whole($0)) m", detail: "your runs added up") }
    }

    private static func facts(_ a: Activity, _ legs: [(SkiKind, SkiLeg)]) -> [Fact] {
        let runs = legs.filter { $0.0 == .run }.map(\.1), lifts = legs.count - runs.count
        var out: [Fact] = []
        if !legs.isEmpty {
            out.append(Fact(label: "Runs", value: "\(runs.count)", detail: lifts == 0 ? nil : "\(lifts) \(lifts == 1 ? "lift" : "lifts")"))
        }
        if let s = sum(legs, .run, seconds) { out.append(Fact(label: "Skiing", value: EnduranceText.duration(s), detail: nil)) }
        if let s = sum(legs, .lift, seconds) { out.append(Fact(label: "On lifts", value: EnduranceText.duration(s), detail: nil)) }
        let speeds = runs.compactMap(\.maxSpeedMps)
        if let top = speeds.max() {
            let without = runs.count - speeds.count
            out.append(Fact(label: "Top speed", value: speed(top), detail: without == 0 ? nil : "not known for \(without) \(without == 1 ? "run" : "runs")"))
        }
        if let s = a.elapsedS { out.append(Fact(label: "Start to finish", value: EnduranceText.duration(s), detail: nil)) }
        if let hr = a.avgHr {
            out.append(Fact(label: "Heart rate", value: "\(EnduranceText.whole(hr)) bpm avg", detail: a.maxHr.map { "max \(EnduranceText.whole($0))" }))
        }
        return out
    }

    /// nil when there is none of the kind, or one whose value is not known: a
    /// part of the sum would read as all of it.
    private static func sum(_ legs: [(SkiKind, SkiLeg)], _ kind: SkiKind, _ value: (SkiLeg) -> Double?) -> Double? {
        let mine = legs.filter { $0.0 == kind }.map { value($0.1) }
        guard !mine.isEmpty, !mine.contains(where: { $0 == nil }) else { return nil }
        return mine.reduce(0) { $0 + ($1 ?? 0) }
    }

    private static func seconds(_ leg: SkiLeg) -> Double? {
        guard let from = Dates.instant(leg.startedAt), let to = leg.endedAt.flatMap(Dates.instant), to > from else { return nil }
        return to.timeIntervalSince(from)
    }

    private static func speed(_ metresPerSecond: Double) -> String { "\(EnduranceText.whole(metresPerSecond * 3.6)) km/h" }
}
