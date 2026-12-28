import StrengthCore
import Testing
@testable import StrengthPresentation
@testable import StrengthReads

private let window = TrendWindow.ending("2026-12-08", weeks: 26)
private func day(_ s: String) -> Int { Dates.dayNumber(s)! }

private func lead(_ season: String?, _ phases: [String?] = []) -> LeadSnapshot {
    LeadSnapshot(seasonLead: season, hasSeason: true, current: phases.enumerated().map { PhaseLead(id: "\($0)", name: "P\($0)", blockLead: $1) })
}

@Suite("Trends page order")
struct TrendsPageTests {
    @Test("running comes right after the first block when it leads, and every block is there in every lead")
    func order() {
        let usual: [TrendsBlock] = [.noticing, .lifts, .muscles, .week, .running, .body]
        for season in ["strength", "balanced"] {
            let page = TrendsPage.build(lead(season, [nil, nil]))
            #expect(page.blocks == usual && page.focus.rawValue == season)
        }
        #expect(TrendsPage.build(lead("endurance")).blocks == [.noticing, .running, .lifts, .muscles, .week, .body])
    }

    @Test("a phase's own lead wins over the season's; one that names none inherits")
    func block() {
        #expect(TrendsPage.build(lead("strength", ["endurance"])).focus == .endurance)
        #expect(TrendsPage.build(lead("endurance", [nil])).focus == .endurance)
        #expect(TrendsPage.build(lead("strength")).focus == .strength)
    }

    @Test("two leads in one block read as balanced and say so")
    func conflict() {
        let page = TrendsPage.build(lead("strength", ["endurance", nil]))
        #expect(page.focus == .balanced && page.note?.contains("different leads") == true)
    }

    @Test("no season and an unread season are different answers, both with every block")
    func none() {
        let no = TrendsPage.build(LeadSnapshot(seasonLead: nil, hasSeason: false, current: []))
        #expect(no.label == "No focus set" && no.note == nil)
        let unread = TrendsPage.build(nil)
        #expect(unread.focus == .unknown && unread.note != nil)
        #expect(no.blocks.count == 6 && unread.blocks.count == 6)
        #expect(TrendsPage.build(lead(nil)).label == "No focus set")
    }

    @Test("a window is whole weeks ending with this one; a month is labelled at its first Monday")
    func axis() {
        #expect(window.since == "2026-06-15")
        let axis = WeekAxis(window)
        #expect(axis.mondays.count == 26)
        #expect(axis.domain == day("2026-06-15")...day("2026-12-14"))
        #expect(axis.ticks.map(\.label) == ["Jul", "Aug", "Sep", "Oct", "Nov"], "December has one week, too little for its name")
        let short = WeekAxis(TrendWindow.ending("2026-12-23", weeks: 12))
        #expect(short.ticks.map(\.label) == ["Nov", "Dec"], "October is the tail of a month and three weeks of December are enough")
        #expect(axis.monday(of: day("2026-12-13")) == day("2026-12-07"))
        #expect(axis.monday(of: day("2026-12-14")) == nil)
    }
}

@Suite("Load trend")
struct LoadTrendTests {
    func week(_ start: String, now: Bool = false, sessions: Int = 4, rated: Int = 4, est: Int = 0, withheld: Int = 0, au: Double? = 1_640,
              auEst: Double? = nil, met: Bool = true, n: Int = 6, usual: (Double, Double)? = (1_500, 2_100)) -> LoadWeek {
        LoadWeek(weekStart: start, inProgress: now, sessions: sessions, ratedSessions: rated, estimatedSessions: est, withheldSessions: withheld,
                 loadAu: au, loadAuEst: auEst, coverageMet: met, usualWeeks: n, usualMinAu: usual?.0, usualMedianAu: usual.map { ($0.0 + $0.1) / 2 }, usualMaxAu: usual?.1)
    }

    func days(from: String, counts: [Int], solid: [Bool]? = nil) -> [LoadDay] {
        counts.enumerated().map { i, n in
            LoadDay(localDate: Dates.day(fromNumber: day(from) + i), au42PerDay: 100, au7PerDay: 200, sessions7d: n, withheldSessions7d: 0,
                    coverage42dMet: solid?[i] ?? true, coverage7dMet: true)
        }
    }

    func model(_ weeks: [LoadWeek], sides: [LoadSide] = [], days: [LoadDay] = []) -> LoadTrendModel? {
        LoadTrendModel.build(LoadTrendData(window: window, weeks: weeks, sides: sides, days: days))
    }

    @Test("rated and estimated load are never one figure, and the partial week says so")
    func headline() throws {
        let m = try #require(model([week("2026-12-07", now: true, sessions: 7, rated: 6, est: 1, auEst: 210)]))
        #expect(m.headline == "Week of Mon 7 Dec, so far (to Tue 8 Dec): training load 1,640, plus about 210 estimated · 6 of 7 sessions rated · your usual full week 1,500 to 2,100, from 6 weeks")
        #expect(!m.headline.contains("1,850"))
        #expect(m.partial == day("2026-12-07"))
    }

