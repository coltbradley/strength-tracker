// The Year page over made-up days. No real person's data.

import Foundation
import StrengthCore
import Testing
@testable import StrengthPresentation
@testable import StrengthReads

private func lifted(_ id: String, _ day: String, _ from: String = "17:00", to: String? = "18:10", sets: Int = 12, kg: Double = 5_000) -> YearSession {
    YearSession(id: id, startedAt: "\(day)T\(from):00+00:00", endedAt: to.map { "\(day)T\($0):00+00:00" }, workingSets: sets, tonnageKg: kg)
}

private func did(_ id: String, _ sport: String, _ at: String, min: Double? = 60, km: Double? = nil, up: Double? = nil, down: Double? = nil) -> Activity {
    Activity(id: id, sport: sport, startedAt: at.count == 10 ? "\(at)T07:00:00+00:00" : at, movingS: min.map { $0 * 60 }, distanceM: km.map { $0 * 1000 }, ascentM: up,
             ski: sport == "ski" ? SkiTotals(activityId: id, descentM: down) : nil)
}

private func made(_ year: TrainingYearRecord, _ before: TrainingYearRecord? = nil, today: String = "2026-12-08", firstLook: Bool = false, unit: LoadUnit = .kg,
                  zone: TimeZone = utc, startsOn: Int = 1) -> TrainingYear {
    TrainingYear.build(TrainingYearFacts(year: year, before: before, isFirstLook: firstLook, today: today), unit: unit, timeZone: zone, startsOn: startsOn)
}

private extension TrainingYear {
    func day(_ id: String) -> Day? { months.flatMap(\.days).first { $0.id == id } }
    func row(_ id: String) -> Row? { blocks.flatMap(\.rows).first { $0.id == id } }
}

@Suite("The year's picture") struct TrainingYearPictureTests {
    @Test("both kinds of a day are there, the longer first, with a size for the time") func marks() throws {
        let y = made(TrainingYearRecord(year: 2026, sessions: [lifted("s", "2026-03-04")], activities: [
            did("r1", "run", "2026-03-04", min: 50), did("r2", "trail_run", "2026-03-04T18:30:00+00:00", min: 50), did("h", "hike", "2026-03-05", min: 20),
            did("k", "ski", "2026-03-06", min: nil, down: 900),
        ]))
        #expect(y.day("2026-03-04")?.marks == [.init(kind: .run, size: 3, isUntimed: false), .init(kind: .lift, size: 2, isUntimed: false)])
        #expect(y.day("2026-03-05")?.marks == [.init(kind: .other, size: 1, isUntimed: false)])
        #expect(y.day("2026-03-06")?.marks == [.init(kind: .ski, size: 2, isUntimed: true)] && y.hasUntimed)
        #expect(y.day("2026-03-04")?.items.map(\.page) == [.activity("r1"), .session("s"), .activity("r2")], "in the order they were done")
        #expect(y.day("2026-03-04")?.spoken == "Wed 4 Mar, running 1 h 40 min, lifting 1 h 10 min")
        #expect(y.day("2026-03-04")?.items[1].facts == "1 h 10 min · 12 working sets")
        #expect(y.kinds == [.lift, .run, .ski, .other])
        #expect(y.months[2].spoken == "March 2026: 3 days trained. 1 h 10 min of lifting, 1 h 40 min of running, 20 min of other training")
        #expect(y.months[1].spoken == "February 2026: nothing recorded" && y.months[1].time == "none")
    }

