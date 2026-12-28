// The runs skied and the lifts ridden most often in a season, by the names on the map this device
// holds. Worked out here from the athlete's own lines, which go nowhere
// (ST-177). A run the map cannot name is counted as that, never guessed.

import Foundation
import StrengthReads

extension SkiDayLine {
    /// The day's line with its runs on it; nil when there is nothing to draw.
    public var drawing: RouteDrawing? {
        guard var route = RouteDrawing(ActivityRoute(segments: segments, kmMarkers: [], trimRadiusM: 0)) else { return nil }
        route.legs = route.placed(legs)
        return route
    }
}

/// What the map says of one day's runs.
public struct SkiRunsOfDay: Equatable, Sendable {
    struct Run: Equatable, Sendable {
        var place: SkiPlace
        /// Where it starts. Read only on this device.
        var at: RouteDrawing.Place
    }

    var activityId: String
    var signs: SkiSigns
    var runs: [Run]
    var lifts: [Run] = []

    /// Reads the map's file: call it off the main actor.
    public static func read(_ activityId: String, _ route: RouteDrawing, from pack: SkiPack) throws -> SkiRunsOfDay {
        let places = try SkiMap(around: route, from: PMTiles(file: pack.file)).map { SkiNames.places(route, on: $0) } ?? [:]
        func found(_ kind: SkiKind) -> [Run] { route.legs.compactMap { leg -> Run? in
            guard leg.kind == kind, let place = places[leg.id], let start = leg.lines.first?.first else { return nil }
            return Run(place: place, at: route.place(start))
        } }
        return SkiRunsOfDay(activityId: activityId, signs: pack.signs, runs: found(.run), lifts: found(.lift))
    }
}

public struct SkiMostSkied: Equatable, Sendable {
    public struct Row: Identifiable, Equatable, Sendable {
        public var id: Int
        public var name: String
        /// The trail sign of the region it is in; nil where the region has none.
        public var sign: SkiSign?
        /// "3 times on 2 days", with the level in words where the sign alone does not say it.
        public var detail: String
        public var spoken: String
    }

    /// Most often first.
    public var rows: [Row]
    /// Likewise.
    public var lifts: [Row] = []
    /// What the list covers, in sentences.
    public var notes: [String]

    static let most = 10, mostLifts = 5
    /// Two runs of one name farther apart than this are at two resorts.
    static let apartM = 10_000.0

    /// `days` are those a map on this device could be asked about.
    public static func build(_ days: [SkiRunsOfDay], of season: SkiSeason) -> SkiMostSkied {
        struct Tally {
            var name: String, at: RouteDrawing.Place, signs: SkiSigns
            var times = 0, days: Set<String> = [], levels: [SkiDifficulty: Int] = [:]
        }
        let dates = Dictionary(season.days.map { ($0.id, $0.date) }, uniquingKeysWith: { a, _ in a })
        func tally(_ which: (SkiRunsOfDay) -> [SkiRunsOfDay.Run]) -> [Tally] {
            var all: [Tally] = []
            for day in days {
                guard let date = dates[day.activityId] else { continue }
                for run in which(day) {
                    guard let name = run.place.name else { continue }
                    let i = all.firstIndex { $0.name == name && metres($0.at, run.at) < apartM } ?? all.count
                    if i == all.count { all.append(Tally(name: name, at: run.at, signs: day.signs)) }
                    all[i].times += 1
                    all[i].days.insert(date)
                    if let level = run.place.difficulty { all[i].levels[level, default: 0] += 1 }
                }
            }
            return all.sorted { ($1.times, $1.days.count, $0.name) < ($0.times, $0.days.count, $1.name) }
        }
        func often(_ t: Tally) -> String { t.times == 1 ? "once" : "\(t.times) times on \(TrendsText.count(t.days.count, "day"))" }
        let all = tally(\.runs), off = days.filter { dates[$0.activityId] != nil }.reduce(0) { $0 + $1.runs.filter(\.place.isOffMarked).count }
        let rows = all.prefix(most).enumerated().map { i, t -> Row in
            // One name can be easy at the top and harder below: what it was most often.
            let order = SkiDifficulty.allCases
            let level = t.levels.max { ($0.value, order.firstIndex(of: $0.key)!) < ($1.value, order.firstIndex(of: $1.key)!) }?.key
            let word = level.flatMap { t.signs.says($0) ? $0.label : nil }
            return Row(id: i, name: t.name, sign: level.flatMap(t.signs.sign), detail: [word, often(t)].compactMap { $0 }.joined(separator: " · "),
                       spoken: [t.name, level?.label, often(t)].compactMap { $0 }.joined(separator: ", "))
        }
        let lifts = tally(\.lifts).prefix(mostLifts).enumerated().map { i, t in Row(id: i, name: t.name, sign: nil, detail: often(t), spoken: "\(t.name), \(often(t))") }
        return SkiMostSkied(rows: rows, lifts: lifts, notes: notes(named: all.reduce(0) { $0 + $1.times }, names: all.count, off: off, mapped: days.count, season))
    }

    private static func notes(named: Int, names: Int, off: Int, mapped: Int, _ season: SkiSeason) -> [String] {
        guard mapped > 0 else { return ["The names come from a map on this device, and none here covers these days."] }
        // The lines can be a newer answer than the days.
        let runs = max(season.runs, named + off), without = season.days.count - mapped
        var out = ["\(named) of the \(runs) \(runs == 1 ? "run" : "runs") found \(named == 1 ? "has" : "have") a name on the map on this device."]
        if off > 0 { out.append("\(off) \(off == 1 ? "was" : "were") off the marked runs.") }
        if names > most { out.append("These are \(most) of \(names) names.") }
        if without > 0 { out.append("\(without) of the \(season.days.count) \(season.noun)s \(without == 1 ? "has" : "have") no line or no map here.") }
        return out
    }

    private static func metres(_ a: RouteDrawing.Place, _ b: RouteDrawing.Place) -> Double {
        let degree = 6_371_008.8 * .pi / 180
        return hypot((a.lat - b.lat) * degree, (a.lon - b.lon) * degree * cos(a.lat * .pi / 180))
    }
}
