import Foundation
import StrengthCore
@testable import StrengthReads
import Testing
@testable import StrengthPresentation

/// Every number here is made up.
private let today = "2026-12-08"
private func monday(_ back: Int) -> String { Dates.day(fromNumber: Dates.dayNumber("2026-12-07")! - 7 * back) }

@Suite("When a lift is said to have moved")
struct LiftMoveTests {
    static let steady = [100, 102, 99, 101, 100, 102, 98, 101].map(Double.init)

    @Test("past 5% and past its own swing")
    func verdicts() {
        func judge(_ to: Double, _ swing: Double?) -> LiftMove { .judge(from: 100, of: 3, to: to, of: 3, swing: swing) }
        #expect(judge(108, 0.02) == .up && judge(92, 0.02) == .down && judge(104, 0.01) == .small && judge(101, 0.02) == .same)
        // Exactly 5% is steady, as the server's view has it.
        #expect(judge(105, 0.01) == .small)
        // A lift that swings a lot has to move more.
        #expect(judge(108, 0.05) == .same && judge(108, nil) == .unknown)
        // One session is less sure than three.
        #expect(LiftMove.judge(from: 100, of: 1, to: 107, of: 1, swing: 0.03) == .same)
        #expect(LiftMove.judge(from: 100, of: 3, to: 107, of: 3, swing: 0.03) == .up)
    }

    @Test("the swing needs five steps, and is never less than 1%")
    func swing() throws {
        #expect(LiftMove.swing([100, 101, 100, 101, 100]) == nil)
        #expect(LiftMove.swing([100, 100, 100, 100, 100, 100]) == 0.01)
        let s = try #require(LiftMove.swing(Self.steady))
        #expect(s > 0.015 && s < 0.04)
    }

    @Test("chance alone is seldom called a move")
    func falseAlarms() {
        // Twelve weeks without any change, a 3% swing: the middle of three weeks against the middle of three.
        var g = SystemSeed(state: 7), said = 0
        for _ in 0..<2000 {
            let v = (0..<16).map { _ in 100 * (1 + 0.03 * g.normal()) }
            func middle(_ s: ArraySlice<Double>) -> Double { SideBySide.median(Array(s)) }
            if LiftMove.judge(from: middle(v[0..<3]), of: 3, to: middle(v[13..<16]), of: 3, swing: LiftMove.swing(v)).isSaid { said += 1 }
        }
        #expect(said < 100, "\(said) of 2000")
    }

    private struct SystemSeed {
        var state: UInt64
        mutating func unit() -> Double {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return Double((z ^ (z >> 31)) >> 11) / Double(1 << 53)
        }
        mutating func normal() -> Double { (-2 * log(max(unit(), 1e-12))).squareRoot() * cos(2 * .pi * unit()) }
    }

    @Test("the lead names only what moved")
    func lead() {
        #expect(LiftMove.lead([("Squat", .up), ("Bench", .same), ("Row", .down)]) == "Up: Squat. Down: Row.")
        #expect(LiftMove.lead([("Bench", .same), ("Row", .small)]) == "No big change in any lift.")
        #expect(LiftMove.lead([("Squat", .up), ("Row", .down)], over: "4 weeks") == "Up over 4 weeks: Squat. Down over 4 weeks: Row.")
        #expect(LiftMove.lead([("Bench", .unknown)], over: "4 weeks") == nil)
    }
}

@Suite("Main lifts")
struct MainLiftsTests {
    static func panel(_ kg: [Double?], fixed: [BenchmarkPoint] = [], chart: String = "e1rm") -> StrengthPanelData {
        let known = kg.enumerated().compactMap { i, v in v.map { (i: i, kg: $0) } }
        return StrengthPanelData(window: MainLifts.window(today), lifts: [
            PrimaryLift(exerciseId: "s", exerciseName: "Back Squat", slot: 1, pinned: false, chart: chart, fixedKind: chart == "e1rm" ? nil : "bodyweight", fixedLoadKg: chart == "e1rm" ? nil : 0),
        ], weeks: known.enumerated().map { n, w in
            let near = known[max(0, n - 2)...n].map(\.kg)
            return PrimaryLiftWeek(exerciseId: "s", weekStart: monday(kg.count - 1 - w.i), bestE1rmKg: w.kg, e1rmSets: 3, sessions: 1, repPrs: 0, medianE1rmKg: SideBySide.median(near), medianPoints: near.count, status: "steady")
        }, fixed: fixed, benchmarks: [], names: [])
    }