    @Test("too few rated sessions, or too few weeks, means no usual range and says which")
    func noUsual() throws {
        let low = try #require(model([week("2026-11-30", rated: 1, met: false)]))
        #expect(low.headline.contains("too few sessions rated to compare with your usual") && !low.headline.contains("1,500"))
        let new = try #require(model([week("2026-11-30", n: 2, usual: nil)]))
        #expect(new.headline.contains("no usual range yet, only 2 rated weeks"))
        #expect(new.bands.isEmpty)
    }

    @Test("a week nobody rated is marked unknown, not drawn as zero; a rest week is neither")
    func unrated() throws {
        let m = try #require(model([
            week("2026-11-23", sessions: 0, rated: 0, au: nil), week("2026-11-30", sessions: 3, rated: 0, au: nil, met: false),
        ]))
        #expect(m.unknown == [day("2026-11-30")])
        #expect(m.segments.isEmpty)
        #expect(m.weeks[0].text.hasPrefix("training load unknown · 0 of 3 sessions rated · 3 unrated with no estimate, so there was more than this"))
        #expect(m.weeks[1].text.hasPrefix("no sessions"))
    }

    @Test("bars stack lifting, running, other, then the estimate; a week that leaves one out is a floor")
    func stack() throws {
        let start = "2026-11-30"
        let m = try #require(model(
            [week(start, sessions: 5, rated: 3, est: 1, withheld: 1, au: 600, auEst: 90)],
            sides: [LoadSide(weekStart: start, modality: "running", loadAu: 200, loadAuEst: 90), LoadSide(weekStart: start, modality: "strength", loadAu: 400, loadAuEst: nil)]
        ))
        #expect(m.segments.map(\.part) == [.lift, .run, .estimate])
        #expect(m.segments.map(\.low) == [0, 400, 600] && m.segments.map(\.high) == [400, 600, 690])
        #expect(m.parts == [.lift, .run, .estimate])
        #expect(m.floors == [day(start)])
        #expect(m.headline.contains("1 more not counted"))
    }

    @Test("lines read per week, break over a missing day and turn dashed without a hole")
    func lines() {
        var d = days(from: "2026-11-30", counts: [3, 3, 3, 3, 3], solid: [true, true, false, false, false])
        d.remove(at: 3)
        let six = LoadTrendModel.line(.sixWeek, d)
        #expect(six.map(\.value).allSatisfy { $0 == 700 })
        #expect(six.map(\.stretch) == [0, 0, 1, 1, 2])
        #expect(six[2].day == six[1].day && six[2].solid == false)
    }

    @Test("a gap counts from the day after the last session; 13 days is not one")
    func gaps() {
        // The 7-day count reaches zero on the 7th empty day.
        let one = LoadTrendModel.gaps(days(from: "2026-10-01", counts: [2] + [2, 2, 2, 1, 1, 1] + Array(repeating: 0, count: 8) + [1]))
        #expect(one.map(\.label) == ["14-day gap"])
        #expect(one.first?.from == day("2026-10-02") && one.first?.to == day("2026-10-15"))
        #expect(LoadTrendModel.gaps(days(from: "2026-10-01", counts: [2, 2, 2, 2, 1, 1, 1] + Array(repeating: 0, count: 7) + [1])).isEmpty)
        let cut = LoadTrendModel.gaps(days(from: "2026-10-01", counts: Array(repeating: 0, count: 10)))
        #expect(cut.map(\.label) == ["gap of 16+ days"] && cut[0].from == day("2026-10-01"))
    }

    @Test("nothing in the window is said, not charted")
    func empty() { #expect(model([]) == nil && model([week("2026-11-30", sessions: 0, rated: 0, au: nil)]) == nil) }

    @Test("nothing shown is a ratio, a readiness word or a gap between the lines")
    func neverSaid() async throws {
        let data = try #require(await FixtureReads().loadTrend(window))
        let m = try #require(LoadTrendModel.build(data.value))
        let said = ([m.headline, m.spoken] + m.notes + m.weeks.map(\.text)).joined(separator: " ").lowercased()
        for word in ["%", "ratio", "fatigue", "form", "readiness", "acwr", "tsb"] { #expect(!said.contains(word), "\(word)") }
        #expect(m.gaps.map(\.label) == ["21-day gap"])
    }
}

@Suite("Legs trend")
struct LegsTrendTests {
    func week(_ start: String, now: Bool = false, runs: Int = 2, events: Int = 0, long: Double? = 60, cap: Double? = 66,
              descent: Double? = 500, noDescent: Int = 0, quads: Double? = 6) -> LegsWeek {
        LegsWeek(weekStart: start, inProgress: now, runs: runs, eventRuns: events, runMovingMin: runs == 0 ? 0 : 100, runKm: runs == 0 ? 0 : 18.25,
                 runsWithoutDistance: 0, longRunMin: long, longRunMinCap: cap, ascentM: descent, runsWithoutAscent: noDescent,
                 ascentUsualMin: nil, ascentUsualMax: nil, ascentUsualWeeks: 1, descentM: descent, runsWithoutDescent: noDescent,
                 descentUsualMin: 300, descentUsualMax: 700, descentUsualWeeks: 4,
                 quadricepsSets: quads, glutesSets: 0, hamstringsSets: 0, calvesSets: 0, adductorsSets: 0, minDoseSets: 4)
    }

    func model(_ weeks: [LegsWeek]) -> LegsTrendModel { LegsTrendModel.build(LegsTrendData(window: window, weeks: weeks)) }
    func chart(_ m: LegsTrendModel, _ id: String) -> WeeklyChart? { m.running.first { $0.id == id } }

    @Test("an unknown descent leaves no bar; a partly known one is a floor that says so")
    func unknown() throws {
        let c = try #require(chart(model([week("2026-11-23", descent: nil, noDescent: 2), week("2026-11-30", noDescent: 1)]), "descent"))
        #expect(c.unknown == [day("2026-11-23")])
        #expect(c.bars.map(\.monday) == [day("2026-11-30")] && c.bars[0].floor)
        #expect(c.weeks.first { $0.monday == day("2026-11-30") }?.text == "↓500 m + 1 run unknown, so there was more than this · usual week 300 to 700 m, from 4 weeks")
        #expect(c.weeks.first { $0.monday == day("2026-11-23") }?.text.hasPrefix("unknown for all 2 runs") == true)
    }

    @Test("the newest week is partial and named; a week with nothing logged says no runs")
    func partial() throws {
        let c = try #require(chart(model([week("2026-11-23"), week("2026-12-07", now: true)]), "volume"))
        #expect(c.headline == "Week of Mon 7 Dec, so far (to Tue 8 Dec): 2 runs · 100 min")
        #expect(c.weeks[1].text == "no runs")
        #expect(c.weeks.count == 3)
        #expect(c.partial == day("2026-12-07"))
    }

    @Test("the longest run is beside its day's cap; races are left out in words")
    func longest() throws {
        let c = try #require(chart(model([week("2026-11-23", runs: 1, events: 1, long: nil, cap: nil), week("2026-11-30")]), "longest"))
        #expect(c.weeks.map(\.text) == ["no runs", "60 min · cap that day 66 min", "only races, which this leaves out"])
        #expect(c.marks.map(\.value) == [66])
    }

    @Test("no runs is said, with or without lifting")
    func noRuns() {
        for m in [model([week("2026-11-30", runs: 0, long: nil, cap: nil, descent: 0)]), model([])] {
            #expect(m.running.isEmpty && m.noRuns == "No runs in this time.")
        }
    }
}

@Suite("Strength panel")
struct StrengthPanelTests {
    func lift(_ chart: String = "e1rm", kind: String? = nil, kg: Double? = nil) -> PrimaryLift {
        PrimaryLift(exerciseId: "sq", exerciseName: "Squat", slot: 1, pinned: false, chart: chart, fixedKind: kind, fixedLoadKg: kg)
    }

    func week(_ start: String, _ kg: Double, points: Int = 3, status: String = "steady", compare: String? = "2026-11-02") -> PrimaryLiftWeek {
        PrimaryLiftWeek(exerciseId: "sq", weekStart: start, bestE1rmKg: kg, e1rmSets: 5, sessions: 2, repPrs: 1, medianE1rmKg: kg, medianPoints: points,
                        bandLowKg: 95, bandHighKg: 105, compareWeekStart: compare, status: status)
    }

    func point(_ id: String, _ date: String, _ value: Double, kg: Double = 0, kind: String = "hold_time") -> BenchmarkPoint {
        BenchmarkPoint(exerciseId: id, kind: kind, loadKg: kg, measure: kind == "hold_time" ? "seconds" : "reps", sessionId: "\(date)-\(kg)", localDate: date, bestValue: value)
    }

    func model(_ lifts: [PrimaryLift], _ weeks: [PrimaryLiftWeek] = [], fixed: [BenchmarkPoint] = [], benchmarks: [BenchmarkPoint] = [], unit: LoadUnit = .kg) -> StrengthPanelModel {
        StrengthPanelModel.build(StrengthPanelData(window: window, lifts: lifts, weeks: weeks, fixed: fixed, benchmarks: benchmarks,
                                                   names: [ExerciseName(id: "plank", name: "Plank")]), unit: unit)
    }

    @Test("one week is one point: no trend is claimed from it")
    func onePoint() {
        let l = model([lift()], [week("2026-11-30", 100, points: 1, status: "not_enough_data", compare: nil)]).lifts[0]
        #expect(l.value == "100 kg" && l.status == "Too few weeks to say" && l.was == nil && l.line.count == 1)
    }

    @Test("now and then are two server values; a missed week breaks the line")
    func gap() {
        let l = model([lift()], [week("2026-11-09", 98), week("2026-11-16", 99), week("2026-11-30", 100, status: "up")]).lifts[0]
        #expect(l.line.map(\.stretch) == [0, 0, 1])
        #expect(l.value == "100 kg" && l.status == "Up" && l.was == "98 kg in early November")
        #expect(l.spoken == "Squat. 100 kg. Up. It was 98 kg in early November")
    }

    @Test("a lift left for four weeks says when, not that it is steady")
    func old() {
        #expect(model([lift()], [week("2026-10-19", 98), week("2026-11-09", 98)]).lifts[0].status == "Last in early November")
        #expect(model([lift()], [week("2026-11-16", 98)]).lifts[0].status == "Steady")
    }

    @Test("the same percentage is the same height on every line, and small moves stay small")
    func height() {
        func span(_ p: [DrawnPoint]) -> Double { p.map(\.y).max()! - p.map(\.y).min()! }
        let two = LiftRow.draw([[(0, 100), (7, 120)], [(0, 50), (7, 60)]], from: 0, to: 7)
        #expect(abs(span(two[0]) - 1) < 1e-9 && abs(span(two[1]) - 1) < 1e-9)
        #expect(span(LiftRow.draw([[(0, 100), (7, 101)]], from: 0, to: 7)[0]) < 0.11)
        #expect(LiftRow.draw([[], [(0, 5)]], from: 0, to: 0).map(\.count) == [0, 1])
    }

    @Test("loads print through the one formatter in the lifter's unit")
    func pounds() {
        #expect(model([lift()], [week("2026-11-30", 142.3)], unit: .lb).lifts[0].value == DisplayLoad.formatLoadWithUnit(142.3, .lb))
    }

    @Test("a lift with nothing in the window stays on the panel and says so")
    func nothing() {
        #expect(model([lift()]).lifts[0].status == "No sets of 1 to 8 reps with weight in this time")
        #expect(model([lift("no_data")]).lifts[0].status == "Nothing logged yet")
    }

    @Test("a fixed-load lift shows only the series the server named")
    func fixed() {
        let l = model([lift("fixed_load", kind: "unilateral", kg: 48)], fixed: [
            point("sq", "2026-11-10", 10, kg: 48, kind: "unilateral"), point("sq", "2026-12-01", 12, kg: 48, kind: "unilateral"),
            point("sq", "2026-12-01", 5, kg: 60, kind: "unilateral"),
        ]).lifts[0]
        #expect(l.value == "12 reps" && l.status == "One side, 48 kg total" && l.was == "10 reps in early November" && l.line.isEmpty)
    }

    @Test("a benchmark needs two sessions at one load")
    func benchmarks() {
        #expect(model([], benchmarks: [point("plank", "2026-11-01", 60), point("plank", "2026-11-08", 50, kg: 10)]).benchmarks.isEmpty)
        let b = model([], benchmarks: [point("plank", "2026-11-01", 60), point("plank", "2026-11-26", 75)]).benchmarks
        #expect(b.map(\.value) == ["75 s"] && b.first?.status == "Longest hold, no added weight")
    }
}

@Suite("Worth noticing")
struct NoticingTests {
    func model(_ flags: [(String, String, String)], records: [(String, Int)] = [], week: String = "2026-12-07") -> NoticingModel? {
        NoticingModel.build(NoticingData(
            window: window, flags: flags.map { FatigueFlag(exerciseId: $0.0, flag: $0.1, latestPerformedAt: $0.2) },
            records: records.map { RepRecords(exerciseId: $0.0, weekStart: week, repPrs: $0.1) }, names: [ExerciseName(id: "sq", name: "Squat")]
        ), timeZone: utc)
    }

    @Test("nothing to say is no block, never a line that all is well")
    func nothing() {
        #expect(model([]) == nil)
        #expect(model([], records: [("sq", 0)]) == nil)
        // A record of the week before is not this week's.
        #expect(model([], records: [("sq", 2)], week: "2026-11-30") == nil)
        #expect(model([("sq", "something_new", "2026-12-07T10:00:00Z")]) == nil)
    }

    @Test("each fact stays its own line, newest first, and an old one says when")
    func facts() throws {
        let m = try #require(model([
            ("sq", "rpe_up_at_load", "2026-11-28T10:00:00Z"), ("sq", "rpe_up_at_load", "2026-11-28T10:00:00Z"), ("bp", "e1rm_down", "2026-12-07T10:00:00Z"),
        ]))
        #expect(m.lines.map(\.text) == ["Best set lower two sessions running", "The same weight feels harder, last on Sat 28 Nov"])
        #expect(m.lines.map(\.name) == ["Unknown exercise", "Squat"] && m.more.isEmpty)
    }

    @Test("three lines at most, one kept for a record, the rest counted")
    func three() throws {
        let m = try #require(model(["a", "b", "c", "d"].map { ($0, "missed_reps", "2026-12-07T10:00:00Z") }, records: [("sq", 2)]))
        #expect(m.lines.map(\.exerciseId) == ["a", "b", "sq"] && m.more.map(\.exerciseId) == ["c", "d"])
        #expect(m.lines[2].text == "2 new rep records this week")
    }
}

