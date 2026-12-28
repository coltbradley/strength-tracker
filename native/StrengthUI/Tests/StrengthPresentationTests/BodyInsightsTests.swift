import Foundation
import StrengthCore
import StrengthReads
import Testing
@testable import StrengthPresentation

/// Every number here is made up.
@Suite("Body: from a night to a year")
struct BodyInsightsTests {
    static let today = "2026-12-08"
    static let end = Dates.dayNumber(today)!

    static func iso(_ back: Int) -> String { Dates.day(fromNumber: end - back) }

    /// HRV usually 55 to 65 over a week (50 to 70 on a night), heart rate 50 to 54 (48 to 56).
    static func signals(hrv: Double? = 60, hr: Double? = 52, n: Int = 7, days: Int = 200, baseline: Int = 28, origin: String = "garmin_api") -> [WellnessSignal] {
        [WellnessSignal(item: "resting_hr_bpm", origin: origin, attribution: "Garmin", today: today, recentMean: hr, recentN: n,
                        baselineN: baseline, bandLow: 50, bandHigh: 54, historyDays: days, evaluable: true),
         WellnessSignal(item: "hrv_overnight_ms", origin: origin, attribution: "Garmin", today: today, recentMean: hrv, recentN: n,
                        baselineN: baseline, bandLow: 55, bandHigh: 65, historyDays: days, evaluable: true)]
    }

    static func night(_ back: Int, _ hrv: Double?, _ hr: Double?, sleepH: Double? = nil, origin: String = "garmin_api") -> WellnessNight {
        WellnessNight(day: iso(back), origin: origin, restingHr: hr, hrvOvernightMs: hrv, sleepS: sleepH.map { $0 * 3600 })
    }

    static func build(_ s: [WellnessSignal], _ nights: [WellnessNight], _ context: BodyContext? = BodyContext(checkIns: [], load: [])) -> BodyWatch {
        BodyInsights.build(WellnessSnapshot(signals: s, nights: nights, weighIns: []), context: context, today: today).watches[0]
    }

    static func ruler(_ p: BodyPart?) -> BodyRuler? {
        if case .ruler(let r)? = p?.drawing { return r }
        return nil
    }

    static func chart(_ p: BodyPart?) -> BodyChart? {
        if case .chart(let c)? = p?.drawing { return c }
        return nil
    }

    @Test("one night is held against a range twice as wide as a week's")
    func ranges() {
        let s = Self.signals()[1]
        #expect(BodyInsights.weekRange(s) == 55...65)
        #expect(BodyInsights.nightRange(s) == 50...70)
        // 52 ms: an ordinary night, but a low week.
        let w = Self.build(Self.signals(hrv: 52), [Self.night(0, 52, 52)])
        #expect(w[.today].hearts[0].words == "Within your usual range, from 28 nights.")
        #expect(w[.week].hearts[0].words == "Below your usual for a 7-day average, 55 to 65 ms.")
        #expect(w[.week].hearts[0].figure == "Average 52 ms, 7 nights")
    }

    @Test("the edge counts as inside, as printed")
    func edges() {
        #expect(BodyInsights.place(49.6, 50...70, "hrv_overnight_ms") == .within)
        #expect(BodyInsights.place(49.4, 50...70, "hrv_overnight_ms") == .below)
        #expect(BodyInsights.across(60, 50...70) == 0.5)
        #expect(BodyInsights.across(5, 50...70) == 0)
        #expect(BodyInsights.across(500, 50...70) == 1)
    }

