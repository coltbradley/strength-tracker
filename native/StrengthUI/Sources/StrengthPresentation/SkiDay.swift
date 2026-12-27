// A ski day's own page: how far down (and up, away from the lifts), how many runs, and each of them. What is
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
        [number.map { "Run \($0)" } ?? "Lift", place?.title, vertical].compactMap { $0 }.joined(separator: " · ")
    }

    /// The line under it, with the level in words where the sign alone does not say it.
    public func detail(_ place: SkiPlace?, _ signs: SkiSigns) -> String? {
        let level = place?.difficulty.flatMap { signs.says($0) ? $0.label : nil }
        let all = [level, detail].compactMap { $0 }
        return all.isEmpty ? nil : all.joined(separator: " · ")
    }

    public func spoken(_ place: SkiPlace?) -> String {
        [number.map { "Run \($0)" } ?? "Lift", place?.title, place?.difficulty?.label,
         vertical.map { "\($0) \(kind == .run ? "down" : "up")" }, detail].compactMap { $0 }.joined(separator: ", ")
    }
}

public struct SkiDay: Equatable, Sendable {
    /// The day's figures in the order they matter: descent at a resort; where
    /// the skier climbed for it, the climb and then the descent. Empty when
    /// nothing says how far down.
    public var headlines: [Fact]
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
        return SkiDay(headlines: headlines(a, d, legs), facts: facts(a, d.skiLegs == nil ? nil : legs), rows: rows,
                      profile: charts.first { $0.kind == .elevation && !$0.points.isEmpty })
    }

    /// Backcountry, by the watch's own name for the activity.
    static func isBackcountry(_ a: Activity) -> Bool {
        let raw = (a.sportRaw ?? "").lowercased().filter(\.isLetter)
        return a.sport == "ski" && ["backcountry", "skitour", "skimo", "skimountaineering"].contains { raw.contains($0) }
    }

    /// "↓3,214 m", or "↑1,210 m ↓1,240 m" where the skier climbed for it.
    static func short(_ a: Activity) -> String? {
        let down = a.descentM.map { "↓\(EnduranceText.whole($0)) m" }
        guard isBackcountry(a) else { return down }
        return [a.ascentM.map { "↑\(EnduranceText.whole($0)) m" } ?? "↑ unknown", down ?? "↓ unknown"].joined(separator: " ")
    }

    private static func headlines(_ a: Activity, _ d: ActivityDetail, _ legs: [(SkiKind, SkiLeg)]) -> [Fact] {
        let down = descent(a, d, legs)
        guard isBackcountry(a) else { return down.map { [$0] } ?? [] }
        let climb = a.ascentM.map { ($0, nil as String?) } ?? d.descent?.computedAscentM.map { ($0, "from altitude, smoothed") }
        return [
            Fact(label: "Total climb", value: climb.map { "\(EnduranceText.whole($0.0)) m" } ?? "Unknown", detail: climb?.1),
            down ?? Fact(label: "Total descent", value: "Unknown", detail: nil),
        ]
    }

    /// The source's own figure, as in the list; else the one from the altitude;
    /// else the runs added up, when every one of them is known.
    private static func descent(_ a: Activity, _ d: ActivityDetail, _ legs: [(SkiKind, SkiLeg)]) -> Fact? {
        let label = "Total descent"
        if let m = a.descentM { return Fact(label: label, value: "\(EnduranceText.whole(m)) m", detail: nil) }
        if let m = d.descent?.computedDescentM { return Fact(label: label, value: "\(EnduranceText.whole(m)) m", detail: "from altitude, smoothed") }
        return sum(legs, .run, \.verticalM).map { Fact(label: label, value: "\(EnduranceText.whole($0)) m", detail: "your runs added up") }
    }

    /// `found` is nil when the server has not looked for runs, and then nothing
    /// is said of them. How many there are depends on who looked: the watch, or
    /// the heights. So they are found, never simply counted.
    private static func facts(_ a: Activity, _ found: [(SkiKind, SkiLeg)]?) -> [Fact] {
        let legs = found ?? [], runs = legs.count { $0.0 == .run }, lifts = legs.count - runs
        let ridden = lifts == 0 ? nil : "\(lifts) \(lifts == 1 ? "lift" : "lifts")"
        var out: [Fact] = []
        if found != nil {
            out.append(runs == 0
                ? Fact(label: "Runs", value: "No runs found", detail: ridden)
                : Fact(label: "Runs found", value: "\(runs)", detail: ["by the watch or by height", ridden].compactMap { $0 }.joined(separator: " · ")))
        }
        if let s = sum(legs, .run, seconds) { out.append(Fact(label: "Skiing", value: EnduranceText.duration(s), detail: nil)) }
        if let s = sum(legs, .lift, seconds) { out.append(Fact(label: "On lifts", value: EnduranceText.duration(s), detail: nil)) }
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
