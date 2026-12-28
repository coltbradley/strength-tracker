import Foundation
import StrengthCore
import Testing
@testable import StrengthPresentation
@testable import StrengthReads

/// A made-up runner whose form follows speed and slope as a real one's does,
/// with noise that wanders over minutes and a run-to-run difference.
struct MadeUpRunner {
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
    }

    var seconds = 3_600, step = 1, hills = 0.0, easy = 2.9
    /// How much of a tired runner's change there is at the end: contact +14 ms, cadence -5, heart +9.
    var tired = 0.0
    /// The wander of each run by itself, in the parts of `FormMeasure`.
    var wander = 1.0
    var strap = true, wristOnly = false
    var walks: Range<Int>?
    var pause: (at: Int, seconds: Double)?

    func streams(_ seed: UInt64, day: Double = 1) -> (streams: [ActivityStream], metres: Double) {
        var dice = Dice(state: seed)
        // cadence, contact, ratio, balance, heart, speed: half-lives of about four minutes.
        let size = [1.5, 4, 0.18, 0.35, 2.5, 0.12]
        let shift = [1.8, 3.5, 0.2, 0.3, 3, 0.05].map { $0 * dice.normal() * day }
        var slow = size.map { $0 * dice.normal() * wander }
        let keep = exp(-Double(step) / 350)
        var time: [Double?] = [], metres: [Double?] = [], speed: [Double?] = [], height: [Double?] = [], cadence: [Double?] = []
        var contact: [Double?] = [], ratio: [Double?] = [], bounce: [Double?] = [], length: [Double?] = [], balance: [Double?] = [], heart: [Double?] = []
        var far = 0.0, beat = 95.0, late = 0.0, last = 0.0
        for i in stride(from: 0, to: seconds, by: step) {
            for k in slow.indices { slow[k] = slow[k] * keep + size[k] * wander * (1 - keep * keep).squareRoot() * dice.normal() }
            let t = Double(i), done = t / Double(seconds)
            if let pause, i >= pause.at { late = pause.seconds }
            let grade = hills * sin(far / 260), isWalk = walks?.contains(i) == true
            let v = isWalk ? 1.4 : max(1.2, easy + shift[5] + slow[5] - 6 * grade + 0.15 * sin(t / 400))
            far += v * Double(step)
            last += grade * v * Double(step)
            let fade = tired * max(0, (done - 0.4) / 0.6)
            let c = isWalk ? 112 : 172 + 8.5 * (v - 2.9) + 20 * grade + shift[0] + slow[0] - 5 * fade
            let g = 244 - 38 * (v - 2.9) + 40 * grade + shift[1] + slow[1] + 14 * fade
            let aim = 142 + 24 * (v - 2.9) + 230 * grade + shift[4] + slow[4] + 9 * fade
            beat += (aim - beat) * (1 - exp(-Double(step) / 35))
            let mm = v * 60_000 / c, vr = 8.1 - 0.7 * (v - 2.9) - 5 * grade + shift[2] + slow[2] + 0.3 * fade
            time.append(t + late)
            metres.append(far)
            speed.append(v + 0.03 * dice.normal())
            height.append(200 + last)
            cadence.append(c + dice.normal())
            contact.append(isWalk ? nil : g + 3 * dice.normal())
            length.append(mm + 12 * dice.normal())
            ratio.append(isWalk ? nil : vr + 0.15 * dice.normal())
            bounce.append(isWalk ? nil : mm * vr / 100)
            balance.append(isWalk ? nil : 50.3 + shift[3] + slow[3] + 0.4 * dice.normal())
            heart.append(beat)
        }
        var out = [ActivityStream(channel: "time", samples: time), ActivityStream(channel: "distance", samples: metres), ActivityStream(channel: "speed", samples: speed),
                   ActivityStream(channel: "altitude", samples: height), ActivityStream(channel: "cadence", samples: cadence), ActivityStream(channel: "heart_rate", samples: heart)]
        if !wristOnly {
            out += [ActivityStream(channel: "gct", samples: contact), ActivityStream(channel: "step_length", samples: length),
                    ActivityStream(channel: "vertical_ratio", samples: ratio), ActivityStream(channel: "vertical_oscillation", samples: bounce)]
            if strap { out.append(ActivityStream(channel: "gct_balance", samples: balance)) }
        }
        return (out, far)
    }

    func data(_ seed: UInt64, id: String = "x", sport: String = "run", at: String = "2026-12-01T09:00:00+00:00", day: Double = 1) -> RunFormData {
        let made = streams(seed, day: day)
        return RunFormData(run: FormRun(id: id, sport: sport, startedAt: at, distanceM: made.metres), streams: made.streams, hasBeats: strap)
    }

    func digest(_ seed: UInt64, id: String, at: String = "2026-11-01T09:00:00+00:00") -> RunFormDigest {
        let d = data(seed, id: id, at: at)
        return RunForm.digest(d.run!, d.streams)
    }
}

