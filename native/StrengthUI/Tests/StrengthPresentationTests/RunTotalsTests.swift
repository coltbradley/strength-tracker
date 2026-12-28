import Foundation
import StrengthCore
import StrengthReads
import Testing
@testable import StrengthPresentation

private func run(_ at: String, _ minutes: Double?, _ km: Double?, _ sport: String = "run", climb: Double? = 10, elapsed: Double? = nil) -> RunRecord {
    RunRecord(id: at + sport, sport: sport, startedAt: at.count > 10 ? at : "\(at)T12:00:00+00:00", movingS: minutes.map { $0 * 60 },
              elapsedS: elapsed.map { $0 * 60 }, distanceM: km.map { $0 * 1000 }, ascentM: climb)
}

private func page(_ range: RunRange, _ today: String, _ runs: [RunRecord], _ zone: TimeZone = utc, startsOn: Int = 1) throws -> RunTotalsModel.Page {
    try #require(RunTotalsModel.build(RunHistory(today: today, runs: runs), timeZone: zone, startsOn: startsOn)?.page(range))
}

private func said(_ m: RunTotalsModel.Measure) -> String { RunTotals.words(m.pieces) }

@Suite("Time and distance run")
struct RunTotalsTests {
    /// Wednesday 9 December 2026, with a run on the Thursday of the week before.
    let week = [run("2026-11-30", 40, 7), run("2026-12-03", 90, 15), run("2026-12-07", 35, 6), run("2026-12-09", 45.4, 8.25)]

    @Test("an unfinished week stands beside the same days of the week before")
    func partial() throws {
        let p = try page(.week, "2026-12-09", week)
        #expect(said(p.time) == "80 min" && p.time.change == "40 min more")
        #expect(said(p.distance) == "14.2 km" && p.distance.change == "7.2 km more")
        #expect(p.span == "7 to 9 Dec, so far" && p.against == "Compared with the same days of last week.")
        #expect(p.time.spoken == "Time run, this week so far: 80 min. 40 min more than the same days of last week.")
        #expect(p.time.bars.map(\.value) == [35, 0, 45.4] && p.time.bars.map(\.soFar) == [false, false, true])
        #expect(p.ticks.map(\.label) == ["M", "T", "W", "T", "F", "S", "S"] && p.domain.count == 8)
        #expect(p.picked(Double(p.domain.lowerBound) + 2.4, p.distance)?.line == "Wed 9 Dec, so far: 8.2 km · 1 run")
        #expect(p.picked(Double(p.domain.lowerBound) + 5, p.distance) == nil)
    }

    @Test("a week that ends today is whole; Monday begins the next one")
    func weekStart() throws {
        let sunday = try page(.week, "2026-12-06", week), monday = try page(.week, "2026-12-07", week)
        #expect(said(sunday.time) == "130 min" && sunday.span == "30 Nov to 6 Dec")
        #expect(sunday.against == "Compared with last week, which had no runs." && !sunday.time.spoken.contains("so far"))
        #expect(said(monday.time) == "35 min" && monday.time.change == "5 min less")
    }

    @Test("weeks begin on the chosen day in every range: the sums, what they stand beside, and the days' letters")
    func chosenStart() throws {
        // Sunday 6 December belongs to the week of Wednesday 9 when weeks begin on Sunday.
        let runs = week + [run("2026-12-06", 20, 3), run("2026-11-29", 10, 2)]
        let sunday = try page(.week, "2026-12-09", runs, startsOn: 0)
        #expect(said(sunday.time) == "100 min" && sunday.time.change == "50 min more" && sunday.span == "6 to 9 Dec, so far")
        #expect(sunday.ticks.map(\.label) == ["S", "M", "T", "W", "T", "F", "S"] && sunday.time.bars.map(\.value) == [20, 35, 0, 45.4])
        #expect(said(try page(.week, "2026-12-09", runs).time) == "80 min", "Monday's week is not touched")
        let saturday = try page(.week, "2026-12-09", runs, startsOn: 6)
        #expect(saturday.span == "5 to 9 Dec, so far" && saturday.ticks.first?.label == "S" && saturday.totals.runs == 3)
        #expect(try page(.week, "2026-12-05", runs, startsOn: 0).against == "Compared with last week, which had no runs.", "a Saturday then ends its week")
        let four = try page(.month, "2026-12-09", runs, startsOn: 0)
        #expect(four.ticks.map(\.label) == ["15 Nov", "22 Nov", "29 Nov", "6 Dec"] && four.time.texts.last?.title == "Week of Sun 6 Dec, so far (to Wed 9 Dec)")
        let year = try page(.year, "2026-12-09", runs, startsOn: 0)
        #expect(year.time.texts[0].title == "From Thu 1 Jan" && year.time.texts[1].title == "Week of Sun 4 Jan")
    }