@Suite("Sets per muscle")
struct MuscleSetsTests {
    func model(_ rows: [(String, String, Double)]) -> MuscleSetsModel? {
        MuscleSetsModel.build(MuscleData(window: .ending("2026-12-08", weeks: 8), weeks: rows.map {
            MuscleWeek(weekStart: $0.0, muscle: $0.1, sets: $0.2, belowMinimum: $0.2 < 4)
        }))
    }

    @Test("a muscle with no row is 0 and under the minimum; the running week is never outlined; earlier weeks are unknown")
    func cells() throws {
        let m = try #require(model([("2026-11-23", "chest", 12), ("2026-11-30", "chest", 5), ("2026-12-07", "chest", 2)]))
        let chest = try #require(m.main.first { $0.id == "chest" }), calves = try #require(m.main.first { $0.id == "calves" })
        #expect(chest.cells.suffix(4).map(\.level) == [nil, 4, 2, 1] && chest.cells.allSatisfy { !$0.under })
        #expect(calves.cells.suffix(4).map(\.level) == [nil, 0, 0, 0] && calves.cells.map(\.under).suffix(4) == [false, true, true, false])
        #expect(chest.now == "2" && calves.now == "0")
        #expect(chest.spoken == "Chest. This week so far, 2 sets. Full weeks before, oldest first: 12, 5")
        #expect(m.from == "19 Oct")
    }

