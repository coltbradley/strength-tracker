import Foundation
import StrengthReads
import Testing
@testable import StrengthPresentation

// Invented ground only: lines in metres on a plane, and places in the middle of
// the Pacific for the ones in degrees.
private typealias P = TrailUse.Point

/// A winding way of `length` metres going east, pushed sideways by up to `wander` metres.
private func trail(_ length: Double, from: Double = 0, wander: Double = 0, phase: Double = 0) -> [P] {
    stride(from: from, through: from + length, by: 23).map { x in
        P(x: x, y: 60 * sin(x / 220) + wander * sin(x / 37 + phase))
    }
}

private func longest(_ s: [TrailUse.Stretch]) -> TrailUse.Stretch? { s.max { metres($0.line) < metres($1.line) } }
private func metres(_ line: [P]) -> Double { zip(line, line.dropFirst()).reduce(0) { $0 + $1.0.distance($1.1) } }
private func total(_ s: [TrailUse.Stretch]) -> Double { s.reduce(0) { $0 + metres($1.line) } }
private func exact(_ n: Int) -> Int { n }

@Suite("How often ground was run")
struct TrailUseTests {
    @Test("runs that wander like a watch does are one line with their count, whichever way they went")
    func wander() throws {
        let runs = (0..<12).map { i -> [[P]] in
            let line = trail(4_000, wander: 9, phase: Double(i) * 1.3)
            return [i % 3 == 0 ? line.reversed() : line]
        }
        let use = TrailUse(runs), all = use.stretches(Array(repeating: true, count: 12), band: exact)
        let twelve = all.filter { $0.runs == 12 }
        #expect(total(twelve) > 3_800, "\(all.map { ($0.runs, metres($0.line)) })")
        #expect(total(all) < 4_300, "drawn once, not twelve times")
        // One year of them: the same ground, a smaller count.
        let few = use.stretches((0..<12).map { $0 < 2 }, band: exact)
        #expect(total(few.filter { $0.runs == 2 }) > 3_800)
        #expect(!few.contains { $0.runs > 2 })
    }

    @Test("out and back counts once")
    func outAndBack() {
        let out = trail(2_000, wander: 3), back = Array(trail(2_000, wander: 3, phase: 2).reversed())
        let all = TrailUse([[out + back]]).stretches([true], band: exact)
        #expect(all.allSatisfy { $0.runs == 1 })
        #expect(total(all) < 2_400, "\(total(all))")
    }

    @Test("a branch keeps its own count and stays joined to the trail")
    func branch() throws {
        let trunk = trail(1_500), split = trunk[trunk.count - 1]
        let left = stride(from: 30.0, through: 900, by: 30).map { P(x: split.x + $0 * 0.6, y: split.y + $0 * 0.8) }
        let right = stride(from: 30.0, through: 900, by: 30).map { P(x: split.x + $0 * 0.6, y: split.y - $0 * 0.8) }
        let all = TrailUse([[trunk + left], [trunk + right], [trunk + left]]).stretches([true, true, true], band: exact)
        let three = try #require(longest(all.filter { $0.runs == 3 }))
        #expect(metres(three.line) > 1_400)
        #expect(abs(total(all.filter { $0.runs == 2 }) - 900) < 80)
        #expect(abs(total(all.filter { $0.runs == 1 }) - 900) < 80)
        // No hole where they part.
        for part in all where part.runs < 3 {
            #expect(min(part.line[0].distance(split), part.line[part.line.count - 1].distance(split)) < 45)
        }
    }

    @Test("a trail that is only crossed is not counted")
    func crossing() {
        let across = [P(x: 0, y: 0), P(x: 2_000, y: 0)], up = [P(x: 1_000, y: -800), P(x: 1_000, y: 800)]
        let all = TrailUse([[across], [up]]).stretches([true, true], band: exact)
        #expect(all.allSatisfy { $0.runs == 1 })
        #expect(abs(total(all) - 3_600) < 40)
    }

    @Test("the legs of a switchback stay apart, and a second run finds both")
    func switchback() {
        let legs = [P(x: 0, y: 0), P(x: 400, y: 0), P(x: 412, y: 20), P(x: 400, y: 40), P(x: 0, y: 40), P(x: -12, y: 60), P(x: 0, y: 80), P(x: 400, y: 80)]
        let again = legs.map { P(x: $0.x + 4, y: $0.y + 5) }
        let all = TrailUse([[legs], [again]]).stretches([true, true], band: exact)
        #expect(total(all) > 1_200)
        #expect(total(all.filter { $0.runs == 2 }) > 1_100, "\(all.map { ($0.runs, metres($0.line)) })")
    }

