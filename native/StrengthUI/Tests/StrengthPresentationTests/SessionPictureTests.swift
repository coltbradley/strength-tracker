import Foundation
import StrengthCore
import Testing
@testable import StrengthPresentation

@Suite struct SessionPictureTests {
    let start = Date(timeIntervalSince1970: 1_800_000_000)
    func set(_ ex: String, _ kg: Double, _ reps: Int, _ n: Double, type: SetType = .working, rpe: Double? = nil, entry: String = "total",
             typed: Double? = nil, unit: String? = nil) -> RecordSet {
        RecordSet(id: "\(ex)\(n)", sessionId: "s", exerciseId: ex, at: start.addingTimeInterval(n), type: type,
                  set: WrittenSet(kg: kg, entry: entry, enteredLoad: typed, enteredUnit: unit, reps: reps), rpe: rpe, unsaved: "On this phone")
    }
    func picture(_ sets: [RecordSet], names: [String: String] = ["sq": "Barbell Squat", "row": "Dumbbell Row"], bests: [String: [Int]] = [:],
                 notes: [String: String] = [:], ended: TimeInterval? = 3120, title: String = "Full Body · Squat Focus") -> SessionPicture? {
        SessionPicture.build(page: SessionPage.build(sets: sets, notes: notes, planned: [], unit: .kg), title: title, names: names, bests: bests,
                             day: "2026-12-28", started: start, ended: ended.map { start.addingTimeInterval($0) })
    }

    @Test func whatWasDoneAndNothingPrivate() throws {
        let p = try #require(picture([set("sq", 60, 8, 0, type: .warmup), set("sq", 112.5, 5, 1, rpe: 8), set("sq", 112.5, 5, 2), set("sq", 100, 8, 3, type: .backoff),
                                      set("row", 58.97, 12, 4, entry: "per_side", typed: 65, unit: "lb")],
                                     bests: ["sq": [5]], notes: ["sq1.0": "Knee hurts"]))
        #expect(p.day == "Mon 28 Dec 2026" && p.time == "52 min" && p.more == nil)
        #expect(p.lifts.map(\.sets) == ["112.5 kg × 5, 5 · 100 kg × 8", "29.5 kg each × 12"])
        #expect(p.lifts.map(\.best) == ["Most yet for 5", nil])
        for word in ["Knee", "RPE", "phone", "60 kg"] { #expect(!p.spoken.contains(word)) }
        #expect(p.fileName == "Full Body Squat Focus 28 Dec 2026.png")
    }
    @Test func nothingToShowIsNoPicture() {
        #expect(picture([]) == nil)
        #expect(picture([set("sq", 60, 8, 0, type: .warmup)]) == nil)
        #expect(picture([set("sq", 60, 8, 0)], names: [:]) == nil, "never an id for a name")
        #expect(picture([set("sq", 60, 8, 0)], ended: nil)?.time == nil)
    }
    @Test func aLongDaySaysWhatIsLeftOffAndKeepsTheBests() throws {
        let ids = (1...12).map { "l\($0)" }
        let p = try #require(picture(ids.enumerated().map { set($1, 50, 5, Double($0)) }, names: Dictionary(uniqueKeysWithValues: ids.map { ($0, $0) }),
                                     bests: ["l12": [5]]))
        #expect(p.lifts.count == 9 && p.lifts.last?.id == "l12" && p.more == "and 3 more lifts")
    }
    @Test func aNameNoFileCanHold() {
        #expect(picture([set("sq", 60, 8, 0)], title: "A/B: legs…")?.fileName == "A B legs 28 Dec 2026.png")
        #expect(picture([set("sq", 60, 8, 0)], title: "../")?.fileName == "Session 28 Dec 2026.png")
    }
}
