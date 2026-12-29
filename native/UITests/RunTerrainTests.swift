// A run's map in 3D in -demo mode (ST-179): it is built from the small map pack
// here, a finger turns it, steepness paints the run, another look redraws it,
// and 2D goes back. Then a film of it, made while the app is left once and come
// back to. Screenshots are attached. Made-up data only.
import XCTest

final class RunTerrainTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testTerrainLight() { walk("light") }
    func testTerrainDark() { walk("dark") }

    /// Three seconds of film: the app is left while it is made, and it goes on
    /// by itself when the app is back.
    func testFilm() {
        let app = open("light", ["-short-film"])
        let terrain = solid(app)
        waitUntilDrawn(terrain, app)
        app.chooseOnMap("Share film")
        let hides = app.switches["film-hide-ends"].firstMatch
        XCTAssertTrue(hides.waitForExistence(timeout: 8))
        XCTAssertEqual(hides.value as? String, "1", "the ends are hidden unless asked for")
        shot(app, "film-sheet", "light")
        tapWhenReady(app.buttons["film-make"])
        XCTAssertTrue(app.buttons["film-cancel"].firstMatch.waitForExistence(timeout: 8))
        tapWhenReady(app.buttons["film-close"])

        // Outside the sheet, over the map.
        let cancel = app.buttons["film-cancel"].firstMatch
        XCTAssertTrue(cancel.waitForExistence(timeout: 8), "no chip: \(app.debugDescription)")
        XCTAssertGreaterThanOrEqual(cancel.frame.height, 44)
        XCTAssertGreaterThanOrEqual(cancel.frame.minY, terrain.frame.maxY - 1, "the chip lies on the map")
        shot(app, "film-chip", "light")

        XCUIDevice.shared.press(.home)
        Thread.sleep(forTimeInterval: 3)
        app.activate()
        let ready = app.buttons["film-ready"].firstMatch
        XCTAssertTrue(ready.waitForExistence(timeout: 300), "no film: \(app.debugDescription)")
        shot(app, "film-ready", "light")

        // It leaves by itself, and the film is still where it was asked for.
        XCTAssertTrue(ready.waitForNonExistence(timeout: 40), "the chip stays over the page")
        app.chooseOnMap("Film ready")
        XCTAssertTrue(app.buttons["film-share"].waitForExistence(timeout: 8))
        app.buttons["film-viewer-close"].tap()
        XCTAssertTrue(app.buttons["film-share"].waitForNonExistence(timeout: 5))
        app.terminate()
    }

    private func shot(_ app: XCUIApplication, _ name: String, _ theme: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = "\(name)-\(theme)"
        a.lifetime = .keepAlways
        add(a)
    }

    private func tapWhenReady(_ e: XCUIElement) {
        XCTAssertTrue(e.waitForExistence(timeout: 8), "\(e) missing")
        e.tap()
    }

    /// The view says when everything it shows is on the graphics chip.
    private func waitUntilDrawn(_ terrain: XCUIElement, _ app: XCUIApplication) {
        let drawn = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'Drawn'"), object: terrain)
        XCTAssertEqual(XCTWaiter().wait(for: [drawn], timeout: 60), .completed, "not drawn: \(app.debugDescription)")
        Thread.sleep(forTimeInterval: 3) // the opening move
    }

    private func open(_ theme: String, _ more: [String] = [], racing: Bool = false) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-\(theme)"] + more
        // As in WalkthroughScreenshots: the simulator reads this Mac's disk.
        app.launchEnvironment["DEMO_MAP"] = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("MapPack", isDirectory: true).path
        app.launch()
        tapWhenReady(app.buttons["tab-record"])
        tapWhenReady(app.buttons["Endurance"])
        // Below the newer days, and a list makes a row only once it is near the screen.
        let run = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Long trail run'")).firstMatch
        for _ in 0..<6 {
            guard !(run.waitForExistence(timeout: 2) && run.isHittable) else { break }
            app.swipeUp()
        }
        tapWhenReady(run)
        if racing {
            let older = app.buttons["same-ground-r-1"]
            for _ in 0..<4 {
                guard !(older.waitForExistence(timeout: 3) && older.isHittable) else { break }
                app.swipeUp()
            }
            tapWhenReady(older)
            shot(app, "same-ground", theme)
            for _ in 0..<4 {
                // All of it below the bar with the parts: its middle is what is pressed.
                let map = app.buttons["run-map"]
                guard !(map.exists && map.frame.minY >= 210) else { break }
                app.swipeDown()
            }
        }
        tapWhenReady(app.buttons["run-map"])
        return app
    }

    private func solid(_ app: XCUIApplication) -> XCUIElement {
        let solid = app.buttons["map-3d"]
        XCTAssertTrue(solid.waitForExistence(timeout: 8))
        XCTAssertGreaterThanOrEqual(solid.frame.height, 44)
        solid.tap()
        let terrain = app.descendants(matching: .any)["run-terrain"].firstMatch
        XCTAssertTrue(terrain.waitForExistence(timeout: 60), "no 3D view: \(app.debugDescription)")
        return terrain
    }

    private func walk(_ theme: String) {
        let app = open(theme, racing: true)
        let terrain = solid(app)
        waitUntilDrawn(terrain, app)
        XCTAssertFalse(app.mapMenuHas("Show where I am"), "the 3D view cannot show the phone")
        shot(app, "terrain", theme)

        // The playhead marks a moment on the ground, and where the older run was by then.
        let playhead = app.descendants(matching: .any)["playhead"].firstMatch
        XCTAssertTrue(playhead.waitForExistence(timeout: 5))
        playhead.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5)).press(forDuration: 0.05, thenDragTo: playhead.coordinate(withNormalizedOffset: CGVector(dx: 0.35, dy: 0.5)))
        XCTAssertTrue((playhead.value as? String ?? "").contains("Heart rate"), "\(playhead.value ?? "")")
        XCTAssertTrue((playhead.value as? String ?? "").contains("Of Sun 18 Oct"), "\(playhead.value ?? "")")
        shot(app, "terrain-playhead", theme)

        terrain.swipeLeft()
        terrain.pinch(withScale: 2.5, velocity: 2)
        Thread.sleep(forTimeInterval: 1)
        shot(app, "terrain-turned", theme)

        // The map is the person's now, until it is asked to go along again.
        let follow = app.buttons["terrain-follow"]
        XCTAssertTrue(follow.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(follow.frame.height, 44)
        follow.tap()
        XCTAssertTrue(follow.waitForNonExistence(timeout: 5))
        app.buttons.matching(identifier: "playhead-play").allElementsBoundByIndex.first(where: \.isHittable)?.tap()
        Thread.sleep(forTimeInterval: 6)
        shot(app, "terrain-follows", theme)

        // It goes on with the phone on its side, and a finger still turns the map there.
        app.chooseOnMap("Turn the map sideways")
        Thread.sleep(forTimeInterval: 3)
        shot(app, "terrain-follows-sideways", theme)
        XCTAssertFalse(follow.exists)
        // On a slow machine the run is over by now, and a map at rest follows nothing.
        app.buttons.matching(identifier: "playhead-play").allElementsBoundByIndex.first { $0.isHittable && $0.label != "Pause" }?.tap()
        terrain.swipeLeft()
        XCTAssertTrue(follow.waitForExistence(timeout: 5))
        shot(app, "terrain-turned-sideways", theme)
        app.chooseOnMap("Turn the map upright")
        Thread.sleep(forTimeInterval: 2)
        app.buttons.matching(identifier: "playhead-play").allElementsBoundByIndex.first { $0.isHittable && $0.label == "Pause" }?.tap()

        app.chooseOnMap("Colour the route by", "Steepness")
        app.chooseOnMap("Show the whole run")
        Thread.sleep(forTimeInterval: 2)
        shot(app, "terrain-steepness", theme)
        app.chooseOnMap("Colour the route by", "One colour")

        // Another look, drawn on the same ground.
        app.chooseOnMap("What the map shows")
        tapWhenReady(app.buttons["map-look-\(theme == "dark" ? "ink" : "poster")"])
        app.buttons["Close"].tap()
        // The old look stays, still "Drawn", until the new one is ready.
        Thread.sleep(forTimeInterval: 8)
        waitUntilDrawn(terrain, app)
        shot(app, "terrain-look", theme)
        app.chooseOnMap("What the map shows")
        tapWhenReady(app.buttons["map-look-standard"])
        app.buttons["Close"].tap()

        app.buttons["map-2d"].tap()
        XCTAssertTrue(terrain.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.mapMenuHas("Show where I am"))
        XCTAssertTrue(app.mapMenuHas("Share film"), "a film needs no 3D view")
        app.buttons["Done"].tap()
        app.terminate()
    }
}
