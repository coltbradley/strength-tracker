// Miles over the main surfaces. Every other test here reads kilometres, which
// stay the default; a test asks for miles for itself only (`DistanceUnit.$override`).

import Foundation
import StrengthCore
import Testing
@testable import StrengthPresentation
@testable import StrengthReads

private func miles<T>(_ work: () throws -> T) rethrows -> T { try DistanceUnit.$override.withValue(.mi, operation: work) }
private func detail(_ id: String) async throws -> ActivityDetail { try #require(await FixtureReads().activity(id: id)?.value) }
private func inMiles(_ d: ActivityDetail) throws -> ActivityDetailModel { try miles { try #require(ActivityDetailModel.build(d, timeZone: utc)) } }

@Suite("Kilometres and miles")
struct DistanceTests {
    @Test("each figure is worked out from the metres, in either unit")
    func words() {
        let km = DistanceUnit.km, mi = DistanceUnit.mi
        #expect(km.distance(24_649) == "24.6 km" && mi.distance(24_649) == "15.3 mi" && mi.distance(42_195) == "26.2 mi")
        #expect(km.height(1_330.4) == "1,330 m" && mi.height(1_330.4) == "4,365 ft" && mi.height(-3) == "-10 ft")
        #expect(km.pace(2.557) == "6:31 /km" && mi.pace(2.557) == "10:29 /mi" && mi.pace(0.1) == nil)
        #expect(mi.pace(1_609.344 / 250) == "4:10 /mi" && mi.pace(seconds: 250) == "4:10 /mi" && km.pace(seconds: 250) == "4:10 /km")
        #expect(km.speed(15.8) == "57 km/h" && mi.speed(15.8) == "35 mph")
        #expect(km.about(100) == "100 m" && mi.about(100) == "330 ft" && mi.about(200) == "660 ft")
        #expect(km.wholeDistance(2_840_000) == "2,840 km" && mi.wholeDistance(2_840_000) == "1,765 mi")
        // Rounded once: 1.6 km would be 1.0 mi, the 1,640 m it stands for are not.
        #expect(mi.distanceNumber(1_699) == "1.1")
    }

    @Test("a step of a plan stays in metres while it is an interval")
    func steps() {
        let km = DistanceUnit.km, mi = DistanceUnit.mi
        #expect([400, 1_000, 1_200, 3_000].map { mi.step($0, from: 1000) } == ["400 m", "1,000 m", "1,200 m", "3,000 m"])
        #expect(mi.step(1_609, from: 1000) == "1 mi" && mi.step(804.7, from: 5000) == "0.5 mi" && mi.step(800, from: 5000) == "800 m")
        #expect(mi.step(10_000, from: 5000) == "6.2 mi" && km.step(3_000, from: 1000) == "3.0 km" && km.step(3_000, from: 5000) == "3,000 m")
        #expect(miles { RepSession.lengthLabel(400) + ", " + RepSession.lengthLabel(3_000) } == "400 m, 3 km")
    }

    @Test("a test's own unit is nobody else's")
    func override() async {
        #expect(DistanceUnit.current == .km)
        await withTaskGroup(of: Bool.self) { group in
            for i in 0..<20 {
                group.addTask {
                    let unit: DistanceUnit = i % 2 == 0 ? .mi : .km
                    return await DistanceUnit.$override.withValue(unit) {
                        await Task.yield()
                        return EnduranceText.distance(1_609.344) == (unit == .mi ? "1.0 mi" : "1.6 km")
                    }
                }
            }
            for await right in group { #expect(right) }
        }
    }

    // MARK: a run

    @Test("a run: its facts, laps, climbs, charts and lists")
    func run() async throws {
        let d = try await detail("a-trail"), m = try inMiles(d), activity = try #require(d.activity)
        func fact(_ label: String) -> Fact? { (m.lead + m.facts).first { $0.label == label } }
        #expect(fact("Distance")?.value.hasSuffix(" mi") == true && fact("Pace")?.value == "9:55 /mi", "6:10 /km turned into miles would be 9:56")
        #expect(fact("Descent") == Fact(label: "Descent", value: "↓4,429 ft", detail: "from altitude, smoothed: 4,478 ft"))
        // The watch's own laps, only worded.
        let km = try #require(ActivityDetailModel.build(d, timeZone: utc))
        #expect(m.laps.count == km.laps.count && m.laps.map(\.time) == km.laps.map(\.time))
        #expect(m.laps.first.map { [$0.km, $0.pace, $0.ascent, $0.descent] } == ["3.1", "9:43", "689", "459"])
        #expect(miles { LapRow.heads } == ["Lap", "Time", "mi", "/mi", "bpm", "↑ ft", "↓ ft"] && LapRow.heads.contains("/km"))
        #expect(m.routeCaption.contains("last 660 ft are"))
        #expect(m.charts.filter { $0.kind == .pace || $0.kind == .elevation }.allSatisfy { $0.caption.contains("/mi") || $0.caption.hasSuffix(" ft") })
        let read = miles { m.readout(at: 3_600) }
        #expect(read.contains(" /mi") && read.contains(" ft"), "\(read)")
        for text in m.climbs.flatMap({ [$0.label, $0.value] }) { #expect(text.hasPrefix("From mile ") || text.contains(" ft up in ") && text.hasSuffix(" mi")) }
        #expect(miles { ActivityListModel.elevation(activity) }.hasSuffix(" ↓4,429 ft"))
    }

    @Test("the playhead, the colours' legends and the route's markers")
    func route() async throws {
        let route = try #require(RouteDrawing(ActivityRoute(
            segments: [ActivityDetailTests.encode([(0.2 * ActivityDetailTests.km, 0), (5.8 * ActivityDetailTests.km, 0)])],
            kmMarkers: (1...5).map { [Double($0), Double($0) * ActivityDetailTests.km, 0] }, trimRadiusM: 200)))
        let same = try miles { try #require(RouteDrawing(ActivityRoute(
            segments: [ActivityDetailTests.encode([(0.2 * ActivityDetailTests.km, 0), (5.8 * ActivityDetailTests.km, 0)])],
            kmMarkers: (1...5).map { [Double($0), Double($0) * ActivityDetailTests.km, 0] }, trimRadiusM: 200))) }
        #expect(route.markers.map(\.number) == [1, 2, 3, 4, 5] && same.markers.map(\.number) == [1, 2, 3] && same.anchors == route.anchors)
        for m in same.markers {
            let lat = same.place(m.at).lat
            #expect(abs(lat / ActivityDetailTests.km * 1000 - Double(m.number) * 1_609.344) < 5, "mile \(m.number) is a mile further")
        }

        let run = try inMiles(try await detail("a-trail"))
        let line = try #require(run.timeline)
        let facts = miles { line.moment(at: 3_600).facts }
        #expect(facts.first { $0.label == "Distance" }?.value.hasSuffix(" mi") == true && facts.first { $0.label == "Height" }?.value.hasSuffix(" ft") == true)
        #expect(!line.highlights.isEmpty && !line.highlights.contains { $0.value.hasSuffix(" /km") || $0.value.hasSuffix(" m") || $0.value.hasSuffix(" m up") })
        let pace = try #require(run.route?.tints.first { $0.kind == .speed })
        #expect(pace.bands[0].range.hasPrefix("over ") && pace.bands[0].range.hasSuffix(" /mi"))
        #expect(run.route?.tints.first { $0.kind == .steepness }?.notes.first == "Smoothed over about 330 ft.")
    }

    // MARK: skiing

    @Test("a ski day in feet and mph, with round bands of speed")
    func ski() async throws {
        let d = try await detail("a-ski"), m = try inMiles(d), day = try #require(m.ski)
        #expect(day.headlines.first?.value == "7,480 ft" && day.facts.first { $0.label == "Climbed" }?.value == "1,050 ft")
        #expect(day.facts.first { $0.label == "Top speed" }?.value == "39 mph")
        #expect(day.rows[8].title(nil) == "Climb 1 · 1,050 ft" && day.rows[8].detail == "41:58 · 1.1 mi")
        #expect(day.rows[1].detail == "5:36 · 1.6 mi · top 29 mph")
        #expect(day.profile?.caption == "1,132 to 2,575 ft")
        let speed = try #require(m.route?.tints.first { $0.kind == .speed })
        #expect(speed.bands.map(\.range) == ["under 10 mph", "10 to 20", "20 to 30", "30 to 40", "over 40"])
        #expect(DistanceUnit.km.skiSpeeds.names == ["under 15 km/h", "15 to 30", "30 to 45", "45 to 60", "over 60"])
        for unit in DistanceUnit.allCases {
            #expect(zip(unit.skiSpeeds.edges, unit == .km ? [15, 30, 45, 60] : [10, 20, 30, 40]).allSatisfy { abs(unit.fast($0) - Double($1)) < 1e-9 })
        }
        #expect(m.timeline.map { l in miles { l.moment(at: 500).facts.first?.value.hasSuffix(" mph") } } == true)
        let season = try #require(miles { SkiSeason.build([SkiDayRecord(activity: d.activity!)], timeZone: utc) }.first)
        #expect(season.headlines.first?.value == "7,480 ft" && season.top?.value == "39 mph" && season.days.first?.height == "↓7,480 ft")
        #expect(season.days.first?.spoken.contains("7,480 ft down") == true)
    }

    // MARK: weeks

    @Test("the charts are drawn in the unit they are labelled in")
    func charts() async throws {
        let data = try #require(await FixtureReads().legsTrend(TrendWindow.ending("2026-12-08", weeks: 12))?.value)
        let km = LegsTrendModel.build(data).running, mi = miles { LegsTrendModel.build(data) }.running
        #expect(mi.map(\.title) == ["Longest run, minutes", "Running time, minutes", "Distance, mi", "Descent, feet", "Ascent, feet"])
        for (a, b, scale) in [(km[2], mi[2], 1.609344), (km[3], mi[3], 0.3048), (km[4], mi[4], 0.3048)] {
            #expect(!a.bars.isEmpty && zip(a.bars, b.bars).allSatisfy { abs($0.value - $1.value * scale) < 1e-6 })
            #expect(zip(a.bands, b.bands).allSatisfy { abs($0.low - $1.low * scale) < 1e-6 && abs($0.high - $1.high * scale) < 1e-6 })
            #expect(!b.weeks.contains { $0.text.contains(" km") || $0.text.contains(" m ") || $0.text.contains(" m,") })
        }
        #expect(km[0] == mi[0] && km[1] == mi[1])
    }

    // MARK: typed

    @Test("a distance typed in miles comes back as it was typed, and is kept in kilometres")
    func typed() throws {
        var run = RunContent(plannedOn: "2026-12-12", title: "Long run")
        for hundredths in 1...6_000 {
            let text = PlanImportText.number(Double(hundredths) / 100, 2)
            var form = PlanRunForm(run, unit: .mi)
            form.distance = text
            var saved = try form.content()
            #expect(abs((saved.distanceKm ?? 0) - Double(hundredths) / 100 * 1.609344) <= 0.005 + 1e-9)
            // The column holds two decimals.
            saved.distanceKm = saved.distanceKm.map { ($0 * 100).rounded() / 100 }
            let again = PlanRunForm(saved, unit: .mi)
            #expect(again.distance == text && again.isUnchanged)
        }
        // Opened and saved in the other unit, nothing moves.
        run.distanceKm = 12.35
        for unit in DistanceUnit.allCases {
            var form = PlanRunForm(run, unit: unit)
            form.title = "Longer run"
            #expect(try form.content().distanceKm == 12.35)
        }
        var form = PlanRunForm(run, unit: .mi)
        #expect(form.distance == "7.67" && form.distanceLabel == "Distance, mi" && PlanRunForm(run).distanceLabel == "Distance, km")
        form.distance = "far"
        #expect(throws: PlanImportProblem("Write the distance in mi, like 12.5, or leave it empty.")) { try form.content() }
    }

    @Test("a total that is the steps added up follows them exactly, also in miles")
    func added() throws {
        var run = RunContent(plannedOn: "2026-12-12", title: "Track")
        run.steps = [PlanStep(kind: "work", distanceM: 2_000), PlanStep(kind: "work", distanceM: 10_300)]
        run.distanceKm = 12.3
        var form = PlanRunForm(run, unit: .mi)
        form.removeStep(0)
        #expect(form.distance == "6.4")
        let saved = try form.content()
        #expect(saved.distanceKm == 10.3)
        #expect(miles { PlanImportText.facts(saved) } == "6.4 mi")
    }

    // MARK: a film and the maps

    @Test("a film in miles is another film; one in kilometres is the film it always was")
    func film() throws {
        func spec(_ unit: DistanceUnit) -> FilmSpec {
            FilmSpec(activity: "a", owner: "o", hidesEnds: true, look: .standard, isDark: false, frames: 570, content: ["x"], unit: unit)
        }
        let km = spec(.km), mi = spec(.mi)
        #expect(km.hash == FilmSpec.mark(["\(FilmSpec.version)", "a", "o", "true", "standard", "false", "", "570", FilmSpec.mark(["x"])]) && mi.hash != km.hash)
        #expect(!String(decoding: try JSONEncoder().encode(km), as: UTF8.self).contains("distance"), "a film left by the last version is still read")
        #expect(try JSONDecoder().decode(FilmSpec.self, from: JSONEncoder().encode(mi)).unit == .mi)
        #expect(mi.inItsUnit { EnduranceText.distance(1_609.344) } == "1.0 mi" && miles { km.inItsUnit { EnduranceText.distance(1_600) } } == "1.6 km")

        let texts = FilmPlan.Texts(title: "Run", day: nil, figures: [.init(.distance, 24_349), .init(.climbed, 1_221.4)], credit: [], unit: .mi), items = FilmPlan.items(texts)
        #expect(["mi", "ft up"].allSatisfy { items.contains(FilmPlan.small($0)) } && ["mi", "ft"].allSatisfy { items.contains(FilmPlan.total($0)) })
        #expect(!items.contains(FilmPlan.small("km")) && !items.contains(FilmPlan.total("m")))
        #expect(FilmPlan.kilometres(24_349, .mi) == "15.1" && FilmPlan.metres(1_221.4, .mi) == "4,007")
    }

    @Test("the flat map's heights and trail lengths, in every look", arguments: MapLook.allCases)
    func map(look: MapLook) throws {
        let shipped = try SkiStyleTests.shipped(look, dark: false), worn = MapUnits.worn(shipped, .mi)
        #expect(NSDictionary(dictionary: MapUnits.worn(shipped, .km)) == NSDictionary(dictionary: shipped))
        #expect(JSONSerialization.isValidJSONObject(worn) && SkiStyleTests.ids(worn) == SkiStyleTests.ids(shipped))
        func text(_ style: [String: Any], _ id: String) throws -> String {
            let layer = try #require((style["layers"] as? [[String: Any]])?.first { $0["id"] as? String == id })
            return String(decoding: try JSONSerialization.data(withJSONObject: try #require((layer["layout"] as? [String: Any])?["text-field"])), as: UTF8.self)
        }
        #expect(try text(worn, "contour-height").contains("0.3048") && text(worn, "contour-height").contains(#""ele""#))
        let peak = try text(worn, "peak")
        #expect(peak.contains(#"" ft""#) && !peak.contains(#"" m""#) && peak.contains(#"["has","elevation"]"#) && peak.contains("name:en") && peak.contains("0.3048"))
        #expect(try text(worn, "leg").contains(#"" mi""#) && !text(worn, "leg").contains(#"" km""#))
        #expect(try text(worn, "km") == text(shipped, "km"), "the run's own markers are already miles")
    }
}
