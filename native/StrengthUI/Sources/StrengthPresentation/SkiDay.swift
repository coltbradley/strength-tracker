// A ski day's own page: how far down (and up, away from the lifts), how many runs, and each of them. What is
// not known is left out, never shown as zero. Skiing is not running: nothing
// here has a pace, a distance on foot or a running zone.

import Foundation
import StrengthReads

/// One run, lift or climb in the list.
public struct SkiRow: Identifiable, Equatable, Sendable {
    /// The leg's index in the day, as on the route (`RouteLeg`).
    public var id: Int
    public var kind: SkiKind
    /// Runs and climbs are each counted from 1; a lift has no number.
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
        [name, place?.title, vertical].compactMap { $0 }.joined(separator: " · ")
    }

    private var name: String {
        let kind = switch kind { case .run: "Run"; case .lift: "Lift"; case .climb: "Climb" }
        return number.map { "\(kind) \($0)" } ?? kind
    }

    /// The line under it, with the level in words where the sign alone does not say it.
    public func detail(_ place: SkiPlace?, _ signs: SkiSigns) -> String? {
        let level = place?.difficulty.flatMap { signs.says($0) ? $0.label : nil }
        let all = [level, detail].compactMap { $0 }
        return all.isEmpty ? nil : all.joined(separator: " · ")
    }

    public func spoken(_ place: SkiPlace?) -> String {
        [name, place?.title, place?.difficulty?.label,
         vertical.map { "\($0) \(kind == .run ? "down" : "up")" }, detail].compactMap { $0 }.joined(separator: ", ")
    }
}

public struct SkiDay: Equatable, Sendable {
    /// The day's figures in the order they matter: descent at a resort; where
    /// the skier climbed for it, the climb and then the descent. Empty when
    /// nothing says how far down.
    public var headlines: [Fact]
    public var facts: [Fact]
    /// Runs and the lifts and climbs between them, in order. Empty when the server has not
    /// told them apart.
    public var rows: [SkiRow]
    /// The day's heights on the chart's time axis.
    public var profile: ChannelChart?

    /// "Runs and lifts", of what there is.
    public var listTitle: String {
        let names = [(SkiKind.run, "runs"), (.lift, "lifts"), (.climb, "climbs")].filter { k in rows.contains { $0.kind == k.0 } }.map(\.1)
        let all = names.count < 3 ? names.joined(separator: " and ") : "\(names[0]), \(names[1]) and \(names[2])"
        return all.prefix(1).uppercased() + all.dropFirst()
    }

    /// How high the skier was at a moment of the chart; nil where that is not known.
    public func height(at t: Double, of end: Double) -> String? {
        guard let p = profile?.points.min(by: { abs($0.t - t) < abs($1.t - t) }),
              abs(p.t - t) <= end / Double(ActivityCharts.maxPoints) * 2 else { return nil }
        return "\(EnduranceText.duration(p.t)) · \(EnduranceText.height(p.value))"
    }

    static func build(_ a: Activity, _ d: ActivityDetail, route: RouteDrawing?, charts: [ChannelChart]) -> SkiDay {
        let legs = (d.skiLegs ?? []).sorted { $0.legIndex < $1.legIndex }.compactMap { leg in SkiKind(rawValue: leg.kind).map { ($0, leg) } }
        let start = Dates.instant(a.startedAt), placed = Set((route?.legs ?? []).map(\.id))
        var numbers: [SkiKind: Int] = [:]
        let rows = legs.map { kind, leg -> SkiRow in
            if kind != .lift { numbers[kind, default: 0] += 1 }
            let from = Dates.instant(leg.startedAt), to = leg.endedAt.flatMap(Dates.instant)
            var span: ClosedRange<Double>?
            if let start, let from, let to, to > from { span = from.timeIntervalSince(start)...to.timeIntervalSince(start) }
            let detail = [
                seconds(leg).map(EnduranceText.duration),
                kind != .lift ? leg.distanceM.map(EnduranceText.distance) : nil,
                kind == .run ? leg.maxSpeedMps.map { "top \(EnduranceText.speed($0))" } : nil,
            ].compactMap { $0 }
            return SkiRow(id: leg.legIndex, kind: kind, number: numbers[kind],
                          vertical: leg.verticalM.map(EnduranceText.height),
                          detail: detail.isEmpty ? nil : detail.joined(separator: " · "), span: span, isPlaced: placed.contains(leg.legIndex))
        }
        let figures = a.ski.map(Figures.init) ?? derived(a, d, d.skiLegs == nil ? nil : legs)
        return SkiDay(headlines: headlines(a, figures), facts: facts(a, figures), rows: rows,
                      profile: charts.first { $0.kind == .elevation && !$0.points.isEmpty })
    }

    /// Backcountry, by the watch's own name for the activity.
    static func isBackcountry(_ a: Activity) -> Bool {
        let raw = (a.sportRaw ?? "").lowercased().filter(\.isLetter)
        return a.sport == "ski" && ["backcountry", "skitour", "skimo", "skimountaineering"].contains { raw.contains($0) }
    }

    /// The skier climbed for the descent: the watch calls it backcountry, or
    /// there were climbs and no lift.
    static func isTouring(_ a: Activity) -> Bool {
        isBackcountry(a) || (a.ski?.climbs ?? 0) > 0 && a.ski?.lifts == 0
    }

