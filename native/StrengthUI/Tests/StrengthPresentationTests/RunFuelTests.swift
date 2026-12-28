import Foundation
import StrengthReads
import Testing
@testable import StrengthPresentation

private let gel = FuelProduct(id: "gel", label: "Gel", carbsG: 25, sodiumMg: 50)
private let chew = FuelProduct(id: "chew", label: "Chew", carbsG: 25)
private let bottle = FuelProduct(id: "bottle", label: "Bottle", carbsG: 40, fluidMl: 500)
private let water = FuelProduct(id: "water", label: "Water", carbsG: 0, fluidMl: 500)
private let run = FuelSubject(id: "run", seconds: 7_200)
private let readAt = Date(timeIntervalSince1970: 1_000)

private func read(_ note: FuelNote? = nil, _ status: String? = nil) -> Cached<RunFuel>? {
    Cached(value: RunFuel(note: note, promptStatus: status), fetchedAt: readAt, stale: nil)
}
private func write(_ id: String, _ said: [String: Int?], taps: [FuelTap] = []) -> RunFuelWrite {
    RunFuelWrite(id: id, activityId: "run", said: said, taps: taps)
}
private func book(_ answers: (RunFuelWrite, FuelLocal.State)...) -> FuelBook { FuelBook(answers: answers.map { FuelLocal(write: $0.0, state: $0.1) }) }
private func now(_ note: FuelNote? = nil, _ status: String? = nil, _ book: FuelBook = FuelBook()) -> FuelNow { FuelNow(run, read: read(note, status), book: book) }
private func said(_ d: FuelDraft) -> [String: Int?]? { d.save(id: "new", known: [])?.write.said }

@Suite("Fuel on a run")
struct RunFuelTests {
    @Test("a rate is the server's: ties, hours rounded first, and no time at all")
    func rates() {
        // Each checked against round(amount / (seconds / 3600.0), places) in Postgres.
        for (amount, seconds, tenth, whole) in [
            (180, 9_100, 71.2, 71.0), (40, 12_800, 11.2, 11), (80, 12_800, 22.5, 22), (120, 12_800, 33.7, 34), (130, 4_992, 93.7, 94),
            (4, 6_400, 2.3, 2), (4, 9_600, 1.5, 2), (112, 38_400, 10.5, 11), (4, 128, 112.5, 112), (1_500, 9_100, 593.4, 593), (0, 7_200, 0, 0),
        ] {
            #expect(FuelRate.perHour(amount, seconds: seconds, places: 1) == tenth, "\(amount) over \(seconds)")
            #expect(FuelRate.perHour(amount, seconds: seconds, places: 0) == whole, "\(amount) over \(seconds)")
        }
        #expect(FuelRate.perHour(50, seconds: 0, places: 1) == nil)
    }