    @Test("now, since the weeks chosen, and its own best")
    func up() throws {
        let kg = (0..<20).map { 130 + Double($0) * 1.5 + [0, 1, -1][$0 % 3] }
        let row = try #require(MainLifts.build(Self.panel(kg), range: .quarter, unit: .kg).rows.first)
        #expect(row.isSaid && row.change.hasPrefix("Up ") && row.change.hasSuffix("since early September"), "\(row.change)")
        #expect(row.best == "Your best" || row.best?.hasPrefix("Best ") == true)
        #expect(row.line.count == 14 && row.bestAt != nil)
        #expect(row.line.allSatisfy { $0.y <= (row.bestAt ?? 0) + 1e-9 })
        // Four weeks back is another comparison, and a shorter line.
        let near = try #require(MainLifts.build(Self.panel(kg), range: .month, unit: .kg).rows.first)
        #expect(near.line.count == 5 && near.change != row.change)
    }

    @Test("the best may be from long before the weeks drawn")
    func best() throws {
        let kg = [170.0] + (0..<40).map { 140 + Double($0 % 3) }
        let model = MainLifts.build(Self.panel(kg), range: .quarter, unit: .kg), row = try #require(model.rows.first)
        #expect(row.best == "Best 170 kg" && abs((row.bestAt ?? 0) - 1) < 1e-9)
        #expect(row.change.hasPrefix("About the same as in") && !row.isSaid && model.lead == "No big change in any lift over 3 months.")
    }

    @Test("pounds are the app's own")
    func pounds() throws {
        let row = try #require(MainLifts.build(Self.panel((0..<20).map { 130 + Double($0) * 1.5 }), range: .quarter, unit: .lb).rows.first)
        #expect(row.value.hasSuffix(" lb") && row.change.contains(" lb"))
    }

    @Test("little to go on is said, and a lift left alone is not judged")
    func silence() throws {
        let few = try #require(MainLifts.build(Self.panel([100, 120]), range: .month, unit: .kg).rows.first)
        #expect(few.change == "Too few weeks to compare" && !few.isSaid)
        let old = try #require(MainLifts.build(Self.panel((0..<14).map { 100 + Double($0) * 3 } + [nil, nil, nil, nil, nil]), range: .month, unit: .kg).rows.first)
        #expect(old.change.hasPrefix("Last in ") && !old.isSaid)
        let none = MainLifts.build(Self.panel([]), range: .month, unit: .kg)
        #expect(none.rows.first?.value == "No estimate" && none.lead == nil && !none.hasLines)
    }

    @Test("a missing week breaks the line")
    func gap() throws {
        let row = try #require(MainLifts.build(Self.panel([100, 101, 102, nil, 103, 104]), range: .quarter, unit: .kg).rows.first)
        #expect(row.line.map(\.stretch) == [0, 0, 0, 1, 1])
    }