    @Test("another trail further off than a watch wanders is its own line")
    func apart() {
        let a = trail(1_000), b = a.map { P(x: $0.x, y: $0.y + 45) }
        let all = TrailUse([[a], [b]]).stretches([true, true], band: exact)
        #expect(all.count == 2 && all.allSatisfy { $0.runs == 1 })
    }

    @Test("a point or an empty run lays nothing")
    func nothing() {
        #expect(TrailUse([[], [[P(x: 1, y: 1)]], [[P(x: 1, y: 1), P(x: 1, y: 1)]]]).stretches([true, true, true], band: exact).isEmpty)
    }

    @Test("a simplified line stays close and keeps its ends")
    func simplify() {
        let line = trail(3_000), short = TrailUse.simplified(line, 3)
        #expect(short.count < line.count / 2 && short.first == line.first && short.last == line.last)
    }

    @Test("hundreds of runs are worked out and drawn from a small line")
    func many() {
        let runs = (0..<400).map { i in [trail(9_000, from: Double(i % 7) * 400, wander: 8, phase: Double(i))] }
        let use = TrailUse(runs), all = use.stretches(Array(repeating: true, count: 400), band: { UseBand($0).rawValue })
        #expect(all.reduce(0) { $0 + $1.line.count } < 2_500)
        #expect(total(all) < 14_000)
    }
}

// MARK: The page

/// Google's encoded polyline, as the server writes one.
private func encoded(_ points: [(Double, Double)]) -> String {
    var out = "", last = (0, 0)
    func add(_ n: Int) {
        var v = n < 0 ? ~(n << 1) : n << 1
        while v >= 0x20 { out.unicodeScalars.append(UnicodeScalar(UInt8((0x20 | (v & 0x1f)) + 63))); v >>= 5 }
        out.unicodeScalars.append(UnicodeScalar(UInt8(v + 63)))
    }
    for p in points {
        let at = (Int((p.0 * 1e5).rounded()), Int((p.1 * 1e5).rounded()))
        add(at.0 - last.0)
        add(at.1 - last.1)
        last = at
    }
    return out
}

private let ocean = MapBounds(south: 10, west: -150.1, north: 10.1, east: -150)
private func eastward(lat: Double = 10.05, from: Double = -150.09, to: Double = -150.02) -> String {
    encoded(stride(from: from, through: to, by: 0.001).map { (lat, $0) })
}

private func route(_ id: String, _ started: String, _ sport: String = "run", km: Double? = 10, name: String? = nil, line: String? = nil) -> RecordedRoute {
    RecordedRoute(id: id, sport: sport, name: name, startedAt: started, distanceM: km.map { $0 * 1000 }, segments: [line ?? eastward()])
}

@Suite("The map of every run")
struct AllRunsTests {
    let all = AllRuns.build([
        route("new", "2026-12-05T07:12:00+00:00", "trail_run", km: 24.6, name: "Long one"),
        route("eve", "2026-01-01T03:00:00+00:00", km: nil),
        route("old", "2025-05-01T07:00:00+00:00"),
        route("far", "2026-02-01T07:00:00+00:00", line: eastward(lat: 20)),
        route("walk", "2026-02-01T07:00:00+00:00", "hike"),
        route("snow", "2026-02-02T07:00:00+00:00", "ski", line: eastward(lat: 10.07)),
    ], in: ocean, timeZone: TimeZone(identifier: "America/Denver")!)

    @Test("counts and distance are plain facts, and what is left out is said")
    func facts() {
        let s = all.shown(AllRunsFilter())
        #expect(s.facts == "3 runs · 34.6 km")
        #expect(s.notes == ["1 run is outside this map.", "1 run has no distance, so the total is at least this."])
        #expect(s.runs.map(\.id) == ["new", "eve", "old"])
        #expect(s.runs.map(\.title) == ["Long one", "Run", "Run"])
        #expect(s.runs.map(\.facts) == ["Sat 5 Dec 2026 · 24.6 km", "Wed 31 Dec 2025 · distance unknown", "Thu 1 May 2025 · 10.0 km"])
        #expect(!(s.facts + s.notes.joined()).contains("%"))
    }

    @Test("a year is the account's own, and a hike is not a run")
    func filters() {
        #expect(all.kinds == [.run, .ski])
        #expect(all.years(.run) == [2026, 2025] && all.years(.ski) == [2026])
        #expect(all.shown(AllRunsFilter(year: 2025)).runs.map(\.id) == ["eve", "old"])
        #expect(all.shown(AllRunsFilter(kind: .ski)).facts == "1 ski day")
        #expect(all.shown(AllRunsFilter(year: 2019)).facts == "No runs on this map in 2019")
        #expect(all.shown(AllRunsFilter(year: 2019)).bounds == nil)
        #expect(AllRuns.build([route("a", "2026-01-01T00:00:00Z")], in: ocean, timeZone: utc).kinds == [.run])
    }

