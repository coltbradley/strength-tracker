// The Garmin row in Settings: how to set it up, and what it says once it is.
import XCTest

final class GarminSettingsTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func openGarmin(_ arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest"] + arguments
        app.launch()
        XCTAssertTrue(app.buttons["start-pw-fixture-1"].waitForExistence(timeout: 10))
        app.buttons["Settings"].tap()
        let row = app.buttons["settings-garmin"].firstMatch
        XCTAssertTrue(app.buttons["settings-done"].waitForExistence(timeout: 5))
        for _ in 0..<5 {
            guard !(row.exists && row.isHittable) else { break }
            app.swipeUp()
        }
        row.tap()
        XCTAssertTrue(app.navigationBars["Garmin"].waitForExistence(timeout: 5))
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = "garmin-\(arguments.isEmpty ? "off" : "on")"
        shot.lifetime = .keepAlways
        add(shot)
        return app
    }

    func testOffOffersThePasteButtonAndNothingElse() {
        let app = openGarmin([])
        XCTAssertTrue(app.descendants(matching: .any)["garmin-paste"].exists)
        XCTAssertFalse(app.buttons["garmin-sync"].exists)
        XCTAssertFalse(app.buttons["garmin-disconnect"].exists)
    }

    func testOnSaysWhatCameInAndAsksBeforeDisconnecting() {
        let app = openGarmin(["-garmin-connected", "YES"])
        // A labelled row reads as one element, "Came in" with the rest of it.
        let said = "2 new activities, 1 weigh-in"
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@ OR value CONTAINS %@", said, said))
        XCTAssertTrue(row.firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["garmin-sync"].isEnabled)
        let disconnect = app.buttons["garmin-disconnect"]
        for _ in 0..<3 {
            guard !(disconnect.exists && disconnect.isHittable) else { break }
            app.swipeUp()
        }
        disconnect.tap()
        XCTAssertTrue(app.staticTexts["Disconnect Garmin?"].waitForExistence(timeout: 5))
    }
}
