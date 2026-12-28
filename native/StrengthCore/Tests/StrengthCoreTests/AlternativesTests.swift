import Testing
@testable import StrengthCore

@Suite struct AlternativesTests {
    func lift(_ id: String, _ name: String, _ kit: String?, _ muscle: String = "quadriceps", mechanic: String? = "compound",
              force: String? = "push", category: String? = "strength", level: String? = "beginner") -> LibraryLift {
        LibraryLift(id: id, name: name, equipment: kit, muscles: [muscle], mechanic: mechanic, force: force, category: category, level: level)
    }
    var squat: LibraryLift { lift("squat", "Barbell Squat", "barbell") }
    var library: [LibraryLift] {
        [squat, lift("press", "Leg Press", "machine"), lift("hack", "Hack Squat", "machine"), lift("front", "Front Squat", "barbell"),
         lift("goblet", "Goblet Squat", "dumbbell"), lift("ext", "Leg Extensions", "machine", mechanic: "isolation"),
         lift("rdl", "Romanian Deadlift", "barbell", "hamstrings", force: "pull"),
         lift("stretch", "Quad Stretch", nil, category: "stretching"), lift("wall", "Wall Sit", "body only", force: "static"),
         lift("pistol", "Pistol Squat", "body only", level: "expert")]
    }

    @Test func theSameMuscleAndMovementOnOtherKitFirst() {
        let s = Alternatives.suggest(for: squat, from: library).map(\.id)
        #expect(s == ["hack", "goblet", "front", "press", "pistol"])
    }
    @Test func whatWasDoneBeforeLeadsNewestFirst() {
        let s = Alternatives.suggest(for: squat, from: library, done: ["press", "rdl", "front"], limit: 3).map(\.id)
        #expect(s == ["press", "front", "hack"], "a lift for another muscle never comes in for having been done")
    }
    @Test func neverItselfOrWhatTheSessionHas() {
        let s = Alternatives.suggest(for: squat, from: library, done: ["squat"], excluding: ["hack", "press"]).map(\.id)
        #expect(!s.contains("squat") && !s.contains("hack") && !s.contains("press"))
    }
    @Test func anotherMovementOnlyWhenThereIsLittleElse() {
        let few = [squat, lift("hack", "Hack Squat", "machine"), lift("ext", "Leg Extensions", "machine", mechanic: "isolation")]
        #expect(Alternatives.suggest(for: squat, from: few).map(\.id) == ["hack", "ext"])
    }
    @Test func aHoldStandsInForAHold() {
        let hold = lift("plank", "Plank", "body only", "abdominals", mechanic: "isolation", force: "static")
        let all = [hold, lift("side", "Side Bridge", "body only", "abdominals", mechanic: "isolation", force: "static"),
                   lift("crunch", "Crunches", "body only", "abdominals", mechanic: "isolation", force: "pull")]
        #expect(Alternatives.suggest(for: hold, from: all).map(\.id) == ["side"])
    }
    @Test func silentWhenTheLibraryDoesNotSay() {
        let own = LibraryLift(id: "own", name: "My Press")
        #expect(Alternatives.suggest(for: own, from: library).isEmpty)
        // Its kind unknown but its muscle known, it is still offered.
        let mine = LibraryLift(id: "mine", name: "Belt Squat", equipment: "machine", muscles: ["quadriceps"])
        #expect(Alternatives.suggest(for: squat, from: [mine]).map(\.id) == ["mine"])
    }
    @Test func theReasonSaysWhatWasDoneAndKeepsTheLiftersWords() {
        #expect(SessionWords.skipReason(did: "Leg Press", " Rack taken ") == "Did Leg Press instead. Rack taken")
        #expect(SessionWords.skipReason(did: "Leg Press", "  ") == "Did Leg Press instead")
        #expect(SessionWords.skipReason(did: nil, "Rack taken") == "Rack taken")
        #expect(SessionWords.skipReason(did: nil, nil) == nil)
        #expect(SessionWords.skipReason(did: "Leg Press", String(repeating: "x", count: 200))?.count == 200)
    }

    @Test("a lift already in the workout cannot stand in, but a swap can be taken back") func swapChoice() {
        let workout: Set = ["squat", "row", "legpress"]
        #expect(SwapChoice.of("squat", replacing: "squat", goingBackTo: nil, workout: workout) == .current)
        #expect(SwapChoice.of("row", replacing: "squat", goingBackTo: nil, workout: workout) == .inWorkout)
        #expect(SwapChoice.of("lunge", replacing: "squat", goingBackTo: nil, workout: workout) == .open)
        // The leg press stands in for the squat.
        #expect(SwapChoice.of("squat", replacing: "legpress", goingBackTo: "squat", workout: workout) == .open)
        #expect(SwapChoice.of("squat", replacing: "legpress", goingBackTo: nil, workout: workout) == .inWorkout, "once it has sets")
        #expect(SwapChoice.inWorkout.refusal("Row") == "Row is already in this workout." && SwapChoice.open.refusal("Row") == nil)
    }
}
