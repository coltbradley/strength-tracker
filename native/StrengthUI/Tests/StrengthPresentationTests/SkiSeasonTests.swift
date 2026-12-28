// A season of made-up ski days, on made-up pistes. No real person's track.

import Foundation
import Testing
@testable import StrengthPresentation
@testable import StrengthReads

private let file = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
    .appendingPathComponent("../../../UITests/MapPack/\(SkiMap.file)").standardizedFileURL

private func day(_ id: String, _ started: String, south: Bool? = false, raw: String? = nil, descent: Double? = nil, ascent: Double? = nil,
                 ski: SkiTotals? = SkiTotals(activityId: "")) -> SkiDayRecord {
    SkiDayRecord(activity: Activity(id: id, sport: "ski", sportRaw: raw, startedAt: started, ascentM: ascent, descentM: descent, ski: ski), isSouthern: south)
}

private func totals(down: Double? = nil, up: Double? = nil, runs: Int? = nil, lifts: Int? = nil, climbs: Int? = nil, top: Double? = nil) -> SkiTotals {
    SkiTotals(activityId: "", descentM: down, ascentM: up, runs: runs, lifts: lifts, climbs: climbs, maxSpeedMps: top)
}

@Suite("Which winter a ski day is in")
struct SkiWinterTests {
    @Test("a season starts on 1 September in the north and 1 March in the south", arguments: [
        ("2026-08-31", false, "2025/26"), ("2026-09-01", false, "2026/27"), ("2026-12-31", false, "2026/27"), ("2027-01-01", false, "2026/27"),
        ("2027-08-31", false, "2026/27"), ("2026-02-28", true, "2025 southern winter"), ("2026-03-01", true, "2026 southern winter"),
        ("2026-08-15", true, "2026 southern winter"), ("2027-02-28", true, "2026 southern winter"), ("1999-12-01", false, "1999/00"),
    ])
    func boundary(day: String, south: Bool, title: String) throws {
        #expect(try #require(SkiWinter(day: day, isSouthern: south)).title == title)
    }

    @Test("without a place, June to October is a southern winter and the rest a northern one", arguments: [
        ("2026-05-31", "north-2025"), ("2026-06-01", "south-2026"), ("2026-10-31", "south-2026"), ("2026-11-01", "north-2026"), ("2027-02-10", "north-2026"),
    ])
    func unplaced(day: String, id: String) throws {
        #expect(try #require(SkiWinter(day: day, isSouthern: nil)).id == id)
    }

    @Test("its dates, a leap February with them, and no season for a day that is none")
    func dates() throws {
        #expect(try #require(SkiWinter(day: "2026-12-01", isSouthern: false)).dates == "1 Sep 2026 to 31 Aug 2027")
        #expect(try #require(SkiWinter(day: "2026-07-01", isSouthern: true)).dates == "1 Mar 2026 to 28 Feb 2027")
        #expect(try #require(SkiWinter(day: "2027-07-01", isSouthern: true)).dates == "1 Mar 2027 to 29 Feb 2028")
        #expect(SkiWinter(day: "2026-02-30", isSouthern: false) == nil && SkiWinter(day: "", isSouthern: nil) == nil)
    }

    @Test("the day is the account's own, on both sides of the boundary")
    func zone() {
        let late = [day("a", "2026-08-31T23:30:00+00:00")]
        #expect(SkiSeason.build(late, timeZone: utc).map(\.winter.title) == ["2025/26"])
        let zurich = SkiSeason.build(late, timeZone: TimeZone(identifier: "Europe/Zurich")!)
        #expect(zurich.map(\.winter.title) == ["2026/27"] && zurich[0].days[0].date == "Tue 1 Sep 2026")
    }

    @Test("a trip south in August is a season of its own between two northern ones, newest first")
    func both() {
        let all = SkiSeason.build([day("jan", "2027-01-10T09:00:00Z"), day("nz", "2026-08-10T00:00:00Z", south: true), day("mar", "2026-03-10T09:00:00Z"),
                                   SkiDayRecord(activity: Activity(id: "run", sport: "run", startedAt: "2026-03-11T09:00:00Z"))], timeZone: utc)
        #expect(all.map(\.id) == ["north-2026", "south-2026", "north-2025"])
        #expect(all.flatMap(\.days).map(\.id) == ["jan", "nz", "mar"])
        #expect(SkiSeason.build([], timeZone: utc).isEmpty)
    }
}

