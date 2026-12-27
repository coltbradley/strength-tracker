// A run's map in 3D in -demo mode (ST-179): it is built from the small map pack
// here, a finger turns it, steepness paints the run, another look redraws it,
// and 2D goes back. Screenshots are attached. Made-up data only.
import XCTest

final class RunTerrainTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testTerrainLight() { walk("light") }
    func testTerrainDark() { walk("dark") }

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

    private func walk(_ theme: String) {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-\(theme)"]
        // As in WalkthroughScreenshots: the simulator reads this Mac's disk.
        app.launchEnvironment["DEMO_MAP"] = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("MapPack", isDirectory: true).path
        app.launch()
        tapWhenReady(app.buttons["tab-record"])
        tapWhenReady(app.buttons["Endurance"])
        tapWhenReady(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Long trail run'")).firstMatch)
        tapWhenReady(app.buttons["run-map"])

        let solid = app.buttons["map-3d"]
        XCTAssertTrue(solid.waitForExistence(timeout: 8))
        XCTAssertGreaterThanOrEqual(solid.frame.height, 44)
        solid.tap()
        let terrain = app.descendants(matching: .any)["run-terrain"].firstMatch
        XCTAssertTrue(terrain.waitForExistence(timeout: 60), "no 3D view: \(app.debugDescription)")
        waitUntilDrawn(terrain, app)
        XCTAssertFalse(app.buttons["map-locate"].exists, "the 3D view cannot show the phone")
        shot(app, "terrain", theme)

        terrain.swipeLeft()
        terrain.pinch(withScale: 2.5, velocity: 2)
        Thread.sleep(forTimeInterval: 1)
        shot(app, "terrain-turned", theme)

        tapWhenReady(app.buttons["map-steepness"])
        tapWhenReady(app.buttons["terrain-whole"])
        Thread.sleep(forTimeInterval: 2)
        shot(app, "terrain-steepness", theme)
        app.buttons["map-steepness"].tap()

        // Another look, drawn on the same ground.
        tapWhenReady(app.buttons["map-look"])
        tapWhenReady(app.buttons["map-look-\(theme == "dark" ? "ink" : "poster")"])
        app.buttons["Close"].tap()
        // The old look stays, still "Drawn", until the new one is ready.
        Thread.sleep(forTimeInterval: 8)
        waitUntilDrawn(terrain, app)
        shot(app, "terrain-look", theme)
        tapWhenReady(app.buttons["map-look"])
        tapWhenReady(app.buttons["map-look-standard"])
        app.buttons["Close"].tap()

        app.buttons["map-2d"].tap()
        XCTAssertTrue(terrain.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["map-locate"].waitForExistence(timeout: 5))
        app.buttons["Done"].tap()
        app.terminate()
    }
}