    @Test("the sentence is about the last full week, and names what was under")
    func sentence() throws {
        let all = MuscleSetsModel.mainMuscles
        #expect(model(all.map { ("2026-11-30", $0, 6) })?.sentence == "Last week, each of these had at least 4 sets.")
        #expect(model(all.map { ("2026-11-30", $0, $0 == "calves" ? 3.5 : 6) })?.sentence == "Last week, calves were under 4 sets.")
        #expect(model(all.map { ("2026-11-30", $0, $0 == "chest" ? 3.5 : 6) })?.sentence == "Last week, chest was under 4 sets.")
        #expect(model([("2026-11-30", "chest", 9), ("2026-11-30", "lats", 9)])?.sentence == "Last week, quads, hamstrings and 4 more were under 4 sets.")
        #expect(model([("2026-11-23", "chest", 9)])?.sentence == "Last week, every one of these was under 4 sets.")
        #expect(model([("2026-12-07", "chest", 9)])?.sentence == "Your first full week is still running.")
        #expect(model([]) == nil)
    }

    @Test("other muscles show once trained; the rest are named")
    func others() throws {
        let m = try #require(model([("2026-11-30", "triceps", 6), ("2026-11-30", "a new one", 1)]))
        #expect(m.others.map(\.name) == ["Triceps", "A new one"])
        #expect(m.untouched?.hasSuffix("adductors, abductors and neck.") == true)
    }
}