    @Test("the ruler carries last night's value and both ends of the range, with units")
    func rulers() throws {
        let sleep = WellnessSignal(item: "sleep_h", origin: "garmin_api", attribution: "Garmin", today: Self.today, recentMean: 7, recentN: 7,
                                   baselineN: 28, bandLow: 6.75, bandHigh: 7.25, historyDays: 200, evaluable: true)
        let side = Self.build(Self.signals() + [sleep], [Self.night(0, 60, 52, sleepH: 5)])[.today]
        #expect(side.hearts.map(\.title) == ["HRV, overnight", "Resting heart rate"])
        #expect(Self.ruler(side.hearts[0]) == BodyRuler(value: "60 ms last night", at: 0.5, band: BodyInsights.track, low: "50 ms", high: "70 ms", isBar: false))
        // Hours start at nought, so half of ten hours is half the bar.
        let hours = try #require(Self.ruler(side.sleep))
        #expect(hours.isBar && hours.at == 0.5 && hours.band == 0.65...0.75 && hours.low == "6 h 30 min")
        #expect(side.hearts[0].spoken.hasPrefix("HRV, overnight. 60 ms last night. Usual for one night: 50 to 70 ms. Within"))
    }

    @Test("HRV and heart rate are read together, and never as a command")
    func together() {
        func reading(_ hrv: Double?, _ hr: Double?) -> String { Self.build(Self.signals(), [Self.night(0, hrv, hr)])[.today].reading }
        #expect(reading(60, 52) == "HRV and resting heart rate were both in your usual range. An ordinary night for you.")
        #expect(reading(40, 60).hasPrefix("HRV was lower than usual and resting heart rate higher, so the two agree. That often follows"))
        #expect(reading(80, 45).hasSuffix("Higher is not better, only unusual."))
        #expect(reading(40, 45).hasSuffix("doesn't tell one story."))
        #expect(reading(60, 60).hasPrefix("Resting heart rate was above your usual range and HRV was not."))
        #expect(reading(40, nil).hasPrefix("HRV last night was below your usual range."))
    }

    @Test("no night yet is said, and yesterday's is never passed off as last night's")
    func lateSync() {
        let side = Self.build(Self.signals(), [Self.night(1, 40, 60)])[.today]
        #expect(side.reading == "No HRV for last night yet. The newest is from Mon 7 Dec.")
        #expect(side.use == nil)
        #expect(side.hearts.allSatisfy { Self.ruler($0)?.value == "No reading for last night" && Self.ruler($0)?.at == nil && Self.ruler($0)?.band != nil })
    }

    @Test("no HRV, or too few nights of it, says how many are still needed on every range")
    func needed() {
        let none = Self.build(Self.signals().filter { $0.item != "hrv_overnight_ms" }, [Self.night(0, nil, 52)])
        let young = Self.build(Self.signals(days: 20, baseline: 10), [Self.night(0, 60, 52)])
        let gaps = Self.build(Self.signals(baseline: 9), [Self.night(0, 60, 52)])
        for span in BodySpan.allCases {
            #expect(none[span].reading.hasPrefix("No HRV has come from Garmin yet."))
            #expect(none[span].reading.contains("Resting heart rate"))
            #expect(young[span].reading.hasSuffix("That takes 6 weeks of nights: 22 more to go."))
            #expect(gaps[span].reading.contains("There are 9: 5 more to go."))
            #expect([none, young, gaps].allSatisfy { $0[span].use == nil && $0[span].standouts.isEmpty })
        }
        #expect(Self.ruler(young[.today].hearts[0])?.value == "60 ms last night" && Self.ruler(young[.today].hearts[0])?.band == nil)
        let two = Self.build(Self.signals(n: 2), [Self.night(0, 60, 52), Self.night(1, 62, 52)])[.week]
        #expect(two.reading == "Only 2 nights of HRV in the last 7 days. An average needs 3, so 1 more.")
        #expect(two.hearts[0].figure == "No average yet")
    }

    @Test("seven days show each night as its own number, and a missing one is said")
    func week() throws {
        let side = Self.build(Self.signals(), [50, 70, 50, 70, 60].enumerated().map { Self.night($0.offset, $0.element, 52) })[.week]
        let c = try #require(Self.chart(side.hearts[0]))
        #expect(c.look == .numbers && c.marks.map(\.text) == ["60", "70", "50", "70", "50"])
        #expect(c.missing.count == 2 && c.along.map(\.text) == ["Wed", "Thu", "Fri", "Sat", "Sun", "Mon", "Tue"])
        #expect(c.band == 50...70 && c.bandName == ["usual for", "one night", "50 to 70 ms"])
        #expect(c.picked(c.marks[4].middle + 0.3)?.said == "Tue 8 Dec: 50 ms")
        #expect(side.hearts[0].words.hasSuffix("Nights varied by about 10 ms either way, usually 10 ms."))
        #expect(side.hearts[0].spoken.contains("Tue 8 Dec: 50 ms.") && side.hearts[0].spoken.contains("Wed 2 Dec: no reading."))
        #expect(!side.hearts[1].words.contains("varied"))
    }

