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
        for _ in 0..<4 where !(autoRest.exists && autoRest.isHittable) { app.swipeUp() }
        XCTAssertEqual(autoRest.value as? String, "1")
        // The switch is at the row's trailing edge; the row's middle is its label.
        autoRest.coordinate(withNormalizedOffset: CGVector(dx: 0.93, dy: 0.5)).tap()
        XCTAssertEqual(autoRest.value as? String, "0")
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