@Suite("Week size")
struct WeekSizeTests {
    func week(_ start: String, now: Bool = false, sessions: Int = 4, rated: Int = 4, est: Int = 0, withheld: Int = 0, au: Double? = 1_300, auEst: Double? = nil,
              met: Bool = true, usual: Bool = true) -> LoadWeek {
        LoadWeek(weekStart: start, inProgress: now, sessions: sessions, ratedSessions: rated, estimatedSessions: est, withheldSessions: withheld, loadAu: au,
                 loadAuEst: auEst, coverageMet: met, usualWeeks: usual ? 6 : 2, usualMinAu: usual ? 1_140 : nil, usualMedianAu: nil, usualMaxAu: usual ? 1_450 : nil)
    }

    @Test("the last full week in words, only where the server can judge it")
    func words() {
        func said(_ w: LoadWeek) -> String { WeekSizeModel.sentence(w) }
        #expect(said(week("2026-11-30")) == "Last week was inside your usual range, from 6 weeks.")
        #expect(said(week("2026-11-30", au: 900)).hasPrefix("Last week was below"))
        #expect(said(week("2026-11-30", sessions: 5, est: 1, auEst: 210)) == "Last week was above your usual range, from 6 weeks. Part of it is estimated.")
        #expect(said(week("2026-11-30", sessions: 5)).hasSuffix("1 session is left out, so it was bigger than drawn."))
        #expect(!said(week("2026-11-30", met: false)).contains("range"))
        #expect(said(week("2026-11-30", usual: false)).contains("no usual range"))
        #expect(said(week("2026-11-30", sessions: 0, rated: 0, au: nil)) == "No sessions last week.")
    }

