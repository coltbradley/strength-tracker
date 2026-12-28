import Testing
@testable import StrengthCore

@Suite struct ExerciseIndexTests {
    func lift(_ id: String, _ name: String, _ kit: String?, _ muscle: String = "quadriceps", force: String? = "push",
              category: String? = "strength") -> LibraryLift {
        LibraryLift(id: id, name: name, equipment: kit, muscles: [muscle], mechanic: "compound", force: force, category: category, level: "beginner")
    }
    var index: ExerciseIndex {
        ExerciseIndex([
            lift("press", "Leg Press", "machine"), lift("squat", "Barbell Squat", "barbell"), lift("goblet", "Goblet Squat", "dumbbell"),
            lift("sit", "3/4 Sit-Up", "body only", "abdominals", force: "pull"), lift("rdl", "Romanian Deadlift", "barbell", "hamstrings", force: "pull"),
            lift("blank", "belt squat", nil), lift("other", "Yoke Walk", "other"),
            lift("couch", "Couch Stretch", "body only", force: "static", category: "stretching"),
            lift("quad", "Quad Stretch", nil, force: "static", category: "stretching"), lift("wall", "Wall Sit", "body only", force: "static"),
        ])
    }

    @Test func browsingIsAToZWithNumbersFirst() {
        let all = index.find(.init())
        #expect(all.groups.map(\.title) == ["#", "B", "C", "G", "L", "Q", "R", "W", "Y"])
        #expect(all.groups[1].lifts.map(\.id) == ["squat", "blank"], "case does not decide the order")
        #expect(all.count == 10 && index.find(.init(query: "  ")) == all)
    }

    @Test func aSearchIsTheOneMatchersOrder() {
        let names = index.lifts.map(\.name)
        for query in ["squat", "rdl", "belt sqat", "s", "3/4"] {
            let found = index.find(.init(query: query))
            #expect(found.groups.flatMap(\.lifts).map(\.name) == Fuzzy.rank(names, query) { $0 }, "\(query)")
            #expect(index.search(query, limit: 100).map(\.name) == Fuzzy.rank(names, query) { $0 })
        }
        #expect(index.find(.init(query: "zzzz")).groups.isEmpty)
        #expect(index.search("squat", limit: 2).count == 2)
    }

    @Test func filtersNarrowAndCountBesideEachOther() {
        let found = index.find(.init(muscle: "quadriceps", equipment: "barbell"))
        #expect(found.groups.flatMap(\.lifts).map(\.id) == ["squat"])
        #expect(found.muscles.map(\.label) == ["Hamstrings (1)", "Quadriceps (1)"], "what barbell leaves")
        #expect(found.equipment.map(\.label) == ["Barbell (1)", "Body weight (2)", "Dumbbell (1)", "Machine (1)", "Other (3)"], "what quadriceps leave")
        let none = index.find(.init(query: "goblet", muscle: "hamstrings"))
        #expect(none.count == 0 && none.muscles.map(\.label) == ["Hamstrings (0)", "Quadriceps (1)"], "the chosen one can still be undone")
    }

    @Test func blankAndOtherKitAreOneChoice() {
        #expect(index.find(.init(equipment: "other")).groups.flatMap(\.lifts).map(\.id) == ["blank", "quad", "other"])
    }

    @Test func similarIsTheSwapsRankingAndStaysWithinItsKind() {
        #expect(index.similar(to: "squat").map(\.id) == Alternatives.suggest(for: index["squat"]!, from: index.lifts).map(\.id))
        #expect(index.similar(to: "squat", done: ["press"]).first?.id == "press")
        #expect(index.similar(to: "couch") == [index["quad"]!], "a stretch is like a stretch, and keeps its kind")
        #expect(index.similar(to: "gone").isEmpty)
    }

    @Test func wordsAreAPersons() {
        #expect(ExerciseWords.line(index["couch"]!) == "Quadriceps · Body weight · Stretch")
        #expect(ExerciseWords.line(index["other"]!) == "Quadriceps" && ExerciseWords.line(LibraryLift(id: "x", name: "X")) == "")
        #expect(ExerciseWords.alsoWorks(index["squat"], ["glutes", "quadriceps", "glutes", "lower back"]) == "Also works glutes, lower back")
        #expect(ExerciseWords.alsoWorks(index["squat"], []) == nil && ExerciseWords.alsoWorks(nil, nil) == nil)
        #expect(ExerciseWords.nothing(.init(query: " zz ", muscle: "lats", equipment: "e-z curl bar")) == "No exercise matches “zz” under Lats and EZ bar.")
        #expect(ExerciseWords.nothing(.init(muscle: "neck")) == "Nothing under Neck.")
    }

    @Test func stepsAreShortFirstAndNeverLost() {
        let s = ExerciseSteps(["Stand tall, approx. 10 cm apart. This will be your starting position.", " ", "Lower. Tip: keep 2.5 kg in hand.",
                               "Repeat for the recommended amount of repetitions."])
        #expect(s.short == ["Stand tall, approx. 10 cm apart.", "Lower."])
        #expect(s.whole.count == 3 && s.isShortened)
        #expect(!ExerciseSteps(["Stand up."]).isShortened)
        #expect(ExerciseSteps(["Repeat for ten repetitions."]).short == ["Repeat for ten repetitions."], "never emptied")
        #expect(ExerciseSteps([]).whole.isEmpty)
    }

    @Test func aThousandRowsAreInstant() {
        let kit = ["barbell", "dumbbell", "cable", nil], muscles = ["quadriceps", "chest", "lats"]
        let many = (0..<1000).map { lift("e\($0)", "Exercise Number \($0) With A Long Name", kit[$0 % 4], muscles[$0 % 3]) }
        let clock = ContinuousClock()
        let index = ExerciseIndex(many)
        let took = clock.measure { for q in ["e", "ex", "exercise", "nmber 9", "long name"] { _ = index.find(.init(query: q, muscle: "chest")) } }
        #expect(took < .seconds(2), "five letters, unoptimised: \(took)")
        print("five searches:", took)
    }
}
