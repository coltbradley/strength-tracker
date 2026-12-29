import Foundation
import StrengthCore
import StrengthReads
import Testing
@testable import StrengthPresentation

// Made-up data only. Thursday 24 December 2026.
private let zone = TimeZone(identifier: "America/Denver")!
private let today = "2026-12-24"

private func run(_ at: String, _ minutes: Double?, _ km: Double?, _ sport: String = "run") -> RunRecord {
    RunRecord(id: at, sport: sport, startedAt: "\(at)T18:00:00Z", movingS: minutes.map { $0 * 60 }, distanceM: km.map { $0 * 1000 }, ascentM: 10)
}

private let twoWeeks = [run("2026-12-14", 40, 6), run("2026-12-16", 44, 6.5), run("2026-12-17", 40, 5.7), run("2026-12-19", 95, 14),
                        run("2026-12-21", 35, 5.4), run("2026-12-23", 48, 7), run("2026-12-24", 59, 9)]

private func week(_ runs: [RunRecord] = twoWeeks, on day: String = today, workouts: Int? = 2, ski: [SkiDayRecord]? = [], startsOn: Int = 1) -> GlanceSheet<GlanceWeek> {
    GlanceSheet(owner: "a", readOn: day, zone: zone, part: GlanceWeek.build(RunHistory(today: day, runs: runs), workouts: workouts, ski: ski, timeZone: zone, startsOn: startsOn)!)
}

private func skied(_ day: String, _ down: Double?) -> SkiDayRecord {
    SkiDayRecord(activity: Activity(id: day, sport: "ski", startedAt: "\(day)T18:00:00Z", descentM: down), isSouthern: false)
}

extension GlanceShown {
    var shown: Face? { if case .face(let f) = self { return f } else { return nil } }
    var said: GlanceNote? { if case .note(let n) = self { return n } else { return nil } }
}

@Suite("This week, on a widget")
struct GlanceWeekTests {
    @Test("the running card's own numbers, beside the same days of last week")
    func numbers() throws {
        let f = try #require(GlanceWeek.face(week(), on: today).shown)
        let page = try #require(RunTotalsModel.build(RunHistory(today: today, runs: twoWeeks), timeZone: zone, startsOn: 1)?.page(.week))
        #expect(f.figures.map(\.pieces) == [page.time.pieces, page.distance.pieces] && f.figures.map(\.note) == [page.time.change, page.distance.change])
        #expect(f.figures[0].words == "142 min" && f.figures[0].note == "18 min more" && f.figures[1].note == "3.2 km more" && f.figures[1].noteByDay == "3.2 km more by Thu")
        #expect(f.shortNote == "18 min more by Thu" && f.counts == "3 runs · 2 workouts" && f.eyebrow == "This week" && f.place == .runs)
        #expect(f.days.map { $0.now == nil } == [false, false, false, false, true, true, true] && f.days[3].isLast)
        #expect(f.days[5].before == 1 && f.days[3].now == 59.0 / 95)
        #expect(f.spoken.hasPrefix(page.time.spoken) && f.spoken.contains("the outline behind them is last week. 2 workouts finished."))
        #expect(!f.spoken.contains("%"))
    }

    @Test("the week begins where the settings say, for the bars and until the next one begins")
    func chosenStart() throws {
        // Sunday 20 December opens this week, and Saturday 26 closes it.
        let sheet = week(twoWeeks + [run("2026-12-20", 10, 2)], startsOn: 0), f = try #require(GlanceWeek.face(sheet, on: today).shown)
        #expect(f.days.map(\.letter) == ["S", "M", "T", "W", "T", "F", "S"] && f.days[4].isLast && f.days[5].now == nil)
        #expect(f.figures[0].words == "152 min" && f.counts == "4 runs · 2 workouts" && f.days[6].before == 1)
        #expect(GlanceWeek.face(sheet, on: "2026-12-26").shown != nil && GlanceWeek.face(sheet, on: "2026-12-27").shown == nil)
    }