    @Test("a week outside its range, above or below, is told by what the studies did")
    func weekReadings() {
        func side(_ hrv: Double, _ hr: Double) -> BodySide { Self.build(Self.signals(hrv: hrv, hr: hr), [Self.night(0, 60, 52)])[.week] }
        #expect(side(60, 52).reading.hasSuffix("An ordinary week for you."))
        #expect(side(60, 52).use?.contains("went ahead with hard sessions") == true)
        for hrv in [50.0, 70] { #expect(side(hrv, 52).use?.contains("swapped for an easy one") == true) }
        #expect(side(50, 58).reading.hasPrefix("Over 7 days, HRV was lower than usual and resting heart rate higher, so the two agree."))
    }

    @Test("the 7-day line breaks at a gap, and ends on the server's own average")
    func line() async throws {
        let nights = [0, 1, 2, 20, 21, 22].map { Self.night($0, 60, 52) }
        let c = try #require(Self.chart(Self.build(Self.signals(), nights)[.month].hearts[0]))
        #expect(Set(c.marks.map(\.part)) == [0, 1])
        #expect(c.lineName == "7-day average" && c.bandName == ["your usual", "55 to 65 ms"])

        let s = try #require(await FixtureReads().wellness(since: "2026-11-03", weighedSince: "2026-11-07T00:00:00Z")).value
        let context = try #require(await FixtureReads().bodyContext(since: "2026-11-03")).value
        let side = BodyInsights.build(s, context: context, today: Self.today).watches[0][.month]
        let hr = s.nights.suffix(7).compactMap(\.restingHr)
        let mark = try #require(Self.chart(side.hearts[1])?.marks.last)
        #expect(mark.value == hr.reduce(0, +) / 7)
        #expect(mark.said.hasPrefix("Tue 8 Dec: night ") && mark.said.hasSuffix(", 7-day average 52 bpm"))
        #expect(side.beside.map(\.title) == ["After your biggest training days", "On your shortest nights"])
    }

    @Test("a month says on how many days the two agreed")
    func month() {
        let low = (0..<30).map { Self.night($0, $0 < 10 ? 48 : 60, $0 < 10 ? 58 : 52) }
        let reading = Self.build(Self.signals(), low)[.month].reading
        #expect(reading.hasPrefix("Your 7-day HRV average was below your usual range on "))
        #expect(reading.contains("of them resting heart rate was up as well."))
        let calm = (0..<40).map { Self.night($0, 60, 52) }
        #expect(Self.build(Self.signals(), calm)[.month].reading == "Your 7-day HRV average stayed in your usual range on all 30 days. Resting heart rate stayed in its range too.")
    }

    @Test("a long range sets its first four weeks against the last four")
    func long() throws {
        func side(_ hrv: (Int) -> Double, _ hr: (Int) -> Double, _ n: Int, _ span: BodySpan) -> BodySide {
            Self.build(Self.signals(), (0..<n).map { Self.night($0, hrv($0), hr($0)) })[span]
        }
        let same = side({ _ in 60 }, { _ in 52 }, 100, .quarter)
        #expect(same.reading == "HRV and resting heart rate are about where they were 3 months ago.")
        let down = side({ $0 < 40 ? 50 : 60 }, { $0 < 40 ? 56 : 52 }, 370, .year)
        #expect(down.reading.hasPrefix("HRV is lower and resting heart rate higher than a year ago."))
        #expect(down.hearts[0].words == "Lower than at the start: 60 ms in the first 4 weeks, 50 ms in the last 4.")
        let c = try #require(Self.chart(down.hearts[0]))
        #expect(c.marks.count == 52 && c.marks[0].from == c.days.lowerBound && c.marks[51].to == Self.end)
        #expect(c.marks[51].said == "Week to Tue 8 Dec: 50 ms on average")
        let part = side({ _ in 60 }, { _ in 52 }, 70, .year)
        #expect(part.reading.hasSuffix("at the start."))
        #expect(part.hearts[0].words.hasSuffix("The first night here is Wed 30 Sep."))
        #expect(side({ _ in 60 }, { _ in 52 }, 30, .quarter).reading.hasPrefix("Too few nights of HRV to compare"))
    }

    @Test("a chart holds its marks, names its line where it is highest, and has round numbers")
    func layout() throws {
        let nights = (0..<100).map { Self.night($0, 60 + 10 * sin(Double($0) / 6), 52, sleepH: 7) }
        for span in [BodySpan.week, .month, .quarter, .year] {
            let c = try #require(Self.chart(Self.build(Self.signals(), nights)[span].hearts[0]))
            #expect(c.marks.allSatisfy { c.values.contains($0.value) && Double(c.days.lowerBound) <= $0.middle && $0.middle <= Double(c.days.upperBound + 1) })
            #expect(c.along.allSatisfy { Double(c.days.lowerBound) <= $0.at && $0.at <= Double(c.days.upperBound + 1) })
            #expect(c.look != .line || c.marks.allSatisfy { $0.value < c.nameHeight })
            #expect(span == .week || (2...5).contains(c.up.count), "\(c.up)")
        }
        #expect(BodyChart.up(76.2...79.8, 0.5) { String($0) }.map(\.at) == [77, 78, 79])
    }

    @Test("weight says when, how many and where from, in the unit chosen")
    func weight() throws {
        let utc = TimeZone(identifier: "UTC")!
        func part(_ w: [WeighIn], _ span: BodySpan, _ unit: LoadUnit = .kg) -> BodyPart? {
            BodyInsights.weight(WellnessSnapshot(signals: [], nights: [], weighIns: w), span: span, today: Self.today, unit: unit, timeZone: utc)
        }
        // Newest first, as the server sends them.
        let two = [WeighIn(measuredAt: "2026-12-07T07:00:00+00:00", weightKg: 78.4, origin: "manual"),
                   WeighIn(measuredAt: "2026-11-20T07:00:00+00:00", weightKg: 78.9, origin: "garmin_api")]
        let month = try #require(part(two, .month))
        #expect(month.figure == "78.4 kg, Mon 7 Dec")
        #expect(month.words == "It was 78.9 kg on Fri 20 Nov. 2 weigh-ins: 1 from a scale, 1 typed by you.")
        #expect(Self.chart(month)?.lineName == "your weigh-ins, joined")
        #expect(part(two, .week)?.drawing == BodyPart.Drawing.none && part(two, .week)?.figure == "78.4 kg, Mon 7 Dec")
        #expect(part(two, .month, .lb)?.figure?.hasPrefix("172.8 lb") == true)
        #expect(part([], .today) == nil)
        #expect(part([], .month)?.words.hasPrefix("No weigh-ins in 30 days.") == true)
    }

    @Test("a night that stands out has what was logged near it, on the right side of midnight")
    func standouts() {
        let nights = (0..<30).map { Self.night($0, $0 == 3 ? 40 : $0 == 9 ? 35 : $0 == 12 ? 45 : 60, $0 == 3 ? 60 : 52) }
        let context = BodyContext(checkIns: [
            DayTags(localDate: Self.iso(3), tags: ["slept_badly", "stressed"]), DayTags(localDate: Self.iso(4), tags: ["stressed"]),
        ], load: [])
        // 45 ms alone, 12 nights back, is outside the range and still not remarkable.
        let w = Self.build(Self.signals(), nights, context)
        #expect(w[.month].standouts.map(\.title) == ["Sat 5 Dec", "Sun 29 Nov"])
        #expect(w[.month].standouts[0].text == "HRV 40 ms, below usual\nHeart rate 60 bpm, above usual")
        #expect(w[.month].standouts[0].logged == "Logged: slept badly, stressed the day before")
        #expect(w[.month].standouts[1].logged == "Nothing logged near it")
        #expect(Self.build(Self.signals(), nights, nil)[.month].standouts[1].logged == "")
    }

    static func load(_ back: Int, _ au: Double?, rated: Int = 1) -> DayLoad {
        DayLoad(localDate: iso(back), sessions: 1, ratedSessions: rated, loadAu: au)
    }

    @Test("the night after the biggest days is set against the others, with counts; unknown days sit out")
    func beside() {
        // Big days 5, 10 and 15 back; their nights are 4, 9 and 14 back.
        let nights = (0..<30).map { Self.night($0, [4, 9, 14].contains($0) ? 48 : $0 % 2 == 0 ? 59 : 61, 52) }
        let load = [5, 10, 15].map { Self.load($0, 900) } + [2, 6, 8, 12, 18, 20, 22, 24, 26].map { Self.load($0, 200) } + [Self.load(28, nil, rated: 0)]
        let w = Self.build(Self.signals(), nights, BodyContext(checkIns: [], load: load))
        #expect(w[.month].beside == [BodyBeside(title: "After your biggest training days", text: "HRV: 48 ms on average on these 3 nights, 60 ms on the other 26.")])
        // Two such nights are an anecdote.
        #expect(Self.build(Self.signals(), nights.filter { $0.day != Self.iso(4) }, BodyContext(checkIns: [], load: load))[.month].beside.isEmpty)
        // Days much alike have no biggest one.
        let same = (1..<20).map { Self.load($0, 300) }
        #expect(Self.build(Self.signals(), nights, BodyContext(checkIns: [], load: same))[.month].beside.isEmpty)
    }

    @Test("a small difference is said to be about the same")
    func same() {
        let nights = (0..<30).map { Self.night($0, [50.0, 60, 70][$0 % 3], [50.0, 52, 54][$0 % 3]) }
        let context = BodyContext(checkIns: [2, 6, 10, 13].map { DayTags(localDate: Self.iso($0), tags: ["slept_badly"]) }, load: [])
        let row = Self.build(Self.signals(), nights, context)[.month].beside
        #expect(row.first?.text.contains("about the same on these 4 nights as on the other 26.") == true)
    }

    @Test("a day's load is unknown when any session is unrated or withheld")
    func unknownLoad() {
        #expect(Self.load(1, 300).whole == 300)
        #expect(Self.load(1, nil, rated: 0).whole == nil)
        #expect(DayLoad(localDate: "2026-12-01", sessions: 2, ratedSessions: 1, estimatedSessions: 1, loadAu: 200, loadAuEst: 100).whole == 300)
        #expect(DayLoad(localDate: "2026-12-01", sessions: 1, ratedSessions: 1, withheldSessions: 1, loadAu: 200).whole == nil)
    }

    @Test("two sources are two sections")
    func sources() {
        let s = Self.signals() + Self.signals(origin: "manual")
        let got = BodyInsights.build(WellnessSnapshot(signals: s, nights: [Self.night(0, 60, 52), Self.night(0, 30, 80, origin: "manual")], weighIns: []),
                                     context: nil, today: Self.today)
        #expect(got.watches.map { Self.ruler($0[.today].hearts[0])?.value } == ["60 ms last night", "30 ms last night"])
    }

    @Test("no line is a score, a verdict or an order")
    func tone() {
        let all = BodyMeaning.sections.map(\.text) + [BodyMeaning.credit, BodyInsights.besideNote]
            + BodySpan.allCases.flatMap { span in [40.0, 60, 80].flatMap { hrv -> [String?] in
                let side = Self.build(Self.signals(hrv: hrv), (0..<100).map { Self.night($0, hrv, 52) })[span]
                return [side.reading, side.use]
            } }.compactMap { $0 }
        for word in ["ready", "you should", "must", "optimal", "—"] {
            #expect(!all.joined(separator: " ").lowercased().contains(word), "\(word)")
        }
    }
}
