// An open map in full screen and turned sideways, in -demo mode: by its button
// and by a tap, the playhead put away by itself and remembered, the phone
// turned and the screen turned by the map's own button, and the app upright
// again once the map is closed. Screenshots are attached. Made-up data only.
import XCTest

final class MapFullScreenTests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
    }

    override func tearDown() { XCUIDevice.shared.orientation = .portrait }

    private func shot(_ app: XCUIApplication, _ name: String) {
        Thread.sleep(forTimeInterval: 2)
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private func tapWhenReady(_ e: XCUIElement) {
        XCTAssertTrue(e.waitForExistence(timeout: 10), "\(e) missing")
        e.tap()
    }

    private func wait(_ what: String, _ app: XCUIApplication, for seconds: TimeInterval = 8, until isSo: () -> Bool) {
        // So twice running: in the middle of a turn it can be so for one look.
        let end = Date().addingTimeInterval(seconds)
        var looks = 0
        while looks < 2, Date() < end {
            looks = isSo() ? looks + 1 : 0
            if looks < 2 { Thread.sleep(forTimeInterval: 0.25) }
        }
        XCTAssertEqual(looks, 2, "\(what): \(app.debugDescription)")
    }

    private func isSideways(_ app: XCUIApplication) -> Bool {
        let window = app.windows.firstMatch.frame
        return window.width > window.height
    }

    /// The open map's playhead: the page under it has one of its own, which cannot be touched.
    private func playheadIsThere(_ app: XCUIApplication) -> Bool {
        app.descendants(matching: .any).matching(identifier: "playhead").allElementsBoundByIndex.contains(where: \.isHittable)
    }

    /// The bar and the buttons. Put away they are out of sight but may still be in the tree.
    private func controlsAreThere(_ app: XCUIApplication) -> Bool {
        let full = app.buttons["map-full-screen"]
        return full.exists && full.isHittable
    }

    /// On the map, clear of what lies over it.
    private func tapTheMap(_ app: XCUIApplication) {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.32)).tap()
        // A button that is just fading has no point to be touched at, and asking for it is an error.
        Thread.sleep(forTimeInterval: 1)
    }

    private func seeThatControlsFit(_ app: XCUIApplication, _ ids: [String]) {
        wait("the screen has stopped turning", app) { app.windows.firstMatch.frame.origin == .zero }
        let window = app.windows.firstMatch.frame
        var frames: [(String, CGRect)] = []
        for id in ids {
            // The page under the map has some of the same buttons, all covered.
            let all = app.buttons.matching(identifier: id)
            // Brought back, Done can go on saying it is not hittable though a touch closes the map; there is only one.
            func found() -> XCUIElement? { id == "Done" && all.firstMatch.exists ? all.firstMatch : all.allElementsBoundByIndex.first(where: \.isHittable) }
            wait("\(id) can be tapped", app) { found() != nil }
            guard let e = found() else { return XCTFail(id) }
            XCTAssertTrue(window.contains(e.frame), "\(id) at \(e.frame) in \(window)")
            XCTAssertGreaterThanOrEqual(e.frame.height, 43.5, id)
            for (other, frame) in frames {
                let shared = frame.intersection(e.frame)
                XCTAssertTrue(shared.isNull || shared.width < 1 || shared.height < 1, "\(id) lies on \(other)")
            }
            frames.append((id, e.frame))
        }
    }

    func testFullScreenAndTurning() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-light"]
        // As in TrailMapTests: the simulator reads this Mac's disk.
        app.launchEnvironment["DEMO_MAP"] = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("MapPack", isDirectory: true).path
        app.launch()
        tapWhenReady(app.buttons["tab-record"])
        tapWhenReady(app.buttons["Endurance"])

        // A page does not turn with the phone.
        XCUIDevice.shared.orientation = .landscapeLeft
        Thread.sleep(forTimeInterval: 2)
        XCTAssertFalse(isSideways(app), "a page turned")
        XCUIDevice.shared.orientation = .portrait

        let run = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Long trail run'")).firstMatch
        for _ in 0..<6 {
            guard !(run.waitForExistence(timeout: 2) && run.isHittable) else { break }
            app.swipeUp()
        }
        tapWhenReady(run)
        tapWhenReady(app.buttons["run-map"])
        let full = app.buttons["map-full-screen"], done = app.buttons["Done"]
        XCTAssertTrue(full.waitForExistence(timeout: 10))
        // Put away by an earlier test that did not reach its end.
        if !playheadIsThere(app) { app.chooseOnMap("Show the playhead") }
        wait("the playhead is there", app) { playheadIsThere(app) }
        let controls = ["map-2d", "map-3d", "map-full-screen", "map-more", "playhead-play", "playhead-best", "Done"]
        seeThatControlsFit(app, controls)
        shot(app, "map-upright")

        // Away by the button, back by a tap; away by a tap, back by a tap.
        full.tap()
        wait("only the map", app) { !playheadIsThere(app) && !controlsAreThere(app) }
        shot(app, "map-upright-full")
        tapTheMap(app)
        wait("the controls are back", app) { playheadIsThere(app) && controlsAreThere(app) }
        tapTheMap(app)
        wait("away by a tap", app) { !playheadIsThere(app) && !controlsAreThere(app) }
        // Two taps come closer and bring nothing back.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.45, dy: 0.32)).doubleTap()
        Thread.sleep(forTimeInterval: 1)
        XCTAssertFalse(controlsAreThere(app), "a double tap is not a tap")
        tapTheMap(app)
        wait("back by a tap", app) { playheadIsThere(app) && controlsAreThere(app) }

        // Played, it goes on out of sight.
        app.buttons.matching(identifier: "playhead-play").allElementsBoundByIndex.first(where: \.isHittable)?.tap()
        full.tap()
        Thread.sleep(forTimeInterval: 3)
        tapTheMap(app)
        wait("still playing", app) { app.buttons.matching(identifier: "playhead-play").allElementsBoundByIndex.contains { $0.label == "Pause" } }
        app.buttons.matching(identifier: "playhead-play").allElementsBoundByIndex.first(where: \.isHittable)?.tap()

        // Turned with the phone, and full screen there too.
        XCUIDevice.shared.orientation = .landscapeLeft
        wait("the map turned", app) { isSideways(app) }
        seeThatControlsFit(app, controls)
        shot(app, "map-sideways")
        full.tap()
        wait("only the map", app) { !playheadIsThere(app) && !controlsAreThere(app) }
        shot(app, "map-sideways-full")
        tapTheMap(app)
        wait("the controls are back", app) { playheadIsThere(app) }
        XCUIDevice.shared.orientation = .landscapeRight
        Thread.sleep(forTimeInterval: 2)
        seeThatControlsFit(app, controls)

        // The 3D view: the same, both ways round.
        app.buttons["map-3d"].tap()
        let terrain = app.descendants(matching: .any)["run-terrain"].firstMatch
        XCTAssertTrue(terrain.waitForExistence(timeout: 60))
        seeThatControlsFit(app, controls)
        shot(app, "terrain-sideways")
        tapTheMap(app)
        wait("only the 3D view", app) { !controlsAreThere(app) }
        shot(app, "terrain-sideways-full")
        tapTheMap(app)
        wait("the controls are back", app) { controlsAreThere(app) }

        // The button turns it with the phone held as it is, there and back.
        XCUIDevice.shared.orientation = .portrait
        wait("upright with the phone", app) { !isSideways(app) }
        app.chooseOnMap("Turn the map sideways")
        wait("sideways by the button", app) { isSideways(app) }
        app.chooseOnMap("Turn the map upright")
        wait("upright by the button", app) { !isSideways(app) }
        shot(app, "terrain-upright")

        // The playhead alone, and that is remembered.
        app.chooseOnMap("Hide the playhead")
        wait("the playhead is away", app) { !playheadIsThere(app) }
        XCTAssertTrue(controlsAreThere(app), "the other controls stay")
        shot(app, "map-without-playhead")

        // Closed while sideways, the app is upright at once, with the phone still turned.
        XCUIDevice.shared.orientation = .landscapeLeft
        wait("the map turned", app) { isSideways(app) && app.windows.firstMatch.frame.origin == .zero }
        done.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        wait("the app is upright", app) { !isSideways(app) }
        XCTAssertTrue(app.buttons["run-map"].waitForExistence(timeout: 5))
        wait("the page is where it was", app) { app.buttons["run-map"].isHittable }
        shot(app, "page-after-map")
        XCUIDevice.shared.orientation = .portrait

        app.buttons["run-map"].tap()
        XCTAssertTrue(full.waitForExistence(timeout: 10), "a map opens with its controls")
        app.chooseOnMap("Show the playhead")
        wait("the playhead is back", app) { playheadIsThere(app) }
        done.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).tap()
        app.terminate()
    }
}