    @Test("miles where miles are chosen")
    func miles() throws {
        let f = try #require(DistanceUnit.$override.withValue(.mi) { GlanceWeek.face(week(), on: today).shown })
        #expect(f.figures[1].words == "13.3 mi" && f.short == "142 min · 13.3 mi")
    }

    @Test("a run without a distance is said, not left out in silence")
    func missing() throws {
        let f = try #require(GlanceWeek.face(week(twoWeeks + [run("2026-12-22", 30, nil)]), on: today).shown)
        #expect(f.figures[1].note == "+ 1 run without distance" && f.figures[1].noteByDay == f.figures[1].note)
    }

    @Test("read on an earlier day it says so and keeps its comparison; in a new week it asks for the app")
    func stale() throws {
        let f = try #require(GlanceWeek.face(week(), on: "2026-12-26").shown)
        #expect(f.eyebrow == "As of 24 Dec" && f.shortNote == "18 min more by Thu" && f.spoken.hasPrefix("As of 24 Dec."))
        #expect(GlanceWeek.face(week(), on: "2026-12-27").shown != nil)
        #expect(GlanceWeek.face(week(), on: "2026-12-28").said?.detail == "This week has not been read yet.")
        #expect(GlanceWeek.face(nil, on: today).said?.title == "Open the app")
        #expect(try #require(GlanceWeek.face(week(on: "2026-12-27"), on: "2026-12-27").shown).figures[0].noteByDay.hasSuffix("by Sun") == false)
    }

    @Test("without runs: the workouts, or nothing yet; unknown workouts are not called none")
    func empty() {
        #expect(GlanceWeek.face(week([]), on: today).said?.title == "2 workouts this week")
        #expect(GlanceWeek.face(week([], workouts: 1), on: today).said?.title == "1 workout this week")
        #expect(GlanceWeek.face(week([], workouts: 0), on: today).said?.title == "Nothing yet this week")
        #expect(GlanceWeek.face(week([], workouts: nil), on: today).said?.title == "No runs yet")
        #expect(GlanceWeek.face(week(workouts: nil), on: today).shown?.counts == "3 runs")
    }

    @Test("the ski season stands beside the runs, or leads where there are none, and ends with the snow")
    func ski() throws {
        let days = [skied("2026-12-05", 3_000), skied("2026-12-20", 4_120)]
        let both = try #require(GlanceWeek.face(week(ski: days), on: today).shown)
        #expect(both.ski?.line == "2 ski days · 7,120 m down" && !both.isSkiOnly)
        let only = try #require(GlanceWeek.face(week([], ski: days), on: today).shown)
        #expect(only.isSkiOnly && only.eyebrow == "Ski season" && only.place == .skiSeason && only.ski?.last == "Last: Sun 20 Dec")
        #expect(GlanceWeek.face(week([], ski: days), on: "2027-01-06").shown?.eyebrow == "As of 24 Dec", "a season is longer than a week")
        #expect(GlanceWeek.face(week([], ski: days), on: "2027-02-20").said != nil)
        #expect(week(ski: [skied("2026-03-01", 900)]).part.ski == nil)
        #expect(week(ski: days + [skied("2026-12-21", nil)]).part.ski?.height == "7,120 m down+", "an unknown day is never a zero")
    }
}

@Suite("The next race, on a widget")
struct GlanceRaceTests {
    private func race(_ id: String, _ day: String, _ priority: String = "B", notes: String? = nil) -> RaceEntry {
        RaceEntry(event: RaceEvent(id: id, name: "Race \(id)", eventOn: day, priority: priority, distanceKm: 50, ascentM: 2_400, notes: notes))
    }

    private func sheet(_ races: [RaceEntry], onTrack: [String: String] = [:]) -> GlanceSheet<GlanceRaces> {
        GlanceSheet(owner: "a", readOn: today, zone: zone, part: .build(races, today: today, onTrack: onTrack))
    }

