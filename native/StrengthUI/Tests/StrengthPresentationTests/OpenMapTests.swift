import Foundation
import Testing
@testable import StrengthPresentation

@Suite("The open map: full screen, turning and places")
struct OpenMapTests {
    // MARK: full screen

    @Test("a tap puts everything away and the next brings it back")
    func tap() {
        var cover = MapCover()
        #expect(!cover.isBare, "a map opens with its controls")
        cover.tap()
        #expect(cover.isBare)
        cover.tap()
        #expect(!cover.isBare)
    }

    @Test("the full-screen button only hides, and never with VoiceOver on")
    func button() {
        var cover = MapCover()
        cover.hide()
        cover.hide()
        #expect(cover.isBare)
        cover.isAssisted = true
        cover.hide()
        #expect(!cover.isBare)
    }

    @Test("a tap that met something never hides, and brings the controls back")
    func met() {
        var cover = MapCover()
        cover.tap(metSomething: true)
        #expect(!cover.isBare)
        cover.tap()
        cover.tap(metSomething: true)
        #expect(!cover.isBare)
    }

    @Test("with VoiceOver or Switch Control the controls stay, and come back")
    func assisted() {
        var cover = MapCover()
        cover.tap()
        cover.isAssisted = true
        #expect(!cover.isBare, "switched on over a bare map")
        cover.tap()
        #expect(!cover.isBare)
        cover.isAssisted = false
        #expect(!cover.isBare)
    }

    // MARK: turning

    @Test("only an open map turns")
    func open() {
        var turn = MapTurn()
        let map = UUID()
        #expect(turn.allowed == .upright)
        turn.sit(map, turns: true)
        #expect(turn.allowed == .any)
        turn.isBlocked = true
        #expect(turn.allowed == .upright, "a workout came over it")
        turn.isBlocked = false
        turn.leave(map)
        #expect(turn.allowed == .upright)
        #expect(!turn.isOpen)
        turn.leave(map)
        #expect(!turn.isOpen)
    }

    @Test("a page over the map of every run is upright, a run's map opened from it turns")
    func nested() {
        var turn = MapTurn()
        let all = UUID(), one = UUID()
        turn.sit(all, turns: true)
        turn.press(showing: .upright, phone: .upright)
        turn.sit(all, turns: false)
        #expect(turn.allowed == .upright)
        #expect(turn.isOpen && !turn.isOnTop)
        turn.sit(one, turns: true)
        #expect(turn.allowed == .any)
        turn.leave(one)
        #expect(turn.allowed == .upright)
        turn.sit(all, turns: true)
        #expect(turn.allowed == .any, "what the button asked for is forgotten")
    }

    @Test("the button holds with the rotation lock on, both ways")
    func locked() {
        var turn = MapTurn()
        turn.sit(UUID(), turns: true)
        turn.press(showing: .upright, phone: .upright)
        #expect(turn.allowed == .sideways)
        turn.press(showing: .sideways, phone: .upright)
        #expect(turn.allowed == .upright)
        turn.press(showing: .upright, phone: nil)
        #expect(turn.allowed == .sideways)
    }

    @Test("after the button the phone is followed again once it was that way and turned away")
    func followed() {
        var turn = MapTurn()
        turn.sit(UUID(), turns: true)
        turn.press(showing: .upright, phone: .upright)
        turn.phoneTurned(to: .upright)
        #expect(turn.allowed == .sideways, "not yet sideways")
        turn.phoneTurned(to: .sideways)
        #expect(turn.allowed == .sideways)
        turn.phoneTurned(to: .upright)
        #expect(turn.allowed == .any)
        // Back upright by the button, with the phone upright all along.
        turn.press(showing: .sideways, phone: .upright)
        turn.phoneTurned(to: .sideways)
        #expect(turn.allowed == .any)
    }

    // MARK: places

    private static let phones: [(name: String, size: CGSize, upright: MapEdges, sideways: MapEdges)] = [
        ("with a notch", CGSize(width: 402, height: 874), MapEdges(top: 62, bottom: 34), MapEdges(leading: 62, bottom: 20, trailing: 62)),
        ("with a home button", CGSize(width: 375, height: 667), MapEdges(top: 20), MapEdges()),
    ]

