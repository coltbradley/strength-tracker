import Foundation
import StrengthCore
import Testing
@testable import StrengthPresentation
@testable import StrengthReads

/// A made-up run as the phone would read it.
func longRun(_ made: MadeUpRun, sport: String = "trail_run") -> LongRun {
    var run = LongRun(id: "x", sport: sport, startedAt: "2026-11-15T07:05:00+00:00")
    run.streams = made.streams
    run.elapsedS = run.streams[0].samples.last ?? nil
    run.distanceM = run.streams[1].samples.last ?? nil
    return run
}
func story(_ made: MadeUpRun, sport: String = "trail_run", change: (inout LongRun) -> Void = { _ in }) throws -> RunStory {
    var run = longRun(made, sport: sport)
    change(&run)
    return try #require(RunStory.build(run, timeZone: utc))
}

/// How often it is wrong, over many made-up runs. Printed, and held to a limit.
@Suite("How it went: how often it is wrong")
struct RunStoryRates {
    struct Tally {
        var runs = 0, unsure = 0, beats = 0, slower = 0, onePart = 0, named = 0, right = 0, turned = 0
        var off: [Double] = []
        mutating func add(_ f: RunStory.Finding, most: RunPieces.Slope?, turn: Double, metres: Double) {
            runs += 1
            if f.isSlower { slower += 1; if f.sentence.contains("except") { onePart += 1 } }
            if !f.isSlower && f.sentence.contains("whether") { unsure += 1 }
            if f.beatSentence != nil { beats += 1 }
            if let m = f.most { named += 1; if m == most { right += 1 } }
            if let t = f.turn { turned += 1; off.append(abs(t / metres - turn)) }
        }
    }

    static func tally(_ n: Int, _ metres: Double, turn: Double = 0.45, most: RunPieces.Slope? = nil, _ make: (inout MadeUpRun, UInt64) -> Void) async -> Tally {
        var out = Tally()
        for i in 0..<n {
            let seed = UInt64(i + 1)
            var made = MadeUpRun(ground: MadeUpRun.hills(metres, steep: [0.1, 0.16, 0.22][i % 3], seed: seed &* 31), turn: turn, every: 2, seed: seed)
            for k in 0..<(i % 6) {
                let nth = Double(k)
                made.stops.append((at: metres * (0.3 + 0.12 * nth), seconds: 60 + 40 * nth))
            }
            if i % 4 == 0 { made.queue = 1_800...2_200 }
            make(&made, seed)
            guard let p = RunPieces(longRun(made)) else { continue }
            out.add(RunStory.Finding(p, UsualSpread(), p.along, isStrap: true, heat: 0), most: most, turn: turn, metres: p.metres)
        }
        return out
    }

    /// `RUN_STORY_CASES=120 swift test --filter RunStoryRates` for the figures in docs/decisions.md.
    static let cases = ProcessInfo.processInfo.environment["RUN_STORY_CASES"].flatMap(Int.init) ?? 24

