import Testing
@testable import StrengthCore

private struct Row: EntryRow {
    var id: String
    var exerciseId: String
    var exerciseName: String
    var sets = 3.0
    var supersetGroup: Int?
    var setType: String?
    var section: String?

    init(_ id: String, group: Int? = nil, section: String? = nil) {
        (self.id, exerciseId, exerciseName, supersetGroup, self.section) = (id, id, id, group, section)
    }

    init(declared d: DeclaredBracket) { self.init(d.id, group: d.supersetGroup, section: d.section) }
}

private func lift(_ id: String, group: Int? = nil, section: String? = nil) -> ExerciseEntry<Row> {
    ExerciseEntry(key: id, exerciseId: id, name: id, brackets: [Row(id, group: group, section: section)])
}

private func order(_ planned: [ExerciseEntry<Row>], shown: [String]? = nil, done: Set<String> = []) -> LiftOrder<Row> {
    LiftOrder(planned, shown: shown ?? planned.map(\.key), finished: done)
}

private let day = [lift("squat"), lift("bench"), lift("dip"), lift("row")]
/// A lift, a superset, a lift.
private let paired = [lift("squat"), lift("rdl", group: 1), lift("pull", group: 1), lift("row")]

@Suite("The order of what is left")
struct LiftOrderTests {
    @Test("a lift moves one place, and not past the ends")
    func arrows() {
        #expect(order(day).moved("squat", .down) == ["bench", "squat", "dip", "row"])
        #expect(order(day).moved("row", .up) == ["squat", "bench", "row", "dip"])
        #expect(order(day).moved("squat", .up) == nil)
        #expect(order(day).moved("row", .down) == nil)
        #expect(order(day).moved("nothing", .down) == nil)
    }

    @Test("a superset moves whole, from either of its lifts, and is passed whole")
    func supersets() {
        for key in ["rdl", "pull"] {
            #expect(order(paired).moved(key, .up) == ["rdl", "pull", "squat", "row"])
            #expect(order(paired).moved(key, .down) == ["squat", "row", "rdl", "pull"])
        }
        #expect(order(paired).moved("squat", .down) == ["rdl", "pull", "squat", "row"])
        #expect(order(paired).moved(from: 2, to: 0) == ["row", "squat", "rdl", "pull"])
    }

    @Test("a done lift keeps its place while the others change around it")
    func done() {
        let o = order(day, done: ["squat", "dip"])
        #expect(o.moved("row", .up) == ["squat", "row", "dip", "bench"])
        #expect(o.moved("bench", .up) == nil)
        #expect(o.moved("squat", .down) == nil)
        #expect(o.moved(from: 0, to: 3) == nil)
        // Dropped on a done lift.
        #expect(o.moved(from: 3, to: 0) == ["squat", "row", "dip", "bench"])
        #expect(o.moved(from: 1, to: 2) == nil)
        #expect(o.current == ["bench"])
        // Half a superset done: there is still work in it, so it moves.
        #expect(order(paired, done: ["rdl"]).isDone == [false, false, false])
        #expect(order(paired, done: ["rdl", "pull"]).isDone == [false, true, false])
        #expect(!order(day, done: ["squat", "dip", "row"]).canReorder)
    }

    @Test("dragged further, the lifts between close up")
    func drag() {
        #expect(order(day).moved(from: 0, to: 3) == ["bench", "dip", "row", "squat"])
        #expect(order(day).moved(from: 3, to: 1) == ["squat", "row", "bench", "dip"])
        #expect(order(day).moved(from: 2, to: 2) == nil)
        #expect(order(day).moved(from: 9, to: 0) == nil)
    }

    @Test("two supersets of one letter are never joined; an arrow goes on to the next place that is allowed")
    func runsStayApart() {
        let planned = [lift("a", group: 1), lift("b", group: 1), lift("mid"), lift("c", group: 1), lift("d", group: 1), lift("end")]
        #expect(order(planned).moved("mid", .up) == nil)
        #expect(order(planned).moved("mid", .down) == nil)
        // One place down would join them, and two; the end would not.
        #expect(order(planned).moved("a", .down) == ["mid", "c", "d", "end", "a", "b"])
        #expect(order(planned).moved("end", .up) == ["a", "b", "mid", "end", "c", "d"])
        let abs = [lift("x"), lift("a", section: "Abs"), lift("mid"), lift("b", section: "Abs"), lift("y")]
        #expect(order(abs).moved("mid", .down) == nil)
        // Put off, the lift that keeps them apart stays, and one further on is brought up.
        #expect(order(abs).puttingOff("mid", later: [])?.keys == ["x", "a", "y", "mid", "b"])
    }

