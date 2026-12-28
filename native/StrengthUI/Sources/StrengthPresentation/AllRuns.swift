// The map of every run (ST-179): which runs are on it, how often each piece of
// ground was run, and the facts beside it. Pure: the map draws what is decided
// here. Two counts and a distance; never a share of the trails, never a score.
//
// Everything is worked out on this device from the account's own routes
// (ST-177). Nothing here is sent, logged or put in an error report.

import Foundation
import StrengthCore
import StrengthReads

/// What the map can be asked for. A sport that is not here has no line on it.
public enum RunKind: String, CaseIterable, Sendable, Identifiable {
    case run, ski

    public var id: String { rawValue }
    public var label: String { self == .run ? "Runs" : "Skiing" }

    init?(sport: String) {
        if Sport.isRun(sport) { self = .run } else if sport == "ski" { self = .ski } else { return nil }
    }

    func count(_ n: Int) -> String {
        switch self {
        case .run: "\(n) \(n == 1 ? "run" : "runs")"
        case .ski: "\(n) ski \(n == 1 ? "day" : "days")"
        }
    }
}

public struct AllRunsFilter: Equatable, Sendable {
    public var kind: RunKind
    /// nil: every year.
    public var year: Int?

    public init(kind: RunKind = .run, year: Int? = nil) {
        self.kind = kind
        self.year = year
    }
}

/// How often ground was run, from soft to strong.
public enum UseBand: Int, CaseIterable, Sendable, Identifiable {
    case once, few, often, most

    public var id: Int { rawValue }

    init(_ runs: Int) { self = runs < 2 ? .once : runs < 5 ? .few : runs < 10 ? .often : .most }

    public var label: String {
        switch self {
        case .once: "Once"
        case .few: "2 to 4"
        case .often: "5 to 9"
        case .most: "10 or more"
        }
    }

    /// `bold` for a look whose lines are (`MapLook.isBold`): width alone tells them apart.
    public func width(bold: Bool) -> Double { (bold ? [3, 4.5, 6.5, 9] : [2, 3, 4.5, 6])[rawValue] }
    public func opacity(bold: Bool) -> Double { bold ? 1 : [0.6, 0.78, 0.9, 1][rawValue] }
}

/// A box on the earth, in degrees.
public struct MapBounds: Equatable, Sendable {
    public var south, west, north, east: Double

    public init(south: Double, west: Double, north: Double, east: Double) {
        self.south = south
        self.west = west
        self.north = north
        self.east = east
    }

    func holds(_ lat: Double, _ lon: Double) -> Bool { lat >= south && lat <= north && lon >= west && lon <= east }
}

/// One run in a list.
public struct MappedRun: Identifiable, Equatable, Sendable {
    public var id: String
    public var title: String
    /// "Sat 5 Dec 2026 · 24.6 km".
    public var facts: String
    var kind: RunKind
    var year: Int
    var distanceM: Double?
}

/// What the map shows for one filter.
public struct AllRunsShown: Equatable, Sendable {
    /// "312 runs · 2,840 km".
    public var facts: String
    /// What is left out, in sentences.
    public var notes: [String]
    /// Newest first.
    public var runs: [MappedRun]
    /// The lines as the map takes them, each with its `UseBand` as "use".
    public var lines: Data
    /// The box holding every line, or nil without one.
    public var bounds: MapBounds?
    /// The bands that are on the map.
    public var bands: [UseBand]
}

public struct AllRuns: Sendable {
    /// Oldest first, as they were laid down.
    private let runs: [MappedRun]
    /// The kind and year of those with no line inside the map.
    private let elsewhere: [(kind: RunKind, year: Int)]
    private let ground: [RunKind: TrailUse]
    private let plane: Plane

    /// Metres on a flat plane around the middle of the map, which is close
    /// enough over the size of a region.
    private struct Plane: Sendable {
        let lat, lon, perLat, perLon: Double

        init(_ b: MapBounds) {
            lat = (b.south + b.north) / 2
            lon = (b.west + b.east) / 2
            perLat = 6_371_008.8 * .pi / 180
            perLon = perLat * cos(lat * .pi / 180)
        }

