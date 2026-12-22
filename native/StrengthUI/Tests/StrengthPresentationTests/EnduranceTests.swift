import Foundation
import StrengthReads
import Testing
@testable import StrengthPresentation

@Suite("Activity list")
struct ActivityListTests {
    func fixture() async throws -> [ActivityWeek] {
        let page = try #require(await FixtureReads().activities(limit: 50))
        return ActivityListModel.weeks(page.value, timeZone: utc)
    }

    @Test("rows say unknown, unrated and indoor in words, never as zero")
    func rows() async throws {
        let weeks = try await fixture()
        #expect(weeks.map(\.id) == ["2026-12-07", "2026-11-30", "2026-11-23"])
        #expect(weeks[0].rows[0].title == "Treadmill run")
        #expect(weeks[0].rows[0].facts == "40:00 · 7.1 km · no elevation (indoor)")
        #expect(weeks[1].rows[1].facts == "1:02:15 · 10.3 km · ↑35 ↓ unknown")
        #expect(weeks[1].rows[1].rating == "unrated")
    }

    @Test("one effort in two sources is one row that names the copy that counts")
    func copies() async throws {
        let row = try await fixture()[1].rows[0]
        #expect(row.copies == "2 copies")
        #expect(row.source == "your file (counts) + Garmin")
    }

    @Test("a week's totals are the server's, and say what they leave out")
    func summary() async throws {
        let weeks = try await fixture()
        #expect(weeks[1].summary == "2 runs · 3:32:28 · 34.9 km · ↑1,365 m · ↓1,350 m + 1 unknown")
        #expect(weeks[2].summary == "1 walk or hike · 1:25:00 · 5.2 km · ↑410 m · ↓405 m")
        #expect(weeks[0].summary == "1 run · 40:00 · 7.1 km")
    }

    @Test("a week is the athlete's calendar week")
    func zone() {
        let page = ActivityPage(activities: [Activity(id: "x", sport: "run", startedAt: "2026-12-06T18:00:00+00:00")], copies: [], weeks: [])
        #expect(ActivityListModel.weeks(page, timeZone: utc).first?.id == "2026-11-30")
        #expect(ActivityListModel.weeks(page, timeZone: auckland).first?.id == "2026-12-07")
        #expect(ActivityListModel.weeks(page, timeZone: utc).first?.summary == nil)
    }
}

@Suite("Activity detail")
struct ActivityDetailTests {
    func model(_ id: String) async throws -> ActivityDetailModel {
        let detail = try #require(await FixtureReads().activity(id: id))
        return try #require(ActivityDetailModel.build(detail.value, timeZone: utc))
    }

    func fact(_ m: ActivityDetailModel, _ label: String) -> Fact? { m.facts.first { $0.label == label } }

    @Test("the source's descent and the smoothed one sit side by side")
    func full() async throws {
        let m = try await model("a-trail")
        #expect(m.title == "Long trail run")
        #expect(m.subtitle == "Trail run · Sat 5 Dec · 07:12 to 09:52 · fenix 7 Pro Solar")
        #expect(m.rating == "RPE 5 · recorded Sat 5 Dec 10:21, 29 min after")
        #expect(fact(m, "Descent") == Fact(label: "Descent", value: "↓1,350 m", detail: "from altitude, smoothed: 1,365 m"))
        #expect(fact(m, "Heart rate")?.detail == "max 168 · chest strap")
        #expect(fact(m, "Power")?.detail == "Stryd or another footpod")
        #expect(fact(m, "Pace")?.value == "6:10 /km")
        #expect(m.laps.first == LapRow(id: 0, time: "30:12", km: "5.0", pace: "6:02", hr: "132", ascent: "210", descent: "140"))
        #expect(m.intensity.map(\.value) == ["122 min", "34 min", "4 min"])
        #expect(m.route != nil && m.routeCaption.contains("200 m"))
        #expect(m.notes.first?.value.contains("71 g/h") == true)
    }

    @Test("indoors: no route, no elevation, and neither is zero")
    func treadmill() async throws {
        let m = try await model("a-tread")
        #expect(m.route == nil && m.routeCaption == "No route: indoors, no GPS.")
        #expect(fact(m, "Ascent")?.value == "not recorded")
        #expect(m.charts.first { $0.kind == .elevation }?.caption == "No elevation indoors")
    }

    @Test("a file with gain only: descent unknown, no heart rate, not rated")
    func partial() async throws {
        let m = try await model("a-file")
        #expect(fact(m, "Descent")?.value == "unknown")
        #expect(fact(m, "Heart rate")?.value == "none")
        #expect(m.rating == "Not rated")
        #expect(m.charts.isEmpty)
    }

    @Test("a domain without its boundary is not evaluable, never 0 and never easy")
    func domains() {
        let none = RunDomainTime(moderateS: 0, heavyS: 0, severeS: 0, notEvaluableS: 2_890, lowerBasis: nil, upperBasis: "speed")
        let out = ActivityDetailModel.intensity(none)
        #expect(out.map(\.value) == ["not evaluable", "not evaluable", "0 min", "48 min"])
        #expect(out.last?.detail == "never counted as easy")
    }