    /// "↓3,214 m", or "↑1,210 m ↓1,240 m" where the skier climbed for it. The
    /// activity's own climb may be a lift's, so it stands in only for a server
    /// without the day's figures.
    static func short(_ a: Activity) -> String? {
        let down = down(a).map { "↓\(EnduranceText.height($0))" }
        guard isTouring(a) else { return down }
        let up = up(a).map { "↑\(EnduranceText.height($0))" }
        return [up ?? "↑ unknown", down ?? "↓ unknown"].joined(separator: " ")
    }

    /// Metres down; nil is unknown.
    static func down(_ a: Activity) -> Double? { a.ski == nil ? a.descentM : a.ski?.descentM }
    /// Metres up on a touring day; nil is unknown. A resort's lifts can be in it.
    static func up(_ a: Activity) -> Double? { a.ski == nil ? a.ascentM : a.ski?.ascentM }

    /// The day in numbers. nil is unknown, never zero.
    fileprivate struct Figures {
        var down: (metres: Double, source: String?)?
        var up: (metres: Double, source: String?)?
        var runs: Int?, lifts: Int?, climbs: Int?
        var skiing: Double?, riding: Double?, climbing: Double?
        var top: Double?
    }

    /// What a film of the day counts: the figures of its page.
    static func filmed(_ a: Activity, _ d: ActivityDetail) -> [RunCard.Figure] {
        let f = a.ski.map(Figures.init) ?? derived(a, d, d.skiLegs.map { $0.compactMap { leg in SkiKind(rawValue: leg.kind).map { ($0, leg) } } })
        let down = f.down.map { RunCard.Figure(.descended, $0.metres) }
        if isTouring(a) { return [f.up.map { RunCard.Figure(.climbed, $0.metres) }, down].compactMap { $0 } }
        return [down, f.runs.flatMap { $0 > 0 ? RunCard.Figure(.runs, Double($0)) : nil }].compactMap { $0 }
    }

    private static func headlines(_ a: Activity, _ f: Figures) -> [Fact] {
        let down = f.down.map { Fact(label: "Total descent", value: EnduranceText.height($0.metres), detail: $0.source) }
        guard isTouring(a) else { return down.map { [$0] } ?? [] }
        return [
            Fact(label: "Total climb", value: f.up.map { EnduranceText.height($0.metres) } ?? "Unknown", detail: f.up?.source),
            down ?? Fact(label: "Total descent", value: "Unknown", detail: nil),
        ]
    }

    /// For a server without the day's figures: the source's own, as in the
    /// list; else the one from the altitude; else the runs added up, when every
    /// one of them is known. `found` is nil when nobody looked for runs.
    private static func derived(_ a: Activity, _ d: ActivityDetail, _ found: [(SkiKind, SkiLeg)]?) -> Figures {
        let legs = found ?? []
        func count(_ kind: SkiKind) -> Int? { found.map { $0.count { $0.0 == kind } } }
        let smoothed = "from altitude, smoothed"
        return Figures(
            down: a.descentM.map { ($0, nil) } ?? d.descent?.computedDescentM.map { ($0, smoothed) } ?? sum(legs, .run, \.verticalM).map { ($0, "your runs added up") },
            up: a.ascentM.map { ($0, nil) } ?? d.descent?.computedAscentM.map { ($0, smoothed) },
            runs: count(.run), lifts: count(.lift), climbs: count(.climb),
            skiing: sum(legs, .run, seconds), riding: sum(legs, .lift, seconds), climbing: sum(legs, .climb, seconds)
        )
    }

    /// Nothing is said of runs nobody looked for. How many there are depends on
    /// who looked: the watch, or the heights. So they are found, never simply counted.
    private static func facts(_ a: Activity, _ f: Figures) -> [Fact] {
        func some(_ n: Int?, _ one: String) -> String? { n.flatMap { $0 == 0 ? nil : "\($0) \(one)\($0 == 1 ? "" : "s")" } }
        func joined(_ parts: [String?]) -> String? {
            let all = parts.compactMap { $0 }
            return all.isEmpty ? nil : all.joined(separator: " · ")
        }
        let others = [some(f.lifts, "lift"), some(f.climbs, "climb")]
        var out: [Fact] = []
        if let runs = f.runs {
            out.append(runs == 0
                ? Fact(label: "Runs", value: "No runs found", detail: joined(others))
                : Fact(label: "Runs found", value: "\(runs)", detail: joined(["by the watch or by height"] + others)))
        }
        // On a touring day the climb is a headline.
        if !isTouring(a), (f.climbs ?? 0) > 0, let up = f.up {
            out.append(Fact(label: "Climbed", value: EnduranceText.height(up.metres), detail: "without a lift"))
        }
        func time(_ label: String, _ s: Double?) {
            if let s, s > 0 { out.append(Fact(label: label, value: EnduranceText.duration(s), detail: nil)) }
        }
        time("Skiing", f.skiing)
        time("On lifts", f.riding)
        time("Climbing", f.climbing)
        time("Start to finish", a.elapsedS)
        if let top = f.top { out.append(Fact(label: "Top speed", value: EnduranceText.speed(top), detail: nil)) }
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
}

extension SkiDay.Figures {
    fileprivate init(_ t: SkiTotals) {
        func words(_ source: String?) -> String? {
            switch source {
            case "watch": "from the watch"
            case "runs": "your runs added up"
            case "climbs": "your climbs added up"
            default: nil
            }
        }
        self.init(down: t.descentM.map { ($0, words(t.descentSource)) }, up: t.ascentM.map { ($0, words(t.ascentSource)) },
                  runs: t.runs, lifts: t.lifts, climbs: t.climbs, skiing: t.skiS, riding: t.liftS, climbing: t.climbS, top: t.maxSpeedMps)
    }
}