private func stream(_ name: String, _ v: [Double?]) -> ActivityStream { ActivityStream(channel: name, samples: v) }

@Suite("Running form: what is read")
struct RunFormTests {
    @Test("standing, a pause and walking are in no average, and are said")
    func leftOut() throws {
        var r = MadeUpRunner()
        r.walks = 1_200..<1_500
        r.pause = (2_400, 240)
        let form = try #require(RunForm.build(r.data(1)))
        #expect(abs(form.walking - 300) <= 20)
        #expect(abs(form.standing - 240) <= 20)
        #expect(abs(form.running - 3_300) <= 40)
        #expect(try #require(form.mean(.cadence)) > 165)
        #expect(form.leftOut?.contains("walking") == true && form.leftOut?.contains("paused") == true)
        let page = RunFormPage.build(form, nil)
        #expect(page.moment(at: 1_350).facts == "Walking")
        #expect(page.moment(at: 1_350)[.cadence] == nil)
        #expect(page.moment(at: 2_500).facts == "Paused")
        #expect(page.moment(at: 600)[.contact]?.hasSuffix("ms") == true)
        // No line is drawn across either.
        let line = try #require(page.lines.first { $0.measure == .cadence })
        #expect(Set(line.points.map(\.run)).count == 3)
        #expect(!line.points.contains { (1_260...1_440).contains($0.t) || (2_420...2_620).contains($0.t) })
    }

