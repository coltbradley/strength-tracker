// Settings reach the workout (ST-157): the unit, automatic rest off, and the
// opening load of an exercise with no plan and no history.
import XCTest

final class SettingsTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testSettingsReachTheWorkout() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest"]
        app.launch()
        XCTAssertTrue(app.buttons["start-pw-fixture-1"].waitForExistence(timeout: 10))

        app.buttons["Settings"].tap()
        let lb = app.buttons["lb"].firstMatch
        XCTAssertTrue(lb.waitForExistence(timeout: 5))
        lb.tap()
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "settings"
        shot.lifetime = .keepAlways
        add(shot)

        let autoRest = app.switches["settings-auto-rest"].firstMatch
        // All of it: a switch cut off by the screen's edge counts as hittable, and the tap misses.
        func isInView(_ e: XCUIElement) -> Bool { e.exists && e.isHittable && e.frame.maxY < app.frame.maxY - 40 }
        for _ in 0..<6 {
            guard !isInView(autoRest) else { break }
            app.swipeUp(velocity: .slow)
        }
        XCTAssertEqual(autoRest.value as? String, "1")
        // The switch is at the row's trailing edge; the row's middle is its label.
        autoRest.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        XCTAssertEqual(autoRest.value as? String, "0")
        // What is saved here, with its size, and that the log is not among it.
        let storage = app.buttons["settings-storage"].firstMatch
        for _ in 0..<8 {
            guard !isInView(storage) else { break }
            app.swipeUp(velocity: .slow)
        }
        storage.tap()
        XCTAssertTrue(app.navigationBars["Saved on this phone"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.descendants(matching: .any)["storage-never"].firstMatch.waitForExistence(timeout: 5))
        let saved = XCTAttachment(screenshot: app.screenshot())
        saved.name = "settings-storage"
        saved.lifetime = .keepAlways
        add(saved)
        app.navigationBars["Saved on this phone"].buttons.firstMatch.tap()
        app.buttons["settings-done"].tap()

        let start = app.buttons["start-pw-fixture-1"]
        XCTAssertTrue(start.waitForExistence(timeout: 5))
        start.tap()
        XCTAssertTrue(app.buttons["log-set"].waitForExistence(timeout: 10))
        // 60 kg on the 5 lb grid.
        XCTAssertEqual(app.textFields["load-field"].value as? String, "130")
        let log = app.buttons["log-set"]
        wait(for: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: log)], timeout: 10)
        log.tap()
        XCTAssertTrue(app.staticTexts["last-set-line"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["end-rest"].exists, "automatic rest is off, so no rest is on screen")
    }
}