@Suite("A ski season's figures")
struct SkiSeasonTests {
    private func season(_ all: [SkiDayRecord]) throws -> SkiSeason { try #require(SkiSeason.build(all, timeZone: utc).first) }

    @Test("the demo's season: totals say how many days they cover, and an unknown day is listed as unknown")
    func demo() async throws {
        let all = SkiSeason.build(try #require(await FixtureReads().skiDays()).value, timeZone: utc)
        #expect(all.map(\.winter.title) == ["2026/27", "2025/26"])
        let s = all[0], some = "from 3 of 4 days, 1 unknown"
        #expect(s.count == "4 ski days")
        #expect(s.headlines == [Fact(label: "Total descent", value: "5,490 m", detail: some)])
        #expect(s.facts == [Fact(label: "Runs found", value: "14", detail: some), Fact(label: "Lifts", value: "10", detail: some),
                            Fact(label: "Climbed without a lift", value: "1,540 m", detail: some)])
        #expect(s.top == SkiSeason.Top(value: "68 km/h", date: "Fri 27 Nov 2026", coverage: some, activityId: "s-two"))
        #expect(s.days.map(\.id) == ["a-ski", "s-two", "s-bare", "s-tour"])
        #expect(s.days[0].height == "↓2,280 m" && s.days[0].detail == "6 runs · 5 lifts · 1 climb · top 63 km/h")
        #expect(s.days[2].height == "↓ unknown" && s.days[2].detail == "runs and lifts unknown" && s.days[2].title == "Ski day")
        #expect(s.days[2].spoken == "Ski day, Thu 26 Nov 2026, metres down unknown, runs and lifts unknown")
        #expect(s.days[3].height == "↑900 m ↓910 m" && s.days[3].spoken.contains("900 m up, 910 m down, 2 runs, 2 climbs"))
        #expect(all[1].headlines[0].detail == nil && all[1].facts.map(\.label) == ["Runs found", "Lifts"])
    }

    @Test("nothing known is said, and is never a zero")
    func unknown() throws {
        let s = try season([day("a", "2026-12-01T09:00:00Z"), day("b", "2026-12-02T09:00:00Z", ski: nil)])
        #expect(s.headlines == [Fact(label: "Total descent", value: "Unknown", detail: nil)])
        #expect(s.facts == [Fact(label: "Runs found", value: "Unknown", detail: nil), Fact(label: "Lifts", value: "Unknown", detail: nil)])
        #expect(s.top == nil)
    }

    @Test("a day somebody looked at and found none on is a known zero")
    func none() throws {
        let s = try season([day("a", "2026-12-01T09:00:00Z", ski: totals(down: 300, runs: 0, lifts: 0, climbs: 0))])
        #expect(s.facts.map(\.value) == ["0", "0"] && s.facts.allSatisfy { $0.detail == nil })
        #expect(s.days[0].detail == "no runs found" && s.count == "1 ski day")
    }

    @Test("climb leads when most days were tours, and a resort's lifts are never climbed")
    func tours() throws {
        let tour = totals(down: 1_000, up: 1_010, runs: 1, lifts: 0, climbs: 1)
        let resort = day("r", "2026-12-03T09:00:00Z", descent: 2_000, ascent: 1_990, ski: totals(down: 2_000, runs: 5, lifts: 5, climbs: 0))
        var s = try season([day("a", "2026-12-01T09:00:00Z", ski: tour), day("b", "2026-12-02T09:00:00Z", raw: "backcountry_skiing", ski: totals()), resort])
        #expect(s.headlines == [Fact(label: "Total climb", value: "1,010 m", detail: "from 2 of 3 days, 1 unknown"),
                                Fact(label: "Total descent", value: "3,000 m", detail: "from 2 of 3 days, 1 unknown")])
        #expect(!s.facts.contains { $0.label.hasPrefix("Climb") })
        s = try season([resort])
        #expect(!(s.headlines + s.facts).contains { $0.label.lowercased().contains("climb") })
        // Half and half is still a season of descent.
        #expect(try season([day("a", "2026-12-01T09:00:00Z", ski: tour), resort]).headlines.map(\.label) == ["Total descent"])
    }

    @Test("an older server: the watch's descent counts, its climb only on a tour, and runs are unknown")
    func older() throws {
        let s = try season([day("a", "2026-12-01T09:00:00Z", descent: 1_500, ascent: 1_480, ski: nil),
                            day("b", "2026-12-02T09:00:00Z", raw: "backcountry_skiing", descent: 800, ascent: 790, ski: nil)])
        #expect(s.headlines == [Fact(label: "Total descent", value: "2,300 m", detail: nil)])
        #expect(s.facts.last == Fact(label: "Climbed without a lift", value: "790 m", detail: "from 1 of 2 days, 1 unknown"))
        #expect(s.facts[0].value == "Unknown")
    }

    @Test("two recordings on one day are one ski day, and what is covered is counted in recordings")
    func twice() throws {
        let s = try season([day("am", "2026-12-01T09:00:00Z", ski: totals(down: 900, top: 15)), day("pm", "2026-12-01T13:00:00Z"),
                            day("next", "2026-12-02T09:00:00Z", ski: totals(down: 100, top: 15))])
        #expect(s.count == "2 ski days in 3 recordings" && s.headlines[0].detail == "from 2 of 3 recordings, 1 unknown")
        #expect(s.days.map(\.id) == ["next", "pm", "am"])
        #expect(s.top?.activityId == "am", "the first day it was reached")
        #expect(s.best?.activityId == "am" && s.best?.value == "900 m down" && s.best?.coverage == "from 2 of 3 recordings, 1 unknown")
    }
}