    @Test("the main race leads, a nearer one waits, and the days count down by themselves")
    func countdown() throws {
        let s = sheet([race("b", "2027-01-10"), race("a", "2027-02-27", "A", notes: "Goal: 9:30:00\nstay cool"), race("old", "2026-10-01", "A")])
        let f = try #require(GlanceRaces.face(s, on: today).shown)
        #expect(f.eyebrow == "Main race" && f.figure == "65" && f.unit == "days to go" && f.name == "Race a" && f.place == .race("a"))
        #expect(f.day == "Sat 27 Feb 2027" && f.facts == "50 km · ↑ 2,400 m" && f.goal == "9:30:00" && f.onTrack == nil)
        #expect(f.inline == "65 days: Race a")
        #expect(GlanceRaces.face(s, on: "2026-12-25").shown?.figure == "64")
        #expect(GlanceRaces.face(s, on: "2027-02-26").shown?.figure == "Tomorrow" && GlanceRaces.face(s, on: "2027-02-27").shown?.unit == nil)
        #expect(GlanceRaces.face(s, on: "2027-02-28").said?.title == "No race coming up")
        #expect(!String(decoding: try JSONEncoder().encode(s), as: UTF8.self).contains("cool"), "its notes stay in the app")
    }

    @Test("without a main race the soonest leads; with none it says so and where to add one")
    func others() {
        #expect(GlanceRaces.face(sheet([race("c", "2027-03-01"), race("b", "2027-01-10")]), on: today).shown?.eyebrow == "Next race")
        #expect(GlanceRaces.face(sheet([race("c", "2027-03-01"), race("b", "2027-01-10")]), on: "2027-01-11").shown?.name == "Race c")
        let none = GlanceRaces.face(sheet([]), on: today).said
        #expect(none?.title == "No race coming up" && none?.detail == "Tap to add one." && none?.place == .races)
        #expect(GlanceRaces.face(nil, on: today).said?.title == "Open the app", "unread is not none")
        let many = (1...12).map { race("n\($0)", String(format: "2027-01-%02d", $0)) } + [race("a", "2027-06-01", "A")]
        #expect(GlanceRaces.face(sheet(many), on: today).shown?.name == "Race a")
    }

    @Test("the line of the build is shown when there is one, and an old answer says its age instead")
    func onTrack() {
        let s = sheet([race("a", "2027-02-27", "A")], onTrack: ["a": "Behind your last build on long run."])
        #expect(GlanceRaces.face(s, on: today).shown?.onTrack == "Behind your last build on long run.")
        let old = GlanceRaces.face(s, on: "2027-01-05").shown
        #expect(old?.eyebrow == "As of 24 Dec" && old?.onTrack == nil && old?.figure == "53")
    }
}

@Suite("Last night, on a widget")
struct GlanceNightTests {
    private typealias B = BodyInsightsTests

    private func sheet(_ signals: [WellnessSignal], _ nights: [WellnessNight]) -> GlanceSheet<GlanceNight> {
        GlanceSheet(owner: "a", readOn: B.today, zone: zone, part: .build(WellnessSnapshot(signals: signals, nights: nights, weighIns: []), today: B.today))
    }

    @Test("the Body page's words and places, and nothing that adds them up")
    func words() throws {
        let f = try #require(GlanceNight.face(sheet(B.signals(), [B.night(1, 40, 60), B.night(0, 60, 57)]), on: B.today).shown)
        #expect(f.eyebrow == "Last night" && f.rows.map(\.title) == ["HRV", "Resting HR"] && f.rows.map(\.value) == ["60 ms", "57 bpm"])
        #expect(f.rows.map(\.words) == ["Within your usual range", "Above your usual range"] && f.rows[0].at == 0.5 && f.rows[0].low == "50 ms")
        #expect(f.spoken == "Last night. HRV, overnight, 60 ms. Within your usual range. Resting heart rate, 57 bpm. Above your usual range.")
    }

    @Test("too few nights: the number without a range, by the page's own rule")
    func young() throws {
        let f = try #require(GlanceNight.face(sheet(B.signals(days: 41), [B.night(0, 60, 52)]), on: B.today).shown)
        #expect(f.rows.allSatisfy { $0.at == nil && $0.words == "No usual range yet" })
    }