    @Test("even runs are called steady, faded ones slower")
    func rates() async throws {
        let n = Self.cases
        func say(_ name: String, _ t: Tally) -> Double {
            let off = t.off.sorted()
            print("RATES \(name): slower \(t.slower)/\(t.runs) (one part alone \(t.onePart)), no verdict \(t.unsure), part named \(t.named) (right \(t.right)), each beat less far \(t.beats), turn found \(t.turned), off by a median of \(off.isEmpty ? 0 : (off[off.count / 2] * 100).rounded())%")
            return Double(t.slower) / Double(t.runs)
        }
        // Never slowed: how often it says so all the same.
        var wrong = 0.0
        for (name, metres) in [("even 16 km", 16_000.0), ("even 25 km", 25_000), ("even 50 km", 50_000)] {
            wrong += say(name, await Self.tally(n, metres) { _, _ in }) / 3
        }
        #expect(wrong <= 0.05)
        #expect(say("even 30 km, rough ground, noisy barometer", await Self.tally(n, 30_000) { m, _ in m.rough = 0.16; m.barometer = 1 }) <= 0.15)
        #expect(say("even 30 km, kilometres of stony and smooth", await Self.tally(n, 30_000) { m, _ in m.stony = 0.1 }) <= 0.2)
        #expect(say("even 30 km, a minute's walk in ten", await Self.tally(n, 30_000) { m, _ in m.walkBreaks = 60 }) <= 0.1)
        // All the climbing first: slower out than back says nothing.
        #expect(say("even 24 km, out up one climb and back", await Self.tally(n, 24_000) { m, s in
            let up: MadeUpRun.Ground = MadeUpRun.hills(2_000, steep: 0.05, seed: s) + [(9_000, 0.08 + 0.01 * Double(s % 5))]
            m.ground = up + up.reversed().map { ($0.length, -$0.grade) }
        }) == 0)

        // Slowed: how often it is seen.
        _ = say("12% by the end", await Self.tally(n, 30_000) { m, _ in (m.fadeUp, m.fadeFlat, m.fadeDown) = (0.12, 0.12, 0.12) })
        #expect(say("25% by the end", await Self.tally(n, 30_000) { m, _ in (m.fadeUp, m.fadeFlat, m.fadeDown) = (0.25, 0.25, 0.25) }) >= 0.8)
        #expect(say("35% by the end, 50 km", await Self.tally(n, 50_000) { m, _ in (m.fadeUp, m.fadeFlat, m.fadeDown) = (0.35, 0.35, 0.35) }) >= 0.95)
        let down = await Self.tally(n, 50_000, most: .down) { m, _ in (m.fadeUp, m.fadeFlat, m.fadeDown) = (0.08, 0.15, 0.5) }
        #expect(say("downhill most, 50 km", down) >= 0.85)
        #expect(Double(down.right) >= Double(down.named) * 0.9, "it names the right part, or none")
        let up = await Self.tally(n, 40_000, most: .up) { m, _ in (m.fadeUp, m.fadeFlat, m.fadeDown) = (0.45, 0.2, 0) }
        #expect(say("uphill most, downhill held, 40 km", up) >= 0.85)
        #expect(Double(up.right) >= Double(up.named) * 0.9)
    }

    @Test("a seven-hour run at a sample a second is worked out at once")
    func speed() throws {
        let run = longRun(MadeUpRun(ground: MadeUpRun.hills(54_000, steep: 0.2, seed: 5), fadeUp: 0.1, fadeFlat: 0.2, fadeDown: 0.4, seed: 5))
        let clock = ContinuousClock()
        var best = Duration.seconds(9)
        for _ in 0..<5 { best = min(best, clock.measure { _ = RunStory.build(run, timeZone: utc) }) }
        print("SPEED \(run.streams[0].samples.count) samples: \(best)")
        #expect(best < .seconds(2))
    }
}

// MARK: tests

@Suite("How it went")
struct RunStoryTests {
    static let faded: MadeUpRun = {
        var run = MadeUpRun(ground: MadeUpRun.hills(33_000, steep: 0.17, seed: 55), fadeUp: 0.06, fadeFlat: 0.12, fadeDown: 0.55, turn: 0.52, every: 2, seed: 3)
        run.stops = [(9_400, 95), (16_800, 210), (24_900, 260)]
        return run
    }()
    static let even = MadeUpRun(ground: MadeUpRun.hills(25_000, steep: 0.1, seed: 77), every: 2, seed: 9)

    static func past(_ all: [Double], strap: Bool = true) -> [RunStorySummary] {
        let run = longRun(even), pieces = RunPieces(run)!
        return all.enumerated().map { i, ratio in
            var one = RunStorySummary(run, pieces)
            (one.id, one.startedAt, one.all, one.hasStrap) = ("p\(i)", "2026-10-0\(i + 1)T07:00:00+00:00", ratio, strap)
            (one.up, one.flat, one.down, one.perBeat) = (ratio, ratio, ratio, ratio - 1)
            return one
        }
    }

    @Test("an even run is called steady and nothing more")
    func steady() throws {
        let s = try story(Self.even)
        #expect(s.lines.map(\.text) == ["You held steady."] && s.maybe == nil)
        #expect((6...14).contains(s.sections.count))
        #expect(!s.time.contains { $0.label.hasPrefix("Later on") })
    }

    @Test("a faded one says where it turned and what changed most, and what it may mean only as that")
    func faded() throws {
        let s = try story(Self.faded)
        #expect(s.lines[0].text.hasSuffix("slower, most of all downhill.") || s.lines[0].text == "You were slower late than early, most of all downhill.")
        #expect(s.rows.contains { $0.label == "Downhill" && $0.change.hasSuffix("slower") })
        #expect(s.maybe == "That fits legs tired by the descents or low fuel. The run alone can't say which. No fuel is written down for it.")
        #expect(try story(Self.faded) { $0.carbsG = 120; $0.carbsGPerH = 30 }.maybe?.hasSuffix("You wrote down 120 g of carbs, 30 an hour.") == true)
        #expect(s.sections.first?.from == 0 && s.sections.last?.to == s.end)
        #expect(zip(s.sections, s.sections.dropFirst()).allSatisfy { $0.to == $1.from })
        #expect(s.stops.count == 3 && s.stopMarks.count == 3)
    }