    @Test("nothing lies on the notch or on each other, either way round", arguments: [false, true], [false, true])
    func places(isSideways: Bool, footIsAway: Bool) {
        for phone in Self.phones {
            let edges = isSideways ? phone.sideways : phone.upright
            let window = isSideways ? CGSize(width: phone.size.height, height: phone.size.width) : phone.size
            let p = MapPlaces(window: window, edges: edges, isSideways: isSideways, isBare: false, footIsAway: footIsAway,
                              bar: CGSize(width: 170, height: 48), chip: 60, foot: isSideways ? 104 : 290)
            let safe = CGRect(x: edges.leading, y: edges.top, width: window.width - edges.leading - edges.trailing, height: window.height - edges.top - edges.bottom)
            for part in [p.bar, p.marks, p.chip, p.foot] { #expect(safe.contains(part), "\(phone.name): \(part)") }
            #expect(p.ground.maxY <= p.chip.minY, "the film's chip is beside the map")
            #expect(p.marks.maxY <= p.chip.minY)
            if !footIsAway { #expect(p.chip.maxY <= p.foot.minY) }
            #expect(p.ground.width == window.width)
            #expect(p.marks.height > 90, "room for the map: \(phone.name) \(p.marks)")
        }
    }

    @Test("bare, the map has the whole screen and the controls keep their places")
    func bare() {
        let window = Self.phones[0].size, edges = Self.phones[0].upright
        func at(_ isBare: Bool, away: Bool = false) -> MapPlaces {
            MapPlaces(window: window, edges: edges, isSideways: false, isBare: isBare, footIsAway: away, bar: CGSize(width: 402, height: 48), chip: 0, foot: 290)
        }
        #expect(at(true).ground == CGRect(origin: .zero, size: window))
        #expect((at(true).bar, at(true).marks, at(true).foot) == (at(false).bar, at(false).marks, at(false).foot))
        #expect(at(false, away: true).ground.maxY == window.height, "nothing under it: to the edge")
        #expect(at(false, away: true).marks.maxY == window.height - edges.bottom)
        #expect(!MapPlaces.isTurn(from: at(false).ground.size, to: at(true).ground.size))
        #expect(MapPlaces.isTurn(from: window, to: CGSize(width: window.height, height: window.width)))
    }

    // MARK: staying where one was

    @Test("the painted map keeps its middle and comes back as it was")
    func picture() {
        let picture = CGSize(width: 3000, height: 2000), low = CGSize(width: 400, height: 460), high = CGSize(width: 400, height: 874)
        let hold = PictureHold(picture: picture, window: low, zoom: 0.5, offset: CGPoint(x: 300, y: 200))
        let full = hold.placed(picture, in: high)
        #expect(abs((full.offset.x + 200) / (3000 * full.zoom) - 500.0 / 1500) < 0.0001)
        #expect(abs((full.offset.y + 437) / (2000 * full.zoom) - 430.0 / 1000) < 0.0001)
        let back = PictureHold(picture: picture, window: high, zoom: full.zoom, offset: full.offset).placed(picture, in: low)
        #expect(abs(back.zoom - 0.5) < 0.0001)
        #expect(abs(back.offset.x - 300) < 0.01 && abs(back.offset.y - 200) < 0.01)
        // Filled stays filled.
        let filled = PictureHold(picture: picture, window: low, zoom: PictureHold.filling(picture, low), offset: .zero)
        #expect(abs(filled.placed(picture, in: high).zoom - 0.437) < 0.0001)
    }

    @Test("the 3D view shows the same ground at the same size in a taller window")
    func camera() throws {
        let old = TerrainCamera(target: SIMD3(1, 0.5, -2), turn: 0.7, tilt: 0.6, distance: 8)
        // The window's middle went down by 97 points, so its ground goes up by as much.
        let new = old.resized(from: 460, to: 874, movedX: 0, y: -97)
        let middle = try #require(new.screen(old.target, width: 402, height: 874))
        #expect(abs(middle.x - 201) < 0.1)
        #expect(abs(middle.y - (437 - 97)) < 0.1)
        #expect(abs(TerrainCamera.pointSize(at: old.distance, height: 460) - TerrainCamera.pointSize(at: new.distance, height: 874)) < 0.0001)
        let back = new.resized(from: 874, to: 460, movedX: 0, y: 97)
        #expect(abs(back.distance - old.distance) < 0.001)
        #expect(abs((back.target - old.target).max()) < 0.001 && abs((back.target - old.target).min()) < 0.001)
        #expect(old.resized(from: 0, to: 874) == old)
    }

    @Test("turned upright, the ground is never left smaller than the whole of the way needs")
    func turned() {
        let home = TerrainCamera(target: SIMD3(0, 0, 0), turn: 0.4, tilt: 0.6, distance: 10)
        var far = home
        far.distance = 12
        #expect(far.turned(from: 230, to: 370, home: home) == home)
        // Looked at from close by, it stays as it was.
        far.distance = 3
        #expect(far.turned(from: 230, to: 370, home: home) == far.resized(from: 230, to: 370))
    }
}