    @Test("a run belongs to the account's day, not to UTC's")
    func zone() throws {
        let late = [run("2026-12-07T05:30:00+00:00", 30, 5)]
        #expect(try page(.week, "2026-12-07", late).totals.runs == 1)
        #expect(try page(.week, "2026-12-07", late, #require(TimeZone(identifier: "America/Los_Angeles"))).totals.runs == 0)
    }

    @Test("miles, feet and their differences")
    func miles() throws {
        try DistanceUnit.$override.withValue(.mi) {
            let p = try page(.week, "2026-12-09", week)
            #expect(said(p.distance) == "8.9 mi" && p.distance.change == "4.6 mi more", "8.9 less 4.3, as shown")
            #expect(p.facts == "2 runs · ↑66 ft" && p.factsSpoken == "2 runs · climbed 66 ft")
            #expect(p.distance.chartTitle == "Miles run, by day" && said(p.time) == "80 min")
        }
    }

    @Test("only runs are counted: no walk, hike or ski day")
    func kinds() throws {
        let all = ["run", "trail_run", "treadmill_run", "track", "walk", "hike", "ski", "other"].map { run("2026-12-08", 10, 2, $0) }
        let p = try page(.week, "2026-12-09", all)
        #expect(p.totals.runs == 4 && said(p.time) == "40 min" && said(p.distance) == "8.0 km")
    }

    @Test("one run in fifty without a distance does not stop the comparison")
    func nearlyAll() throws {
        let many = (0..<49).map { _ in run("2026-12-08", 10, 2) }, before = [run("2026-12-01", 10, 2)]
        let p = try page(.week, "2026-12-09", many + before + [run("2026-12-08", 10, nil)])
        #expect(p.distance.missing == "+ 1 run without distance" && p.distance.change == "96.0 km more" && !p.against.contains("not compared"))
        #expect(p.line(.week) == "This week: 500 min · 98.0 km · 50 runs")
    }

    @Test("an unknown distance is said and never compared as zero")
    func unknown() throws {
        let p = try page(.week, "2026-12-09", week + [run("2026-12-08", 20, nil, climb: nil)])
        #expect(said(p.distance) == "14.2 km" && p.distance.missing == "+ 1 run without distance" && p.distance.change == "Not compared")
        #expect(p.time.change == "60 min more" && p.against == "Compared with the same days of last week. Distance is not compared: a run has none.")
        #expect(p.distance.bars[1].value == nil && p.distance.bars[1].isFloor == false && p.distance.texts[1].text == "distance unknown · 1 run")
        #expect(p.facts == "3 runs · ↑20 m + 1 run unknown")
        let then = try page(.week, "2026-12-09", week + [run("2026-12-01", 20, nil)])
        #expect(then.distance.missing == nil && then.distance.change == "Not compared" && then.against.hasSuffix("a run of that time has none."))
        let none = try page(.week, "2026-12-09", [run("2026-12-08", nil, nil)])
        #expect(said(none.distance).hasPrefix("Unknown") && none.distance.missing == "1 run without distance")
        #expect(none.time.spoken.hasPrefix("Time run, this week so far: unknown. Plus 1 run without time") == true)
    }

    @Test("no moving time falls back to the whole time; a treadmill has no climb to miss")
    func fallbacks() {
        let t = RunTotals([run("2026-12-08", nil, 5, climb: nil, elapsed: 31), run("2026-12-09", 20, 4, "treadmill_run", climb: nil, elapsed: 25)])
        #expect(t.minutes == 51 && t.withoutTime == 0 && t.withoutAscent == 1 && t.ascentM == nil)
    }

    @Test("a week without runs is nought, and says what there was before")
    func noRuns() throws {
        let p = try page(.week, "2026-12-15", week)
        #expect(said(p.time) == "0 min" && said(p.distance) == "0.0 km" && p.time.change == "35 min less" && p.facts == "No runs")
        #expect(RunTotalsModel.build(RunHistory(today: "2026-12-09", runs: []), timeZone: utc, startsOn: 1) == nil)
        #expect(RunTotalsModel.build(RunHistory(today: "2026-12-09", runs: [run("2026-12-08", 30, 5, "walk")]), timeZone: utc, startsOn: 1) == nil)
    }

    @Test("four and thirteen weeks hold this one and stand beside as many before, to the same day")
    func weeks() throws {
        let runs = (0..<30).map { run(Dates.day(fromNumber: Dates.dayNumber("2026-12-07")! - 7 * $0), 200, 30) }
        let four = try page(.month, "2026-12-09", runs), three = try page(.quarter, "2026-12-09", runs)
        #expect(said(four.time) == "13 h 20 min" && four.time.change == "The same" && four.span == "16 Nov to 9 Dec, so far")
        #expect(four.time.bars.count == 4 && four.ticks.map(\.label) == ["16 Nov", "23 Nov", "30 Nov", "7 Dec"])
        #expect(three.totals.runs == 13 && three.time.bars.count == 13 && three.against == "Compared with the same days of the 13 weeks before.")
        #expect(four.time.texts.last?.line == "Week of Mon 7 Dec, so far (to Wed 9 Dec): 200 min · 1 run", "a week keeps its minutes")
        #expect(three.ticks.map(\.label) == ["Oct", "Nov", "Dec"])
    }