    @Test("weeks start on the chosen day, and every day has its own square", arguments: [0, 1, 6]) func weeks(startsOn: Int) throws {
        let y = made(TrainingYearRecord(year: 2028), today: "2028-12-31", startsOn: startsOn)
        #expect(y.weekdays.count == 7 && y.weekdays[0] == [0: "S", 1: "M", 6: "S"][startsOn])
        // 1 February 2028 is a Tuesday, in a leap year.
        let feb = y.months[1]
        #expect(feb.days.count == 29 && feb.days[0].column == (2 - startsOn + 7) % 7)
        for m in y.months { #expect(Set(m.days.map { $0.row * 7 + $0.column }).count == m.days.count && m.days.allSatisfy { $0.row < 6 }) }
        #expect(y.isEmpty)
    }

    @Test("days are the account's: a late evening is not the server's next year") func zone() {
        let y = made(TrainingYearRecord(year: 2025, activities: [did("in", "run", "2026-01-01T03:00:00+00:00"), did("out", "run", "2025-01-01T03:00:00+00:00")]),
                     zone: TimeZone(identifier: "America/Los_Angeles")!)
        #expect(y.day("2025-12-31")?.items.map(\.id) == ["in"] && y.row("run-count")?.value == "1")
    }

    @Test("today, what is ahead, and a tap between two small squares") func places() throws {
        let y = made(TrainingYearRecord(year: 2026, sessions: [lifted("a", "2026-12-01"), lifted("b", "2026-12-07")]))
        let december = y.months[11]
        #expect(december.days.filter(\.isToday).map(\.id) == ["2026-12-08"] && december.days.filter(\.isAhead).count == 23)
        // 1 December 2026 is a Tuesday, 7 the Monday under it.
        #expect(december.nearest(column: 1.9, row: 0.2)?.id == "2026-12-01" && december.nearest(column: 0.1, row: 5)?.id == "2026-12-07")
        #expect(y.months[4].nearest(column: 1, row: 1) == nil)
        let early = made(TrainingYearRecord(year: 2026), today: "2026-02-10").months
        #expect(!early[1].isAhead && early[2].isAhead && early[2].spoken == "March 2026: still to come")
    }

    @Test("marks stay inside their square") func inside() {
        for n in 1...4 {
            let marks = (0..<n).map { TrainingYear.Mark(kind: YearKind.allCases[$0], size: 3, isUntimed: false) }
            let places = TrainingYear.places(marks)
            #expect(places.count == min(n, 3) && places.allSatisfy { $0.x >= 0 && $0.y >= 0 && $0.x + $0.side <= 1 && $0.y + $0.side <= 1 })
        }
    }

    @Test("the watch's copy of a workout is not counted; its own alone is, without sets") func watch() {
        let y = made(TrainingYearRecord(year: 2026, sessions: [lifted("s", "2026-03-04")], activities: [did("copy", "strength", "2026-03-04"), did("alone", "strength", "2026-03-06")]))
        #expect(y.day("2026-03-04")?.items.map(\.id) == ["s"] && y.day("2026-03-06")?.items.map(\.facts) == ["1 h"])
        #expect(y.row("lift-count")?.value == "2" && y.row("lift-sets")?.value == "12" && y.row("lift-sets")?.note == "1 workout from the watch alone, sets unknown")
    }
}

@Suite("The year's numbers") struct TrainingYearNumbersTests {
    @Test("the year before is counted to the same day, and a finished one whole") func samePoint() {
        let last = TrainingYearRecord(year: 2025, activities: [did("a", "run", "2025-12-08", km: 10), did("b", "run", "2025-12-09", km: 30)])
        let now = made(TrainingYearRecord(year: 2026, activities: [did("c", "run", "2026-02-01", km: 12)], earliest: "2024-05-01T00:00:00+00:00"), last)
        #expect(now.row("run-distance")?.value == "12 km" && now.row("run-distance")?.before == "10 km")
        #expect(now.head == "2026" && now.beforeHead == "2025 to 8 Dec" && now.note == nil && now.firstYear == 2024)
        #expect(now.bests.first?.before == "2025: 10.0 km")
        let whole = made(last, TrainingYearRecord(year: 2024, activities: [did("d", "run", "2024-12-31", km: 8)]))
        #expect(whole.beforeHead == "2024" && whole.row("run-count").map { [$0.value, $0.before] } == ["2", "1"])
        let leap = made(TrainingYearRecord(year: 2028), TrainingYearRecord(year: 2027, activities: [did("e", "run", "2027-02-28"), did("f", "run", "2027-03-01")]), today: "2028-02-29")
        #expect(leap.beforeHead == "2027 to 28 Feb" && leap.row("run-count")?.before == "1")
    }

