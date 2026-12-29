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
    @Test("descent first, then the runs and the time, and a top speed only on its run")
    func page() async throws {
        let m = try model(try await demo()), day = try #require(m.ski)
        // The film counts what the page says, and nothing a lift did.
        #expect(m.route?.card?.figures == [.init(.descended, 2_280), .init(.runs, 6)])
        #expect(m.title == "Ski day" && m.subtitle.hasPrefix("Ski day · Sat 28 Nov · 09:05 to 10:56"))
        #expect(day.headlines == [Fact(label: "Total descent", value: "2,280 m", detail: "from the watch")])
        #expect(day.facts.map(\.label) == ["Runs found", "Climbed", "Skiing", "On lifts", "Climbing", "Start to finish", "Top speed", "Heart rate"])
        #expect(day.facts[0] == Fact(label: "Runs found", value: "6", detail: "by the watch or by height · 5 lifts · 1 climb"))
        #expect(day.facts[1].value == "320 m" && day.facts[2...4].map(\.value) == ["24:27", "27:05", "41:58"] && day.facts[6].value == "63 km/h")
        #expect(day.rows.map(\.id) == Array(0..<12) && day.rows.filter { $0.kind == .run }.compactMap(\.number) == Array(1...6))
        #expect(day.listTitle == "Runs, lifts and climbs")
        #expect(day.rows[8].title(nil) == "Climb 1 · 320 m" && day.rows[8].detail == "41:58 · 1.8 km" && day.rows[8].isPlaced)
        #expect(day.rows[8].spoken(nil) == "Climb 1, 320 m up, 41:58 · 1.8 km")
        #expect(day.rows[0].title(nil) == "Lift · 440 m" && day.rows[1].detail == "5:36 · 2.6 km · top 47 km/h")
        #expect(day.rows[7].detail == "2:47 · 1.3 km")
        let place = SkiPlace(name: "Iron Horse", difficulty: .advanced)
        #expect(day.rows[7].title(place) == "Run 4 · Iron Horse · 320 m")
        #expect(day.rows[7].spoken(place) == "Run 4, Iron Horse, advanced, 320 m down, 2:47 · 1.3 km")
        #expect(day.rows[7].detail(place, .northAmerica) == "2:47 · 1.3 km" && day.rows[7].detail(place, .europe) == "advanced · 2:47 · 1.3 km")
        #expect(day.rows[7].detail(SkiPlace(name: nil, difficulty: .freeride), .northAmerica) == "freeride · 2:47 · 1.3 km")
        let trees = SkiPlace(name: nil, difficulty: nil, isOffMarked: true)
        #expect(day.rows[7].title(trees) == "Run 4 · Off the marked runs · 320 m")
        #expect(day.profile?.caption == "345 to 785 m")
        #expect(day.rows[1].span == 403...739)
        // Nothing of a runner's.
        #expect(m.climbs.isEmpty && m.route?.grades == nil)
    }

    @Test("the server's own figures: each says where it came from, unknown is left out, and a lift's height is never the skier's")
    func figures() async throws {
        var d = try await demo()
        d.activity?.ascentM = 1_960 // the watch's, lifts and all
        d.activity?.ski = SkiTotals(activityId: "a-ski", descentM: 2_210, descentSource: "runs", ascentM: 320, ascentSource: "climbs", runs: 6, lifts: 5, climbs: 1)
        var day = try #require(try model(d).ski)
        #expect(day.headlines == [Fact(label: "Total descent", value: "2,210 m", detail: "your runs added up")])
        #expect(day.facts.map(\.label) == ["Runs found", "Climbed", "Start to finish", "Heart rate"])
        #expect(day.facts[1] == Fact(label: "Climbed", value: "320 m", detail: "without a lift"))
        #expect(SkiDay.short(try #require(d.activity)) == "↓2,210 m")

        // Climbs and no lift is a tour, whatever the watch called it.
        d.activity?.ski?.lifts = 0
        day = try #require(try model(d).ski)
        #expect(day.headlines.first == Fact(label: "Total climb", value: "320 m", detail: "your climbs added up"))
        #expect(!day.facts.contains { $0.label == "Climbed" } && day.facts[0].detail == "by the watch or by height · 1 climb")
        #expect(SkiDay.short(try #require(d.activity)) == "↑320 m ↓2,210 m")

        // Nothing known, and the activity's own figures do not stand in.
        d.activity?.ski = SkiTotals(activityId: "a-ski")
        day = try #require(try model(d).ski)
        #expect(day.headlines.isEmpty && day.facts.map(\.label) == ["Start to finish", "Heart rate"])
        d.activity?.sportRaw = "backcountry_skiing"
        #expect(try model(d).ski?.headlines.map(\.value) == ["Unknown", "Unknown"])
    }

    @Test("what is not known is left out, and a part of a sum is not the sum")
    func missing() async throws {
        var d = try await demo()
        d.activity?.ski = nil // a server without the figures
        d.skiLegs = nil
        d.streams = []
        d.route = nil
        d.activity?.avgHr = nil
        var day = try #require(try model(d).ski)
        #expect(day.headlines.map(\.value) == ["2,280 m"] && day.rows.isEmpty && day.profile == nil)
        #expect(day.facts.map(\.label) == ["Start to finish"])

        d.activity?.descentM = nil
        d.activity?.elapsedS = nil
        day = try #require(try model(d).ski)
        #expect(day.headlines.isEmpty && day.facts.isEmpty)

        // Looked for and not there: said, and never a zero.
        d.skiLegs = []
        #expect(try model(d).ski?.facts == [Fact(label: "Runs", value: "No runs found", detail: nil)])

        d.skiLegs = [SkiLeg(legIndex: 0, kind: "run", startedAt: "2026-11-28T09:05:00Z", endedAt: "2026-11-28T09:10:00Z", verticalM: 300, distanceM: nil),
                     SkiLeg(legIndex: 1, kind: "run", startedAt: "2026-11-28T09:20:00Z", endedAt: nil, verticalM: 200, distanceM: nil),
                     SkiLeg(legIndex: 2, kind: "carpet", startedAt: "2026-11-28T09:30:00Z", endedAt: nil, verticalM: 1, distanceM: nil)]
        day = try #require(try model(d).ski)
        #expect(day.headlines == [Fact(label: "Total descent", value: "500 m", detail: "your runs added up")])
        #expect(day.facts == [Fact(label: "Runs found", value: "2", detail: "by the watch or by height")])
        #expect(day.rows.map { $0.title(nil) } == ["Run 1 · 300 m", "Run 2 · 200 m"] && day.rows[1].detail == nil)
        #expect(day.rows.allSatisfy { !$0.isPlaced })
        d.skiLegs?[1].verticalM = nil
        #expect(try model(d).ski?.headlines.isEmpty == true)
    }

    @Test("away from the lifts the climb leads, and an unknown one is said", arguments: ["alpineSkiing:backcountry", "backcountry_skiing", "SkiMountaineering"])
    func backcountry(raw: String) async throws {
        var d = try await demo()
        d.activity?.ski = nil
        d.activity?.sportRaw = raw
        #expect(try model(d).ski?.headlines == [Fact(label: "Total climb", value: "Unknown", detail: nil), Fact(label: "Total descent", value: "2,280 m", detail: nil)])
        #expect(SkiDay.short(try #require(d.activity)) == "↑ unknown ↓2,280 m")
        d.activity?.ascentM = 1_210
        #expect(try model(d).ski?.headlines.first == Fact(label: "Total climb", value: "1,210 m", detail: nil))
        #expect(SkiDay.short(try #require(d.activity)) == "↑1,210 m ↓2,280 m")
        // At a resort the watch's climb is not the skier's.
        d.activity?.sportRaw = "resort_skiing_snowboarding"
        #expect(try model(d).ski?.headlines.map(\.label) == ["Total descent"])
    }

    @Test("in the list a ski day has its descent and no distance, and no other sport has a ski page")
    func list() async throws {
        let page = try #require(await FixtureReads().activities(limit: 50)).value
        let row = try #require(ActivityListModel.weeks(page, timeZone: utc).flatMap(\.rows).first { $0.id == "a-ski" })
        #expect(row.title == "Ski day" && row.facts == "1:51:40 · ↓2,280 m" && row.symbol == "figure.skiing.downhill")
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
        #expect(days["2026-12-08"]?.map(\.word) == ["Run", "Ski"] && days["2026-12-08"]?.last?.spoken == "ski done")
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
    @Test("the made-up day over the made-up pistes: laps share a name, and the trees are off the marked runs")
    func demoDay() async throws {
        let route = try #require(try model(try await demo()).route)
        let map = try #require(try SkiMap(around: route, from: PMTiles(file: pack)))
        let places = SkiNames.places(route, on: map)
        #expect(places[0] == SkiPlace(name: "Quail Express", difficulty: nil) && places[4]?.name == "Raven Chair")
        #expect(places[1] == SkiPlace(name: "Fern Way", difficulty: .novice) && places[11] == places[1])
        #expect(places[3] == SkiPlace(name: "Long Meadow", difficulty: .intermediate))
        #expect(places[5] == SkiPlace(name: "Raven Gully", difficulty: .advanced))
        #expect(places[9] == SkiPlace(name: "Drop Stone", difficulty: .expert))
        #expect(places[7] == SkiPlace(name: nil, difficulty: nil, isOffMarked: true))
        #expect(places[8] == nil && route.legs[8].kind == .climb, "a climb is on no piste and no lift")
    }

    @Test("in 3D every piste is cut out of the woods and named, but not a glade")
    func cutInThreeD() async throws {
        let route = try #require(try model(try await demo()).route), ski = try PMTiles(file: pack)
        let (sw, ne) = route.corners, box = try #require(TerrainBox(south: sw.lat, west: sw.lon, north: ne.lat, east: ne.lon))
        let grid = TerrainGrid(box: box, heights: (0..<(box.columns * box.rows)).map { Float(1_800 + $0 % box.columns) })
        let scene = try #require(TerrainModel(route: route, grid: grid))
        struct Woods: GroundSource {
            func ground(_ box: TerrainBox, columns: Int, rows: Int) throws -> GroundData? {
                let n = columns * rows
                return GroundData(columns: columns, rows: rows, classes: [UInt8](repeating: CoverClass.trees, count: n), regions: [UInt8](repeating: 0, count: n), tint: [UInt8](repeating: 0, count: n * 3), names: [:])
            }
        }
        let summer = try LandCover(model: scene, streets: nil, trails: nil, ground: Woods())
        let winter = try LandCover(model: scene, streets: nil, trails: nil, ground: Woods(), ski: ski)
        let way = try #require(winter.trails.first { $0.name == "Fern Way" }), middle = way.line[way.line.count / 2]
        let at = winter.index(middle.x, middle.y)
        #expect(summer.wood.values[at] == 255 && winter.wood.values[at] < 60)
        #expect(summer.trails.isEmpty)
        #expect(winter.wood.values.filter { $0 > 200 }.count > winter.wood.values.count / 2, "the woods between them stand")
    }

    @Test("in 3D the line of a lift has a colour of its own, in every look")
    func liftsInThreeD() async throws {
        let route = try #require(try model(try await demo()).route)
        let (sw, ne) = route.corners, box = try #require(TerrainBox(south: sw.lat, west: sw.lon, north: ne.lat, east: ne.lon))
        let scene = try #require(TerrainModel(route: route, grid: TerrainGrid(box: box, heights: [Float](repeating: 1_800, count: box.columns * box.rows))))
        let line = try #require(SceneLine(scene))
        #expect(line.legs.contains { $0.kind == .lift } && line.legs.contains { $0.kind == .run })
        for look in MapLook.allCases {
            for dark in [false, true] {
                let light = SceneLook.of(look, dark: dark, Setting(isSnowy: true))
                #expect(light.lift != light.line)
                let band = line.band(light.line, lift: light.lift, on: scene).corners
                #expect(stride(from: 0, to: band.count, by: 16).contains { band[$0 + 12] == light.lift.x && band[$0 + 15] > 2 })
            }
        }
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
        #expect(try place([("A", .easy, 50, 0, 1_000)]) == nil)
        #expect(try place([("A", .easy, 70, 0, 1_000)]) == SkiPlace(name: nil, difficulty: nil, isOffMarked: true))
        #expect(try place([("A", .easy, 0, 0, 450)]) == nil)
        #expect(try place([("A", .easy, 0, 0, 300)])?.isOffMarked == true)
        // A map with no piste here cannot say it was off them.
        #expect(try place([]) == nil)
        // The stretch skied, on a piste that goes on far above and below it.
        #expect(try place([("A", .easy, 0, -4_000, 5_000)])?.name == "A")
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
        // Two lifts that fit: side by side, or each for a part of the way.
        #expect(try place([("Old", nil, 8, 0, 1_000), ("New", nil, -8, 0, 1_000)], kind: .lift) == nil)
        #expect(try place([("Old", nil, 0, 0, 550), ("New", nil, 0, 550, 1_000)], kind: .lift) == nil)
        #expect(try place([("Ridden", nil, 0, -500, 1_500), ("Crossed", nil, 0, 0, 150)], kind: .lift)?.name == "Ridden")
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
        let style = SkiStyle.withRegion(try Self.shipped(look, dark: false), address: "file:///maps/ski.pmtiles", signs: .europe)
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

    @Test("a ski day's descents are solid, its climbs dashed and its lifts thin, and the picked run is on top")
    func day() throws {
        let style = SkiStyle.withDay(try Self.shipped(.standard, dark: true)), ids = Self.ids(style)
        #expect(ids.filter { $0.hasPrefix("ski") || $0.hasPrefix("route") } == ["route-edge", "route", "ski-climb-edge", "ski-climb", "ski-day-edge", "ski-day", "ski-pick-edge", "ski-pick"])
        func width(_ id: String) -> Double {
            let layer = (style["layers"] as? [[String: Any]])?.first { $0["id"] as? String == id }
            return (layer?["paint"] as? [String: Any])?["line-width"] as? Double ?? 0
        }
        let climb = (style["layers"] as? [[String: Any]])?.first { $0["id"] as? String == "ski-climb" }
        #expect((climb?["paint"] as? [String: Any])?["line-dasharray"] != nil && width("ski-climb") > width("route"))
        #expect(width("route") < 2 && width("ski-day") >= 4 && width("ski-pick") > width("ski-day"))
        #expect(Set(SkiStyle.dayLayers).isSubset(of: Set(ids)))
        #expect(JSONSerialization.isValidJSONObject(style))
        // The bands of a run still find their place in the style of any other day.
        #expect(Self.ids(try Self.shipped(.standard, dark: true)).contains("route"))
    }

    @Test("skiing has one switch, only where the region has the file")
    func part() {
        #expect(!MapPart.offered(ski: false).contains(.ski) && MapPart.offered(ski: true, solid: true) == MapPart.allCases)
        #expect(!MapPart.offered(ski: true).contains(.flakes))
        #expect(MapPart.layers(SkiStyle.layers, off: [.ski]).values.allSatisfy { !$0 })
        let named = MapPart.layers(SkiStyle.layers, off: [.names])
        #expect(named["ski-piste"] == true && named["ski-piste-name"] == false && named["ski-mark"] == true)
        #expect(named.count == SkiStyle.layers.count)
    }

    private func marks(_ signs: SkiSigns) -> [SkiSign.Mark?] { SkiDifficulty.allCases.map { signs.sign($0)?.mark } }
    private func colours(_ signs: SkiSigns) -> [String?] { SkiDifficulty.allCases.map { signs.sign($0)?.hex } }

    @Test("the region says which signs, and red is never a plain circle beside green")
    func signs() {
        #expect(marks(.northAmerica) == [.circle, .circle, .square, .diamond, .doubleDiamond, nil, nil])
        #expect(marks(.europe) == [.circle, .circle, .ring, .circle, .circle, nil, nil] && marks(.japan) == marks(.europe))
        let (green, blue, red, black) = (SkiSign.green, SkiSign.blue, SkiSign.red, SkiSign.black)
        #expect(colours(.northAmerica) == [green, green, blue, black, black, nil, nil])
        #expect(colours(.europe) == [green, blue, red, black, black, nil, nil])
        #expect(colours(.japan) == [green, green, red, black, black, nil, nil])
        // Not said, or not known: words and no colour.
        #expect(SkiSigns(region: nil) == .words && SkiSigns(region: "andes") == .words && SkiSigns(region: "japan") == .japan)
        #expect(marks(.words).allSatisfy { $0 == nil })
        for s in SkiSigns.allCases { for d in SkiDifficulty.allCases { #expect((s.sign(d)?.hex == red) == (s.sign(d)?.mark == .ring)) } }
    }

    @Test("a sign's colour stands out from its edge, and the credit names both sources and the licence")
    func contrast() {
        func light(_ hex: String) -> Double {
            let c = SkiSign.colour(hex)!
            func one(_ v: Double) -> Double { v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4) }
            return 0.2126 * one(c.x) + 0.7152 * one(c.y) + 0.0722 * one(c.z)
        }
        let signs = SkiSigns.allCases.flatMap { s in SkiDifficulty.allCases.compactMap(s.sign) }
        for hex in Set(signs.map(\.hex)).union([SkiStyle.liftColour, SkiStyle.plain]) {
            #expect((light(SkiSign.edge) + 0.05) / (light(hex) + 0.05) >= 4.5, "\(hex)")
        }
        #expect(signs.flatMap(\.corners).flatMap { $0 }.allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) })
        for part in ["OpenStreetMap", "Overture Maps Foundation", "ODbL"] { #expect(SkiCredit.words.contains(part)) }
    }

    @Test("a piste is grey until its sign can be read, and freeride is dashed")
    func pistes() throws {
        func paint(_ id: String, _ signs: SkiSigns) throws -> [String: Any] {
            try #require(SkiStyle.lines(signs).first { $0["id"] as? String == id }?["paint"] as? [String: Any])
        }
        let colour = try #require(try paint("ski-piste", .europe)["line-color"] as? [Any])
        #expect(colour[2] as? String == SkiStyle.plain && colour[3] as? Double == SkiStyle.marksFrom)
        #expect(try paint("ski-piste", .words)["line-color"] as? String == SkiStyle.plain)
        #expect(try paint("ski-piste-free", .europe)["line-dasharray"] != nil && paint("ski-piste-free", .europe)["line-color"] as? String == SkiStyle.plain)
        for signs in SkiSigns.allCases {
            #expect((SkiStyle.lines(signs) + SkiStyle.words(signs)).compactMap { $0["id"] as? String } == Self.ids(["layers": SkiStyle.layers]))
        }
    }

    /// Checked against MapLibre's own rules by hand: SKI_STYLES=<folder> writes them.
    @Test(.enabled(if: ProcessInfo.processInfo.environment["SKI_STYLES"] != nil))
    func write() throws {
        for signs in SkiSigns.allCases {
            let style = SkiStyle.withDay(SkiStyle.withRegion(try Self.shipped(.standard, dark: false), address: "PACK/ski.pmtiles", signs: signs))
            let folder = ProcessInfo.processInfo.environment["SKI_STYLES"]!
            try JSONSerialization.data(withJSONObject: style).write(to: URL(fileURLWithPath: "\(folder)/\(signs.rawValue).json"))
        }
    }
}