    @Test("a year begins on 1 January, in the middle of a week, and stands beside the same days of the last")
    func year() throws {
        // 1 January 2027 is a Friday.
        let runs = [run("2025-12-31", 10, 1), run("2026-01-01", 20, 3), run("2026-01-05", 30, 4), run("2026-01-06", 99, 9),
                    run("2026-12-31", 40, 7), run("2027-01-01", 50, 8), run("2027-01-05", 60, 10)]
        let p = try page(.year, "2027-01-05", runs)
        #expect(said(p.time) == "110 min" && p.time.change == "60 min more" && p.against == "Compared with the same days of 2026.")
        #expect(p.time.bars.map(\.value) == [50, 60] && p.time.bars[0].to - p.time.bars[0].from == 3)
        #expect(p.time.texts[0].title == "From Fri 1 Jan" && p.domain.count == 366)
        #expect(p.ticks.map(\.label) == ["Jan", "Feb", "Mar", "Apr", "May", "Jun", "Jul", "Aug", "Sep", "Oct", "Nov", "Dec"])
        #expect(try page(.week, "2027-01-05", runs).totals.runs == 1)
        let end = try page(.year, "2026-12-31", runs)
        #expect(end.span == "1 Jan to 31 Dec" && end.against == "Compared with 2025." && end.totals.runs == 4)
    }

    @Test("a 29 February stands beside the 28th")
    func leap() throws {
        let p = try page(.year, "2028-02-29", [run("2027-02-28", 30, 5), run("2027-03-01", 30, 5), run("2028-02-29", 30, 5)])
        #expect(p.time.change == "The same")
    }

    @Test("ten hours and more are hours; a thousand is whole")
    func long() {
        #expect(RunTotals.words(RunTotals.time(599.4, hours: true)) == "599 min" && RunTotals.words(RunTotals.time(760, hours: true)) == "12 h 40 min")
        #expect(RunTotals.words(RunTotals.time(760, hours: false)) == "760 min" && RunTotals.words(RunTotals.time(720, hours: true)) == "12 h")
        #expect(RunTotals.words(RunTotals.time(9_585, hours: true)) == "160 h" && RunTotalsModel.difference(9_585, 6_651, true) == "49 h more")
        #expect(RunTotalsModel.difference(6_050, 6_040, true) == "The same" && RunTotalsModel.difference(760, 1_580, true) == "13 h 40 min less")
        #expect(RunTotals.words(RunTotals.distance(1_240_300)) == "1,240 km")
        #expect(RunTotalsModel.difference(metres: 1_240_300, 980_600) == "259 km more" && RunTotalsModel.difference(metres: 8_000, 8_010) == "The same")
    }

    @Test("a week read off the server's sum and one added up here are the same words", arguments: [DistanceUnit.km, .mi])
    func agree(_ unit: DistanceUnit) {
        DistanceUnit.$override.withValue(unit) {
            for n in 1..<400 {
                let runs = [run("2026-12-07", Double(n) * 7.31, Double(n) * 0.317), run("2026-12-08", Double(n) / 60, 18.25)]
                // As v_legs_weekly rounds.
                let s = runs.compactMap(\.movingS).reduce(0, +), m = runs.compactMap(\.distanceM).reduce(0, +)
                let server = WeekLegs(runs: 2, runMovingMin: (s / 6).rounded() / 10, runKm: (m / 10).rounded() / 100, ascentM: 20, descentM: nil)
                let here = RunTotals(runs), there = RunTotals(server)
                #expect(here == there && here.time == there.time && here.distance == there.distance, "\(n)")
            }
        }
    }

    @Test("Trends, the week page, the week review and the card say the same of a week")
    func pages() async throws {
        let reads = FixtureReads(), window = TrendWindow.ending("2026-12-08", weeks: 26)
        let history = try #require(await reads.runHistory(today: "2026-12-08")).value, card = try page(.week, "2026-12-08", history.runs)
        let w = try #require(await reads.week(offset: 0)).value
        #expect(WeekModel.running(w).value.hasPrefix("\(said(card.time)) · \(said(card.distance)) · 2 runs"))
        #expect(WeekReview.doneLines(w, .kg).contains { $0.title == "Running" && $0.value == WeekModel.running(w).value })
        let legs = try #require(await reads.legsTrend(window)).value, quarter = try page(.quarter, "2026-12-08", history.runs)
        for row in legs.weeks.suffix(9) {
            let monday = try #require(Dates.dayNumber(row.weekStart))
            #expect(quarter.time.texts.first { $0.monday == monday }?.text.hasPrefix("\(try #require(RunTotals(row).time)) ·") == true)
            #expect(quarter.distance.texts.first { $0.monday == monday }?.text.hasPrefix("\(try #require(RunTotals(row).distance)) ·") == true)
        }
        #expect(try page(.year, "2026-12-08", history.runs).distance.missing == "+ 1 run without distance")
    }
}