    @Test("an older night stands under its own date, then not at all")
    func older() {
        let s = sheet(B.signals(), [B.night(1, 60, 52)])
        #expect(GlanceNight.face(s, on: B.today).shown?.eyebrow == "Mon 7 Dec")
        #expect(GlanceNight.face(s, on: "2026-12-09").shown != nil)
        #expect(GlanceNight.face(s, on: "2026-12-10").said?.detail == "The last one read is from Mon 7 Dec.")
        #expect(GlanceNight.face(sheet(B.signals(), []), on: B.today).said?.title == "No nights yet")
        #expect(GlanceNight.face(nil, on: B.today).said?.title == "Open the app")
    }

    @Test("two watches are never mixed, and only what was measured is shown")
    func watches() {
        let two = B.signals() + B.signals(origin: "athlete_file")
        let f = GlanceNight.face(sheet(two, [B.night(0, nil, 51, origin: "athlete_file"), B.night(0, 60, 52)]), on: B.today).shown
        #expect(f?.rows.map(\.value) == ["60 ms", "52 bpm"])
        #expect(GlanceNight.face(sheet(B.signals(), [B.night(0, nil, 51)]), on: B.today).shown?.rows.map(\.title) == ["Resting HR"])
    }
}

@Suite("The last route, on a widget")
struct GlanceRouteTests {
    @Test("a shape in a box: few points, no coordinates, no place")
    func shape() async throws {
        let d = try #require(await FixtureReads().activity(id: "a-trail")?.value)
        let r = try #require(GlanceRoute.build(d, today: today, timeZone: zone))
        #expect(max(r.width, r.height) == 1000 && r.lines.flatMap(\.points).allSatisfy { (0...1000).contains($0) })
        let count = r.lines.reduce(0) { $0 + $1.points.count / 2 }
        #expect(count > 20 && count <= GlanceRoute.mostPoints)
        #expect(r.figures.map(\.label) == ["Distance", "Time", "Climb"])
        let written = String(decoding: try JSONEncoder().encode(r), as: UTF8.self)
        #expect(written.count < 6_000 && !written.contains("37.") && !written.contains("122."))
    }

    @Test("a ski day leads with its descent, and its lifts are told apart")
    func ski() async throws {
        let page = try #require(await FixtureReads().activities(limit: 30)?.value)
        let day = try #require(page.activities.first { $0.sport == "ski" })
        let detail = try #require(await FixtureReads().activity(id: day.id)?.value)
        let r = try #require(GlanceRoute.build(detail, today: today, timeZone: zone))
        #expect(r.figures.first?.label == "Descent" && r.lines.contains(where: \.isLift) && r.lines.contains { !$0.isLift })
    }

    @Test("nothing to draw is nil, and a treadmill is not asked for")
    func none() {
        let a = Activity(id: "x", sport: "run", startedAt: "2026-12-24T10:00:00Z")
        #expect(GlanceRoute.build(ActivityDetail(activity: a), today: today, timeZone: zone) == nil)
        #expect(GlanceRoute.build(ActivityDetail(activity: a, route: ActivityRoute(segments: ["??"], kmMarkers: [], trimRadiusM: 200)), today: today, timeZone: zone) == nil)
        let page = ActivityPage(activities: [Activity(id: "t", sport: "treadmill_run", startedAt: "2026-12-24T10:00:00Z"), Activity(id: "h", sport: "hike", startedAt: "2026-12-24T10:00:00Z"), a], copies: [], weeks: [])
        #expect(GlanceRoute.candidates(page).map(\.id) == ["x"])
        #expect(GlanceRoute.face(nil).said?.title == "No route yet")
    }
}

@Suite("The widgets' own files")
struct GlanceShelfTests {
    private let shelf = GlanceShelf(directory: FileManager.default.temporaryDirectory.appendingPathComponent("shelf-\(UUID().uuidString)"))

