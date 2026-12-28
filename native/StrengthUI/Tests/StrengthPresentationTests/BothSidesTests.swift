import Foundation
import StrengthCore
@testable import StrengthReads
import Testing
@testable import StrengthPresentation

/// Every number here is made up.
@Suite("Lifting and running side by side")
struct BothSidesTests {
    static let today = "2026-12-08"
    static let end = Dates.dayNumber(today)!
    static let window = TrendWindow.ending(today, weeks: 26)
    static let utc = TimeZone(identifier: "UTC")!

    static func iso(_ back: Int) -> String { Dates.day(fromNumber: end - back) }

    /// The same made-up chance every time.
    struct Dice: RandomNumberGenerator {
        var state: UInt64
        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }
        mutating func normal() -> Double {
            (-2 * log(Double.random(in: 1e-12..<1, using: &self))).squareRoot() * cos(2 * .pi * Double.random(in: 0..<1, using: &self))
        }
        mutating func hit(_ share: Double) -> Bool { Double.random(in: 0..<1, using: &self) < share }
    }

    /// A day of lifting: `sets` for the legs, and one best a lift.
    static func lift(_ d: inout BothSidesData, _ back: Int, at time: String = "11:00", legs: Int = 5, best: Double = 100) {
        let id = "s\(back)-\(time)", start = "\(iso(back))T\(time):00+00:00"
        d.sessions.append(HistorySession(id: id, plannedWorkoutId: nil, startedAt: start, endedAt: Dates.instant(start)!.addingTimeInterval(3_600).ISO8601Format(), sessionRpe: nil))
        d.sets.append(LiftedSets(sessionId: id, exerciseId: legs > 0 ? "squat" : "bench", sets: max(legs, 4)))
        d.bests.append(BestE1rmPoint(exerciseId: legs > 0 ? "squat" : "bench", sessionId: id, performedAt: start, bestE1rmKg: best))
        d.muscles = [LiftMuscles(id: "squat", primary: ["quadriceps"]), LiftMuscles(id: "bench", primary: ["chest"])]
    }

    static func run(_ back: Int, at time: String = "17:00", sport: String = "run", minutes: Double = 45, hr: Double? = 138, rpe: Int? = nil,
                    ascent: Double? = 20, speed: Double = 2.9) -> Activity {
        Activity(id: "r\(back)-\(time)", sport: sport, startedAt: "\(iso(back))T\(time):00+00:00", elapsedS: minutes * 60, movingS: minutes * 60,
                 distanceM: speed * minutes * 60, ascentM: ascent, descentM: ascent, avgHr: hr, perceivedRpe: rpe, origin: "garmin_api")
    }

    static let anchors = [RunAnchor(anchor: "lthr", method: "race", confidence: "high", value: 170, powerSource: nil, inUse: true, measuredOn: "2026-10-01", stale: false, staleReason: nil)]

    /// Legs every fourth day, an easy run the day after and another two days later.
    static func spaced(weeks: Int = 24, afterLegs: Double = 145, other: Double = 137) -> BothSidesData {
        var d = BothSidesData(window: window, anchors: anchors)
        for back in stride(from: weeks * 7, through: 1, by: -4) {
            lift(&d, back, best: 100 + Double(back % 3))
            let wobble = Double((back * 7) % 5) - 2
            if back >= 1 { d.activities.append(run(back - 1, hr: afterLegs + wobble)) }
            if back >= 3 { d.activities.append(run(back - 3, hr: other + wobble)) }
        }
        return d
    }

    static func build(_ d: BothSidesData, _ zone: TimeZone = utc) -> BothSides { DistanceUnit.$override.withValue(.km) { BothSides.build(d, timeZone: zone) } }
    static func card(_ id: String, _ b: BothSides) -> BothSides.Card { b.cards.first { $0.id == id }! }
    static func said(_ id: String, _ b: BothSides) -> SideComparison? { b.cards.flatMap { $0.shown + $0.folded }.first { $0.id == id } }

    // MARK: what it says

    @Test("a clear difference is said with both middles, both counts and every day")
    func apart() throws {
        let hr = try #require(Self.said("hr", Self.build(Self.spaced())))
        #expect(hr.verdict == .apart)
        #expect(hr.sentence == "Easy runs after a leg day came with a higher heart rate: 145 bpm, against 137 bpm on other days.")
        #expect(hr.first.count == "\(hr.first.dots.count) runs" && hr.first.dots.count > 35)
        #expect(hr.second.dots.count > 35 && hr.caveat == nil)
        #expect(hr.first.middle > hr.second.half.upperBound)
        #expect(hr.spoken.contains("After a leg day, \(hr.first.count): middle 145 bpm, half of them between 144 bpm and 146 bpm."))
    }

    @Test("no sentence says one thing made the other")
    func words() {
        let b = Self.build(FixtureReads.bothSides(Self.window))
        var all: [String] = b.counted + b.notes + [b.spacing.spoken, SideSpacing.rule]
        for c in b.cards {
            all += [c.title, c.about, c.waiting ?? ""]
            all += (c.shown + c.folded).map(\.spoken)
        }
        for text in all {
            for word in ["because", "due to", "leads to", "should", "ready", "recovered", "score", "makes you", "—"] {
                #expect(!text.lowercased().contains(word), "\(text)")
            }
            #expect(!text.contains("nan") && !text.contains("  "), "\(text)")
        }
    }

    @Test("days that are alike are drawn and called alike")
    func alike() throws {
        let hr = try #require(Self.said("hr", Self.build(Self.spaced(afterLegs: 138, other: 138))))
        #expect(hr.verdict == .alike && hr.sentence == "No clear difference.")
        #expect(!hr.first.dots.isEmpty && !hr.second.dots.isEmpty)
    }

    @Test("pace is held at one heart rate, so a faster run at a higher heart rate is not a faster one")
    func pace() throws {
        var d = Self.spaced(afterLegs: 145, other: 137)
        // From rest at 55: the same runner, a little quicker for the higher heart rate.
        d.activities = d.activities.map { a in
            var a = a
            a.distanceM = 2.9 * (a.avgHr! - 55) / 85 * a.movingS!
            return a
        }
        let same = try #require(Self.said("pace", Self.build(d)))
        #expect(same.title == "Pace at 141 bpm" && same.verdict == .alike)
        #expect(same.first.value == same.second.value)
        // Hillier ground, trails and treadmills say more about the ground.
        d.activities = d.activities.map { a in
            var a = a
            a.ascentM = nil
            return a
        }
        #expect(Self.said("pace", Self.build(d)) == nil)
        #expect(Self.card("runs", Self.build(d)).waiting == "Not enough days yet for pace at the same heart rate and how it felt.")
    }

    @Test("lifts after a big run are held against their own recent level")
    func lifts() throws {
        var d = BothSidesData(window: Self.window, anchors: Self.anchors)
        for (n, back) in stride(from: 176, through: 2, by: -3).enumerated() {
            let isAfter = n % 2 == 0
            if isAfter { d.activities.append(Self.run(back + 1, minutes: 100)) }
            Self.lift(&d, back, best: (isAfter ? 95 : 100) + Double(n % 3) * 0.5 + Double(n) * 0.05)
        }
        let legs = try #require(Self.said("legs", Self.build(d)))
        #expect(legs.verdict == .apart)
        #expect(legs.sentence.hasPrefix("Leg lifts the day after a big run came with weaker best sets: "))
        #expect(legs.sentence.contains("under their recent level, against ") && legs.sentence.hasSuffix(" on other days."))
    }

    @Test("what came before a good day: sleep against the usual night, not in hours")
    func before() throws {
        var d = BothSidesData(window: Self.window)
        for back in 0..<205 { d.nights.append(WellnessNight(day: Self.iso(back), origin: "garmin_api", restingHr: 50, hrvOvernightMs: nil, sleepS: 25_200)) }
        for (n, back) in stride(from: 178, through: 1, by: -3).enumerated() {
            let kind = n % 3
            Self.lift(&d, back, best: [97.0, 100, 103][kind] + Double(n % 4) * 0.1)
            d.nights[back].sleepS = 25_200 + [-2_400.0, 0, 1_800][kind] + Double(n % 4) * 60
        }
        let b = Self.build(d), sleep = try #require(Self.said("lift-sleep", b))
        #expect(sleep.verdict == .apart)
        #expect(sleep.sentence.hasPrefix("Your best lifting days came with more sleep the night before: 3") && sleep.sentence.contains(" min more than usual, against 3"))
        #expect(sleep.sentence.hasSuffix(" min less before your weakest."))
        let card = Self.card("good", b)
        // The same resting heart rate every night: folded away, and never a finding.
        #expect(card.folded.map(\.id) == ["lift-hr"] && card.foldedLine == "No clear difference in resting heart rate.")
        #expect(card.waiting == "Not enough days yet for HRV, days since a hard session and energy at check-in.")
    }

    // MARK: when it stays quiet

    @Test("too few days: one line, and what is still needed")
    func tooFew() {
        let empty = Self.build(BothSidesData(window: Self.window))
        #expect(empty.cards.allSatisfy { $0.shown.isEmpty && $0.folded.isEmpty })
        #expect(Self.card("runs", empty).waiting == "Needs 8 more easy runs after a leg day on flat ground with a heart rate (0 of 8 so far).")
        #expect(empty.spacing.dots.isEmpty && empty.spacing.sentence == "No leg day or hard, long or hilly run in the last 8 weeks, so there is nothing to space.")
        // 7 weeks of legs every fourth day would do; 4 do not.
        let short = Self.card("runs", Self.build(Self.spaced(weeks: 4)))
        #expect(short.shown.isEmpty && short.waiting?.hasPrefix("Needs ") == true)
    }

    @Test("days of one side only, and days that never share four weeks, are not compared")
    func oneSided() {
        var d = Self.spaced()
        d.activities.removeAll { a in !d.sessions.contains { Dates.dayNumber(String($0.startedAt.prefix(10)))! == Dates.dayNumber(String(a.startedAt.prefix(10)))! - 1 } }
        let b = Self.build(d)
        #expect(Self.said("hr", b) == nil)
        #expect(Self.card("runs", b).waiting?.contains("easy run") == true)
        // Twelve and twelve, three months apart.
        let apart = (0..<12).map { SidePoint(day: $0, value: Double($0), isFirst: true) } + (0..<12).map { SidePoint(day: 90 + $0, value: 50, isFirst: false) }
        #expect(SideBySide.comparable(apart).isEmpty && SideBySide.trial(apart) == nil)
    }

    @Test("six weeks of days at least")
    func span() {
        let days = (0..<40).map { SidePoint(day: $0, value: Double($0 % 5), isFirst: $0 % 2 == 0) }
        let g = SideGroups(opening: "", other: "", first: "A", second: "B", noun: "day", firstNeeded: ("", ""), secondNeeded: ("", ""))
        let m = SideMeasure(id: "x", title: "X", more: "", less: "", low: "", high: "", text: { "\($0)" })
        #expect(SideDraft(m, g, days).needs == "Needs days from 6 weeks. These cover 40 days.")
        #expect(SideDraft(m, g, days + [SidePoint(day: 45, value: 1, isFirst: true)]).needs == nil)
    }

    @Test("a run without a heart rate or a rating is on neither side, and is named")
    func missing() {
        var d = Self.spaced()
        d.activities = d.activities.map { a in
            var a = a
            a.avgHr = nil
            return a
        }
        let b = Self.build(d)
        #expect(Self.said("hr", b) == nil && Self.said("felt", b) == nil)
        #expect(b.notes.first == "\(d.activities.count) runs had neither a rating nor a heart rate to go by, so they are left out.")
        #expect(Kinds.of(Self.run(3, hr: nil), hardFrom: 161) == .unknown)
        #expect(Kinds.of(Self.run(3, hr: 140), hardFrom: nil) == .unknown)
        // Long and hilly are known without either.
        #expect(Kinds.of(Self.run(3, minutes: 95, hr: nil), hardFrom: nil) == .big)
        #expect(Kinds.of(Self.run(3, hr: nil, ascent: 320), hardFrom: nil) == .big)
        // A lift after such a run is on neither side.
        var one = BothSidesData(window: Self.window, anchors: Self.anchors)
        for back in stride(from: 60, through: 4, by: -4) { Self.lift(&one, back) }
        one.activities = [Self.run(61, hr: 130), Self.run(5, hr: nil), Self.run(0)]
        #expect(!SideDays(one, Self.utc).legsAfterRuns().points.contains { $0.day == Self.end - 4 })
    }

    @Test("what makes a run easy or big")
    func kinds() {
        // Halfway between the two thresholds; a missing one stands at the app's own share.
        #expect(Kinds.hardFrom(Self.anchors) == 161.5)
        #expect(Kinds.hardFrom([]) == nil)
        #expect(Kinds.of(Self.run(3, hr: 161), hardFrom: 161.5) == .easy)
        #expect(Kinds.of(Self.run(3, hr: 162), hardFrom: 161.5) == .big)
        #expect(Kinds.of(Self.run(3, hr: 130, rpe: 7), hardFrom: 161.5) == .big)
        #expect(Kinds.of(Self.run(3, sport: "track", hr: 130, rpe: 3), hardFrom: 161.5) == .big)
        #expect(Kinds.of(Self.run(3, minutes: 90, rpe: 3), hardFrom: nil) == .easy)
        #expect(Kinds.of(Self.run(3, minutes: 15, rpe: 3), hardFrom: nil) == .neither)
    }

    // MARK: what else was going on

    @Test("when nearly every run after legs also followed a big run, the two are not told apart")
    func tangled() throws {
        var d = Self.spaced()
        for s in d.sessions { d.activities.append(Self.run(Self.end - Dates.dayNumber(String(s.startedAt.prefix(10)))!, at: "07:00", minutes: 100, hr: 140)) }
        let hr = try #require(Self.said("hr", Self.build(d)))
        #expect(hr.verdict == .tangled)
        #expect(hr.sentence.hasPrefix("Can't be told: ") && hr.sentence.contains("also came the day after a hard, long or hilly run or a ski day, against 0 of the "))
    }

    @Test("one weekday behind nearly all of one side is said beside the finding")
    func weekday() throws {
        var d = BothSidesData(window: Self.window, anchors: Self.anchors)
        // Legs every Monday (yesterday was one), a run every Tuesday, and others that move.
        for week in 0..<25 {
            let monday = 7 * week + 1
            Self.lift(&d, monday)
            d.activities.append(Self.run(monday - 1, hr: 146 + Double(week % 3)))
            d.activities.append(Self.run(monday - 3 - week % 3, hr: 136 + Double(week % 4)))
        }
        d.activities.removeAll { $0.startedAt > "2026-12-09" }
        let hr = try #require(Self.said("hr", Self.build(d)))
        #expect(hr.verdict == .apart)
        #expect(hr.caveat == "24 of the 24 “after a leg day” were on a Tuesday, so it may be about Tuesdays just as well.")
    }

    @Test("a run before the day's lifting is not after it")
    func order() {
        var d = BothSidesData(window: Self.window, anchors: Self.anchors)
        Self.lift(&d, 20)
        Self.lift(&d, 10, at: "11:00")
        d.activities = [Self.run(10, at: "07:00"), Self.run(10, at: "17:00"), Self.run(9), Self.run(8)]
        let easy = SideDays(d, Self.utc).runsAfterLegs()
        #expect(easy.count == 3)
        // That evening's and the next day's are; that morning's and the one two days later are not.
        #expect(easy[1].points.count == 4 && easy[1].points.filter(\.isFirst).map(\.day) == [Self.end - 10, Self.end - 9])
    }

    @Test("a day is the account's own, not the server's")
    func calendar() throws {
        // 05:30 on the 8th in Greenwich is still the evening of the 7th in Los Angeles.
        var d = BothSidesData(window: Self.window, anchors: Self.anchors)
        Self.lift(&d, 0, at: "05:30")
        d.activities = [Self.run(1, at: "20:00", rpe: 8)]
        let there = TimeZone(identifier: "America/Los_Angeles")!
        #expect(SideDays(d, there).lifts.map(\.day) == [Self.end - 1])
        #expect(SideDays(d, Self.utc).lifts.map(\.day) == [Self.end])
        #expect(Self.build(d, there).spacing.sentence == "1 leg day and 1 hard, long or hilly run in 8 weeks. 1 day had both.")
        #expect(Self.build(d).spacing.sentence == "1 leg day and 1 hard, long or hilly run in 8 weeks. No day had both.")
        // The hours are the same on any calendar: from 20:45 to 05:30.
        #expect(Self.build(d).spacing.detail == "1 of 1 leg day had such a run within 24 hours. The closest were 8 hours apart.")
        let dot = try #require(Self.build(d).spacing.dots.first)
        #expect(abs(dot.x - (72 - 8.75) / 144) < 1e-9 && Self.build(d).spacing.near.contains(dot.x))
    }

    @Test("days since a hard session are not known past a run nobody rated")
    func sinceHard() {
        var d = BothSidesData(window: Self.window, anchors: Self.anchors)
        for back in [40, 30, 20] { Self.lift(&d, back) }
        d.activities = [Self.run(41), Self.run(24, rpe: 8), Self.run(22, hr: nil), Self.run(0)]
        let days = SideDays(d, Self.utc)
        #expect(days.sinceHard(days.lifts[1].day, days.lifts[1].start) == 7, "ten days, drawn as 7 or more")
        #expect(days.sinceHard(days.lifts[2].day, days.lifts[2].start) == nil)
        #expect(days.sinceHard(days.lifts[0].day, days.lifts[0].start) == nil, "nothing before it")
    }

    @Test("two watches are never one usual")
    func watches() {
        var d = BothSidesData(window: Self.window)
        for back in 0..<40 { d.nights.append(WellnessNight(day: Self.iso(back), origin: "garmin_api", restingHr: 50, hrvOvernightMs: nil, sleepS: nil)) }
        for back in 0..<10 { d.nights.append(WellnessNight(day: Self.iso(back), origin: "intervals_icu", restingHr: 80, hrvOvernightMs: nil, sleepS: nil)) }
        let days = SideDays(d, Self.utc)
        #expect(days.fromUsual("resting_hr_bpm", Self.end) == 0)
        #expect(days.fromUsual("resting_hr_bpm", Self.end - 30) == nil, "nine nights before it are not a usual")
    }

    @Test("Holm: the more that is asked, the surer each has to be")
    func holm() {
        func t(_ p: Double) -> SideBySide.Trial? { SideBySide.Trial(p: p, isHigher: true) }
        #expect(SideBySide.standing([t(0.04)]) == [true])
        #expect(SideBySide.standing([t(0.04), t(0.5)]) == [false, false])
        #expect(SideBySide.standing([t(0.04), nil, t(0.01)]) == [true, false, true])
    }

    @Test("no day is hidden behind another, however many are alike")
    func dots() {
        let dots = SideDraft.swarm(Array(repeating: 0.5, count: 30) + [0, 1])
        #expect(dots.count == 32 && Set(dots.map { "\($0.x) \($0.y)" }).count == 32)
        #expect(dots.allSatisfy { (0...1).contains($0.y) } && Set(dots.map(\.id)).count == 32)
    }

    // MARK: chance

    struct Rates { var page = 0, effects = 0, befores = 0, drawn = 0 }

    /// Half a year of a person whose lifting and running have nothing to do
    /// with each other. `lasting`: how much a day is like the one before.
    static func byChance(_ dice: inout Dice, lasting: Double) -> BothSidesData {
        var d = BothSidesData(window: window, anchors: anchors)
        var heart = 0.0, lifting = 0.0, sleep = 0.0, hrv = 0.0, resting = 0.0
        func next(_ v: inout Double, _ dice: inout Dice) { v = lasting * v + (1 - lasting * lasting).squareRoot() * dice.normal() }
        for back in stride(from: 209, through: 0, by: -1) {
            next(&heart, &dice)
            next(&lifting, &dice)
            next(&sleep, &dice)
            next(&hrv, &dice)
            next(&resting, &dice)
            d.nights.append(WellnessNight(day: iso(back), origin: "garmin_api", restingHr: (52 + 2 * resting).rounded(), hrvOvernightMs: (60 + 7 * hrv).rounded(),
                                          sleepS: 25_000 + 2_700 * sleep))
            guard back <= 176 else { continue }
            // Getting fitter and stronger all the while, legs twice a week and four runs.
            if dice.hit(3.0 / 7) { lift(&d, back, legs: dice.hit(0.67) ? 5 : 0, best: 100 + Double(176 - back) * 0.05 + 3 * lifting) }
            if dice.hit(0.4) {
                d.energy.append(EnergyAnswer(recordedAt: "\(iso(back))T08:00:00+00:00", bucket: "morning", energy: Double(Int.random(in: 2...5, using: &dice))))
            }
            if dice.hit(4.0 / 7) {
                let isBig = dice.hit(0.35), hr = 140 - Double(176 - back) * 0.02 + 5 * heart
                d.activities.append(run(back, minutes: isBig ? 100 : 45, hr: hr.rounded(), rpe: isBig ? 6 : min(6, max(2, Int((4 + dice.normal()).rounded()))),
                                        speed: 2.9 * (hr - 52) / 88 * (1 + 0.03 * dice.normal())))
            }
        }
        return d
    }

    static func rates(_ n: Int, lasting: Double, seed: UInt64) -> Rates {
        var dice = Dice(state: seed), r = Rates()
        for _ in 0..<n {
            let b = build(byChance(&dice, lasting: lasting))
            func found(_ ids: Set<String>) -> Bool { b.cards.contains { c in ids.contains(c.id) && c.shown.contains { $0.verdict == .apart } } }
            let first = found(["runs", "legs"]), second = found(["good", "felt"])
            r.effects += first ? 1 : 0
            r.befores += second ? 1 : 0
            r.page += first || second ? 1 : 0
            r.drawn += b.cards.map { $0.shown.count + $0.folded.count }.reduce(0, +)
        }
        return r
    }

    @Test("days dealt out by chance seldom give the page anything to say", arguments: [0.0, 0.7])
    func chance(_ lasting: Double) {
        let n = 400, r = Self.rates(n, lasting: lasting, seed: 11)
        print("by chance, lasting \(lasting): page \(r.page), after each other \(r.effects), before \(r.befores) of \(n); \(Double(r.drawn) / Double(n)) comparisons a page")
        // Nearly everything has its days, so silence is not for want of them.
        #expect(r.drawn > n * 11)
        #expect(r.effects <= n * 7 / 100 && r.befores <= n * 7 / 100 && r.page <= n / 10)
    }

    @Test("a real difference of one spread is found in most half years")
    func power() {
        var dice = Dice(state: 5), found = 0
        for _ in 0..<200 {
            var d = Self.byChance(&dice, lasting: 0.3)
            let days = SideDays(d, Self.utc), legs = Set(days.lifts.filter(\.isLegDay).map(\.day))
            d.activities = d.activities.map { a in
                var a = a
                let day = Dates.dayNumber(String(a.startedAt.prefix(10)))!
                if legs.contains(day) || legs.contains(day - 1) { a.avgHr! += 5 }
                return a
            }
            if Self.said("hr", Self.build(d))?.verdict == .apart { found += 1 }
        }
        print("a real 5 bpm found in \(found) of 200")
        #expect(found > 140)
    }

    @Test("the demo's page has one thing to say and draws the rest")
    func demo() throws {
        let b = Self.build(FixtureReads.bothSides(Self.window))
        #expect(Self.said("hr", b)?.verdict == .apart)
        #expect(b.spacing.dots.count > 10)
        #expect(b.notes == ["Runs and nights from Garmin."] || b.notes.count == 2)
    }

    @Test("miles change the words and not the finding")
    func miles() throws {
        let d = FixtureReads.bothSides(Self.window)
        let km = Self.build(d), mi = DistanceUnit.$override.withValue(.mi) { BothSides.build(d, timeZone: Self.utc) }
        let a = try #require(Self.said("pace", km)), b = try #require(Self.said("pace", mi))
        #expect(a.verdict == b.verdict && a.first.dots == b.first.dots)
        #expect(a.first.value.hasSuffix("/km") && b.first.value.hasSuffix("/mi"))
        #expect(DistanceUnit.$override.withValue(.mi) { BothSides.counted[1] }.contains("984 ft"))
    }

    @Test("the read keeps the answer's age and says nothing without one")
    func read() async throws {
        let got = try #require(await BothSides.read(FixtureReads(stale: .offline), today: Self.today, timeZone: Self.utc))
        #expect(got.stale == .offline && got.value.cards.count == 4)
    }
}