    @Test("an activity that no longer counts has no model")
    func gone() { #expect(ActivityDetailModel.build(ActivityDetail(activity: nil), timeZone: utc) == nil) }

    @Test("a missing stretch breaks the line; a stop has no pace")
    func gaps() {
        let time: [Double?] = (0..<100).map(Double.init)
        let hr: [Double?] = (0..<100).map { (40..<60).contains($0) ? nil : 120 }
        let speed: [Double?] = (0..<100).map { $0 < 50 ? 3 : 0 }
        let built = ActivityCharts.build([
            ActivityStream(channel: "time", samples: time), ActivityStream(channel: "heart_rate", samples: hr),
            ActivityStream(channel: "speed", samples: speed),
        ], indoor: false).charts
        #expect(Set(built[0].points.map(\.run)) == [0, 1])
        #expect(built[0].points.count == 80)
        #expect(built[1].points.count == 50)
        #expect(built[1].caption == "5:33 /km to 5:33 /km, faster is higher")
    }

    @Test("thinning keeps a long run to a drawable size and one unbroken line")
    func thin() {
        let time: [Double?] = (0..<20_000).map { Double($0) * 5 }
        let points = ActivityCharts.thin(time, time.map { _ in 150 }, 99_995, -.infinity)
        #expect(points.count == ActivityCharts.maxPoints)
        #expect(Set(points.map(\.run)) == [0])
    }

    @Test("the scrubber reads every channel at one time")
    func readout() async throws {
        let text = try await model("a-trail").readout(at: 4_320)
        #expect(text.hasPrefix("1:12:00 · "))
        #expect(text.contains("bpm") && text.contains("/km") && text.contains(" m") && text.hasSuffix("W"))
    }

    @Test("Google's own polyline example decodes, and the drawing keeps north up and true proportion")
    func route() throws {
        let points = RouteDrawing.decode("_p~iF~ps|U_ulLnnqC_mqNvxq`@")
        #expect(points.map(\.lat) == [38.5, 40.7, 43.252])
        #expect(points.map(\.lon) == [-120.2, -120.95, -126.453])
        let d = try #require(RouteDrawing(ActivityRoute(segments: ["_p~iF~ps|U_ulLnnqC_mqNvxq`@"], kmMarkers: [[1, 40.7, -120.95]], trimRadiusM: 200)))
        let all = d.lines.flatMap { $0 }
        #expect(all.allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) })
        #expect(all.first!.y > all.last!.y)
        #expect(d.markers.first?.at == all[1])
        #expect(RouteDrawing(ActivityRoute(segments: ["~"], kmMarkers: [], trimRadiusM: 200)) == nil)
    }
}

@Suite("Wellness")
struct WellnessTests {
    @Test("each signal shows its mean, count and band; weight says who measured it")
    func full() async throws {
        let s = try #require(await FixtureReads().wellness(since: "2026-11-11", weighedSince: "2026-11-10T00:00:00Z")).value
        let tiles = WellnessModel.tiles(s, today: "2026-12-08", unit: .kg, timeZone: utc)
        #expect(tiles.map(\.title) == ["Sleep", "Resting heart rate", "HRV, overnight", "Weight"])
        #expect(tiles[0].value == "7 h 12 min")
        #expect(tiles[0].valueNote == "7-day mean, n=7")
        #expect(tiles[1].bandText == "Your 28-day band 50 bpm to 54 bpm (n=28)")
        #expect(tiles[2].points.count == 27)
        #expect(tiles[3].value == "78.4 kg")
        #expect(tiles[3].bandText == "3 in 28 days: 2 from a scale, 1 typed by you")
        #expect(tiles[3].attribution == "Garmin + you")
    }

    func signal(n: Int, baseline: Int, days: Int, evaluable: Bool = false) -> WellnessSignal {
        WellnessSignal(item: "hrv_overnight_ms", origin: "garmin_api", attribution: "Garmin", today: "2026-12-08", recentMean: n > 0 ? 60 : nil,
                       recentN: n, baselineN: baseline, bandLow: 55, bandHigh: 65, historyDays: days, evaluable: evaluable)
    }

    @Test("too few nights is said; no band and no mean are invented")
    func partial() {
        func tile(_ s: WellnessSignal) -> WellnessTile {
            WellnessModel.tiles(WellnessSnapshot(signals: [s], nights: [], weighIns: []), today: "2026-12-08", unit: .kg, timeZone: utc)[0]
        }
        let young = tile(signal(n: 5, baseline: 9, days: 14))
        #expect(young.value == "60 ms" && young.band == nil)
        #expect(young.bandText == "Band: not enough nights yet (n=9)")
        #expect(tile(signal(n: 2, baseline: 20, days: 90)).value == "Not enough data")
        #expect(tile(signal(n: 0, baseline: 20, days: 90)).value == "No recent nights")
        #expect(tile(signal(n: 5, baseline: 20, days: 90)).bandText == "Band: none, these nights did not vary (n=20)")
    }

    @Test("no weigh-ins is a plain statement, in the athlete's window and unit")
    func weight() {
        let old = WeighIn(measuredAt: "2026-10-01T07:00:00+00:00", weightKg: 80, origin: "manual")
        let recent = WeighIn(measuredAt: "2026-12-07T07:00:00+00:00", weightKg: 80, origin: "manual")
        func tile(_ w: [WeighIn]) -> WellnessTile {
            WellnessModel.tiles(WellnessSnapshot(signals: [], nights: [], weighIns: w), today: "2026-12-08", unit: .lb, timeZone: utc)[0]
        }
        #expect(tile([old]).value == "No weigh-ins")
        #expect(tile([old, recent]).value == "176.4 lb")
        #expect(tile([old, recent]).points.count == 1)
    }
}
