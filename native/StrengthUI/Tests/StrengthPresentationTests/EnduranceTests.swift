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

    @Test("one kind lists only its own, without the week's totals for everything; the list reaches years back in two steps")
    func oneKind() async throws {
        let page = try #require(await FixtureReads().activities(limit: 50)).value, zone = TimeZone(identifier: "UTC")!
        let runs = ActivityListModel.weeks(page, only: .runs, timeZone: zone).flatMap(\.rows).map(\.id)
        #expect(!runs.isEmpty && runs == page.activities.filter { Sport.isRun($0.sport) }.map(\.id))
        #expect(ActivityListModel.weeks(page, only: .runs, timeZone: zone).allSatisfy { $0.summary == nil })
        #expect(ActivityListModel.more(than: 200) == 800 && ActivityListModel.more(than: 800) == 3_000 && ActivityListModel.more(than: 3_000) == 6_000)
    }

    @Test("rows say unknown, unrated and indoor in words, never as zero")
    func rows() async throws {
        let weeks = try await fixture()
        #expect(weeks.map(\.id) == ["2026-12-07", "2026-11-30", "2026-11-23", "2026-11-09"])
        #expect(weeks[0].rows[0].title == "Treadmill run")
        #expect(weeks[0].rows[0].facts == "40:00 · 7.1 km · no elevation (indoor)")
        #expect(weeks[1].rows[2].facts == "1:02:15 · 10.3 km · ↑35 ↓ unknown")
        #expect(weeks[1].rows[2].rating == "unrated")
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
        #expect(weeks[1].summary == "3 runs · 4:17:28 · 43.2 km · ↑1,365 m + 1 unknown · ↓1,350 m + 2 unknown")
        #expect(weeks[2].summary == "1 run · 1 walk or hike · 2:08:20 · 13.1 km · ↑410 m + 1 unknown · ↓405 m + 1 unknown")
        #expect(weeks[0].summary == "1 run · 40:00 · 7.1 km")
    }

    @Test("a week is the athlete's calendar week")
    func zone() {
        let page = ActivityPage(activities: [Activity(id: "x", sport: "run", startedAt: "2026-12-06T18:00:00+00:00")], copies: [], weeks: [])
        #expect(ActivityListModel.weeks(page, timeZone: utc).first?.id == "2026-11-30")
        #expect(ActivityListModel.weeks(page, timeZone: auckland).first?.id == "2026-12-07")
        #expect(ActivityListModel.weeks(page, timeZone: utc).first?.summary == nil)
    }

    @Test("a page that stops part-way does not head its last week with the whole week's totals")
    func partWeek() {
        let runs = ["2026-12-06", "2026-11-26"].map { Activity(id: $0, sport: "run", startedAt: "\($0)T18:00:00+00:00") }
        let totals = ["2026-11-30", "2026-11-23"].map { EnduranceWeek(weekStart: $0, activities: 4, runs: 4, movingS: nil, distanceM: nil, ascentM: nil, descentM: nil) }
        var page = ActivityPage(activities: runs, copies: [], weeks: totals, hasOlder: true)
        #expect(ActivityListModel.weeks(page, timeZone: utc).map { $0.summary != nil } == [true, false])
        page.hasOlder = false
        #expect(ActivityListModel.weeks(page, timeZone: utc).map { $0.summary != nil } == [true, true])
    }

    @Test("a day without a name counts from one, and no screen calls a phone a Mac")
    func words() {
        #expect(DayTitle.of(nil, index: 0) == "Day 1" && DayTitle.of(" ", index: 2) == "Day 3" && DayTitle.of("Upper A", index: 0) == "Upper A")
        #expect(!Freshness.nothingYet.contains("Mac"))
    }
}

@Suite("Activity detail")
struct ActivityDetailTests {
    func model(_ id: String) async throws -> ActivityDetailModel {
        let detail = try #require(await FixtureReads().activity(id: id))
        return try #require(ActivityDetailModel.build(detail.value, timeZone: utc))
    }

    func fact(_ m: ActivityDetailModel, _ label: String) -> Fact? { (m.lead + m.facts).first { $0.label == label } }