    @Test("what a runner's long runs differ by anyway is not worth a word")
    func usual() throws {
        let run = longRun(Self.faded)
        let wild = try #require(RunStory.build(run, past: Self.past([0.8, 1.25, 0.9, 1.3, 1.0, 0.75]), timeZone: utc))
        #expect(wild.lines.map(\.text) == ["You held steady."] && wild.maybe == nil)
        let calm = try #require(RunStory.build(run, past: Self.past([1.0, 1.01, 0.99, 1.02]), timeZone: utc))
        #expect(calm.lines[0].text.contains("slower"))
        #expect(UsualSpread(past: Self.past([1, 1.3, 0.8])).bar(nil) == UsualSpread.least, "three runs are too few to know")
    }

    @Test("one verdict a run: what the status said is not said again, and what it found usual is no change")
    func left() throws {
        var run = longRun(Self.faded)
        run.beats = 20_000
        func status(_ code: String, also: [String] = [], held: String? = nil) -> RunStatusLeft {
            RunStatusLeft(RunStatus(activityId: "x", on: "2026-12-26", code: code, headline: "H", also: also, held: held))
        }
        func story(_ left: RunStatusLeft) throws -> RunStory { try #require(RunStory.build(run, left: left, timeZone: utc)) }
        let open = try story(RunStatusLeft(nil)), alone = try story(.everything)
        #expect(open.lines.count == 2 && open.maybe != nil && open == alone, "offline: as it is by itself")
        for code in ["faded", "held"] {
            for left in [status(code), status("longest", also: [code])] {
                let s = try story(left)
                #expect(s.lines.isEmpty && s.maybe == nil && s.sections == open.sections && s.evidence == open.evidence)
                #expect(!s.spoken.contains("slower late"))
            }
        }
        // Under the spike rule's own words the second finding is not shown, so the story still says it.
        #expect(try story(status("spike", also: ["faded"])).lines == open.lines)
        let usual = try story(status("quiet", held: "within_usual"))
        #expect(usual.lines.map(\.text) == [RunStory.asUsual, open.lines[1].text] && usual.maybe == nil)
        #expect(try #require(RunStory.build(longRun(Self.even), left: status("quiet", held: "within_usual"), timeZone: utc)).lines[0].text == "You held steady.")
        // Beats over weeks said above: the beats of this run alone would read as the opposite.
        #expect(try story(status("beat_up")).lines == Array(open.lines.prefix(1)))
        // Too few like runs, or a race: nothing was found, so the story speaks.
        for left in [status("quiet", held: "too_few_like_runs"), status("race"), status("longest", held: "samples_cannot_say")] { #expect(left == .everything) }
    }

    @Test("only a strap's heartbeats are compared; the athlete's word wins over the file's")
    func hearts() throws {
        let none = try story(Self.faded)
        #expect(none.heart == .probablyWrist && none.lines.count == 1)
        #expect(!none.rows.contains { $0.label == "Heart rate" || $0.label == "Ground per beat" })
        #expect(none.notes.contains { $0.contains("probably from the wrist") })
        let strap = try story(Self.faded) { $0.beats = 20_000 }
        #expect(strap.heart == .strap(said: false) && strap.rows.contains { $0.label == "Ground per beat" })
        #expect(strap.lines.count == 2 && strap.lines[1].text.contains("less far"))
        #expect(try story(Self.faded) { $0.beats = 0 }.heart == .probablyWrist)
        #expect(try story(Self.faded) { $0.hasBalance = true }.heart.isStrap)
        #expect(try story(Self.faded) { $0.beats = 20_000; $0.hrSource = "wrist" }.heart == .other("wrist"))
        #expect(try story(Self.faded) { $0.hrSource = "chest_strap" }.heart == .strap(said: true))
        let without = try story(Self.faded) { $0.streams.removeAll { $0.channel == "heart_rate" } }
        #expect(without.heart == .none && without.lines[0].text == none.lines[0].text)
        #expect(without.sections.allSatisfy { $0.heart == nil })
    }

    /// The server is held to the same file (scripts/run-status.test.mjs).
    @Test("whose heart rate is a strap's: the one definition")
    func strap() throws {
        struct Case: Decodable { var tag: String; var said: String?; var beats: Bool; var balance: Bool; var strap: Bool }
        struct File: Decodable { var cases: [Case] }
        let cases = try JSONDecoder().decode(File.self, from: ServerVectors.data("heart_strap")).cases
        #expect(cases.count == 7)
        for x in cases {
            #expect(HeartSource.of(said: x.said, beats: x.beats, balance: x.balance).isStrap == x.strap, "\(x.tag)")
            var run = longRun(Self.faded)
            (run.hrSource, run.beats, run.hasBalance) = (x.said, x.beats ? 1 : nil, x.balance)
            #expect(HeartSource.of(run).isStrap == x.strap, "\(x.tag)")
            let form = RunFormData(run: nil, streams: x.balance ? [ActivityStream(channel: "gct_balance", samples: [50])] : [], hasBeats: x.beats, hrSource: x.said)
            #expect(RunForm.heartFrom(form).isStrap == x.strap, "\(x.tag)")
        }
    }

    @Test("strap runs are only set beside strap runs")
    func beside() throws {
        var run = longRun(Self.faded)
        #expect(try #require(RunStory.build(run, past: Self.past([1, 1.1, 0.9]), timeZone: utc)).beside.allSatisfy { !$0.title.contains("heartbeat") })
        run.beats = 20_000
        let mixed = Self.past([1, 1.1]) + Self.past([1.2, 1.3], strap: false).map { var r = $0; r.id += "w"; return r }
        let row = try #require(RunStory.build(run, past: mixed, timeZone: utc)?.beside.first { $0.title.contains("heartbeat") })
        #expect(row.dots.count == 3 && row.dots.filter(\.isThis).count == 1)
        #expect(RunStory.build(run, past: Self.past([1]), timeZone: utc)?.beside.isEmpty == true, "one other run is no company")
    }

    @Test("a line of people early on is left out of the comparison and named")
    func queue() throws {
        var run = Self.even
        run.queue = 1_900...2_300
        let s = try story(run)
        #expect(s.notes.contains { $0.contains("as in a line of people") })
        #expect(s.lines[0].text == "You held steady.")
        #expect(try !story(Self.even).notes.contains { $0.contains("line of people") })
    }

    @Test("stops are found where they were, and a slow steep climb is none")
    func stops() throws {
        let p = try #require(RunPieces(longRun(Self.faded)))
        #expect(p.stops.map { Int(($0.metres / 100).rounded()) } == [94, 168, 249])
        #expect(zip(p.stops, [95.0, 210, 260]).allSatisfy { abs($0.seconds - $1) <= 12 })
        let wall = try #require(RunPieces(longRun(MadeUpRun(ground: [(3_000, 0), (900, 0.45), (3_000, 0)], pace: 1.6, every: 2))))
        #expect(wall.stops.isEmpty)
    }

    @Test("gaps, coarse samples, a treadmill, no heights, laps alone")
    func odd() throws {
        var gaps = Self.even
        (gaps.gaps, gaps.every) = (0.1, 4)
        let holes = try story(gaps)
        #expect(!holes.lines[0].text.contains("slower") && holes.time.contains { $0.label == "Not recorded" })

        let belt = try story(MadeUpRun(ground: [(20_000, 0)], every: 2), sport: "treadmill_run")
        #expect(belt.ground.isEmpty && belt.lines[0].text == "You held steady." && belt.notes.contains { $0.contains("belt") })

        let flat = try story(Self.faded) { $0.streams.removeAll { $0.channel == "altitude" } }
        #expect(flat.lines[0].text == "Without heights, slowing cannot be told from hills.")
        #expect(flat.sections.allSatisfy { $0.slower == nil } && flat.sections[0].title == "Part 1")

        var laps = longRun(Self.even)
        laps.streams = []
        #expect(RunStory.build(laps, timeZone: utc) == nil)
        var short = longRun(Self.even)
        short.elapsedS = 3_600
        #expect(RunStory.build(short, timeZone: utc) == nil)
        short.isRace = true
        #expect(RunStory.build(short, timeZone: utc) != nil, "any race of half an hour")
    }

    @Test("the demo has one, with the runs before it, and miles are miles")
    func demo() async throws {
        let reads = FixtureReads(), run = try #require(await RunStoryLoad.run("a-long", reads))
        let past = await RunStoryLoad.past(before: run, reads)
        #expect(past.count == 6 && past.filter(\.hasStrap).count == 4)
        let s = try #require(await RunStoryLoad.story(run, past: past, timeZone: utc))
        #expect(s.lines[0].text.contains("most of all downhill"))
        #expect(s.beside.count >= 3)
        let hilly = await RunStoryLoad.run("r-1", reads), ski = await RunStoryLoad.run("a-ski", reads)
        #expect(hilly != nil && ski == nil)
        let miles = try #require(DistanceUnit.$override.withValue(.mi) { RunStory.build(run, past: past, timeZone: utc) })
        #expect(miles.end < s.end * 0.63)
        #expect(!([miles.spoken, miles.timeLine] + miles.notes + miles.parts.map(\.line) + miles.runs.map(\.line) + miles.stops.map(\.label)).contains { $0.contains(" km") || $0.hasPrefix("km") })
    }
}