    @Test("written once for the same news, and all gone after a sign-out or for another account")
    func files() throws {
        #expect(shelf.read(GlanceWeek.self) == nil)
        try shelf.deleteAll()
        #expect(try shelf.write(week()) && !shelf.write(week()))
        #expect(shelf.read(GlanceWeek.self) == week())
        #expect(try shelf.write(week(workouts: 3)))
        try shelf.keepOnly(owner: "a")
        #expect(shelf.read(GlanceWeek.self) != nil)
        try shelf.keepOnly(owner: "b")
        #expect(shelf.read(GlanceWeek.self) == nil)
        #expect(try shelf.write(week()))
        #expect(try shelf.write(GlanceSheet(owner: "a", readOn: today, zone: zone, part: GlanceRaces(races: []))))
        try shelf.deleteAll()
        #expect(try FileManager.default.contentsOfDirectory(atPath: shelf.directory.path).isEmpty)
    }

    @Test("the gallery's made-up ones all have a face")
    func samples() {
        #expect(GlanceWeek.face(.some(GlanceWeek.sample), on: GlanceWeek.sample.readOn).shown?.short == "142 min · 21.4 km")
        #expect(GlanceRaces.face(GlanceRaces.sample, on: GlanceRaces.sample.readOn).shown?.goal == "9:30:00")
        #expect(GlanceNight.face(GlanceNight.sample, on: GlanceNight.sample.readOn).shown?.rows.count == 2)
        #expect(GlanceRoute.sample.part.lines[0].points.allSatisfy { (1...999).contains($0) })
    }

    @Test("a broken file belongs to nobody and is cleared")
    func broken() throws {
        _ = try shelf.write(week())
        try Data("{".utf8).write(to: shelf.directory.appendingPathComponent(GlanceNight.file))
        try shelf.keepOnly(owner: "a")
        #expect(shelf.read(GlanceWeek.self) == nil)
    }

    @Test("the account's midnights, also when the clocks change")
    func midnights() throws {
        let now = try #require(Dates.instant("2026-11-01T04:30:00Z"))
        #expect(GlanceTimeline.days(now: now, zone: zone).map { Dates.localDate($0, zone) } == ["2026-10-31", "2026-11-01", "2026-11-02", "2026-11-03"])
    }
}

@Suite("Fuel after a long run, on Next workout")
struct GlanceFuelTests {
    private func snapshot(_ days: [GlanceDay], open: GlanceOpen? = nil) -> GlanceSnapshot {
        GlanceSnapshot(owner: "a", savedAt: .distantPast, from: "2026-12-21", through: "2027-01-03", weekStartsOn: 1, hasProgram: true, days: days, open: open,
                       fuel: GlanceFuel(FuelRun(id: "r", localDate: "2026-12-23", durationS: 7_000, promptStatus: "due")))
    }

    @Test("asked in Today's words for as long as Today asks, and never over the day's own second line")
    func asks() {
        let lift = GlanceWorkout(id: "w", title: "Upper A", state: .planned)
        let s = snapshot([GlanceDay(day: today, lifting: [lift]), GlanceDay(day: "2026-12-26", lifting: [lift])])
        let f = GlanceFace.build(s, on: today)
        #expect(f.title == "Upper A" && f.also == "What did you take on your long run?" && f.place == .today && f.spoken.hasSuffix("long run?"))
        #expect(GlanceFace.build(s, on: "2026-12-25").also == nil)
        let both = snapshot([GlanceDay(day: today, lifting: [lift], runs: [GlanceRun(title: "Easy", facts: nil)])])
        #expect(GlanceFace.build(both, on: today).also == "Also: Easy")
        #expect(GlanceFace.build(snapshot([], open: GlanceOpen(title: "Upper A", day: today)), on: today).also == nil)
    }

    @Test("a file from before it is still read")
    func older() throws {
        let old = #"{"version":1,"owner":"a","savedAt":0,"from":"2026-12-21","through":"2027-01-03","weekStartsOn":1,"hasProgram":true,"days":[]}"#
        #expect(try JSONDecoder().decode(GlanceSnapshot.self, from: Data(old.utf8)).fuel == nil)
    }
}