        func point(_ p: (lat: Double, lon: Double)) -> TrailUse.Point { TrailUse.Point(x: (p.lon - lon) * perLon, y: (p.lat - lat) * perLat) }
        func place(_ p: TrailUse.Point) -> RouteDrawing.Place { RouteDrawing.Place(lat: lat + p.y / perLat, lon: lon + p.x / perLon) }
    }

    /// Takes a moment for hundreds of runs: call it off the main thread.
    public static func build(_ routes: [RecordedRoute], in bounds: MapBounds, timeZone: TimeZone) -> AllRuns {
        AllRuns(routes, bounds, timeZone)
    }

    private init(_ routes: [RecordedRoute], _ bounds: MapBounds, _ tz: TimeZone) {
        let plane = Plane(bounds)
        var runs: [MappedRun] = [], elsewhere: [(RunKind, Int)] = []
        var lines: [[[TrailUse.Point]]] = []
        for r in routes.sorted(by: { ($0.startedAt, $0.id) < ($1.startedAt, $1.id) }) {
            guard let kind = RunKind(sport: r.sport), let started = Dates.instant(r.startedAt) else { continue }
            let day = Dates.localDate(started, tz)
            guard let year = Int(day.prefix(4)) else { continue }
            let inside = r.segments.flatMap { Self.cut(RouteDrawing.decode($0), bounds) }
            guard !inside.isEmpty else {
                elsewhere.append((kind, year))
                continue
            }
            let name = r.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            runs.append(MappedRun(id: r.id, title: name.isEmpty ? Sport.label(r.sport) : name,
                                  facts: "\(Dates.shortDay(day)) \(year) · \(r.distanceM.map(EnduranceText.distance) ?? "distance unknown")",
                                  kind: kind, year: year, distanceM: r.distanceM))
            lines.append(inside.map { $0.map(plane.point) })
        }
        // A ski run beside a trail is not that trail: each kind has its own ground.
        var ground: [RunKind: TrailUse] = [:]
        for kind in Set(runs.map(\.kind)) { ground[kind] = TrailUse(zip(runs, lines).map { $0.kind == kind ? $1 : [] }) }
        self.plane = plane
        self.ground = ground
        self.runs = runs
        self.elsewhere = elsewhere.map { (kind: $0.0, year: $0.1) }
    }

    /// The parts of a line inside the box.
    private static func cut(_ line: [(lat: Double, lon: Double)], _ b: MapBounds) -> [[(lat: Double, lon: Double)]] {
        line.split { !b.holds($0.lat, $0.lon) }.filter { $0.count > 1 }.map(Array.init)
    }

    // MARK: Filters

    /// The kinds there are runs of, wherever they were.
    public var kinds: [RunKind] {
        let all = Set(runs.map(\.kind)).union(elsewhere.map(\.kind))
        return RunKind.allCases.filter(all.contains)
    }

    /// Newest first.
    public func years(_ kind: RunKind) -> [Int] {
        Set(runs.filter { $0.kind == kind }.map(\.year)).sorted(by: >)
    }

    private func wanted(_ f: AllRunsFilter) -> [Bool] { runs.map { $0.kind == f.kind && (f.year == nil || $0.year == f.year) } }

    public func shown(_ f: AllRunsFilter) -> AllRunsShown {
        let wanted = wanted(f)
        let some = zip(runs, wanted).filter(\.1).map(\.0)
        let stretches = ground[f.kind]?.stretches(wanted, band: { UseBand($0).rawValue }) ?? []
        let away = elsewhere.filter { $0.kind == f.kind && (f.year == nil || $0.year == f.year) }.count
        let unknown = some.filter { $0.distanceM == nil }.count
        var notes: [String] = []
        if away > 0 { notes.append("\(f.kind.count(away)) \(away == 1 ? "is" : "are") outside this map.") }
        if unknown > 0, unknown < some.count { notes.append("\(f.kind.count(unknown)) \(unknown == 1 ? "has" : "have") no distance, so the total is at least this.") }
        return AllRunsShown(facts: Self.facts(some, f), notes: notes, runs: some.reversed(), lines: geoJSON(stretches), bounds: box(stretches),
                            bands: UseBand.allCases.filter { b in stretches.contains { UseBand($0.runs) == b } })
    }

