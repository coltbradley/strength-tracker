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
    @Test("the lead's card follows Load, and every card is there in every lead", arguments: [
        ("strength", [TrendsCard.load, .strength, .legs, .intensity, .feel]),
        ("endurance", [TrendsCard.load, .legs, .intensity, .strength, .feel]),
        ("balanced", [TrendsCard.load, .legs, .intensity, .strength, .feel]),
    ])
    func order(season: String, cards: [TrendsCard]) {
        let page = TrendsPage.build(lead(season, [nil, nil]))
        #expect(page.cards == cards)
        #expect(Set(page.cards) == Set(TrendsCard.allCases))
        #expect(page.focus.rawValue == season)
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

    @Test("no season and an unread season are different answers, both with every card")
    func none() {
        let no = TrendsPage.build(LeadSnapshot(seasonLead: nil, hasSeason: false, current: []))
        #expect(no.label == "No focus set" && no.note == nil)
        let unread = TrendsPage.build(nil)
        #expect(unread.focus == .unknown && unread.note != nil)
        #expect(no.cards.count == 5 && unread.cards.count == 5)
        #expect(TrendsPage.build(lead(nil)).label == "No focus set")
    }

    @Test("a window is whole weeks ending with this one; a month is labelled at its first Monday")
    func axis() {
        #expect(window.since == "2026-06-15")
        let axis = WeekAxis(window)
        #expect(axis.mondays.count == 26)
        #expect(axis.domain == day("2026-06-15")...day("2026-12-14"))
        #expect(axis.ticks.map(\.label) == ["Jul", "Aug", "Sep", "Oct", "Nov", "Dec"])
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
        #expect(m.headline == "Week of Mon 7 Dec, so far (to Tue 8 Dec): 1,640 AU rated + ~210 est · 6 of 7 sessions rated · usual full week 1,500–2,100 AU (n=6)")
        #expect(!m.headline.contains("1,850"))
        #expect(m.partial == day("2026-12-07"))
    }

    @Test("too few rated sessions, or too few weeks, means no usual range and says which")
    func noUsual() throws {
        let low = try #require(model([week("2026-11-30", rated: 1, met: false)]))
        #expect(low.headline.contains("vs usual: not enough rated sessions") && !low.headline.contains("1,500"))
        let new = try #require(model([week("2026-11-30", n: 2, usual: nil)]))
        #expect(new.headline.contains("usual: not enough rated weeks yet (n=2)"))
        #expect(new.bands.isEmpty)
    }

    @Test("a week nobody rated is marked unknown, not drawn as zero; a rest week is neither")
    func unrated() throws {
        let m = try #require(model([
            week("2026-11-23", sessions: 0, rated: 0, au: nil), week("2026-11-30", sessions: 3, rated: 0, au: nil, met: false),
        ]))
        #expect(m.unknown == [day("2026-11-30")])
        #expect(m.segments.isEmpty)
        #expect(m.weeks[0].text.hasPrefix("none rated · 0 of 3 sessions rated · 3 unrated with no estimate, so this is a floor"))
        #expect(m.weeks[1].text.hasPrefix("no sessions"))
    }

    @Test("bars stack lifting, running, other, then the estimate; a week that leaves one out is a floor")
    func stack() throws {
        let start = "2026-11-30"
        let m = try #require(model(
            [week(start, sessions: 5, rated: 3, est: 1, withheld: 1, au: 600, auEst: 90)],
            sides: [LoadSide(weekStart: start, modality: "running", loadAu: 200), LoadSide(weekStart: start, modality: "strength", loadAu: 400)]
        ))
        #expect(m.segments.map(\.part) == [.lift, .run, .estimate])
        #expect(m.segments.map(\.low) == [0, 400, 600] && m.segments.map(\.high) == [400, 600, 690])
        #expect(m.parts == [.lift, .run, .estimate])
        #expect(m.floors == [day(start)])
        #expect(m.headline.contains("1 more not counted"))
    }

    @Test("lines read in AU per week, break over a missing day and turn dashed without a hole")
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
    func chart(_ m: LegsTrendModel, _ id: String) -> WeeklyChart? { (m.running + m.sets).first { $0.id == id } }

    @Test("an unknown descent leaves no bar; a partly known one is a floor that says so")
    func unknown() throws {
        let c = try #require(chart(model([week("2026-11-23", descent: nil, noDescent: 2), week("2026-11-30", noDescent: 1)]), "descent"))
        #expect(c.unknown == [day("2026-11-23")])
        #expect(c.bars.map(\.monday) == [day("2026-11-30")] && c.bars[0].floor)
        #expect(c.weeks.first { $0.monday == day("2026-11-30") }?.text == "↓500 m + 1 run unknown, so this is a floor · usual week 300–700 m (n=4)")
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

    @Test("a lifter with no runs still gets the sets, and the running side says why it is empty")
    func noRuns() {
        let m = model([week("2026-11-30", runs: 0, long: nil, cap: nil, descent: 0)])
        #expect(m.running.isEmpty && m.noRuns == "No runs in this window.")
        #expect(m.sets.count == 5 && m.noSets == nil)
        #expect(chart(m, "sets-Quads")?.rule == 4)
        #expect(chart(m, "sets-Quads")?.weeks.last?.text == "6 hard sets · minimum dose 4")
    }

    @Test("a runner with no lifts, and no history at all")
    func noSets() {
        #expect(model([week("2026-11-30", quads: 0)]).noSets != nil)
        let none = model([])
        #expect(none.running.isEmpty && none.sets.isEmpty && none.noRuns != nil && none.noSets != nil)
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
        #expect(l.weeks.count == 1)
        #expect(l.headline == "100 kg e1RM, week of Mon 30 Nov")
        #expect(l.detail == "not enough weeks yet to say up, down or steady · middle of 1 week 100 kg, band 95 to 105 kg · 5 sets in 2 sessions · 1 rep PR")
    }

    @Test("a missed week breaks the line")
    func gap() {
        let l = model([lift()], [week("2026-11-09", 98), week("2026-11-16", 99), week("2026-11-30", 100)]).lifts[0]
        #expect(l.weeks.map(\.stretch) == [0, 0, 1])
        #expect(l.detail?.hasPrefix("steady since the week of Mon 2 Nov") == true)
    }

    @Test("loads print and plot through the one formatter in the lifter's unit")
    func pounds() {
        let l = model([lift()], [week("2026-11-30", 142.3)], unit: .lb).lifts[0]
        #expect(l.headline.hasPrefix(DisplayLoad.formatLoadWithUnit(142.3, .lb)))
        #expect(l.weeks[0].best == DisplayLoad.convertedLoadValue(142.3, .lb))
    }

    @Test("a lift with nothing in the window stays on the panel and says so")
    func nothing() {
        #expect(model([lift()]).lifts[0].headline == "No working sets of 1 to 8 reps with load in this window")
        #expect(model([lift("no_data")]).lifts[0].headline == "Nothing logged yet")
    }

    @Test("a fixed-load lift shows only the series the server named")
    func fixed() {
        let l = model([lift("fixed_load", kind: "unilateral", kg: 48)], fixed: [
            point("sq", "2026-11-10", 10, kg: 48, kind: "unilateral"), point("sq", "2026-12-01", 12, kg: 48, kind: "unilateral"),
            point("sq", "2026-12-01", 5, kg: 60, kind: "unilateral"),
        ]).lifts[0]
        #expect(l.headline == "12 reps, Tue 1 Dec · 2 sessions")
        #expect(l.detail == "Most reps, one side, 48 kg total")
        #expect(l.series?.points.count == 2)
    }

    @Test("a benchmark needs two sessions at one load")
    func benchmarks() {
        #expect(model([], benchmarks: [point("plank", "2026-11-01", 60), point("plank", "2026-11-08", 50, kg: 10)]).benchmarks.isEmpty)
        let b = model([], benchmarks: [point("plank", "2026-11-01", 60), point("plank", "2026-11-26", 75)]).benchmarks
        #expect(b.map(\.headline) == ["75 s, Thu 26 Nov · 2 sessions"])
        #expect(b.first?.title == "Longest hold, no added load")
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

@Suite("Feel and fixtures")
struct FeelTrendTests {
    @Test("each signal has its own count; what can't be judged says so")
    func feel() async throws {
        let data = try #require(await FixtureReads().feelSignals(window))
        let facts = FeelTrend.facts(data.value)
        #expect(facts.map(\.label) == ["Energy, morning", "Energy, evening", "Sleep (Garmin)", "Resting heart rate (Garmin)", "HRV, overnight (Garmin)"])
        #expect(facts[0].detail == "7-day mean, n=5 · not lower than usual (n=31 before)")
        #expect(facts[1].detail == "7-day mean, n=1 · not enough check-ins to compare (n=4 before)")
        #expect(facts.allSatisfy { $0.detail?.contains("n=") == true })
        #expect(FeelTrend.facts(FeelData(window: window, energy: [], signals: [])).isEmpty)
    }

    @Test("the shell's sample data fills every card")
    func fixtures() async throws {
        let reads = FixtureReads()
        #expect(TrendsPage.build(try #require(await reads.trendsLead()).value).focus == .strength)
        let strength = StrengthPanelModel.build(try #require(await reads.strengthPanel(window)).value, unit: .kg)
        #expect(strength.lifts.count == 3 && strength.lifts.allSatisfy { !$0.weeks.isEmpty || $0.series != nil } && strength.benchmarks.count == 1)
        #expect(LegsTrendModel.build(try #require(await reads.legsTrend(window)).value).running.count == 5)
        #expect(RunIntensityModel.build(try #require(await reads.runIntensity(window)).value, timeZone: utc).runs.count == 12)
    }
}
