// "Lifting and running", opened from Trends in -demo mode, with a screenshot of
// every part in light and dark. Made-up data only.
import XCTest

final class BothSidesTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testLight() { page("light") }
    func testDark() { page("dark") }

    private func shot(_ app: XCUIApplication, _ name: String) {
        Thread.sleep(forTimeInterval: 1)
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }

    private func reveal(_ e: XCUIElement, _ app: XCUIApplication) {
        _ = e.waitForExistence(timeout: 2)
        for _ in 0..<25 {
            guard !(e.exists && e.isHittable && e.frame.maxY < app.frame.maxY - 90) else { break }
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(e.exists && e.isHittable, "\(e) out of reach")
    }

    private func page(_ theme: String) {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-\(theme)"]
        app.launch()
        XCTAssertTrue(app.buttons["tab-trends"].waitForExistence(timeout: 10))
        app.buttons["tab-trends"].tap()
        let link = app.buttons["open-both-sides"]
        reveal(link, app)
        XCTAssertGreaterThanOrEqual(link.frame.height, 43.9)
        link.tap()

        XCTAssertTrue(app.staticTexts["Easy runs after a leg day"].waitForExistence(timeout: 10))
        shot(app, "both-sides-top-\(theme)")
        // Read as one sentence, with both counts.
        let heart = app.descendants(matching: .any)["both-sides-hr"].firstMatch
        reveal(heart, app)
        XCTAssertTrue(heart.label.contains("After a leg day") && heart.label.contains("Other days") && heart.label.contains(" runs"), heart.label)
        XCTAssertLessThanOrEqual(heart.frame.maxX, app.frame.maxX)
        reveal(app.staticTexts["Leg lifts after a big run"], app)
        shot(app, "both-sides-lifts-\(theme)")
        let days = app.buttons["both-sides-good-days"]
        reveal(days, app)
        XCTAssertGreaterThanOrEqual(days.frame.height, 43.9)
        days.tap()
        shot(app, "both-sides-before-\(theme)")
        reveal(app.staticTexts["How you space them"], app)
        app.swipeUp(velocity: .slow)
        shot(app, "both-sides-spacing-\(theme)")
        let rules = app.buttons["both-sides-rules"]
        reveal(rules, app)
        rules.tap()
        app.swipeUp()
        shot(app, "both-sides-rules-\(theme)")
    }
}