    @Test("nothing to compare with is no column; a year not read, or begun late, says so") func before() {
        let year = TrainingYearRecord(year: 2026, activities: [did("c", "run", "2026-02-01", km: 12)], earliest: "2025-06-12T07:00:00+00:00")
        #expect(made(year, TrainingYearRecord(year: 2025)).beforeHead == nil && made(year, TrainingYearRecord(year: 2025)).row("run-count")?.before == nil)
        #expect(made(year).note == "2025 could not be read, so nothing stands beside 2026. Pull down to try again." && made(year, firstLook: true).note == nil)
        let late = made(year, TrainingYearRecord(year: 2025, activities: [did("x", "run", "2025-06-12")]))
        #expect(late.note == "Your record begins on Thu 12 Jun 2025, so 2025 is not a whole year.")
    }

    @Test("what is unknown is said and never added as zero") func unknown() {
        let y = made(TrainingYearRecord(year: 2026, sessions: [lifted("s", "2026-01-02"), lifted("open", "2026-01-03", to: nil), lifted("long", "2026-01-04", "08:00", to: "20:00")], activities: [
            did("a", "run", "2026-02-01", km: 10, up: 100), did("b", "run", "2026-02-02", min: nil), did("t", "treadmill_run", "2026-02-03", km: 5), did("k", "ski", "2026-02-07"),
        ]), TrainingYearRecord(year: 2025, activities: [did("z", "run", "2025-02-01")]))
        #expect(y.row("run-distance")?.value == "15 km" && y.row("run-distance")?.note == "1 without a distance, 1 in 2025" && y.row("run-distance")?.before == "unknown")
        #expect(y.row("run-climb")?.value == "100 m" && y.row("run-climb")?.note == "1 without a climb, 1 in 2025", "a treadmill has none to know")
        #expect(y.row("ski-descent")?.value == "unknown" && y.row("ski-descent")?.before == "none" && y.row("ski-descent")?.note == "1 without a descent")
        #expect(y.row("lift-time")?.value == "1 h 10 min" && y.row("lift-time")?.note == "2 without a time")
        #expect(y.day("2026-01-03")?.items[0].facts.hasPrefix("not finished") == true && y.day("2026-01-04")?.items[0].facts.hasPrefix("time unknown") == true)
        #expect(y.monthsNote == "3 without a time are not in the bars.")
        #expect(y.row("days")?.value == "7")
    }

    @Test("pounds and miles") func units() {
        DistanceUnit.$override.withValue(.mi) {
            let y = made(TrainingYearRecord(year: 2026, sessions: [lifted("s", "2026-01-02", kg: 1_000)], activities: [did("a", "run", "2026-02-01", km: 16.09344, up: 304.8)]), unit: .lb)
            #expect(y.row("run-distance")?.value == "10 mi" && y.row("run-climb")?.value == "1,000 ft" && y.row("lift-tonnage")?.value == "2,205 lb")
        }
    }

    @Test("months are on one scale, whatever the kind") func bars() {
        let y = made(TrainingYearRecord(year: 2026, sessions: [lifted("s", "2026-01-02", to: "18:00")], activities: [did("a", "run", "2026-02-01", min: 120), did("b", "run", "2026-02-02", min: 120)]))
        #expect(y.months[0].bars == [.init(kind: .lift, share: 0.25)] && y.months[1].bars == [.init(kind: .run, share: 1)] && y.months[1].time == "4 h")
        #expect(TrainingYear.time(599) == "9 h 59 min" && TrainingYear.time(6_240) == "104 h" && TrainingYear.time(59.7) == "1 h")
    }
}

@Suite("Firsts and bests of the year") struct TrainingYearBestsTests {
    @Test("each opens what it is from; of two alike, the first") func runs() {
        let y = made(TrainingYearRecord(year: 2026, activities: [
            did("k", "ski", "2026-01-10", up: 2_000, down: 3_000), did("h", "hike", "2026-06-01", km: 40, up: 900), did("a", "run", "2026-07-01", km: 22, up: 300),
            did("b", "run", "2026-08-01", km: 22, up: 300),
        ]))
        #expect(y.bests.map(\.id) == ["longest-run", "biggest-climb", "ski-descent", "first-half", "first-ski"])
        #expect(y.bests.map(\.page) == [.activity("a"), .activity("h"), .activity("k"), .activity("a"), .activity("k")], "a lift's metres are no climb, a hike is no run")
        #expect(y.bests[0].spoken == "Longest run, 22.0 km, Wed 1 Jul · Run" && y.bests[4].value == y.bests[2].value)
        let far = made(TrainingYearRecord(year: 2026, activities: [did("m", "run", "2026-07-01", km: 42.3)]))
        #expect(far.bests.map(\.id) == ["longest-run", "first-marathon"])
    }