    @Test("each side's estimate is in its own bar; the running week is not what the words are about")
    func bars() throws {
        let m = try #require(WeekSizeModel.build(LoadTrendData(window: .ending("2026-12-08", weeks: 12), weeks: [
            week("2026-11-30", sessions: 5, est: 1, au: 700, auEst: 90), week("2026-12-07", now: true, sessions: 1, rated: 0, au: nil),
        ], sides: [LoadSide(weekStart: "2026-11-30", modality: "strength", loadAu: 500, loadAuEst: nil),
                   LoadSide(weekStart: "2026-11-30", modality: "running", loadAu: 200, loadAuEst: 90)], days: [])))
        #expect(m.segments.map(\.high) == [500, 790] && m.parts == [.lift, .run])
        #expect(m.unknown == [day("2026-12-07")])
        #expect(m.sentence.hasPrefix("Last week was below"))
        // Every week answers a finger, with or without a bar.
        #expect(m.weeks.count == 12 && m.weeks[0].text == "nothing logged")
        #expect(m.weeks[10].line == "Week of Mon 30 Nov: training load about 790 (lifting 500, running 290)")
        #expect(m.weeks[11].line == "Week of Mon 7 Dec, so far (to Tue 8 Dec): training load unknown · 1 session left out")
        #expect(m.axis.picked(Double(day("2026-11-30")) + 6.9, from: m.weeks) == m.weeks[10])
        #expect(m.axis.picked(Double(day("2026-12-14")), from: m.weeks) == nil)
        #expect(WeekSizeModel.words(week("2026-11-30"), [.init(monday: 0, part: .lift, low: 0, high: 640, soFar: false)]) == "training load 640, all lifting")
    }

    @Test("a readout keeps room for its longest lines")
    func room() {
        let weeks = ["a", "abc", "ab", "abcd"].enumerated().map { WeekText(monday: $0.offset, title: "W", text: $0.element) }
        #expect(WeekText.longest(weeks, or: "A long headline") == ["A long headline", "W: abcd", "W: abc"])
    }

    @Test("the page is shown whole, and late notices push nothing")
    func still() {
        let page = TrendsPage.page(.endurance, "", nil)
        #expect(!page.isReady(hasNoticed: false, settled: [.running, .lifts], hasWaited: false))
        #expect(!page.isReady(hasNoticed: true, settled: [.lifts, .muscles], hasWaited: false))
        #expect(page.isReady(hasNoticed: true, settled: [.running, .lifts], hasWaited: false))
        #expect(page.isReady(hasNoticed: false, settled: [], hasWaited: true))
        var place = NoticePlace()
        #expect(!page.shown(place).contains(.noticing))
        place.heard(true, isPageShown: false)
        #expect(page.shown(place).first == .noticing)
        place.heard(true, isPageShown: true)
        #expect(page.shown(place).first == .noticing)
        place = NoticePlace()
        place.heard(true, isPageShown: true)
        #expect(page.shown(place).last == .noticing && page.shown(place).count == 6)
        place.opened()
        #expect(page.shown(place).first == .noticing)
    }

    @Test("what was lifted is the last full week's, grouped, in the lifter's unit")
    func lifted() {
        let d = LiftingData(window: window, weeks: [LiftingWeek(weekStart: "2026-11-30", workingSets: 54, tonnageKg: 18_400), LiftingWeek(weekStart: "2026-12-07", workingSets: 3, tonnageKg: 90)])
        #expect(LiftedText.lastWeek(d, unit: .kg) == "54 working sets · 18,400 kg moved last week")
        #expect(LiftedText.lastWeek(d, unit: .lb).hasSuffix(" lb moved last week"))
        #expect(LiftedText.lastWeek(LiftingData(window: window, weeks: []), unit: .kg) == "No working sets last week")
        #expect(LiftedText.line(sets: 1, kg: 0, .kg) == "1 working set")
        #expect(TrendsText.moved(1_234_567.5, .kg) == "1,234,567.5 kg" && TrendsText.moved(950, .kg) == "950 kg")
    }
}

@Suite("Trends words")
struct TrendsWordsTests {
    @Test("part of a month, and the year when it is another")
    func month() {
        #expect(TrendsText.partOfMonth("2026-06-15", today: "2026-12-08") == "mid-June")
        #expect(TrendsText.partOfMonth("2026-06-21", today: "2026-12-08") == "late June")
        #expect(TrendsText.partOfMonth("2025-12-01", today: "2026-12-08") == "early December 2025")
    }

