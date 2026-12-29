import Testing
@testable import StrengthPresentation

@Suite("Even columns")
struct EvenColumnsTests {
    @Test("as many as fit, one at least, and no more than asked for")
    func counts() {
        #expect(EvenColumns(370, minimum: 150, spacing: 8).count == 2)
        #expect(EvenColumns(370, minimum: 150, spacing: 8).width == 181)
        #expect(EvenColumns(120, minimum: 150, spacing: 8) == EvenColumns(120, minimum: 0, spacing: 8, most: 1))
        #expect(EvenColumns(1_200, minimum: 420, spacing: 16, most: 1).width == 1_200)
        // A month: seven, with nothing between them.
        let month = EvenColumns(350, minimum: 0, spacing: 0, most: 7)
        #expect(month.count == 7 && month.width == 50)
        #expect(EvenColumns(0, minimum: 150, spacing: 8).width == 0)
        #expect(EvenColumns(.infinity, minimum: 0, spacing: 0, most: 3).count >= 1)
    }

    @Test("a row is as high as its highest, and nothing stands below the last")
    func rows() {
        let two = EvenColumns(100, minimum: 0, spacing: 0, most: 2)
        let r = two.rows([10, 30, 20, 5, 7], spacing: 4)
        #expect(r.tops == [0, 34, 58] && r.end == 65)
        #expect(two.rows([], spacing: 4).end == 0)
    }
}
