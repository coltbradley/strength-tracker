// Saving workouts to Apple Health (ST-162) is off until someone turns it on.
// The switch is not tapped: it opens the system's own permission sheet.
import XCTest

final class AppleHealthTests: XCTestCase {
    func testTheSwitchIsThereAndOff() {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest"]
        app.launch()
        let settings = app.buttons["Settings"]
        XCTAssertTrue(settings.waitForExistence(timeout: 10))
        settings.tap()
        let health = app.switches["settings-apple-health"]
        for _ in 0..<4 {
            guard !health.waitForExistence(timeout: 2) else { break }
            app.swipeUp()
        }
        XCTAssertTrue(health.exists)
        XCTAssertEqual(health.value as? String, "0")
    }
}
