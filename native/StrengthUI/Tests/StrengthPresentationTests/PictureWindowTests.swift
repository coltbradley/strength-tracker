import Foundation
import Testing
import StrengthPresentation

@Suite("Moving around the trail map")
struct PictureWindowTests {
    private let picture = CGSize(width: 4_000, height: 2_000), box = CGSize(width: 1_000, height: 800)

    @Test("it opens whole and in the middle, and stays whole when the window changes")
    func whole() {
        var w = PictureWindow(picture: picture, box: box)
        #expect(w.scale == 0.25 && w.corner == CGPoint(x: 0, y: 150) && w.isWhole)
        w.resize(to: CGSize(width: 2_000, height: 800))
        #expect(w.scale == 0.4 && w.corner == CGPoint(x: 200, y: 0))
    }

    @Test("coming closer keeps what is under the pointer there")
    func closer() {
        var w = PictureWindow(picture: picture, box: box)
        let at = CGPoint(x: 400, y: 400), before = (400 - w.corner.x) / w.scale
        w.zoom(by: 4, at: at)
        #expect(w.scale == 1 && abs((400 - w.corner.x) / w.scale - before) < 0.001)
        w.zoom(by: 100, at: at)
        #expect(w.scale == 2)
        w.zoom(by: 0.001, at: at)
        #expect(w.isWhole && w.corner == CGPoint(x: 0, y: 150))
        w.zoom(by: 0, at: at)
        #expect(w.scale == 0.25)
    }

    @Test("it cannot be dragged out of the window, and keeps its middle when that changes")
    func edges() {
        var w = PictureWindow(picture: picture, box: box)
        w.zoom(by: 4, at: .zero)
        w.move(x: 9_999, y: 9_999)
        #expect(w.corner == .zero)
        w.move(x: -9_999, y: -9_999)
        #expect(w.corner == CGPoint(x: -3_000, y: -1_200))
        w.move(x: 1_000, y: 400)
        w.resize(to: CGSize(width: 800, height: 600))
        #expect(w.corner == CGPoint(x: -2_100, y: -900) && w.scale == 1)
    }

    @Test("the playhead takes the picture along, and only then")
    func follows() {
        var w = PictureWindow(picture: picture, box: box)
        w.zoom(by: 4, at: .zero)
        w.move(x: -1_000, y: -500)
        let still = w
        w.follow(CGPoint(x: 1_500, y: 900))
        #expect(w == still)
        w.follow(CGPoint(x: 2_500, y: 900))
        #expect(w.corner.x + 2_500 == 800 && w.corner.y == still.corner.y)
        w.follow(CGPoint(x: 4_000, y: 900))
        #expect(w.corner.x == -3_000)
    }

    @Test("a window without a size yet does no harm")
    func empty() {
        var w = PictureWindow(picture: picture)
        #expect(w.scale == 1)
        w.resize(to: box)
        #expect(w.scale == 0.25)
    }
}
