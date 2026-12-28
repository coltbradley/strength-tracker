import Testing
@testable import StrengthCore

@Suite struct DemoLoopTests {
    @Test func itPlaysRoundAndPauses() {
        var l = DemoLoop(count: 2)
        #expect(l.isPlaying && l.position == 0 && !l.isHeld(0))
        l.step(); #expect(l.position == 1)
        l.step(); #expect(l.position == 0)
        l.playOrPause(); l.step()
        #expect(l.position == 0 && l.isHeld(0))
        l.playOrPause(); l.step()
        #expect(l.position == 1)
    }

    @Test func aTapHoldsThenShowsTheOther() {
        var l = DemoLoop(count: 2)
        l.step(); l.tap()
        #expect(l.isHeld(1))
        l.tap()
        #expect(l.isHeld(0))
    }

    @Test func aDragAcrossHoldsAnEndAndOneDownIsThePages() {
        var l = DemoLoop(count: 2)
        l.drag(across: -10, down: 40)
        #expect(l.isPlaying)
        l.drag(across: -40, down: 5); #expect(l.isHeld(1))
        l.drag(across: -40, down: 5); #expect(l.isHeld(1), "no way past the end")
        l.drag(across: 40, down: 5); #expect(l.isHeld(0))
    }

    @Test func onePictureOrNoneNeverMoves() {
        for n in [0, 1] {
            var l = DemoLoop(count: n)
            l.playOrPause(); l.step(); l.tap(); l.drag(across: -40, down: 0); l.hold(3)
            #expect(!l.isPlaying && l.position == 0)
        }
        #expect(DemoLoop.title(0, of: 1) == "" && DemoLoop.spoken("Plank", 0, of: 1) == "Plank")
        #expect(DemoLoop.title(1, of: 2) == "End" && DemoLoop.spoken("Squat", 0, of: 2) == "Squat, start position")
        #expect(DemoLoop.title(1, of: 3) == "2" && DemoLoop.spoken("Squat", 1, of: 3) == "Squat, picture 2 of 3")
    }
}