    @Test("only a run has fuel, over moving time, or elapsed when there is no other")
    func subject() {
        func activity(_ sport: String, _ moving: Double?) -> Activity { Activity(id: "a", sport: sport, startedAt: "", elapsedS: 7_300, movingS: moving) }
        #expect(FuelSubject(activity("trail_run", 7_200)) == FuelSubject(id: "a", seconds: 7_200))
        #expect(FuelSubject(activity("run", nil)) == FuelSubject(id: "a", seconds: 7_300, isMoving: false))
        #expect(FuelSubject(activity("run", nil))?.basis == "Per hour of elapsed time, 2:01:40")
        for sport in ["ski", "walk", "hike", "strength"] { #expect(FuelSubject(activity(sport, 7_200)) == nil) }
    }

    @Test("taps add up, with the rate as they go")
    func taps() {
        var d = FuelDraft(run, now())
        #expect(!d.canSave && FuelField.taken.allSatisfy { d.total($0) == nil && d.rate($0) == nil })
        for _ in 0..<3 { d.add(gel) }
        for _ in 0..<2 { d.add(bottle) }
        #expect(d.count("gel") == 3 && d.amount(.carbs) == "155 g" && d.rate(.carbs) == "77.5 g/h")
        #expect(d.amount(.fluid) == "1,000 ml" && d.rate(.fluid) == "500 ml/h" && d.total(.sodium) == 150)
        d.remove("gel")
        d.typed[.carbs] = " 10 "
        #expect(d.total(.carbs) == 140 && d.count("gel") == 2)
        d.remove("gel"); d.remove("gel"); d.remove("gel")
        // No gel left: no product here says anything about sodium.
        #expect(d.count("gel") == 0 && d.total(.sodium) == nil && d.total(.carbs) == 90)
    }

    @Test("nothing taken is zero and an answer; not said is neither")
    func nothing() {
        var d = FuelDraft(run, now(nil, "due"))
        d.add(gel)
        d.typed[.fluid] = "200"
        d.setNothing(true)
        #expect(d.taps.isEmpty && d.typed.isEmpty)
        #expect(said(d) == ["carbs_g": 0, "fluid_ml": 0, "sodium_mg": 0] && d.save(id: "x", known: [])?.skipsAsk == false)
        d.add(gel)
        #expect(!d.tookNothing && said(d) == ["carbs_g": 25, "sodium_mg": 50])
        d.setNothing(true)
        d.typed[.carbs] = "5"
        #expect(!d.tookNothing && said(d) == ["carbs_g": 5])

        let zero = FuelNote(annotationId: "n", carbsG: 0, carbsGPerH: 0, fluidMl: 0, fluidMlPerH: 0, sodiumMg: 0, sodiumMgPerH: 0)
        #expect(FuelCard(now(zero), run).nothing == "Nothing taken" && FuelCard(now(zero), run).rows.isEmpty)
        #expect(FuelDraft(run, now(zero)).tookNothing)
        // No carbs alone does not say that nothing was drunk.
        #expect(FuelCard(now(FuelNote(annotationId: "n", carbsG: 0, carbsGPerH: 0)), run).nothing == nil)
        #expect(FuelCard(now(), run).rows.isEmpty && FuelCard(now(), run).nothing == nil && FuelCard(now(), run).action == "Add what you took")
        #expect(FuelCard(now(), run).isQuiet && !FuelCard(now(nil, "due"), run).isQuiet && !FuelCard(now(zero), run).isQuiet)
        // Water is an answer about carbs as well: none.
        var w = FuelDraft(run, now())
        w.add(water)
        #expect(said(w) == ["carbs_g": 0, "fluid_ml": 500])
    }

    @Test("a revision names only what changed, so nothing written elsewhere is written back")
    func revision() {
        let note = FuelNote(annotationId: "n", carbsG: 75, carbsGPerH: 37.5, fluidMl: 500, fluidMlPerH: 250, sodiumMg: 300, sodiumMgPerH: 150, giSymptoms: 1)
        var d = FuelDraft(run, now(note))
        #expect(d.typed == [.carbs: "75", .fluid: "500", .sodium: "300"] && d.gut == 1 && !d.canSave)
        d.add(FuelProduct(id: "c", label: "Chew", carbsG: 5))
        #expect(said(d) == ["carbs_g": 80])
        d.gut = nil
        d.typed[.fluid] = ""
        #expect(said(d) == ["carbs_g": 80, "fluid_ml": nil, "gi_symptoms": nil])
        // Back to where it was: nothing to save.
        d.remove("c"); d.gut = 1; d.typed[.fluid] = "500"
        #expect(said(d) == nil)
    }

    @Test("the counts come back only while they are this answer's own")
    func counts() {
        let three = [FuelTap(product: gel, count: 3)]
        let mine = write("w", ["carbs_g": 80, "sodium_mg": 150], taps: three)
        let landed = FuelNote(annotationId: "w", carbsG: 80, carbsGPerH: 40, sodiumMg: 150, sodiumMgPerH: 75)
        let before = readAt.addingTimeInterval(-10), after = readAt.addingTimeInterval(10)
        let d = FuelDraft(run, now(landed, nil, book((mine, .sent(before)))))
        #expect(d.count("gel") == 3 && d.typed == [.carbs: "5"] && d.total(.carbs) == 80 && !d.canSave)
        // Somebody wrote since, from another device: totals, no counts.
        var other = landed
        other.annotationId = "elsewhere"
        #expect(now(other, nil, book((mine, .sent(before)))).taps.isEmpty)
        // Sent after this read: the read is the old one, and the answer stands.
        let sent = now(nil, "due", book((mine, .sent(after))))
        #expect(sent.amounts == [.carbs: 80, .sodium: 150] && sent.taps == three && !sent.isWaiting && !sent.isAsked)
    }

    @Test("changing a product leaves what was counted before alone")
    func productEdits() {
        let old = write("w", ["carbs_g": 75], taps: [FuelTap(product: chew, count: 3)])
        let bigger = FuelProduct(id: "chew-2", label: "Chew", carbsG: 40)
        var b = book((old, .waiting))
        b.retired = ["chew"]
        b.added = [.init(product: bigger, at: nil)]
        #expect(now(nil, nil, b).amounts[.carbs] == 75)
        let d = FuelDraft(run, now(nil, nil, b))
        let shelf = FuelShelf(read: Cached(value: [chew], fetchedAt: readAt, stale: nil), book: b, starters: [])
        #expect(shelf.products == [bigger] && shelf.shown(d) == [bigger, chew] && d.total(.carbs) == 75)
        // Changed while the sheet is open, the count moves to the new one.
        var open = FuelDraft(run, now())
        open.add(chew); open.add(chew)
        open.swap("chew", for: bigger)
        #expect(open.total(.carbs) == 80 && open.count("chew-2") == 2)
    }

    @Test("offline: it shows at once, says it waits, and later answers build on it")
    func waiting() {
        let first = write("w1", ["carbs_g": 80, "fluid_ml": 500]), second = write("w2", ["fluid_ml": nil, "gi_symptoms": 2])
        let n = FuelNow(run, read: nil, book: book((first, .waiting), (second, .waiting)))
        #expect(n.amounts == [.carbs: 80, .gut: 2] && n.isWaiting)
        let card = FuelCard(n, run)
        #expect(card.waiting == FuelCard.waits && card.problem == nil && card.stomach == "Moderate gut trouble")
        #expect(card.rows == [.init(name: "Carbs", figure: "40 g/h", total: "80 g total", spoken: "Carbs, 40 g per hour, 80 g in total")])
        // Never read, nothing said here: that is not "nothing entered".
        #expect(FuelCard(FuelNow(run, read: nil, book: FuelBook()), run).problem?.contains("could not be read") == true)
        // Another run's answer is not this one's.
        #expect(!FuelNow(FuelSubject(id: "b", seconds: 1), read: read(), book: book((first, .waiting))).isSaid)
    }

    @Test("a refused answer is said, is not shown as true, and opens to be put right")
    func refused() {
        let note = FuelNote(annotationId: "n", carbsG: 50, carbsGPerH: 25)
        let bad = write("bad", ["carbs_g": 75], taps: [FuelTap(product: chew, count: 3)])
        let n = now(note, "answered", book((bad, .refused("no"))))
        let card = FuelCard(n, run)
        #expect(card.problem == "Your last answer was not saved: no" && card.rows.first?.figure == "25 g/h" && card.waiting == nil)
        var d = FuelDraft(run, n)
        #expect(d.count("chew") == 3 && d.save(id: "x", known: [])?.replaces == ["bad"] && said(d) == ["carbs_g": 75])
        // Taken back to what stands: still sent, so that the refused one cannot be.
        d.remove("chew")
        #expect(d.total(.carbs) == 50)
        #expect(d.save(id: "x", known: [])?.write.said == ["carbs_g": 50])
    }

    @Test("asked once: an answer without carbs or stomach stops the asking")
    func asking() {
        #expect(now(nil, "due").isAsked && !now(nil, "skipped").isAsked && !now(nil, "not_asked").isAsked && !now().isAsked)
        #expect(!now(nil, "due", FuelBook(skipped: ["run"])).isAsked)
        var d = FuelDraft(run, now(nil, "due"))
        d.typed[.fluid] = "500"
        #expect(said(d) == ["fluid_ml": 500] && d.save(id: "x", known: [])?.skipsAsk == true)
        d.gut = 0
        #expect(d.save(id: "x", known: [])?.skipsAsk == false)
    }

    @Test("what was typed must be a whole number the server takes")
    func typed() {
        var d = FuelDraft(run, now())
        for bad in ["1.5", "-3", "lots", "1234567", "٣"] {
            d.typed[.sodium] = bad
            #expect(d.problem == "Sodium: type a whole number of mg." && !d.canSave)
        }
        d.typed = [.carbs: "4990"]
        #expect(d.problem == nil)
        d.add(gel)
        #expect(d.problem == "Carbs: 5,000 g is the most one run can hold.")
    }

    @Test("starters only when there are none, and only a used one is kept")
    func shelf() {
        let starters = FuelProduct.starters { UUID().uuidString }
        #expect(starters.map(\.holds) == ["25 g", "40 g · 500 ml", "500 ml"])
        let none = Cached(value: [FuelProduct](), fetchedAt: readAt, stale: nil)
        let empty = FuelShelf(read: none, book: FuelBook(), starters: starters)
        #expect(empty.products == starters && empty.known.isEmpty)
        #expect(FuelShelf(read: nil, book: FuelBook(), starters: starters).products.isEmpty)
        var d = FuelDraft(run, now())
        d.add(starters[0])
        #expect(d.save(id: "x", known: empty.known)?.newProducts == [starters[0]])
        #expect(d.save(id: "x", known: [starters[0].id])?.newProducts == [])
        // Added here and not read back: waiting, or put away elsewhere since.
        let old = FuelBook(added: [.init(product: gel, at: readAt.addingTimeInterval(-1)), .init(product: bottle, at: nil), .init(product: water, at: readAt.addingTimeInterval(1))])
        #expect(FuelShelf(read: none, book: old, starters: starters).products == [bottle, water])
        #expect(FuelShelf(read: none, book: FuelBook(refused: "no"), starters: []).problem == "A change to your products was not saved: no")
    }

    @Test("a product as typed")
    func productDraft() {
        var p = FuelProductDraft()
        #expect(p.problem == "Give it a name.")
        p.label = "  Bottle "
        #expect(p.problem == "Say what one holds: carbs, fluid or sodium.")
        p.carbs = "0"
        #expect(p.problem == "Say what one holds: carbs, fluid or sodium.")
        p.fluid = "500"
        #expect(p.product(id: "x") == FuelProduct(id: "x", label: "Bottle", carbsG: 0, fluidMl: 500))
        #expect(FuelProductDraft(water).product(id: "water") == water)
        p.carbs = "201"
        #expect(p.problem == "Carbs: a whole number up to 200." && p.product(id: "x") == nil)
        p.carbs = ""
        p.label = String(repeating: "a", count: 41)
        #expect(p.problem == "Keep the name to 40 characters.")
        p.label = "a\nb"
        #expect(p.problem == "Keep the name to one line of plain text.")
    }

    @Test("long runs: the server's rates, unknown left off the chart, this phone's answers laid on")
    func history() {
        let h = FuelHistory(FixtureReads.fuelHistory, book: FuelBook(answers: [FuelLocal(
            write: RunFuelWrite(id: "w", activityId: "f-3", said: ["carbs_g": 100]), state: .waiting)]), readAt: readAt, today: "2026-12-28")
        #expect(h.rows.map(\.figure) == ["71.2 g/h", "53.6 g/h", "48 g/h", "80 g/h", "No carbs", "37.5 g/h"])
        #expect(h.points.count == 6 && h.points[3] == .init(id: "f-4", hours: 3, carbs: 80, hadTrouble: true))
        #expect(h.rows[3].length == "3:00:00 · race" && h.rows[4].stomach == nil && h.rows[1].stomach == "No gut trouble")
        let server = FuelHistory(FixtureReads.fuelHistory, book: FuelBook(), readAt: readAt, today: "2026-12-28")
        #expect(server.rows[2].figure == "Not said" && server.points.count == 5 && server.summary == "5 of 6 runs say how many carbs you took")
    }

    @Test("Today asks about a long run of today or yesterday, once, after everything else")
    func today() {
        func due(_ day: String, _ status: String = "due") -> Cached<[FuelRun]>? {
            Cached(value: [FuelRun(id: "run", localDate: day, durationS: 7_200, promptStatus: status)], fetchedAt: readAt, stale: nil)
        }
        let today = "2026-12-28"
        #expect(FuelHistory.toAsk(due("2026-12-27"), book: FuelBook(), today: today)?.id == "run")
        #expect(FuelHistory.toAsk(due("2026-12-26"), book: FuelBook(), today: today) == nil)
        #expect(FuelHistory.toAsk(due(today, "answered"), book: FuelBook(), today: today) == nil)
        #expect(FuelHistory.toAsk(due(today), book: FuelBook(skipped: ["run"]), today: today) == nil)
        #expect(FuelHistory.toAsk(due(today), book: book((write("w", ["carbs_g": 1]), .waiting)), today: today) == nil)

        var f = TodayFacts(today: today, isPlanFresh: true)
        f.fuelRun = due("2026-12-27")?.value.first
        let line = TodayLine.decide(f)
        #expect(line?.what == "What did you take on your long run?" && line?.why == "Yesterday, 2:00:00. A few taps give your carbs per hour.")
        #expect(line?.actions == [.addFuel(run), .skipFuel("run")] && line?.canIgnore == true)
        #expect(TodayLine.decide(f, ignored: ["fuel:run"]) == nil)
        f.isRunRead = true
        f.missed = [.init(id: "d", title: "Lower B", date: "2026-12-27")]
        #expect(TodayLine.decide(f)?.id == "missed:d")
    }
}
