// A running coach's plan on Program and Today in -demo mode (ST-53): the
// planned runs carry whose they are, today's run is a card, and withdrawing
// asks first, takes the runs away and leaves the lifting alone. Screenshots
// are attached in light and dark. Made-up data only.
import XCTest

final class RunningPlanTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testCoachPlanLight() { walk("light") }
    func testCoachPlanDark() { walk("dark") }

    private func shot(_ app: XCUIApplication, _ name: String, _ theme: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = "\(name)-\(theme)"
        a.lifetime = .keepAlways
        add(a)
    }

    private func reveal(_ e: XCUIElement, _ app: XCUIApplication) {
        XCTAssertTrue(e.waitForExistence(timeout: 8), "\(e) missing")
        for _ in 0..<6 {
            guard !e.isHittable else { break }
            app.swipeUp()
        }
        XCTAssertTrue(e.isHittable, "\(e) cannot be reached")
    }

    private func walk(_ theme: String) {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-\(theme)"]
        app.launch()

        // Today: the lifting is there, and the coach's run under it.
        XCTAssertTrue(app.buttons["start-pw-fixture-1"].waitForExistence(timeout: 10))
        reveal(app.staticTexts["today-run"], app)
        app.swipeUp()
        XCTAssertTrue(app.descendants(matching: .any)["From Hollis Running"].firstMatch.exists, "the run says whose plan it is")
        shot(app, "running-plan-today", theme)

        // Program: the planned runs and the plan's card.
        app.buttons["tab-program"].tap()
        let withdraw = app.buttons["running-plan-withdraw"]
        reveal(withdraw, app)
        XCTAssertTrue(app.staticTexts["running-plan-facts"].exists)
        shot(app, "running-plan-program", theme)

        // Withdraw asks first, and "Keep it" keeps it.
        withdraw.tap()
        let keep = app.buttons["withdraw-keep"]
        XCTAssertTrue(keep.waitForExistence(timeout: 5))
        shot(app, "running-plan-withdraw", theme)
        keep.tap()
        XCTAssertTrue(keep.waitForNonExistence(timeout: 5))

        reveal(withdraw, app)
        withdraw.tap()
        XCTAssertTrue(app.buttons["withdraw-confirm"].waitForExistence(timeout: 5))
        app.buttons["withdraw-confirm"].tap()
        XCTAssertTrue(app.buttons["running-plan-bring-in"].waitForExistence(timeout: 8))
        XCTAssertFalse(app.buttons["running-plan-withdraw"].exists)

        app.buttons["tab-train"].tap()
        XCTAssertTrue(app.buttons["start-pw-fixture-1"].waitForExistence(timeout: 5), "lifting does not change")
        XCTAssertTrue(app.staticTexts["today-run"].waitForNonExistence(timeout: 5))
    }
}