    @Test("the source's descent and the smoothed one sit side by side")
    func full() async throws {
        let m = try await model("a-trail")
        #expect(m.title == "Long trail run")
        #expect(m.subtitle == "Trail run · Sat 5 Dec · 07:12 to 09:52 · fenix 7 Pro Solar")
        #expect(m.lead.map(\.label) == ["Time", "Distance", "Ascent"] && m.lead[0].detail?.hasPrefix("moving ") == true)
        #expect(fact(m, "Ascent, smoothed") != nil && Set(m.lead.map(\.label)).isDisjoint(with: m.facts.map(\.label)))
        #expect(m.rating == "RPE 5 · recorded Sat 5 Dec 10:21, 29 min after")
        #expect(fact(m, "Descent") == Fact(label: "Descent", value: "↓1,350 m", detail: "from altitude, smoothed: 1,365 m"))
        #expect(fact(m, "Heart rate")?.detail == "max 168 · chest strap")
        #expect(fact(m, "Power")?.detail == "Stryd or another footpod")
        #expect(fact(m, "Pace")?.value == "6:10 /km")
        #expect(m.laps.first == LapRow(id: 0, time: "30:12", km: "5.0", pace: "6:02", hr: "132", ascent: "210", descent: "140"))
        #expect(m.intensity.map(\.value) == ["122 min", "34 min", "4 min"])
        #expect(m.route != nil && m.routeCaption.contains("200 m"))
        // A run's fuel has a card of its own.
        #expect(m.fuel == FuelSubject(id: "a-trail", seconds: 9_100) && m.notes.first?.label == "Shoes")
    }

