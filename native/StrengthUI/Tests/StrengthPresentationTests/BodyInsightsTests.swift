import Foundation
import StrengthReads
import Testing
@testable import StrengthPresentation

/// Every number here is made up.
@Suite("Body: a night, a week, a month")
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

    @Test("one night is held against a range twice as wide as a week's")
    func ranges() {
        let s = Self.signals()[1]
        #expect(BodyInsights.weekRange(s) == 55...65)
        #expect(BodyInsights.nightRange(s) == 50...70)
        // 52 ms: an ordinary night, but a low week.
        let w = Self.build(Self.signals(hrv: 52), [Self.night(0, 52, 52)])
        #expect(w.night[0].words == "within your usual range")
        #expect(w.week[0].words == "below your usual range, 7 nights")
        #expect(w.night[0].why[0] == "On a single night you are usually at 50 to 70 ms, from 28 nights.")
    }

    @Test("the edge counts as inside, as printed")
    func edges() {
        #expect(BodyInsights.place(49.6, 50...70, "hrv_overnight_ms") == .within)
        #expect(BodyInsights.place(49.4, 50...70, "hrv_overnight_ms") == .below)
        #expect(BodyInsights.across(60, 50...70) == 0.5)
        #expect(BodyInsights.across(5, 50...70) == 0)
        #expect(BodyInsights.across(500, 50...70) == 1)
    }

    @Test("the two are read together only when both are there, and never as a command")
    func together() {
        func reading(_ hrv: Double?, _ hr: Double?) -> String { Self.build(Self.signals(), [Self.night(0, hrv, hr)]).nightReading }
        #expect(reading(60, 52) == "An ordinary night for you.")
        #expect(reading(40, 60).hasPrefix("HRV down and heart rate up, so the two agree."))
        #expect(reading(80, 45).hasSuffix("Higher is not better, only unusual."))
        #expect(reading(40, 45).hasSuffix("They don't tell one story."))
        #expect(reading(60, 60) == "Only heart rate was outside your usual. On a single night that is common.")
        #expect(reading(40, nil) == "HRV was below your usual range. The other is not there to compare.")
    }

    @Test("no night yet is said, and yesterday's is never passed off as last night's")
    func lateSync() {
        let w = Self.build(Self.signals(), [Self.night(1, 40, 60)])
        #expect(w.nightReading == "Nothing for last night yet. The newest night is Mon 7 Dec.")
        #expect(w.night.allSatisfy { $0.value == "No reading" && $0.dot == nil && $0.band != nil })
    }

    @Test("a young history has values and no range")
    func young() {
        let w = Self.build(Self.signals(days: 20, baseline: 10), [Self.night(0, 60, 52)])
        #expect(w.night[0].value == "60 ms" && w.night[0].band == nil && w.night[0].dot == nil)
        #expect(w.night[0].words == "no usual range yet")
        #expect(w.night[0].why == ["A usual range needs 6 weeks of nights. The first one here is 20 days old."])
        #expect(w.nightReading == "Not enough nights yet to say what is usual for you.")
        #expect(w.standouts.isEmpty)
    }

    @Test("a week needs 3 nights for an average and 5 for its swing")
    func week() {
        let few = Self.build(Self.signals(n: 2), [Self.night(0, 60, 52), Self.night(1, 62, 52)])
        #expect(few.week[0].value == "No average")
        #expect(few.week[0].words == "2 nights so far, an average needs 3")
        #expect(few.week[0].swing == nil)
        let full = Self.build(Self.signals(), [50, 70, 50, 70, 60].enumerated().map { Self.night($0.offset, $0.element, 52) })
        #expect(full.week[0].swing == "Swings 17% night to night, usually 17%")
        #expect(full.week[1].swing == nil)
    }

    @Test("a week outside its range, above or below, is told by what the studies did")
    func weekReadings() {
        func reading(_ hrv: Double, _ hr: Double) -> String { Self.build(Self.signals(hrv: hrv, hr: hr), [Self.night(0, 60, 52)]).weekReading }
        #expect(reading(60, 52) == "An ordinary week for you.")
        let noHrv = Self.build(Self.signals().filter { $0.item != "hrv_overnight_ms" }, [Self.night(0, nil, 52)])
        #expect(noHrv.weekReading == "Heart rate was within your usual range over the week.")
        #expect(!noHrv.nightReading.contains("Not enough nights"))
        for hrv in [50.0, 70] { #expect(reading(hrv, 52).contains("swapped for an easy one")) }
        #expect(reading(50, 58).hasPrefix("HRV down and heart rate up, over several nights"))
    }

    @Test("the 7-day line breaks at a gap, and ends on the server's own average")
    func line() async throws {
        let values = [0: 10.0, 1: 20, 2: 30, 20: 40, 21: 50, 22: 60]
        let line = BodyInsights.averages(values, 0...25)
        #expect(line.map(\.day) == [2, 3, 4, 5, 6, 22, 23, 24, 25])
        #expect(line.first?.value == 20)
        #expect(Set(line.prefix(5).map(\.part)) == [0] && Set(line.suffix(4).map(\.part)) == [1])

        let s = try #require(await FixtureReads().wellness(since: "2026-11-03", weighedSince: "2026-11-07T00:00:00Z")).value
        let context = try #require(await FixtureReads().bodyContext(since: "2026-11-03")).value
        let w = BodyInsights.build(s, context: context, today: Self.today).watches[0]
        #expect(w.month.map(\.title) == ["HRV, overnight", "Resting heart rate", "Sleep"])
        #expect(w.month[0].points.count == 27 && w.month[0].days.count == 30)
        let hr = s.nights.suffix(7).compactMap(\.restingHr)
        #expect(w.month[1].line.last?.value == hr.reduce(0, +) / 7)
        #expect(w.beside.map(\.title) == ["After your biggest training days", "On your shortest nights"])
    }

    @Test("a night that stands out has what was logged near it, on the right side of midnight")
    func standouts() {
        let nights = (0..<30).map { Self.night($0, $0 == 3 ? 40 : $0 == 9 ? 35 : $0 == 12 ? 45 : 60, $0 == 3 ? 60 : 52) }
        let context = BodyContext(checkIns: [
            DayTags(localDate: Self.iso(3), tags: ["slept_badly", "stressed"]), DayTags(localDate: Self.iso(4), tags: ["stressed"]),
        ], load: [])
        // 45 ms alone, 12 nights back, is outside the range and still not remarkable.
        let w = Self.build(Self.signals(), nights, context)
        #expect(w.standouts.map(\.title) == ["Sat 5 Dec", "Sun 29 Nov"])
        #expect(w.standouts[0].text == "HRV 40 ms, below usual · Heart rate 60 bpm, above usual")
        #expect(w.standouts[0].logged == "Logged: slept badly, stressed the day before")
        #expect(w.standouts[1].logged == "Nothing logged near it")
        #expect(Self.build(Self.signals(), nights, nil).standouts[1].logged == "")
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
        #expect(w.beside == [BodyBeside(title: "After your biggest training days", text: "HRV 48 ms, otherwise 60 ms (3 nights against 26)")])
        // Two such nights are an anecdote.
        #expect(Self.build(Self.signals(), nights.filter { $0.day != Self.iso(4) }, BodyContext(checkIns: [], load: load)).beside.isEmpty)
        // Days much alike have no biggest one.
        let same = (1..<20).map { Self.load($0, 300) }
        #expect(Self.build(Self.signals(), nights, BodyContext(checkIns: [], load: same)).beside.isEmpty)
    }

    @Test("a small difference is said to be about the same")
    func same() {
        let nights = (0..<30).map { Self.night($0, [50.0, 60, 70][$0 % 3], [50.0, 52, 54][$0 % 3]) }
        let context = BodyContext(checkIns: [2, 6, 10, 13].map { DayTags(localDate: Self.iso($0), tags: ["slept_badly"]) }, load: [])
        let row = Self.build(Self.signals(), nights, context).beside
        #expect(row.first?.text.contains("about the same (4 nights against 26)") == true)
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
        #expect(got.watches.map { $0.night[0].value } == ["60 ms", "30 ms"])
    }

    @Test("no line is a score, a verdict or an order")
    func tone() {
        let all = BodyMeaning.sections.map(\.text) + [BodyMeaning.credit, BodyInsights.besideNote]
        for word in ["ready", "you should", "must", "optimal", "—"] {
            #expect(!all.joined(separator: " ").lowercased().contains(word), "\(word)")
        }
    }
}