@Suite("The runs skied most often")
struct SkiMostSkiedTests {
    private func season(_ n: Int, runs: Int) throws -> SkiSeason {
        let all = (0..<n).map { day("d\($0)", String(format: "2026-12-%02dT09:00:00Z", $0 + 1), ski: totals(runs: runs)) }
        return try #require(SkiSeason.build(all, timeZone: utc).first)
    }
    private func runs(_ id: String, _ all: [(String?, SkiDifficulty?)], signs: SkiSigns = .northAmerica, lat: Double = 39) -> SkiRunsOfDay {
        SkiRunsOfDay(activityId: id, signs: signs, runs: all.map {
            .init(place: SkiPlace(name: $0.0, difficulty: $0.1, isOffMarked: $0.0 == nil && $0.1 == nil), at: .init(lat: lat, lon: -120))
        })
    }

    @Test("the demo's lines on the demo's map: laps on two days, and what has no name is counted")
    func demo() async throws {
        let reads = FixtureReads(), days = try #require(await reads.skiDays()).value
        let season = try #require(SkiSeason.build(days, timeZone: utc).first)
        let lines = try #require(await reads.skiLines(season: season.id, days: season.days.map(\.id))).value
        let found = try lines.map { line in
            try SkiRunsOfDay.read(line.activityId, try #require(line.drawing), from: SkiPack(file: file, signs: .northAmerica))
        }
        let most = SkiMostSkied.build(found, of: season)
        #expect(most.rows.map(\.name) == ["Fern Way", "Drop Stone", "Long Meadow", "Raven Gully"])
        #expect(most.rows.map(\.detail) == ["4 times on 2 days"] + Array(repeating: "2 times on 2 days", count: 3))
        #expect(most.rows[0].sign?.mark == .circle && most.rows[1].spoken == "Drop Stone, expert, 2 times on 2 days")
        // Five rides each day, on whichever lifts the map names.
        #expect(!most.lifts.isEmpty && most.lifts.count <= SkiMostSkied.mostLifts && most.lifts.allSatisfy { $0.sign == nil && $0.detail.contains("on 2 days") })
        #expect(Set(most.lifts.map(\.name)).isDisjoint(with: most.rows.map(\.name)))
        #expect(most.notes == ["10 of the 14 runs found have a name on the map on this device.", "2 were off the marked runs.",
                               "2 of the 4 days have no line or no map here."])
    }

    @Test("one name at two resorts is two runs, and the region decides sign and words")
    func resorts() throws {
        let s = try season(2, runs: 2)
        let most = SkiMostSkied.build([runs("d0", [("Easy Street", .easy), ("Easy Street", .easy)]), runs("d1", [("Easy Street", .easy)], signs: .europe, lat: 46)], of: s)
        #expect(most.rows.map(\.detail) == ["2 times on 1 day", "easy · once"])
        #expect(most.rows.map(\.sign?.hex) == [SkiSign.green, SkiSign.blue])
        #expect(Set(most.rows.map(\.id)).count == 2)
        #expect(SkiMostSkied.build([runs("d0", [("A", .easy)], signs: .words)], of: s).rows.map(\.sign) == [nil])
    }

    @Test("the level is what it was most often, and a tie goes to more days, then by name")
    func order() throws {
        let s = try season(2, runs: 4)
        let most = SkiMostSkied.build([runs("d0", [("B", .easy), ("B", .advanced), ("A", nil), ("C", nil)]), runs("d1", [("B", .advanced), ("C", nil), ("D", nil), ("D", nil)])], of: s)
        #expect(most.rows.map(\.name) == ["B", "C", "D", "A"])
        #expect(most.rows[0].sign?.mark == .diamond && most.rows[3].sign == nil && most.rows[3].detail == "once")
    }

    @Test("ten names at most, and it says so; no map says that instead of nothing")
    func limits() throws {
        let s = try season(1, runs: 12)
        let most = SkiMostSkied.build([runs("d0", (0..<12).map { ("Run \($0)", nil) })], of: s)
        #expect(most.rows.count == 10 && most.notes.contains("These are 10 of 12 names."))
        #expect(SkiMostSkied.build([], of: s) == SkiMostSkied(rows: [], notes: ["The names come from a map on this device, and none here covers these days."]))
        // A day that is not in the season adds nothing.
        #expect(SkiMostSkied.build([runs("x", [("A", nil)])], of: s).rows.isEmpty)
    }
}