    @Test("a tap names the runs there, newest first, within the filter and the finger")
    func tap() throws {
        let near = RouteDrawing.Place(lat: 10.0504, lon: -150.05)
        let found = try #require(all.runs(near: near, within: 60, AllRunsFilter()))
        #expect(found.runs.map(\.id) == ["new", "eve", "old"])
        #expect(abs(found.at.lat - 10.05) < 0.0001)
        #expect(all.runs(near: near, within: 60, AllRunsFilter(year: 2026))?.runs.map(\.id) == ["new"])
        #expect(all.runs(near: near, within: 20, AllRunsFilter()) == nil)
        #expect(all.runs(near: near, within: 60, AllRunsFilter(kind: .ski)) == nil)
    }

    @Test("a line that leaves the map is cut there")
    func cut() throws {
        let long = AllRuns.build([route("a", "2026-01-01T00:00:00Z", line: eastward(from: -150.09, to: -149.9))], in: ocean, timeZone: utc)
        let b = try #require(long.shown(AllRunsFilter()).bounds)
        #expect(b.east <= -150 && b.east > -150.002)
    }

    @Test("the map takes one feature for each band, inside the box")
    func geoJSON() throws {
        let s = all.shown(AllRunsFilter())
        #expect(s.bands == [.few])
        let json = try #require(try JSONSerialization.jsonObject(with: s.lines) as? [String: Any])
        let features = try #require(json["features"] as? [[String: Any]])
        #expect(features.count == 1)
        #expect((features[0]["properties"] as? [String: Any])?["use"] as? Int == UseBand.few.rawValue)
        let b = try #require(s.bounds)
        #expect(abs(b.west - -150.09) < 0.001 && abs(b.south - 10.05) < 0.0001)
    }

    @Test("every look can take the lines, in its own route colour, and asks for nothing from the web")
    func styles() throws {
        let map = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../App/Map").standardized
        for (look, phone) in MapLook.allCases.flatMap({ [($0, false), ($0, true)] }) {
            let data = try Data(contentsOf: map.appendingPathComponent(look.file(phone: phone)))
            let shipped = try #require(try JSONSerialization.jsonObject(with: data) as? [String: Any])
            let style = AllRuns.style(shipped, bold: look.isBold)
            let layers = try #require(style["layers"] as? [[String: Any]])
            let ids = layers.compactMap { $0["id"] as? String }
            let at = try #require(ids.firstIndex(of: "all-runs"))
            #expect(ids[at - 1] == "all-runs-edge" && ids[at - 2] == "route")
            let own = layers[at]["paint"] as? [String: Any], run = layers[at - 2]["paint"] as? [String: Any]
            #expect(own?["line-color"] as? String == run?["line-color"] as? String)
            #expect((style["sources"] as? [String: Any])?.keys.contains("all-runs") == true)
            // The rest of the map is as shipped, height lines by their ground included.
            let rest = layers.filter { ($0["source"] as? String) != "all-runs" }
            let before = try #require(shipped["layers"] as? [[String: Any]])
            #expect(NSArray(array: rest).isEqual(to: before))
            #expect(ids.contains("contour"))
            #expect(!String(decoding: try JSONSerialization.data(withJSONObject: style, options: .withoutEscapingSlashes), as: UTF8.self).contains("http"))
        }
    }

    @Test("stronger is wider and less see-through")
    func bands() {
        #expect([1, 2, 4, 5, 9, 10, 300].map { UseBand($0) } == [.once, .few, .few, .often, .often, .most, .most])
        for (a, b) in zip(UseBand.allCases, UseBand.allCases.dropFirst()) {
            #expect(a.width(bold: false) < b.width(bold: false) && a.opacity(bold: false) < b.opacity(bold: false))
            #expect(a.width(bold: true) < b.width(bold: true) && a.opacity(bold: true) == 1, "in the sun nothing is see-through")
        }
    }

    @Test("the demo has ground run once and ground run often, and one run elsewhere")
    func demo() async throws {
        let routes = try #require(await FixtureReads().recordedRoutes()).value
        let tam = AllRuns.build(routes, in: MapBounds(south: 37.89, west: -122.63, north: 37.942, east: -122.57), timeZone: utc)
        let s = tam.shown(AllRunsFilter())
        #expect(s.runs.count == 5 && s.bands == [.once, .few, .often] && s.notes == ["1 run is outside this map."])
        #expect(tam.years(.run) == [2026, 2025])
        for run in s.runs { #expect(await FixtureReads().activity(id: run.id)?.value.activity != nil) }
    }
}