    @Test("main lifts first, then the most trained, with their estimate and heaviest set") func lifts() throws {
        let sessions = [lifted("s1", "2026-01-02"), lifted("s2", "2026-02-02"), lifted("s3", "2026-03-02")]
        func lift(_ s: String, _ id: String, _ e: Double?, _ kg: Double?, _ reps: Int?) -> YearLift { YearLift(sessionId: s, exerciseId: id, e1rmKg: e, topKg: kg, topReps: reps) }
        let y = made(TrainingYearRecord(year: 2026, sessions: sessions, lifts: [
            lift("s1", "sq", 150, 130, 5), lift("s2", "sq", 150, 140, 2), lift("s3", "sq", 148, 140, 1), lift("s1", "row", 90, 80, 4), lift("s2", "row", 91, 80, 5),
            lift("s3", "row", 90, 80, 4), lift("s1", "bp", 100, 90, 3), lift("s1", "band", nil, nil, nil), lift("gone", "bp", 300, 300, 1),
        ], exercises: [ExerciseName(id: "sq", name: "Squat")], mainLifts: ["dl", "bp"]),
        TrainingYearRecord(year: 2025, sessions: [lifted("o", "2025-01-02"), lifted("late", "2025-12-20")], lifts: [lift("o", "sq", 140, 120, 5), lift("late", "sq", 170, 160, 2)]))
        #expect(y.lifts.map(\.id) == ["bp", "row", "sq"] && y.lifts[2].name == "Squat" && y.lifts[1].name == "An exercise")
        #expect(y.lifts[0].bests[0].value == "100 kg", "a workout of another year is not this one's")
        #expect(y.lifts[2].bests.map(\.value) == ["150 kg", "140 kg × 2"] && y.lifts[2].bests.map(\.page) == [.session("s1"), .session("s2")])
        #expect(y.lifts[2].bests.map(\.before) == ["2025: 140 kg", "2025: 120 kg × 5"])
    }
}

@Suite("The year's reading") struct TrainingYearReadTests {
    private struct Reads: TrainingYearReads {
        var known: [Int]
        func trainingYear(_ year: Int, finished: Bool, again: Bool) async -> Cached<TrainingYearRecord>? {
            guard known.contains(year), finished == (year < 2026) else { return nil }
            return Cached(value: TrainingYearRecord(year: year), fetchedAt: Date(timeIntervalSince1970: Double(year)), stale: finished ? .offline : nil)
        }
    }

    @Test("the year before may fail alone, and the older age is told") func parts() async throws {
        #expect(await TrainingYearFacts.read(Reads(known: [2025]), year: 2026, today: "2026-12-08", again: false) == nil)
        let alone = try #require(await TrainingYearFacts.read(Reads(known: [2026]), year: 2026, today: "2026-12-08", again: false))
        #expect(alone.value.before == nil && alone.stale == nil)
        let both = try #require(await TrainingYearFacts.read(Reads(known: [2025, 2026]), year: 2026, today: "2026-12-08", again: false))
        #expect(both.value.before?.year == 2025 && both.stale == .offline && both.fetchedAt == Date(timeIntervalSince1970: 2025))
    }

    @Test("the sample's two years fill the page, and what they open is there") func sample() async throws {
        let reads = FixtureReads(), facts = try #require(await TrainingYearFacts.read(reads, year: 2026, today: "2026-12-08", again: false)).value
        let y = TrainingYear.build(facts, unit: .kg, timeZone: utc, startsOn: 1)
        #expect(y.firstYear == 2025 && y.beforeHead == "2025 to 8 Dec" && y.kinds == YearKind.allCases && y.lifts.count == 3 && y.hasUntimed)
        for case .activity(let id) in y.bests.map(\.page) { #expect(await reads.activity(id: id)?.value.activity?.id == id) }
        #expect(y.months.flatMap(\.days).contains { $0.marks.count > 1 })
    }
}