    @Test("a saved answer is one short line in its own block")
    func age() {
        let at = Dates.instant("2026-12-07T08:05:00Z")!
        #expect(TrendsText.age(.offline, at, utc) == "Offline. Saved Mon 7 Dec 08:05.")
        #expect(TrendsText.age(nil, at, utc) == nil)
    }
}

@Suite("Running intensity")
struct RunIntensityTests {
    func run(_ id: String, _ at: String, lower: String? = "aet_hr", upper: String? = "speed", unplaced: Int? = 0) -> RunDomains {
        RunDomains(activityId: id, startedAt: at, sport: "run", moderateS: lower == nil ? 0 : 1_800, heavyS: 600, severeS: 120,
                   notEvaluableS: unplaced, lowerBasis: lower, upperBasis: upper)
    }

    func model(_ runs: [RunDomains], efforts: [RunBestEffort] = [], anchors: [RunAnchor] = []) -> RunIntensityModel {
        RunIntensityModel.build(RunIntensityData(window: window, runs: runs, efforts: efforts, anchors: anchors), timeZone: utc)
    }

    @Test("no runs and no thresholds: each is said")
    func empty() {
        let m = model([])
        #expect(m.runs.isEmpty && m.segments.isEmpty && m.durations.isEmpty && m.anchors.isEmpty)
        #expect(m.headline == RunIntensityModel.noRuns)
        #expect(m.anchorNote?.hasPrefix("No thresholds confirmed yet") == true)
    }

    @Test("without thresholds a run's time is unplaced, never moderate and never zero")
    func noAnchors() {
        let m = model([run("a", "2026-12-05T07:00:00Z", lower: nil, upper: nil, unplaced: 2_520)])
        #expect(m.segments.map(\.domain) == [.unplaced])
        #expect(m.headline == "Sat 5 Dec · Run: moderate not evaluable · heavy not evaluable · severe not evaluable · 42 min could not be placed")
        #expect(m.notes.first == "1 of 1 run has time that could not be placed. It is never counted as easy.")
    }

    @Test("domains stack in order, one bar per run, oldest first")
    func stack() {
        let m = model([run("b", "2026-12-06T07:00:00Z"), run("a", "2026-12-05T07:00:00Z")])
        #expect(m.runs.map(\.title) == ["Sat 5 Dec · Run", "Sun 6 Dec · Run"])
        #expect(m.segments.filter { $0.index == 0 }.map(\.high) == [30, 40, 42])
        #expect(m.runs[0].text == "moderate 30 min · heavy 10 min · severe 2 min")
    }

    @Test("a run of unknown length says so")
    func unknownTime() {
        #expect(model([run("a", "2026-12-05T07:00:00Z", lower: nil, upper: nil, unplaced: nil)]).headline.hasSuffix("time unknown"))
    }

    @Test("best efforts name the run and how many runs they come from")
    func efforts() {
        let m = model([], efforts: [
            RunBestEffort(activityId: "a", startedAt: "2026-12-01T07:00:00Z", sport: "run", durationS: 600, bestSpeedMps: 4),
            RunBestEffort(activityId: "b", startedAt: "2026-12-05T07:00:00Z", sport: "track", durationS: 600, bestSpeedMps: 5),
            RunBestEffort(activityId: "b", startedAt: "2026-12-05T07:00:00Z", sport: "track", durationS: 120, bestSpeedMps: nil),
        ])
        #expect(m.durations.map(\.label) == ["10 min"])
        #expect(m.durations[0].headline == "Fastest 3:20 /km, Sat 5 Dec · Track run · 2 runs")
        #expect(m.durations[0].efforts.map(\.pace) == [250, 200])
    }

    @Test("anchors carry their basis and staleness; the unused power source is not shown as one")
    func anchors() {
        func anchor(_ a: String, _ m: String, _ v: Double, used: Bool = true, stale: String? = nil) -> RunAnchor {
            RunAnchor(anchor: a, method: m, confidence: "medium", value: v, powerSource: a == "critical_power" ? "native" : nil, inUse: used,
                      measuredOn: "2026-09-12", stale: stale != nil, staleReason: stale)
        }
        let m = model([], anchors: [
            anchor("critical_power", "cp_bests", 290, used: false), anchor("aet_hr", "hr_drift", 146, stale: "running_gap_since"),
            anchor("critical_speed", "training_bests", 4),
        ])
        #expect(m.anchors.map(\.value) == ["4:10 /km", "146 bpm"])
        #expect(m.anchors[0].detail == "from training bests, may be conservative · medium confidence · measured Sat 12 Sep")
        #expect(m.anchors[1].detail?.hasSuffix("stale: a break of 14 or more days since") == true)
        #expect(m.anchorNote?.contains("not used") == true)
    }
}

