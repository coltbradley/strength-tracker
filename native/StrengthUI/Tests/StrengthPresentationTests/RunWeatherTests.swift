import Foundation
import StrengthCore
import Testing
@testable import StrengthPresentation
@testable import StrengthReads

/// Degrees are the device's: a build machine may be set to either.
@Suite("The weather in words")
struct RunWeatherTests {
    static func day(_ temp: Double, dew: Double = 8, slower: Double, aqi: Double? = 40, sun: Double = 100, days: Int = 0) -> RunConditions {
        RunConditions(activityId: "a", tempC: temp, dewC: dew, maxTempC: temp + 3, sunWm2: sun, aqi: aqi, heatDays: days, slower: slower)
    }

    @Test("a cool calm day says nothing, and neither does a cost nobody would notice")
    func quiet() {
        #expect(RunWeatherLine.build(Self.day(8, slower: 0), speed: 2.8) == nil)
        #expect(RunWeatherLine.build(Self.day(20, slower: 0.012), speed: 2.8) == nil)
        #expect(RunWeatherLine.build(Self.day(8, slower: 0, aqi: nil), speed: 2.8) == nil)
    }

    @Test("a warm humid day is said in one's own pace, a poor air by its name, and never where from")
    func words() throws {
        let hot = try #require(RunWeatherLine.build(Self.day(24, dew: 18, slower: 0.034), speed: 1000 / 353))
        #expect(hot.text == "\(DegreeUnit.current.text(24)) and humid: about 12 s/km slower than on a cool day.")
        #expect(hot.facts.map(\.label) == ["Air", "Dew point", "What the heat cost", "Air quality"])
        #expect(hot.facts[2].value == "about 3%" && hot.facts[2].detail == "between 2% and 5% at the same effort")
        #expect(hot.basis.hasPrefix("What heat costs is the average of many runners") && hot.basis.hasSuffix("from Open-Meteo.com."))
        func used(_ days: Int) -> String? { RunWeatherLine.build(Self.day(30, slower: 0.04, days: days), speed: 2.8)?.facts.first { $0.label == "Used to heat" }?.value }
        #expect(used(1) == nil && used(3) == nil && used(6) == "6 hot days")
        #expect(RunWeatherLine.build(Self.day(30, slower: 0.04, sun: 700), speed: nil)?.text == "\(DegreeUnit.current.text(30)) in the sun: about 4% slower than on a cool day.")
        let smoke = try #require(RunWeatherLine.build(Self.day(12, slower: 0, aqi: 168), speed: 2.8))
        #expect(smoke.text == "Air quality was unhealthy (AQI 168)." && !smoke.basis.contains("heat"))
        DegreeUnit.$override.withValue(.fahrenheit) {
            DistanceUnit.$override.withValue(.mi) {
                #expect(RunWeatherLine.build(Self.day(24, dew: 18, slower: 0.034), speed: 1000 / 353)?.text == "75 °F and humid: about 19 s/mi slower than on a cool day.")
            }
        }
        #expect(DegreeUnit.celsius.text(-4.4) == "−4 °C" && DegreeUnit.celsius.text(-0.2) == "0 °C")
    }

    @Test("the athlete's own way with heat counts once it is known, and says so")
    func own() throws {
        let c = Self.day(24, dew: 18, slower: 0.034)
        let known = try #require(RunWeatherLine.build(c, speed: 1000 / 353, own: OwnHeat(times: 1.5, error: 0.2)))
        #expect(known.text.contains("18 s/km") && known.basis.hasPrefix("What heat costs is from your own runs"))
        #expect(RunWeatherLine.build(c, speed: 1000 / 353, own: OwnHeat(times: 1.5, error: 0.45))?.text.contains("12 s/km") == true)
        #expect(RunWeatherLine.build(c, speed: 2.8, own: OwnHeat(times: 0.3, error: 0.2)) == nil, "heat does little to them")
    }

    @Test("before a run: only what changes it")
    func ahead() {
        let day = "2026-12-08", next = "2026-12-09"
        func line(_ o: RunOutlook, _ d: String = day) -> String? { RunOutlookLine.text([o], day: d, today: day) }
        #expect(line(.init(on: day, kind: "heat", hour: 16, tempC: 29.2, slower: 0.043, before: 8, after: 20)) == "Hot at 16:00, \(DegreeUnit.current.text(29.2)): run by heart rate, or start by 8:00.")
        #expect(line(.init(on: day, kind: "heat", hour: 16, tempC: 29.2, slower: 0.043, after: 20)) == "Hot at 16:00, \(DegreeUnit.current.text(29.2)): run by heart rate, or start after 20:00.")
        #expect(line(.init(on: day, kind: "heat", hour: 16, tempC: 29.2, slower: 0.043)) == "Hot at 16:00, \(DegreeUnit.current.text(29.2)): run by heart rate, not by pace.")
        #expect(line(.init(on: day, kind: "air", hour: 16, tempC: 20, slower: 0, aqi: 132, otherDayOk: true)) == "Air quality is poor (AQI 132): keep it short and easy, or run tomorrow, when it is better.")
        #expect(line(.init(on: next, kind: "air", hour: 16, tempC: 20, slower: 0, aqi: 160, otherDayOk: true), next) == "Air quality will be unhealthy (AQI 160): run inside, or run today, when it is better.")
        #expect(line(.init(on: next, kind: "air", hour: 16, tempC: 20, slower: 0, aqi: 160), next) == "Air quality will be unhealthy (AQI 160): run inside.")
        #expect(line(.init(on: day, kind: "air", hour: 16, tempC: 20, slower: 0, aqi: 150)) == "Air quality is poor (AQI 150): keep it short and easy.")
        #expect(line(.init(on: next, kind: "heat", hour: 16, tempC: 29.2, slower: 0.043)) == nil && RunOutlookLine.text([], day: day, today: day) == nil)
    }