    @Test("a wrist watch without contact time or balance says so, never zero")
    func wrist() throws {
        var r = MadeUpRunner()
        (r.wristOnly, r.strap) = (true, false)
        let page = RunFormPage.build(try #require(RunForm.build(r.data(2))), nil)
        let contact = try #require(page.usualRows.first { $0.measure == .contact })
        #expect(contact.value == nil && contact.dot == nil && contact.words == "Not recorded by the watch.")
        #expect(page.usualRows.first { $0.measure == .balance }?.words.contains("strap") == true)
        #expect(page.measures == [.cadence] && page.lines.count == 1)
        #expect(page.late[.contact].state == .notRecorded)
        #expect(page.slopes(.balance).isEmpty)
        // A zero from the watch is not a contact time.
        var d = r.data(2)
        d.streams.append(stream("gct", d.streams[0].samples.map { _ in 0 }))
        #expect(RunForm.build(d)?.recorded.contains(.contact) == false)
    }

    @Test("nothing to read, no run, wrong lengths and broken values are no form, or leave the rest whole")
    func broken() throws {
        let good = MadeUpRunner().data(3)
        #expect(RunForm.build(RunFormData(run: nil)) == nil)
        #expect(RunForm.build(RunFormData(run: good.run)) == nil)
        #expect(RunForm.build(RunFormData(run: good.run, streams: [stream("time", [0]), stream("cadence", [170])])) == nil)
        #expect(RunForm.build(RunFormData(run: good.run, streams: good.streams.filter { ["time", "distance", "speed", "heart_rate"].contains($0.channel) })) == nil)
        var short = good
        let i = try #require(short.streams.firstIndex { $0.channel == "gct" })
        short.streams[i].samples.removeLast(5)
        #expect(RunForm.build(short)?.recorded.contains(.contact) == false)
        #expect(RunForm.build(short)?.recorded.contains(.cadence) == true)
        var odd = good
        odd.streams[i].samples[100] = .nan
        odd.streams[i].samples[101] = 9_999
        odd.streams[0].samples[50] = nil
        odd.streams[0].samples[60] = 2
        let a = try #require(RunForm.build(good)?.mean(.contact)), b = try #require(RunForm.build(odd)?.mean(.contact))
        #expect(abs(a - b) < 0.5)
        // Neither speed nor distance: nothing can be set beside anything.
        #expect(RunForm.build(RunFormData(run: good.run, streams: good.streams.filter { $0.channel != "speed" && $0.channel != "distance" })) == nil)
        // Distance alone will do.
        #expect(RunForm.build(RunFormData(run: good.run, streams: good.streams.filter { $0.channel != "speed" })) != nil)
    }

    @Test("a strap put on half way is said")
    func coverage() throws {
        var d = MadeUpRunner().data(4)
        let i = try #require(d.streams.firstIndex { $0.channel == "gct" })
        for k in 0..<1_800 { d.streams[i].samples[k] = nil }
        #expect(RunForm.build(d)?.coverage(.contact) == "Recorded for 30 min of 60 min running.")
        #expect(RunForm.build(d)?.coverage(.cadence) == nil)
    }

    @Test("what the athlete said of the heart rate wins; beats or balance mean a strap; else it is not known")
    func heart() {
        func from(_ beats: Bool, _ said: String?, balance: Bool = false) -> HeartSource {
            RunForm.heartFrom(RunFormData(run: nil, streams: balance ? [stream("gct_balance", [50])] : [], hasBeats: beats, hrSource: said))
        }
        #expect(from(true, nil).isStrap && from(false, nil, balance: true).isStrap && from(false, nil) == .probablyWrist)
        #expect(from(true, "wrist") == .other("wrist") && from(false, "chest_strap").isStrap && !from(true, "arm_band").isStrap)
    }

    @Test("miles give inches and miles, kilometres metres and centimetres")
    func units() throws {
        let form = try #require(RunForm.build(MadeUpRunner().data(5)))
        DistanceUnit.$override.withValue(.km) {
            #expect(FormMeasure.step.word(1_120) == "1.12 m" && FormMeasure.step.change(-20) == "2 cm shorter")
            #expect(FormMeasure.bounce.word(84) == "8.4 cm" && RunFormUsual.range(.contact, 232, 246) == "232 to 246 ms")
            #expect(RunFormUsual.range(.ratio, 7.9, 8.4) == "7.9 to 8.4%")
            #expect(RunFormPage.build(form, nil).moment(at: 900).place.contains("km"))
        }
        DistanceUnit.$override.withValue(.mi) {
            #expect(FormMeasure.step.word(1_120) == "44.1 in" && FormMeasure.step.change(20) == "0.8 in longer")
            #expect(FormMeasure.bounce.word(84) == "3.3 in")
            #expect(RunFormPage.build(form, nil).moment(at: 900).place.contains("mi"))
        }
    }

    @Test("no words judge, and none names a number to aim for")
    func words() {
        let all = FormMeasure.allCases.flatMap { [$0.plain, $0.title, $0.change(9), $0.change(-9)] } + [RunFormLate.how, RunFormLate.notEnough]
        for w in all {
            for bad in ["good", "bad", "better", "worse", "ideal", "optimal", "180", "score", "efficient", "injur", "should"] { #expect(!w.lowercased().contains(bad), "\(w)") }
        }
    }
}

@Suite("Running form: fresh and tired")
struct RunFormLateTests {
    private func count(_ r: MadeUpRunner, _ runs: Int, _ is: (RunFormLate) -> Bool) -> Int {
        (0..<runs).reduce(0) { n, s in n + (RunFormLate.build(r.data(UInt64(s) &* 7_919 &+ 17)).map(`is`) == true ? 1 : 0) }
    }

    @Test("a run that did not change is seldom said to have")
    func quiet() {
        let changed: (RunFormLate) -> Bool = { $0.line != nil }
        #expect(count(MadeUpRunner(step: 2), 100, changed) <= 10)
        #expect(count(MadeUpRunner(seconds: 7_200, step: 2, hills: 0.09), 60, changed) <= 6)
        // Twice as unsteady a runner.
        #expect(count(MadeUpRunner(step: 2, wander: 2), 60, changed) <= 6)
    }

    @Test("a tired end of a long run is mostly seen, and in the right direction")
    func tired() throws {
        let r = MadeUpRunner(seconds: 10_800, step: 3, hills: 0.05, tired: 1)
        #expect(count(r, 40) { $0.contact.state == .changed && $0.contact.by! > 0 } >= 28)
        #expect(count(r, 40) { $0.cadence.state == .changed && $0.cadence.by! > 0 } == 0)
        let late = try #require(RunFormLate.build(MadeUpRunner(seconds: 10_800, step: 2, tired: 2, wander: 0.5).data(9)))
        #expect(late.line?.hasPrefix("Late in this run: ") == true && late.line?.contains("on the ground") == true && late.line?.contains("steps a minute fewer") == true)
        #expect(late[.heart].state == .changed && late.contact.hasEnough && late.cadence.hasEnough)
    }

    @Test("without a sign of a strap the heart rate is left out, and it says why")
    func noStrap() throws {
        var r = MadeUpRunner(seconds: 7_200, step: 2)
        r.strap = false
        let late = try #require(RunFormLate.build(r.data(3)))
        #expect(late[.heart].state == .noStrap && late.words(late[.heart]).contains("probably from the wrist"))
        #expect(late.contact.hasEnough)
    }

    @Test("a short run, and one that starts up and ends down, are not compared")
    func tooLittle() throws {
        let short = try #require(RunFormLate.build(MadeUpRunner(seconds: 1_800).data(1)))
        #expect(short.isTooShort && !short.contact.hasEnough && short.line == nil && short.headline.hasPrefix("Too short"))
        var d = MadeUpRunner(seconds: 5_400, step: 2).data(1)
        let i = try #require(d.streams.firstIndex { $0.channel == "altitude" }), far = try #require(d.streams.first { $0.channel == "distance" }).samples.compactMap { $0 }
        let top = far.last! / 2
        d.streams[i].samples = far.map { 100 + 0.08 * ($0 < top ? $0 : 2 * top - $0) }
        let hill = try #require(RunFormLate.build(d))
        #expect(!hill.isTooShort && hill.contact.state == .tooFew && hill.line == nil)
        let page = RunFormPage.build(try #require(RunForm.build(d)), nil)
        #expect(hill.headline == RunFormLate.notEnough && page.lateRows.isEmpty)
        // Without a height there is no slope to be alike.
        d.streams.remove(at: i)
        #expect(RunFormLate.build(d)?.contact.state == .tooFew)
    }
}

@Suite("Running form: beside the usual")
struct RunFormUsualTests {
    private func history(_ r: MadeUpRunner, _ n: Int, from seed: UInt64 = 100) -> RunFormHistory {
        RunFormHistory(digests: (0..<n).map { r.digest(seed + UInt64($0), id: "\($0)", at: String(format: "2026-10-%02dT09:00:00+00:00", $0 + 1)) })
    }

    @Test("faster on another hill is not another form")
    func likeForLike() throws {
        // The others were run slower and on the flat; only the seconds they share count.
        let others = history(MadeUpRunner(step: 2, easy: 2.75), 12)
        var off = 0
        for s in 0..<30 {
            let u = RunFormUsual(try #require(RunForm.build(MadeUpRunner(step: 2, hills: 0.03, easy: 3.05).data(UInt64(s) + 900))), others)
            if let c = u.usual(.contact), !c.isUsual { off += 1 }
        }
        #expect(off <= 7)
    }

    @Test("few runs have no usual; a changed form is said in units, with the direction")
    func rows() throws {
        let r = MadeUpRunner(step: 2), form = try #require(RunForm.build(r.data(7)))
        #expect(RunFormUsual(form, history(r, 3)).row(.contact).usual == nil)
        #expect(RunFormUsual(form, history(r, 3)).row(.contact).words.hasPrefix("Too few runs"))
        var d = r.data(7)
        let i = try #require(d.streams.firstIndex { $0.channel == "gct" })
        d.streams[i].samples = d.streams[i].samples.map { $0.map { $0 + 30 } }
        let row = RunFormUsual(try #require(RunForm.build(d)), history(r, 12)).row(.contact)
        #expect(row.usual?.isUsual == false && row.words.hasSuffix(" ms longer than usual") && row.range?.hasPrefix("Usually ") == true)
    }

    @Test("contact time from the wrist is never set beside a strap's")
    func sensors() throws {
        let strap = MadeUpRunner(step: 2)
        var wrist = strap
        wrist.strap = false
        let u = RunFormUsual(try #require(RunForm.build(wrist.data(3))), history(strap, 12))
        #expect(u.usual(.contact) == nil && u.usual(.cadence) != nil)
        #expect(u.sensorNote(.contact) != nil && u.sensorNote(.cadence) == nil)
    }

    @Test("a run is not its own usual, and one that was not read is said")
    func own() throws {
        let r = MadeUpRunner(step: 2), form = try #require(RunForm.build(r.data(7, id: "3")))
        var h = history(r, 12)
        h.isPartial = true
        let u = RunFormUsual(form, h)
        #expect(u.usual(.cadence)?.runs == 11)
        #expect(u.basis.hasPrefix("Beside your 11 road and track runs") && u.basis.hasSuffix("Some could not be read just now."))
    }

    @Test("a chart goes from slow to fast with the usual around it")
    func chart() throws {
        let r = MadeUpRunner(step: 2, hills: 0.06), page = RunFormPage.build(try #require(RunForm.build(r.data(7))), history(r, 12))
        let c = try #require(page.chart(.contact, .flat))
        #expect(c.points.map(\.speed) == c.points.map(\.speed).sorted() && c.hasUsual && (2...5).contains(c.ticks.count))
        #expect(c.points.allSatisfy { p in p.low == nil || p.low! < p.high! && c.values.contains(p.low!) && c.values.contains(p.high!) })
        #expect(page.slopesDrawn(.contact) == [.flat, .up, .down])
    }

    @Test("a digest is a few kilobytes and says the same after it was kept")
    func digest() throws {
        let d = MadeUpRunner(seconds: 21_600, step: 2, hills: 0.12).digest(5, id: "x"), data = try JSONEncoder().encode(d)
        #expect(data.count < 40_000)
        #expect(try JSONDecoder().decode(RunFormDigest.self, from: data) == d)
    }

    @Test("over the months: one speed, one way of measuring, and a shift is seen")
    func months() throws {
        let r = MadeUpRunner(step: 2)
        var all = history(r, 14).digests
        for i in all.indices where i > 9 {
            all[i].startedAt = "2026-12-\(i)T09:00:00+00:00"
            for c in all[i].cells.indices { all[i].cells[c].means["gct"]?.m += 40 }
        }
        var wrist = r
        wrist.strap = false
        all.append(wrist.digest(77, id: "w"))
        let speed = try #require(FormTrend.easySpeed(all))
        #expect(abs(speed - 2.9) < 0.3)
        let t = try #require(FormTrend.build(.contact, all, at: speed, timeZone: utc))
        #expect(t.points.count == 14 && t.points.map(\.day) == t.points.map(\.day).sorted())
        #expect(t.headline.hasPrefix("Last 4 weeks 2") && t.headline.contains("Before that"))
        #expect(FormTrend.build(.contact, Array(all.prefix(3)), at: speed, timeZone: utc) == nil)
    }

    @Test("the demo has a form for the trail run and says what a plain watch lacks")
    func demo() async throws {
        let reads = FixtureReads()
        func page(_ id: String) async throws -> RunFormPage {
            let data = try #require(await reads.runForm(id: id)).value
            let form = try #require(RunForm.build(data))
            return RunFormPage.build(form, await reads.earlierRunForms(sports: RunFormUsual.sports(form.run.sport), before: form.run.startedAt, limit: 20) { RunForm.digest($0, $1) })
        }
        let trail = try await page("a-trail")
        #expect(trail.late.contact.state == .changed && trail.late.contact.by! > 0)
        #expect(trail.cardRows.allSatisfy { $0.value != nil && $0.dot != nil } && !trail.ground.isEmpty)
        let indoor = try await page("a-tread")
        #expect(indoor.usualRows.first { $0.measure == .contact }?.value == nil && indoor.ground.isEmpty)
        #expect(try #require(await reads.runForm(id: "a-hike")).value.run == nil)
    }

    @Test("a six-hour run is quick")
    func quick() throws {
        let data = MadeUpRunner(seconds: 21_600, step: 2, hills: 0.12).data(5), clock = ContinuousClock()
        let took = clock.measure { _ = RunForm.build(data).map { RunFormPage.build($0, nil) } }
        print("six hours: \(took)")
        #expect(took < .seconds(5))
    }
}
