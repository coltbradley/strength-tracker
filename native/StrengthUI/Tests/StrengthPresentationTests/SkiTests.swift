// A ski day's page, geometry, names and map style. The day and its pistes are
// made up (scripts/map-pack/demo-ski.mjs); no real person's track.

import Foundation
import Testing
@testable import StrengthPresentation
@testable import StrengthReads

private let pack = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("../../../UITests/MapPack/\(SkiMap.file)").standardizedFileURL

private func demo() async throws -> ActivityDetail { try #require(await FixtureReads().activity(id: "a-ski")).value }
private func model(_ d: ActivityDetail) throws -> ActivityDetailModel { try #require(ActivityDetailModel.build(d, timeZone: utc)) }

@Suite("A ski day's page")
struct SkiDayTests {
    @Test("descent first, then the runs, the time and the speed")
    func page() async throws {
        let m = try model(try await demo()), day = try #require(m.ski)
        #expect(m.title == "Ski day" && m.subtitle.hasPrefix("Ski day · Sat 28 Nov · 09:05 to 10:19"))
        #expect(day.headline == Fact(label: "Total descent", value: "2,280 m", detail: nil))
        #expect(day.facts.map(\.label) == ["Runs", "Skiing", "On lifts", "Top speed", "Start to finish", "Heart rate"])
        #expect(day.facts[0] == Fact(label: "Runs", value: "6", detail: "6 lifts"))
        #expect(day.facts[1].value == "24:28" && day.facts[2].value == "31:32")
        #expect(day.facts[3] == Fact(label: "Top speed", value: "63 km/h", detail: "not known for 1 run"))
        #expect(day.rows.map(\.id) == Array(0..<12) && day.rows.compactMap(\.number) == Array(1...6))
        #expect(day.rows[0].title(nil) == "Lift · 440 m" && day.rows[1].detail == "5:36 · 2.6 km · top 47 km/h")
        #expect(day.rows[7].detail == "2:47 · 1.3 km")
        let place = SkiPlace(name: "Iron Horse", difficulty: .advanced)
        #expect(day.rows[7].title(place) == "Run 4 · Iron Horse · 320 m")
        #expect(day.rows[7].spoken(place) == "Run 4, Iron Horse, advanced, 320 m down, 2:47 · 1.3 km")
        #expect(day.profile?.caption == "345 to 785 m")
        #expect(day.rows[1].span == 403...739)
        // Nothing of a runner's.
        #expect(m.climbs.isEmpty && m.route?.grades == nil)
    }

    @Test("what is not known is left out, and a part of a sum is not the sum")
    func missing() async throws {
        var d = try await demo()
        d.skiLegs = nil
        d.streams = []
        d.route = nil
        d.activity?.avgHr = nil
        var day = try #require(try model(d).ski)
        #expect(day.headline?.value == "2,280 m" && day.rows.isEmpty && day.profile == nil)
        #expect(day.facts.map(\.label) == ["Start to finish"])

        d.activity?.descentM = nil
        d.activity?.elapsedS = nil
        day = try #require(try model(d).ski)
        #expect(day.headline == nil && day.facts.isEmpty)

        d.skiLegs = [SkiLeg(legIndex: 0, kind: "run", startedAt: "2026-11-28T09:05:00Z", endedAt: "2026-11-28T09:10:00Z", verticalM: 300, distanceM: nil),
                     SkiLeg(legIndex: 1, kind: "run", startedAt: "2026-11-28T09:20:00Z", endedAt: nil, verticalM: 200, distanceM: nil),
                     SkiLeg(legIndex: 2, kind: "carpet", startedAt: "2026-11-28T09:30:00Z", endedAt: nil, verticalM: 1, distanceM: nil)]
        day = try #require(try model(d).ski)
        #expect(day.headline == Fact(label: "Total descent", value: "500 m", detail: "your runs added up"))
        #expect(day.facts == [Fact(label: "Runs", value: "2", detail: nil)])
        #expect(day.rows.map { $0.title(nil) } == ["Run 1 · 300 m", "Run 2 · 200 m"] && day.rows[1].detail == nil)
        #expect(day.rows.allSatisfy { !$0.isPlaced })
        d.skiLegs?[1].verticalM = nil
        #expect(try model(d).ski?.headline == nil)
    }

    @Test("in the list a ski day has its descent and no distance, and no other sport has a ski page")
    func list() async throws {
        let page = try #require(await FixtureReads().activities(limit: 50)).value
        let row = try #require(ActivityListModel.weeks(page, timeZone: utc).flatMap(\.rows).first { $0.id == "a-ski" })
        #expect(row.title == "Ski day" && row.facts == "1:14:10 · ↓2,280 m" && row.symbol == "figure.skiing.downhill")
        #expect(ActivityListModel.row(Activity(id: "x", sport: "ski", startedAt: ""), "", []).facts.isEmpty)
        #expect(!Sport.isRun("ski") && !Sport.isOnFoot("ski"))
        #expect(try model(try #require(await FixtureReads().activity(id: "a-trail")).value).ski == nil)
    }
}

@Suite("A ski day beside the lifting")
struct DoneActivitiesTests {
    @Test("the account's day, what it was, and never the watch's copy of a lift")
    func days() {
        let page = ActivityPage(activities: [
            Activity(id: "late", sport: "ski", startedAt: "2026-12-08T20:00:00+00:00", elapsedS: 18_720, descentM: 3_214),
            Activity(id: "run", sport: "trail_run", name: "Ridge", startedAt: "2026-12-08T06:00:00+00:00", elapsedS: 2_400, distanceM: 7_100),
            Activity(id: "copy", sport: "strength", startedAt: "2026-12-08T17:00:00+00:00", elapsedS: 3_000),
            Activity(id: "bare", sport: "other", startedAt: "2026-12-07T17:00:00+00:00"),
        ], copies: [], weeks: [])
        let days = DoneActivities.byDay(page, timeZone: utc)
        #expect(days["2026-12-08"]?.map(\.id) == ["run", "late"])
        #expect(days["2026-12-08"]?.map(\.word) == ["RUN", "SKI"] && days["2026-12-08"]?.last?.spoken == "ski done")
        #expect(days["2026-12-08"]?.map(\.facts) == ["40:00 · 7.1 km", "5:12:00 · ↓3,214 m"])
        #expect(days["2026-12-07"]?.first?.facts == nil && days["2026-12-07"]?.first?.title == "Other")
        #expect(DoneActivities.byDay(page, timeZone: TimeZone(identifier: "Pacific/Auckland")!)["2026-12-09"]?.map(\.id) == ["late"])
    }

    @Test("on the week's own screens a ski day is a ski day, and its voice does not say run")
    func week() async throws {
        var w = try #require(await FixtureReads().today()).value
        w.activities = [Activity(id: "s", sport: "ski", startedAt: "2026-12-08T09:00:00+00:00", elapsedS: 18_720, descentM: 3_214, perceivedRpe: 4, origin: "garmin_api")]
        let day = TodayModel.build(w, unit: .kg, now: Dates.instant("2026-12-08T12:00:00+00:00")!)
        #expect(day.strip[1].spoken == "Tue 8 Dec: lift planned, ski done")
        #expect(day.sides[1].items.first?.facts == "5:12:00 · ↓3,214 m · no heart rate · RPE 4 · from Garmin")
    }
}

@Suite("Runs and lifts on the route")
struct SkiLegsTests {
    /// 1 km north, a gap, then 1 km north: 2 km of line.
    static func line() throws -> RouteDrawing {
        let a = ActivityDetailTests.encode([(45.0, 7.0), (45.00899, 7.0)]), b = ActivityDetailTests.encode([(45.02, 7.0), (45.02899, 7.0)])
        return try #require(RouteDrawing(ActivityRoute(segments: [a, b], kmMarkers: [], trimRadiusM: 200)))
    }

    @Test("a leg is its share of the whole line, and a gap has no length")
    func shares() throws {
        let route = try Self.line()
        let part = route.part(from: 0.25, to: 0.75)
        #expect(part.count == 2)
        #expect(part.allSatisfy { abs(route.metres($0) - 500) < 1 })
        #expect(abs(route.place(part[0][0]).lat - 45.0045) < 1e-4 && abs(route.place(part[1].last!).lat - 45.0245) < 1e-4)
        #expect(abs(route.part(from: 0, to: 1).reduce(0) { $0 + route.metres($1) } - 2_000) < 3)
    }

    @Test("a leg with no place, or one that makes no sense, is not drawn")
    func refused() throws {
        let route = try Self.line()
        func leg(_ from: Double?, _ to: Double?) -> [RouteLeg] {
            route.placed([SkiLeg(legIndex: 3, kind: "run", startedAt: "", endedAt: nil, verticalM: nil, distanceM: nil, startFraction: from, endFraction: to)])
        }
        #expect(leg(nil, 0.5).isEmpty && leg(0.5, nil).isEmpty && leg(0.5, 0.5).isEmpty && leg(0.6, 0.2).isEmpty && leg(-0.1, 1).isEmpty && leg(0, 1.2).isEmpty)
        #expect(leg(.nan, 1).isEmpty)
        #expect(leg(0, 0.5).map(\.id) == [3])
    }
}

@Suite("Names from the region's own file")
struct SkiNamesTests {
    @Test("the made-up day over the made-up pistes: laps share a name, and the trees have none")
    func demoDay() async throws {
        let route = try #require(try model(try await demo()).route)
        let map = try #require(try SkiMap(around: route, from: PMTiles(file: pack)))
        let places = SkiNames.places(route, on: map)
        #expect(places[0] == SkiPlace(name: "Quail Express", difficulty: nil) && places[4]?.name == "Raven Chair")
        #expect(places[1] == SkiPlace(name: "Fern Way", difficulty: .easy) && places[11] == places[1])
        #expect(places[3] == SkiPlace(name: "Long Meadow", difficulty: .intermediate))
        #expect(places[5] == SkiPlace(name: "Raven Gully", difficulty: .advanced))
        #expect(places[9] == SkiPlace(name: "Drop Stone", difficulty: .expert))
        #expect(places[7] == nil)
    }

    /// A straight kilometre north, and ways beside it at `off` metres.
    private func place(_ ways: [(name: String?, difficulty: SkiDifficulty?, off: Double, from: Double, to: Double)], kind: SkiKind = .run) throws -> SkiPlace? {
        var route = try #require(RouteDrawing(ActivityRoute(segments: [ActivityDetailTests.encode([(45.0, 7.0), (45.00899, 7.0)])], kmMarkers: [], trimRadiusM: 200)))
        route.legs = [RouteLeg(id: 0, kind: kind, lines: route.lines)]
        let metres = Mercator.around * cos(45.0045 * .pi / 180)
        let all = ways.map { w in
            SkiMap.Way(name: w.name, difficulty: w.difficulty, lines: [[w.from, w.to].map {
                SIMD2(Mercator.x(7) + w.off / metres, Mercator.y(45) - $0 / metres)
            }])
        }
        return SkiNames.places(route, on: SkiMap(pistes: kind == .run ? all : [], lifts: kind == .lift ? all : [], metres: metres))[0]
    }

    @Test("the piste it mostly lies on, and none when that is not clear")
    func mostly() throws {
        #expect(try place([("A", .easy, 20, 0, 1_000)]) == SkiPlace(name: "A", difficulty: .easy))
        #expect(try place([("A", .easy, 60, 0, 1_000)]) == nil)
        #expect(try place([("A", .easy, 0, 0, 400)]) == nil)
        #expect(try place([("A", .easy, 0, 0, 600), ("B", .expert, 0, 600, 1_000)])?.name == "A")
        // Two side by side: one clearly nearer, then one that the GPS cannot tell.
        #expect(try place([("A", nil, 3, 0, 1_000), ("B", nil, 30, 0, 1_000)])?.name == "A")
        #expect(try place([("A", nil, 3, 0, 1_000), ("B", nil, -10, 0, 1_000)]) == nil)
        // A piece with no name is still a place of its own.
        #expect(try place([("A", .easy, 25, 0, 1_000), (nil, .expert, 0, 0, 1_000)]) == SkiPlace(name: nil, difficulty: .expert))
        #expect(try place([(nil, nil, 0, 0, 1_000)]) == nil)
        // One name, easy and then harder: what most of it was.
        #expect(try place([("A", .easy, 0, 0, 300), ("A", .advanced, 0, 300, 1_000)]) == SkiPlace(name: "A", difficulty: .advanced))
        #expect(try place([("Lift", nil, 20, 0, 1_000)], kind: .lift)?.name == "Lift")
        #expect(try place([("Lift", nil, 35, 0, 1_000)], kind: .lift) == nil)
    }
}

@Suite("Skiing on the map")
struct SkiStyleTests {
    static func shipped(_ look: MapLook, dark: Bool) throws -> [String: Any] {
        let at = URL(fileURLWithPath: #filePath).deletingLastPathComponent().appendingPathComponent("../../../App/Map/\(look.file(phone: dark))").standardizedFileURL
        return try #require(try JSONSerialization.jsonObject(with: Data(contentsOf: at)) as? [String: Any])
    }

    static func ids(_ style: [String: Any]) -> [String] { (style["layers"] as? [[String: Any]] ?? []).compactMap { $0["id"] as? String } }

    @Test("the region's lines go under the route and its words over it, from a file on this device", arguments: MapLook.allCases)
    func region(look: MapLook) throws {
        let style = SkiStyle.withRegion(try Self.shipped(look, dark: false), address: "file:///maps/ski.pmtiles")
        let ids = Self.ids(style)
        func at(_ id: String) throws -> Int { try #require(ids.firstIndex(of: id)) }
        #expect(try at("trail-path") < at("ski-piste-edge") && at("ski-lift") < at("route-edge") && at("route") < at("ski-mark"))
        #expect(Set(ids).count == ids.count)
        let source = try #require((style["sources"] as? [String: [String: Any]])?["ski"])
        #expect(source["url"] as? String == "pmtiles://file:///maps/ski.pmtiles")
        #expect(JSONSerialization.isValidJSONObject(style))
        let web = String(decoding: try JSONSerialization.data(withJSONObject: SkiStyle.layers), as: UTF8.self)
        #expect(!web.contains("://"))
    }

    @Test("a ski day's descents are solid and its lifts thin, and the picked run is on top")
    func day() throws {
        let style = SkiStyle.withDay(try Self.shipped(.standard, dark: true)), ids = Self.ids(style)
        #expect(ids.filter { $0.hasPrefix("ski") || $0.hasPrefix("route") } == ["route-edge", "route", "ski-day-edge", "ski-day", "ski-pick-edge", "ski-pick"])
        func width(_ id: String) -> Double {
            let layer = (style["layers"] as? [[String: Any]])?.first { $0["id"] as? String == id }
            return (layer?["paint"] as? [String: Any])?["line-width"] as? Double ?? 0
        }
        #expect(width("route") < 2 && width("ski-day") >= 4 && width("ski-pick") > width("ski-day"))
        #expect(Set(SkiStyle.dayLayers).isSubset(of: Set(ids)))
        #expect(JSONSerialization.isValidJSONObject(style))
        // The bands of a run still find their place in the style of any other day.
        #expect(Self.ids(try Self.shipped(.standard, dark: true)).contains("route"))
    }

    @Test("skiing has one switch, only where the region has the file")
    func part() {
        #expect(!MapPart.offered(ski: false).contains(.ski) && MapPart.offered(ski: true) == MapPart.allCases)
        #expect(MapPart.layers(SkiStyle.layers, off: [.ski]).values.allSatisfy { !$0 })
        let named = MapPart.layers(SkiStyle.layers, off: [.names])
        #expect(named["ski-piste"] == true && named["ski-piste-name"] == false && named["ski-mark"] == true)
        #expect(named.count == SkiStyle.layers.count)
    }

    @Test("each difficulty has its own shape, and its colour stands out from its edge")
    func marks() {
        #expect(SkiDifficulty.allCases.map(\.mark) == [.circle, .square, .diamond, .doubleDiamond])
        func light(_ hex: String) -> Double {
            let c = TerrainStyle.colour(hex)!
            func one(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * one(c.x) + 0.7152 * one(c.y) + 0.0722 * one(c.z)
        }
        for hex in SkiDifficulty.allCases.map(\.hex) + [SkiStyle.liftColour, SkiStyle.plain] {
            #expect((light(SkiDifficulty.edge) + 0.05) / (light(hex) + 0.05) >= 4.5, "\(hex)")
        }
        #expect(SkiDifficulty.allCases.flatMap(\.corners).flatMap { $0 }.allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) })
    }
}
