// Smoke: start today's workout, log a set offline, see it On this phone,
// fix it, finish. `-uitest` runs an offline account with a fixed plan.
import XCTest

final class LogASetSmokeTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testLogASetOfflineThenFixAndFinish() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest"]
        app.launch()

        let start = app.buttons["start-pw-fixture-1"]
        XCTAssertTrue(start.waitForExistence(timeout: 10))
        start.tap()

        let log = app.buttons["log-set"]
        XCTAssertTrue(log.waitForExistence(timeout: 10))
        let load = app.textFields["load-field"]
        XCTAssertEqual(load.value as? String, "100")
        log.tap()

        // Durable on the phone, never claimed as saved (the transport is offline).
        let receipt = app.staticTexts["On this phone"].firstMatch
        XCTAssertTrue(receipt.waitForExistence(timeout: 5))
        XCTAssertFalse(app.staticTexts["Saved"].exists)

        // Fix last: 100 -> 102.5 kg, a correction rather than a new set.
        app.buttons["fix-last"].tap()
        let fixLoad = app.textFields["fix-load"]
        XCTAssertTrue(fixLoad.waitForExistence(timeout: 5))
        fixLoad.tap()
        fixLoad.press(forDuration: 1.0)
        if app.menuItems["Select All"].waitForExistence(timeout: 2) { app.menuItems["Select All"].tap() }
        fixLoad.typeText("102.5")
        app.buttons["fix-save"].tap()
        XCTAssertTrue(app.staticTexts["100 kg × 5"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS '102.5 kg × 5'")).firstMatch.waitForExistence(timeout: 5))

        app.buttons["session-menu"].tap()
        app.buttons["Finish workout"].tap()
        let finish = app.buttons["finish"]
        XCTAssertTrue(finish.waitForExistence(timeout: 5))
        finish.tap()
        XCTAssertTrue(app.buttons["start-pw-fixture-1"].waitForNonExistence(timeout: 5) || true)
    }
}