    private static func facts(_ runs: [MappedRun], _ f: AllRunsFilter) -> String {
        guard !runs.isEmpty else { return "No \(f.kind == .run ? "runs" : "skiing") on this map" + (f.year.map { " in \($0)" } ?? "") }
        let known = runs.compactMap(\.distanceM)
        // A ski day's distance is half lifts.
        guard f.kind == .run, !known.isEmpty else { return f.kind.count(runs.count) }
        let metres = known.reduce(0, +)
        return "\(f.kind.count(runs.count)) · \(metres < 100_000 ? EnduranceText.distance(metres) : DistanceUnit.current.wholeDistance(metres))"
    }

    // MARK: A tap

    /// The runs over the ground under a finger, newest first, and where that is.
    public func runs(near place: RouteDrawing.Place, within metres: Double, _ f: AllRunsFilter) -> (at: RouteDrawing.Place, runs: [MappedRun])? {
        ground[f.kind]?.runs(near: plane.point((place.lat, place.lon)), within: metres, wanted(f)).map { found in
            (plane.place(found.at), found.runs.reversed().map { runs[$0] })
        }
    }

    // MARK: For the map

    private func box(_ all: [TrailUse.Stretch]) -> MapBounds? {
        let points = all.flatMap(\.line)
        guard let west = points.map(\.x).min(), let east = points.map(\.x).max(),
              let south = points.map(\.y).min(), let north = points.map(\.y).max() else { return nil }
        let a = plane.place(TrailUse.Point(x: west, y: south)), b = plane.place(TrailUse.Point(x: east, y: north))
        return MapBounds(south: a.lat, west: a.lon, north: b.lat, east: b.lon)
    }

    /// One feature for each band, so the map holds four and not thousands.
    private func geoJSON(_ all: [TrailUse.Stretch]) -> Data {
        let features = UseBand.allCases.compactMap { band -> [String: Any]? in
            let lines = all.filter { UseBand($0.runs) == band }.map { s in
                s.line.map { p in
                    let at = plane.place(p)
                    return [at.lon, at.lat]
                }
            }
            guard !lines.isEmpty else { return nil }
            return ["type": "Feature", "properties": ["use": band.rawValue], "geometry": ["type": "MultiLineString", "coordinates": lines]]
        }
        return (try? JSONSerialization.data(withJSONObject: ["type": "FeatureCollection", "features": features])) ?? Data()
    }

    public static let source = "all-runs"

    /// The map's style with a place for these lines, in the look's own route
    /// colours: softer where run once, stronger where repeated.
    public static func style(_ style: [String: Any], bold: Bool) -> [String: Any] {
        guard var layers = style["layers"] as? [[String: Any]], let at = layers.firstIndex(where: { $0["id"] as? String == "route" }) else { return style }
        func layer(_ id: String, from: [String: Any], _ value: (UseBand) -> Double, opacity: (UseBand) -> Double) -> [String: Any] {
            func each(_ value: (UseBand) -> Double) -> [Any] {
                var match: [Any] = ["match", ["get", "use"]]
                for band in UseBand.allCases.dropLast() { match += [band.rawValue, value(band)] as [Any] }
                return match + [value(.most)]
            }
            var out = from, paint = from["paint"] as? [String: Any] ?? [:], layout = from["layout"] as? [String: Any] ?? [:]
            paint["line-width"] = each(value)
            paint["line-opacity"] = each(opacity)
            // Where two meet, the stronger is on top.
            layout["line-sort-key"] = ["get", "use"]
            out["id"] = id
            out["source"] = source
            out["paint"] = paint
            out["layout"] = layout
            return out
        }
        let edge = layers.first { $0["id"] as? String == "route-edge" }
        var mine = [layer(source, from: layers[at], { $0.width(bold: bold) }, opacity: { $0.opacity(bold: bold) })]
        if let edge { mine.insert(layer("\(source)-edge", from: edge, { $0.width(bold: bold) + 2.5 }, opacity: { $0.opacity(bold: bold) }), at: 0) }
        layers.insert(contentsOf: mine, at: at + 1)
        var out = style, sources = style["sources"] as? [String: Any] ?? [:]
        sources[source] = ["type": "geojson", "data": ["type": "FeatureCollection", "features": [Any]()] as [String: Any]]
        out["layers"] = layers
        out["sources"] = sources
        return out
    }
}

extension RouteDrawing.Place {
    /// For the app, whose map says where a finger was.
    public init(latitude: Double, longitude: Double) {
        self.init(lat: latitude, lon: longitude)
    }
}