@Suite("Running weeks, body and fixtures")
struct BodyRowsTests {
    @Test("last week's runs in one sentence, races and unknowns said")
    func running() {
        func w(_ runs: Int, events: Int = 0, min: Double? = 265, long: Double? = 95) -> LegsWeek {
            LegsWeek(weekStart: "2026-11-30", inProgress: false, runs: runs, eventRuns: events, runMovingMin: min, runKm: nil, runsWithoutDistance: 0, longRunMin: long,
                     longRunMinCap: nil, ascentM: nil, runsWithoutAscent: 0, ascentUsualMin: nil, ascentUsualMax: nil, ascentUsualWeeks: 0, descentM: nil,
                     runsWithoutDescent: 0, descentUsualMin: nil, descentUsualMax: nil, descentUsualWeeks: 0, quadricepsSets: 0, glutesSets: 0, hamstringsSets: 0,
                     calvesSets: 0, adductorsSets: 0, minDoseSets: 4)
        }
        #expect(RunWeeksModel.sentence(w(4)) == "Last week: 4 runs, 265 min, the longest 95 min.")
        #expect(RunWeeksModel.sentence(w(1)) == "Last week: 1 run, 265 min.")
        #expect(RunWeeksModel.sentence(w(2, events: 1)).hasSuffix("apart from the race."))
        #expect(RunWeeksModel.sentence(w(2, min: nil, long: nil)) == "Last week: 2 runs, time unknown.")
        #expect(RunWeeksModel.sentence(nil) == "No runs last week.")
        #expect(RunWeeksModel.build(LegsTrendData(window: window, weeks: [w(0)])) == nil)
        let m = RunWeeksModel.build(LegsTrendData(window: window, weeks: [w(2, min: nil)]))
        #expect(m?.unknown == [day("2026-11-30")] && m?.bars.isEmpty == true)
        #expect(m?.weeks.first { $0.monday == day("2026-11-30") }?.line == "Week of Mon 30 Nov: 2 runs, time unknown, the longest 95 min")
        #expect(m?.weeks.first?.text == "no runs")
    }

    @Test("each signal has its own row and count, and the server's place for it")
    func body() async throws {
        var data = try #require(await FixtureReads().body(window)).value
        var m = try #require(BodyModel.build(data, unit: .kg, timeZone: utc))
        #expect(m.rows.map(\.title) == ["Sleep", "Resting heart rate", "HRV, overnight", "Energy, morning", "Weight"])
        #expect(m.rows[0].note == "average of 7 nights" && m.rows[0].judged == "in your usual range" && m.rows[0].band != nil)
        #expect(m.rows[3].value == "3.6 of 5" && m.rows[3].note == "average of 5 check-ins" && m.rows[3].judged == "not below your usual range")
        #expect(m.rows[4].judged == nil && m.source == "Nights from Garmin.")
        #expect(m.rows.flatMap(\.dots).allSatisfy { (0...1).contains($0.x) && (0...1).contains($0.y) })
        data.signals[0].recentMean = 12
        data.signals[1].position = nil
        data.energy.append(EnergySignal(item: "energy_evening", recentMean: 3, recentN: 1, baselineN: 4, lower: nil))
        m = try #require(BodyModel.build(data, unit: .kg, timeZone: utc))
        #expect(m.rows[0].judged == "outside your usual range" && m.rows[1].judged == "too few nights to compare")
        #expect(m.rows[4].title == "Energy, evening" && m.rows[4].note == "average of 1 check-in" && m.rows[4].judged == "too few check-ins to compare")
        #expect(BodyModel.build(BodyData(window: window, energy: [], checkIns: [], signals: [], nights: [], weighIns: []), unit: .kg, timeZone: utc) == nil)
    }

    @Test("the shell's sample data fills every block")
    func fixtures() async throws {
        let reads = FixtureReads()
        #expect(TrendsPage.build(try #require(await reads.trendsLead()).value).focus == .strength)
        let strength = StrengthPanelModel.build(try #require(await reads.strengthPanel(window)).value, unit: .kg)
        #expect(strength.lifts.count == 3 && strength.lifts.allSatisfy { $0.was != nil } && strength.benchmarks.count == 1)
        #expect(NoticingModel.build(try #require(await reads.noticing(window)).value, timeZone: utc)?.lines.count == 3)
        #expect(MuscleSetsModel.build(try #require(await reads.muscleSets(.ending("2026-12-08", weeks: 8))).value)?.others.isEmpty == false)
        let twelve = TrendWindow.ending("2026-12-08", weeks: 12)
        #expect(WeekSizeModel.build(try #require(await reads.loadTrend(twelve)).value)?.parts == [.lift, .run])
        #expect(RunWeeksModel.build(try #require(await reads.legsTrend(twelve)).value)?.bars.count == 10)
        #expect(LegsTrendModel.build(try #require(await reads.legsTrend(window)).value).running.count == 5)
        #expect(RunIntensityModel.build(try #require(await reads.runIntensity(window)).value, timeZone: utc).runs.count == 12)
    }
}
