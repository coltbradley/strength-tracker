import Testing

@testable import StrengthCore

@Suite("How a logged set is written") struct SetWordsTests {
    @Test("the load says how it was lifted, and what was typed stays as typed") func loads() {
        #expect(SetWords.one(WrittenSet(kg: 112.5, entry: "total", reps: 5), .kg) == "112.5 kg × 5")
        #expect(SetWords.one(WrittenSet(kg: 58.97, entry: "per_side", enteredLoad: 65, enteredUnit: "lb", reps: 12), .lb) == "65 lb each × 12")
        #expect(SetWords.one(WrittenSet(kg: 58.97, entry: "per_side", enteredLoad: 65, enteredUnit: "lb", reps: 12), .kg) == "29.5 kg each × 12")
        #expect(SetWords.one(WrittenSet(kg: 60, enteredLoad: 30, enteredUnit: "kg", reps: 12), .kg) == "60 kg × 12", "an unknown entry shows the stored total")
        #expect(SetWords.one(WrittenSet(kg: 0, reps: 8), .kg) == "Bodyweight × 8")
    }

    @Test("a hold counts seconds, and a done movement is only done") func otherKinds() {
        #expect(SetWords.one(WrittenSet(kg: 60, entry: "total", reps: 0, seconds: 45), .kg) == "60 kg · 45 s")
        #expect(SetWords.many([WrittenSet(kg: 0, reps: 0, seconds: 45), WrittenSet(kg: 0, reps: 0, seconds: 30)], .kg) == "45, 30 s")
        #expect(SetWords.one(WrittenSet(kg: 0, reps: 0), .kg) == "Done" && SetWords.many([], .kg) == "")
    }

    @Test("neighbours at one load stand together, in the order done") func together() {
        let sets = [(110.0, 5), (110, 5), (110, 4), (100, 8), (110, 3)].map { WrittenSet(kg: $0.0, entry: "total", reps: $0.1) }
        #expect(SetWords.many(sets, .kg) == "110 kg × 5, 5, 4 · 100 kg × 8 · 110 kg × 3")
    }
}