    @Test("indoors: no route, no elevation, and neither is zero")
    func treadmill() async throws {
        let m = try await model("a-tread")
        #expect(m.route == nil && m.routeCaption == "No route: indoors, no GPS.")
        #expect(m.lead.map(\.label) == ["Time", "Distance"] && fact(m, "Ascent")?.value == "not recorded")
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

    @Test("zones: durations with their ranges, the uncovered time in words, the basis with its dates")
    func zones() async throws {
        let z = try await model("a-trail").zoneTime
        #expect(z.rows.map(\.time) == ["23:48", "38:12", "1:11:00", "19:00", "0:00"])
        #expect(z.rows.map(\.range) == ["under 126 bpm", "126 to 139 bpm", "140 to 156 bpm", "157 to 164 bpm", "165 bpm and up"])
        #expect(z.rows[2].fill == 1 && z.rows[4].fill == 0)
        #expect(z.lines == [
            "8:12 of 2:40:12 had no usable heart rate and is in no zone.",
            "In the zones for that day: top of zone 2 139 bpm (measured from a drift test, Sat 21 Nov 2026), threshold heart rate 165 bpm (measured from a race effort, Sat 24 Oct 2026).",
        ])
        #expect(try await model("a-tread").zoneTime.lines.count == 1)
    }

    @Test("zones: each reason there are none is its own sentence, with no rows and no zeros")
    func noZones() async throws {
        func built(_ outcome: String, aet: Int? = nil, lthr: Int? = nil) -> ZoneTimeModel {
            .build(HRZoneTime(outcome: outcome, totalS: 600, uncoveredS: 600, aetBpm: aet, lthrBpm: lthr), isRun: true)
        }
        let all = [try await model("a-file").zoneTime, built("no_anchor"), built("blocked", aet: 165, lthr: 172), built("blocked"), .build(nil, isRun: true)]
        #expect(all.allSatisfy { $0.rows.isEmpty && $0.lines.count == 1 })
        #expect(Set(all.flatMap(\.lines)).count == all.count)
        #expect(all[0].lines[0].contains("no heart rate was recorded"))
        #expect(all[1].lines[0].contains("no confirmed top of zone 2 or threshold heart rate"))
        #expect(all[2].lines[0].contains("164 bpm") && all[2].lines[0].contains("172 bpm"))
    }

    @Test("zones: an estimated line, a missing threshold heart rate, an age formula and a non-run are each said")
    func zoneBasis() {
        let lthrOnly = HRZoneTime(outcome: "ok", totalS: 60, uncoveredS: 0, boundaryEstimated: true, lthrBpm: 172, lthrMeasuredOn: "2025-12-04")
        let a = ZoneTimeModel.basis(lthrOnly, isRun: true)
        #expect(a.contains("threshold heart rate 172 bpm (from Thu 4 Dec 2025)") && a.contains("estimated at 90%"))
        #expect(!a.contains("top of zone 2 1") && !a.contains("running"))
        let aetOnly = HRZoneTime(outcome: "ok", totalS: 60, uncoveredS: 0, boundaryEstimated: false, aetBpm: 140, aetMethod: "maf", aetMeasuredOn: "2026-12-04")
        let b = ZoneTimeModel.basis(aetOnly, isRun: false)
        #expect(b.contains("top of zone 2 139 bpm (estimated from your age (180 minus age), Fri 4 Dec 2026)"))
        #expect(b.contains("no zone 4 or 5") && b.contains("running ones") && !b.contains("90%"))
    }

    @Test("a number set by hand or estimated is never called measured")
    func notMeasured() {
        for method in ["by_hand", "max_hr", "maf"] {
            let z = HRZoneTime(outcome: "ok", totalS: 60, uncoveredS: 0, boundaryEstimated: false, aetBpm: 140, aetMethod: method, aetMeasuredOn: "2026-12-04")
            #expect(!ZoneTimeModel.basis(z, isRun: true).lowercased().contains("measured"), "\(method)")
        }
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
        // And back again: the drawing knows where on the earth it is.
        for (p, at) in zip(points, all) {
            #expect(abs(d.place(at).lat - p.lat) < 1e-9 && abs(d.place(at).lon - p.lon) < 1e-9)
        }
        let (southWest, northEast) = d.corners
        #expect(abs(southWest.lat - 38.5) < 1e-9 && abs(southWest.lon + 126.453) < 1e-9)
        #expect(abs(northEast.lat - 43.252) < 1e-9 && abs(northEast.lon + 120.2) < 1e-9)
    }

    /// Google's encoding, for made-up lines.
    static func encode(_ points: [(Double, Double)]) -> String {
        var out = "", last = (0, 0)
        for p in points {
            let now = (Int((p.0 * 1e5).rounded()), Int((p.1 * 1e5).rounded()))
            for d in [now.0 - last.0, now.1 - last.1] {
                var v = d < 0 ? ~(d << 1) : d << 1
                while v >= 0x20 {
                    out.unicodeScalars.append(UnicodeScalar(UInt8((0x20 | (v & 0x1f)) + 63)))
                    v >>= 5
                }
                out.unicodeScalars.append(UnicodeScalar(UInt8(v + 63)))
            }
            last = now
        }
        return out
    }

    /// Degrees of latitude in a kilometre.
    static let km = 1000 / (6_371_008.8 * .pi / 180)

    static func steady(_ seconds: Int, _ speed: Double?) -> [ActivityStream] {
        let time = stride(from: 0, through: seconds, by: 10).map(Double.init)
        return [ActivityStream(channel: "time", samples: time.map { $0 }), ActivityStream(channel: "speed", samples: time.map { _ in speed })]
    }

    @Test("out and back: the way home is not mistaken for the way out")
    func outAndBack() throws {
        let k = Self.km
        // 4 km out, 4 km back, with the first and last 500 m left off.
        let route = ActivityRoute(segments: [Self.encode([(0.5 * k, 0), (4 * k, 0), (0.5 * k, 0)])],
                                  kmMarkers: (1...7).map { [Double($0), (4 - abs(4 - Double($0))) * k, 0] }, trimRadiusM: 500)
        let d = try #require(RouteDrawing(route))
        #expect(d.anchors.count == 7)
        // 8 km at 2.5 m/s is 3,200 s.
        let track = RouteTrack.build(d, Self.steady(3_200, 2.5), distanceM: 8_000)
        func y(_ t: Double) -> Double? { track.min { abs($0.t - t) < abs($1.t - t) }.map(\.at.y) }
        // North is up: the turn is the top of the square, 0.5 km the bottom.
        #expect(abs(try #require(y(1_600)) - 0) < 0.01)
        #expect(abs(try #require(y(900)) - 0.5) < 0.01)
        #expect(abs(try #require(y(2_300)) - 0.5) < 0.01)
        // Nothing inside the trimmed ends.
        #expect(try #require(track.first).t >= 190)
        #expect(try #require(track.last).t <= 3_010)
    }

    @Test("no point where the place cannot be told")
    func unknownPlace() throws {
        let k = Self.km
        let gap = try #require(RouteDrawing(ActivityRoute(
            segments: [Self.encode([(0, 0), (1.5 * k, 0)]), Self.encode([(3.5 * k, 0), (5 * k, 0)])],
            kmMarkers: [[1, k, 0], [4, 4 * k, 0]], trimRadiusM: 200)))
        #expect(gap.point(atMetres: 1_000) != nil && gap.point(atMetres: 4_000) != nil)
        #expect(gap.point(atMetres: 2_500) == nil)
        #expect(gap.point(atMetres: 9_000) == nil)
        // No speed, or a speed that does not add up to the distance.
        #expect(RouteTrack.build(gap, Self.steady(2_000, nil), distanceM: 5_000).isEmpty)
        #expect(RouteTrack.build(gap, Self.steady(2_000, 2.5), distanceM: 9_000).isEmpty)
        // A route with no markers.
        let bare = try #require(RouteDrawing(ActivityRoute(segments: [Self.encode([(0, 0), (k, 0)])], kmMarkers: [], trimRadiusM: 200)))
        #expect(bare.point(atMetres: 500) == nil)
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
        #expect(tiles[0].valueNote == "average of 7 nights")
        #expect(tiles[1].bandText == "Your usual range 50 bpm to 54 bpm, from 28 nights")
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
        #expect(young.bandText == "No usual range yet, only 9 nights")
        #expect(tile(signal(n: 2, baseline: 20, days: 90)).value == "Not enough data")
        #expect(tile(signal(n: 0, baseline: 20, days: 90)).value == "No recent nights")
        #expect(tile(signal(n: 5, baseline: 20, days: 90)).bandText == "No usual range: 20 nights that did not vary")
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