    /// The best of a week and its newest session are two numbers: every page has the second.
    @Test("a lift's current max is its newest session's, as on its own page")
    func newest() throws {
        var d = Self.panel((0..<20).map { 130 + Double($0) })
        func session(_ id: String, _ at: String, _ kg: Double) -> BestE1rmPoint { BestE1rmPoint(exerciseId: "s", sessionId: id, performedAt: at, bestE1rmKg: kg) }
        d.newest = [session("b", "2026-12-08T17:00:00+00:00", 146), session("a", "2026-12-07T17:00:00+00:00", 149)]
        let row = try #require(MainLifts.build(d, range: .quarter, unit: .kg).rows.first)
        #expect(row.value == "146 kg" && row.best == "Best 149 kg")
        var facts = LiftFacts()
        facts.estimates = try d.newest!.map { LiftEstimate(sessionId: $0.sessionId, at: try #require(Dates.instant($0.performedAt)), kg: $0.bestE1rmKg) }
        let page = LiftPage.estimated(facts, .kg, PageDays(today: today, timeZone: utc))
        #expect(page.0?.figure == row.value)
        // One answer for either page, whichever sessions the copy has.
        d.newest = nil
        #expect(MainLifts.build(d, range: .quarter, unit: .kg).rows.first?.value == "149 kg")
    }

    @Test("a copy saved before the sessions were read still opens")
    func oldCopy() throws {
        var saved = try #require(JSONSerialization.jsonObject(with: JSONEncoder().encode(Self.panel([100, 101]))) as? [String: Any])
        saved["newest"] = nil
        #expect(try JSONDecoder().decode(StrengthPanelData.self, from: JSONSerialization.data(withJSONObject: saved)).newest == nil)
    }

    @Test("a closed card says it in a line")
    func line() {
        #expect(MainLifts.build(Self.panel([100, 101]), range: .month, unit: .kg).line == "Back Squat 101 kg")
        #expect(MainLifts(lead: nil, rows: []).line == MainLifts.empty)
    }
}

@Suite("How far back a page looks")
struct LookBackTests {
    static let pages = [LookBack.strength, LookBack.running, LookBack.climbs, LookBack.load, LookBack.injuries]

    /// "How hard the runs were" was not read again when another time was chosen.
    @Test("another choice is another read, and so is a refresh")
    func keys() {
        let keys = (0..<30).flatMap { reload in LookBack.allCases.map { $0.key(reload) } }
        #expect(Set(keys).count == keys.count)
    }

    @Test("each page starts with one of its own choices, in one order, and has its own place on the device")
    func offered() {
        for p in Self.pages { #expect(p.choices.contains(p.start) && p.choices == LookBack.allCases.filter(p.choices.contains)) }
        #expect(Set(Self.pages.map(\.key)).count == Self.pages.count)
    }

    @Test("what an older version stored is not a choice any more")
    func old() { for stored in ["half", "12", "26"] { #expect(LookBack(rawValue: stored) == nil) } }

    @Test("balance and rest are read as far back as Strength can ask")
    func reach() {
        let longest = LookBack.strength.choices.map(\.weeks).max() ?? 0
        #expect(Pacing.window(today).weeks >= longest && SetBalance.window(today).weeks >= longest)
    }
}

@Suite("Balance")
struct SetBalanceTests {
    static func data(push: [Int], pull: [Int], now: Int = 0) -> PatternSetsData {
        var rows: [PatternWeek] = []
        for (i, n) in push.enumerated() where n > 0 { rows.append(PatternWeek(weekStart: monday(push.count - i), pattern: "push", workingSets: n)) }
        for (i, n) in pull.enumerated() where n > 0 { rows.append(PatternWeek(weekStart: monday(pull.count - i), pattern: "pull", workingSets: n)) }
        if now > 0 { rows.append(PatternWeek(weekStart: monday(0), pattern: "push", workingSets: now)) }
        return PatternSetsData(window: SetBalance.window(today), weeks: rows)
    }

    @Test("as usual, until it leaves the person's own weeks")
    func own() throws {
        let usual = [10, 11, 12, 10, 11, 12, 10, 11, 12, 10]
        let same = try #require(SetBalance.build(Self.data(push: usual + [11, 12, 10, 11], pull: usual + [10, 11, 12, 11]), weeks: 4)?.pairs.first)
        #expect(!same.isSaid && same.sentence == "Push and pull: as usual for you")
        let more = try #require(SetBalance.build(Self.data(push: usual + [16, 17, 15, 16], pull: usual + [7, 8, 6, 7]), weeks: 4)?.pairs.first)
        #expect(more.isSaid && more.sentence == "More push beside pull than is usual for you")
        #expect(more.first.now == "16 sets" && more.first.usual == "usually 10 to 12")
        // Someone who always pushes twice as much is not told off.
        let leaning = try #require(SetBalance.build(Self.data(push: usual.map { $0 * 2 } + [22, 24, 20, 22], pull: usual + [11, 12, 10, 11]), weeks: 4)?.pairs.first)
        #expect(!leaning.isSaid)
    }

    @Test("this week waits, and weeks without lifting are not zeros")
    func left() throws {
        let b = try #require(SetBalance.build(Self.data(push: [10, 10, 10, 10, 10, 10, 0, 0, 10, 10, 10, 10], pull: [10, 10, 10, 10, 10, 10, 0, 0, 10, 10, 10, 10], now: 40), weeks: 4)).pairs[0]
        #expect(b.weeks.count == 10 && b.first.now == "10 sets" && b.first.usual == "usually 10" && b.weeks.filter(\.isRecent).count == 4)
    }

    @Test("too little to know what is usual says nothing")
    func few() { #expect(SetBalance.build(Self.data(push: [10, 10, 10, 10, 10, 10], pull: [9, 9, 9, 9, 9, 9]), weeks: 4) == nil) }
}

@Suite("Rest and pacing")
struct PacingTests {
    static func data(sessions: Int = 6, rest: Int?, plan: Int? = 180, reps: [Int] = [5, 5, 4], rpe: [Double?] = [nil, nil, nil], group: Int? = nil) -> PacingData {
        var sets: [PacedSet] = []
        for s in 0..<sessions {
            for (i, n) in reps.enumerated() {
                sets.append(PacedSet(id: "\(s)-\(i)", sessionId: "s\(s)", exerciseId: "sq", prescriptionId: "p", loadKg: 100, reps: n,
                                     performedAt: "\(Dates.day(fromNumber: Dates.dayNumber(today)! - 3 * s - 1))T18:0\(i):00Z", rpe: rpe[i], restSeconds: i == 0 ? 600 : rest.map { $0 + s }))
            }
        }
        return PacingData(window: Pacing.window(today), sets: sets, planned: [PlannedRest(id: "p", restSeconds: plan, supersetGroup: group)],
                          lengths: (0..<sessions).map { SessionLength(id: "s\($0)", localDate: "2026-12-0\($0 + 1)", minutes: $0 == 0 ? 600 : 60, isOver4h: $0 == 0) },
                          names: [ExerciseName(id: "sq", name: "Back Squat")])
    }
    static func build(_ d: PacingData) -> Pacing? { Pacing.build(d, weeks: 12, timeZone: utc) }

    @Test("shorter than planned, and what the reps did")
    func short() throws {
        let p = try #require(Self.build(Self.data(rest: 100))), row = try #require(p.rows.first)
        #expect(p.lead == "You rest less than planned on Back Squat. Its last set is usually 1 rep short of the first.")
        #expect(row.rest == "105 s rest" && row.planned == "planned 3 min" && row.reps == "Reps 5, 5, 4")
        // The wait before the first set and a session left open count for nothing.
        #expect(p.length == "A session usually takes 60 min.")
    }

    @Test("about as planned is one quiet line; a minute over is said")
    func planned() throws {
        let p = try #require(Self.build(Self.data(rest: 185)))
        #expect(p.lead == "Your rest is about as planned.")
        #expect(Self.build(Self.data(rest: 230))?.lead == "Your rest is about as planned.")
        #expect(Self.build(Self.data(rest: 260))?.lead == "You rest longer than planned on Back Squat.")
    }

    @Test("a superset, no plan and no timed rest are not compared")
    func not() throws {
        let superset = try #require(Self.build(Self.data(rest: 60, group: 1)))
        #expect(superset.lead == nil && superset.rows.first?.planned == "in a superset" && superset.rows.first?.rest == nil)
        #expect(Self.build(Self.data(rest: 100, plan: nil))?.lead == nil)
        #expect(Self.build(Self.data(rest: nil))?.rows.first?.rest == nil)
        #expect(Self.build(Self.data(sessions: 2, rest: 100))?.rows.isEmpty ?? true)
    }

    @Test("effort only where the first and the last set were both rated")
    func effort() throws {
        #expect(Self.build(Self.data(rest: 180, rpe: [7, nil, 9]))?.rows.first?.effort == "effort 7 to 9")
        #expect(Self.build(Self.data(rest: 180, rpe: [nil, nil, 9]))?.rows.first?.effort == nil)
    }

    @Test("times are said to five seconds")
    func time() { #expect(Pacing.time(92) == "90 s" && Pacing.time(140) == "2 min 20 s" && Pacing.time(180) == "3 min") }
}

@Suite("A block, and what was measured after a change")
struct BlockReportTests {
    static func report(_ choice: BlockChoice = .run(phaseId: "ph-1", startedOn: "2026-10-12")) async throws -> BlockReport {
        BlockReport.build(try #require(await FixtureReads().blockReport(choice)).value, unit: .kg, today: today, timeZone: utc)
    }

    @Test("two counts, never one over the other")
    func counts() async throws {
        let r = try await Self.report()
        #expect(r.done.contains("25 workouts, ") && r.done.hasSuffix(" 28 workouts were planned.") && !r.done.contains("%"), "\(r.done)")
        #expect(r.breaks == ["Interrupted by travel: Tue 3 Nov to Sat 7 Nov."] && r.dates.hasSuffix("· 7 weeks"), "\(r.breaks) \(r.dates)")
    }

    @Test("lift by lift: what moved, what did not, and one without an estimate")
    func lifts() async throws {
        let r = try await Self.report(), by = Dictionary(uniqueKeysWithValues: r.rows.map { ($0.id, $0) })
        #expect(by["Barbell_Squat"]?.isSaid == true && by["Barbell_Squat"]?.change.hasPrefix("Up ") == true)
        #expect(by["Barbell_Bench_Press"]?.isSaid == false && by["Barbell_Bench_Press"]?.change == "+2.4 kg")
        #expect(by["Split_Squat"]?.change == "9 reps, then 12 reps, at 48 kg")
        #expect(r.bodyweight?.change.hasPrefix("Up ") == true, "\(String(describing: r.bodyweight))")
    }

    @Test("a block that just started says what it can")
    func early() async throws {
        let r = try await Self.report(.run(phaseId: "ph-2", startedOn: "2026-11-30"))
        #expect(r.dates.hasSuffix("9 days so far") && r.bodyweight == nil && r.rows.allSatisfy { !$0.isSaid })
    }

    @Test("without a season, the last twelve weeks: inside what the server allows")
    func fallback() {
        #expect(BlockRow.build([], today: today).map(\.choice) == [.days(from: "2026-09-16", to: today)])
        let rows = BlockRow.build([BlockRun(id: "z", phaseId: "p", name: "Later", startedOn: "2026-12-20"), BlockRun(id: "a", phaseId: "p", name: "Base", startedOn: "2026-11-30")], today: today)
        #expect(rows.map(\.when) == ["Since Mon 30 Nov"])
    }

    @Test("each block says from when to when, and one result")
    func rows() async throws {
        let runs = [BlockRun(id: "b", phaseId: "p2", name: "Build", startedOn: "2026-11-30", nextOn: "2027-01-10"), BlockRun(id: "a", phaseId: "p", name: "Base", startedOn: "2026-10-12", nextOn: "2026-11-30")]
        #expect(BlockRow.build(runs, today: today).map(\.when) == ["Since Mon 30 Nov", "Mon 12 Oct to Sun 29 Nov"])
        #expect(try await Self.report().result.hasPrefix("Up: "))
        // Nothing to compare yet: how much was done.
        let early = try await Self.report(.run(phaseId: "ph-2", startedOn: "2026-11-30"))
        #expect(early.result == "No big change in any lift.")
        var none = early
        none.lead = nil
        #expect(none.result == early.done && !early.done.isEmpty)
    }

    @Test("the sample's squat has one answer: the lift's page, Strength, its line and a block agree")
    func oneHistory() async throws {
        let reads = FixtureReads(), panel = try #require(await reads.strengthPanel(MainLifts.window(today))).value
        let squat = try #require(MainLifts.build(panel, range: .quarter, unit: .kg).rows.first { $0.id == "Barbell_Squat" })
        let page = try #require(await reads.lift(id: "Barbell_Squat", chartedFrom: "2026-06-08", weeksFrom: "2026-09-21")).value
        #expect(squat.value == DisplayLoad.formatLoadWithUnit(try #require(page.recent.first).bestE1rmKg, .kg) && squat.best == "Your best")
        let best = try #require(page.best).bestE1rmKg
        for block in ["ph-0", "ph-1", "ph-2"] {
            let d = try #require(await reads.blockReport(.run(phaseId: block, startedOn: ""))).value
            #expect(d.bests.filter { $0.exerciseId == "Barbell_Squat" }.allSatisfy { p in p.bestE1rmKg <= best && page.recent.contains(p) }, "\(block)")
        }
        for lift in FixtureReads.madeUpBests where lift.exerciseId == "Barbell_Squat" { #expect((lift.e1rmKg ?? 0) <= best) }
    }

    @Test("a change's facts are the frozen ones, with no verdict")
    func changes() async throws {
        let d = try #require(await FixtureReads().strengthChanges()).value, rows = ChangeRow.build(d, unit: .kg, today: today)
        #expect(rows.map(\.id) == ["ch-3", "ch-2", "ch-1"])
        #expect(rows[0].facts.isEmpty && rows[0].state == "To be measured on Sun 20 Dec.")
        #expect(rows[1].facts == ["Barbell Squat: best estimate 146.2 kg in the 28 days before, 150 kg in the 7 days after, about the same.",
                                  "Barbell Bench Press: best estimate 104.2 kg in the 28 days before, 105.4 kg in the 7 days after, about the same.",
                                  "Barbell Squat at 122.5 kg: hardest set rated 9 before, 8 since."], "\(rows[1].facts)")
        #expect(rows[2].facts == ["Of 12 sets after it, 11 reached the planned reps."])
        #expect(ChangeRow.build(d, during: ("2026-10-12", "2026-11-29"), unit: .kg, today: today).map(\.id) == ["ch-2", "ch-1"])
    }

    @Test("nothing measured is said, not made up")
    func nothing() {
        let w = ChangeOutcome.Windows(before: .init(days: 28), during: .init(days: 7), after: .init(days: 7))
        #expect(ChangeRow.facts(.init(windows: w, measures: .init(liftingSessions: .init(before: 4, during: 0, after: 1))), [:], .kg)
            == ["4 workouts in the 28 days before, 1 in the 7 days after. Too little else to compare."])
    }
}

@Test("a difference agrees with the two figures beside it")
func shownDifference() {
    #expect(LiftMove.difference(78.16, 79.24, .kg) == "1 kg" && LiftMove.difference(100, 102.5, .kg) == "2.5 kg")
}