    struct Ahead: ConditionsReads, PlannedRunReads, TrainingWeekReads {
        var done = false
        var hold = RunningHold.clear
        func said<T: Sendable>(_ value: T) -> Cached<T> { Cached(value: value, fetchedAt: Date(), stale: nil) }
        func runConditions(id: String) async -> Cached<RunConditions?>? { nil }
        func runOutlook() async -> Cached<[RunOutlook]>? { await FixtureReads().runOutlook() }
        func finishedRun(for id: String) async -> Cached<FinishedRun>? {
            said(done ? FinishedRun(activity: FixtureReads.efforts.first, matchedBy: "day") : FinishedRun())
        }
        func picture() async -> Cached<TrainingPicture>? {
            var picture = FixtureReads.picture
            picture.runningHold = hold
            return said(picture)
        }
        func today() async -> Cached<TrainingWeek>? { nil }
        func week(offset: Int) async -> Cached<TrainingWeek>? { nil }
    }

    @Test("nothing is said before a run that is done, or while running is on hold")
    func doneOrHeld() async throws {
        let day = "2026-12-08"
        var run = try #require(await FixtureRunningPlan.shared.state(week: 0).runs.first)
        run.content.plannedOn = day
        #expect(await RunOutlookLine.read(Ahead(), run: run, today: day)?.hasPrefix("Hot at 16:00") == true)
        #expect(await RunOutlookLine.read(Ahead(done: true), run: run, today: day) == nil)
        #expect(await RunOutlookLine.read(Ahead(hold: .held(Verdict(row: 4, sentence: "Hold running."))), run: run, today: day) == nil)
        run.content.plannedOn = "2026-12-09"
        #expect(await RunOutlookLine.read(Ahead(), run: run, today: day) == nil, "nothing is said of tomorrow")
    }

    /// `WEATHER_DUMP=1` prints every word, for the pictures in a change's description.
    @Test("the demo's long day and its run to come")
    func demo() async throws {
        let reads = FixtureReads()
        let detail = try #require(await reads.activity(id: "a-long")?.value), model = try #require(ActivityDetailModel.build(detail, timeZone: utc))
        let c = try #require(await reads.runConditions(id: "a-long")?.value), line = try #require(RunWeatherLine.build(c, speed: model.speed))
        #expect(line.text.hasPrefix("\(DegreeUnit.current.text(c.tempC)) and humid: about ") && line.text.hasSuffix(" slower than on a cool day."))
        let day = "2026-12-08", ahead = try #require(RunOutlookLine.text(await reads.runOutlook()?.value ?? [], day: day, today: day))
        #expect(ahead == "Hot at 16:00, \(DegreeUnit.current.text(29.2)): run by heart rate, or start by 8:00.")
        guard ProcessInfo.processInfo.environment["WEATHER_DUMP"] != nil else { return }
        let lead = model.lead.map { "\($0.label)|\($0.value)|\($0.detail ?? "")" }
        let smoke = RunOutlookLine.text([.init(on: day, kind: "air", hour: 7, tempC: 18, slower: 0, aqi: 158, otherDayOk: true)], day: day, today: day) ?? ""
        let out: [String] = ["title=\(model.title)", "subtitle=\(model.subtitle)"] + lead.map { "lead=\($0)" } + ["line=\(line.text)"]
            + line.facts.map { "fact=\($0.label)|\($0.value)|\($0.detail ?? "")" } + ["basis=\(line.basis)", "heat=\(ahead)", "smoke=\(smoke)", "tile=\(RunWeatherLine.fact(c).value)|\(RunWeatherLine.fact(c).detail ?? "")"]
        for o in out { print("DUMP \(o)") }
    }

    @Test("the fallback is the server's (vectors/server/run_heat.json), and the weather wins over the watch")
    func shared() throws {
        struct Doc: Decodable {
            struct Row: Decodable { var temp: Double; var slower: Double }
            var by_watch: [Row]
        }
        let doc = try JSONDecoder().decode(Doc.self, from: try ServerVectors.data("run_heat"))
        #expect(!doc.by_watch.isEmpty)
        for r in doc.by_watch { #expect(abs(RunHeat.byWatch(r.temp) - r.slower) < 1e-9) }
        #expect(RunHeat.share(.init(slower: 0.01), watch: 35) == 0.01 && RunHeat.share(nil, watch: 28).map { abs($0 - 0.03) < 1e-9 } == true && RunHeat.share(nil, watch: nil) == nil)
    }
}