    @Test("a section is only a heading: its lifts move one by one, and out of it")
    func sections() {
        let planned = [lift("main"), lift("crunch", section: "Abs"), lift("plank", section: "Abs")]
        #expect(order(planned).moved("main", .down) == ["crunch", "main", "plank"])
        #expect(order(planned).moved("plank", .up) == ["main", "plank", "crunch"])
    }

    @Test("a ramp whose rows disagree about their section is left alone")
    func mixedRamp() {
        var ramp = lift("squat")
        ramp.brackets.append(Row("squat2", section: "Abs"))
        let o = order([ramp, lift("bench")])
        #expect(!o.canReorder)
        #expect(o.moved("squat", .down) == nil)
        #expect(o.puttingOff("squat", later: []) == nil)
    }

    @Test("put off, a lift comes right after the next one")
    func putOff() {
        let one = order(day).puttingOff("squat", later: [])
        #expect(one == .init(keys: ["bench", "squat", "dip", "row"], next: "bench", later: ["squat"]))
        #expect(order(paired).puttingOff("squat", later: []) == .init(keys: ["rdl", "pull", "squat", "row"], next: "rdl", later: ["squat"]))
        #expect(order(paired).puttingOff("pull", later: [])?.keys == ["squat", "row", "rdl", "pull"])
        // Past a done lift.
        #expect(order(day, done: ["bench"]).puttingOff("squat", later: [])?.keys == ["dip", "bench", "squat", "row"])
        #expect(order(day, done: ["bench", "dip", "row"]).puttingOff("squat", later: []) == nil)
    }

    @Test("tapped again and again, it offers every lift before one comes back")
    func putOffRound() {
        var shown = day.map(\.key), at = "squat", later: Set<String> = [], seen = [at]
        for _ in 0..<3 {
            guard let p = order(day, shown: shown).puttingOff(at, later: later) else { break }
            (shown, at, later) = (p.keys, p.next, p.later)
            seen.append(at)
        }
        #expect(seen == ["squat", "bench", "dip", "row"])
        let again = order(day, shown: shown).puttingOff(at, later: later)
        #expect(again != nil && again?.next != at)
        #expect(again?.later == ["row"])
    }

    @Test("the last lift put off goes back to one still open, and nothing moves")
    func putOffLast() {
        #expect(order(day).puttingOff("row", later: []) == .init(keys: day.map(\.key), next: "squat", later: ["row"]))
    }

    @Test("a stand-in takes the place of its lift today; an added lift goes last")
    func standIns() {
        let saved = ["bench", "squat", "row"]
        let planned = ["squat", "extra:press", "bench", "row", "extra:curl"]
        #expect(SessionOrder.placing(["extra:press"], in: saved, planned: planned) == ["bench", "squat", "extra:press", "row"])
        // Moved since, it stays where it was put.
        let moved = ["extra:press", "bench", "squat", "row"]
        #expect(SessionOrder.placing(["extra:press"], in: moved, planned: planned) == moved)
        let entries = planned.map { lift($0) }
        #expect(SessionOrder.reconcileEntryOrder(entries, SessionOrder.placing(["extra:press"], in: saved, planned: planned)).map(\.key)
            == ["bench", "squat", "extra:press", "row", "extra:curl"])
    }

    @Test("any move is a permutation that keeps every superset together and every done lift in place, and is kept when read back")
    func everyMove() {
        let planned = [lift("a"), lift("b", group: 1), lift("c", group: 1), lift("d", section: "Abs"), lift("e", section: "Abs"), lift("f", group: 2), lift("g", group: 2)]
        for done in [[], ["a"], ["d"], ["b", "c"], ["a", "e"]] as [Set<String>] {
            let o = order(planned, done: done)
            for from in o.units.indices {
                for to in o.units.indices {
                    guard let keys = o.moved(from: from, to: to) else { continue }
                    #expect(keys.sorted() == planned.map(\.key).sorted())
                    let next = order(planned, shown: keys, done: done)
                    #expect(next.units.flatMap { $0.map(\.key) } == keys)
                    #expect(next.isDone.count == o.isDone.count)
                    for i in o.units.indices where o.isDone[i] { #expect(next.units[i] == o.units[i]) }
                }
            }
        }
    }

    @Test("what is said")
    func words() {
        #expect(SessionWords.moved(["Face Pull"], to: 2, of: 5) == "Face Pull, now 2 of 5")
        #expect(SessionWords.putOff(["Squat"], now: ["Deadlift", "Face Pull"]) == "Deadlift and Face Pull now, Squat later")
        #expect(SessionWords.together(["A", "B", "C"]) == "A, B and C")
    }
}
