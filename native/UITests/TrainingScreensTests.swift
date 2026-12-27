// The Trends tab with the screens behind it, and the training week opened from
// Program, in -demo mode. Screenshots are attached in light and dark. Made-up
// data only.
import XCTest

final class TrainingScreensTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testTrainingScreensLight() { walk("light") }
    func testTrainingScreensDark() { walk("dark") }

    private func shot(_ app: XCUIApplication, _ name: String, _ theme: String) {
        Thread.sleep(forTimeInterval: 1)
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = "\(name)-\(theme)"
        a.lifetime = .keepAlways
        add(a)
    }

    /// In sight. One scrolled behind the title bar still counts as hittable, and
    /// the bar takes the tap.
    private func clear(_ e: XCUIElement, _ app: XCUIApplication) -> Bool {
        guard e.exists, e.isHittable else { return false }
        let bar = app.navigationBars.firstMatch
        return !bar.exists || e.frame.midY < bar.frame.minY || e.frame.minY >= bar.frame.maxY || bar.frame.contains(e.frame)
    }

    private func reveal(_ e: XCUIElement, _ app: XCUIApplication, swipes: Int = 25) {
        _ = e.waitForExistence(timeout: 1)
        for _ in 0..<swipes where !clear(e, app) {
            let bar = app.navigationBars.firstMatch
            if e.exists, bar.exists, e.frame.minY < bar.frame.maxY { app.swipeDown(velocity: .slow) } else { app.swipeUp() }
        }
    }

    /// Down the page until `e` can be pressed; it must be a finger's height.
    private func press(_ e: XCUIElement, _ app: XCUIApplication, swipes: Int = 25) {
        reveal(e, app, swipes: swipes)
        XCTAssertTrue(clear(e, app), "\(e) out of reach")
        XCTAssertGreaterThanOrEqual(e.frame.height, 43.9, "\(e)")
        e.tap()
    }

    private func back(_ app: XCUIApplication) { app.navigationBars.buttons.firstMatch.tap() }

    /// Nothing may be wider than the phone.
    private func fits(_ e: XCUIElement, _ app: XCUIApplication) {
        XCTAssertGreaterThanOrEqual(e.frame.minX, 0, "\(e)")
        XCTAssertLessThanOrEqual(e.frame.maxX, app.frame.maxX, "\(e)")
    }

    private func walk(_ theme: String) {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-\(theme)"]
        app.launch()

        // Program: the week, the one before it, and back to this one.
        XCTAssertTrue(app.buttons["tab-program"].waitForExistence(timeout: 10))
        app.buttons["tab-program"].tap()
        press(app.buttons["open-training-week"], app)
        let earlier = app.buttons["Earlier week"]
        XCTAssertTrue(earlier.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Totals"].waitForExistence(timeout: 8))
        shot(app, "week", theme)
        app.swipeUp()
        shot(app, "week-totals", theme)
        press(earlier, app, swipes: 0)
        XCTAssertTrue(app.buttons["This week"].isEnabled)
        shot(app, "week-earlier", theme)
        press(app.buttons["This week"], app, swipes: 0)
        app.buttons["Done"].tap()
        XCTAssertTrue(earlier.waitForNonExistence(timeout: 5))

        // Trends: load first, and each screen behind it and back.
        app.buttons["tab-trends"].tap()
        let load = app.staticTexts["Load"].firstMatch
        XCTAssertTrue(load.waitForExistence(timeout: 10))
        fits(load, app)
        shot(app, "trends", theme)
        press(app.buttons["open-season"], app)
        XCTAssertTrue(app.staticTexts["Phases"].waitForExistence(timeout: 8))
        shot(app, "season", theme)
        let days = app.staticTexts["Planned days"]
        for _ in 0..<15 where !(days.exists && days.isHittable) { app.swipeUp() }
        XCTAssertTrue(days.exists && days.isHittable, "the planned days are out of reach")
        app.swipeUp()
        shot(app, "season-days", theme)
        back(app)

        // The cards' order follows the season's lead, so look for each from the top.
        for (name, title) in [("open-lift-trends", "Lift trends"), ("open-zones", "Zones"), ("open-body", "Body")] {
            app.buttons["tab-record"].tap()
            app.buttons["tab-trends"].tap()
            XCTAssertTrue(load.waitForExistence(timeout: 8))
            let link = app.buttons[name]
            reveal(link, app)
            shot(app, "trends-\(name)", theme)
            press(link, app)
            XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 8), "\(name) did not open \(title)")
            shot(app, name, theme)
        }
        app.terminate()
    }
}
