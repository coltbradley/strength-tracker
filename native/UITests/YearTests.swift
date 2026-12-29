// The year in one picture over the two made-up years in -demo mode: from
// Trends to the year, a month's days, a day's workout, the numbers, and the
// year before. Light, dark and very large text; screenshots are attached.
import XCTest

final class YearTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testYearLight() { walk("light") }
    func testYearDark() { walk("dark") }

    func testYearLargeText() {
        let app = open("light", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL")
        shot(app, "year", "large")
        for e in [app.descendants(matching: .any)["year-days"].firstMatch, app.descendants(matching: .any)["year-best-longest-run"].firstMatch] {
            reach(e, in: app)
            XCTAssertGreaterThanOrEqual(e.frame.minX, 0)
            XCTAssertLessThanOrEqual(e.frame.maxX, app.frame.maxX + 1, "\(e) runs off the side")
            shot(app, "year-further", "large")
        }
        app.terminate()
    }

    private func shot(_ app: XCUIApplication, _ name: String, _ theme: String) {
        Thread.sleep(forTimeInterval: 1)
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = "\(name)-\(theme)"
        a.lifetime = .keepAlways
        add(a)
    }

    private func reach(_ e: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<20 {
            guard !(e.exists && e.isHittable) else { break }
            if e.exists, e.frame.midY < app.frame.midY { app.swipeDown(velocity: .slow) } else { app.swipeUp(velocity: .slow) }
        }
        XCTAssertTrue(e.exists && e.isHittable, "\(e) out of reach")
    }

    private func open(_ theme: String, _ more: String...) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-\(theme)"] + more
        app.launch()
        let tab = app.buttons["tab-trends"]
        XCTAssertTrue(tab.waitForExistence(timeout: 8))
        tab.tap()
        let entry = app.buttons["open-year"]
        XCTAssertTrue(entry.waitForExistence(timeout: 8))
        XCTAssertGreaterThanOrEqual(entry.frame.height, 44)
        shot(app, "year-entry", more.isEmpty ? theme : "large")
        reach(entry, in: app)
        entry.tapAtRest()
        XCTAssertTrue(app.buttons["year-month-1"].waitForExistence(timeout: 8))
        return app
    }

    private func walk(_ theme: String) {
        let app = open(theme)
        let march = app.buttons["year-month-3"]
        XCTAssertTrue(march.label.hasPrefix("March 2026: "), march.label)
        shot(app, "year", theme)

        // 2 March 2026 is a Monday: a workout.
        march.tap()
        XCTAssertTrue(app.staticTexts["year-open-month"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["year-open-day"].exists, "a tap on a month chooses a day")
        let day = app.buttons["year-day-2026-03-02"]
        reach(day, in: app)
        XCTAssertGreaterThanOrEqual(day.frame.height, 44)
        day.tapAtRest()
        XCTAssertEqual(app.staticTexts["year-open-day"].label, "Mon 2 Mar")
        shot(app, "year-month", theme)

        let numbers = app.descendants(matching: .any)["year-days"].firstMatch
        reach(numbers, in: app)
        XCTAssertTrue(numbers.label.contains("2025 to 8 Dec"), numbers.label)
        shot(app, "year-numbers", theme)

        let longest = app.buttons["year-best-longest-run"]
        reach(longest, in: app)
        shot(app, "year-bests", theme)
        longest.tap()
        XCTAssertTrue(longest.waitForNonExistence(timeout: 8), "the longest run opens")
        shot(app, "year-longest-run", theme)
        app.navigationBars.buttons.element(boundBy: 0).tap()

        let earlier = app.buttons["Earlier year"]
        XCTAssertTrue(earlier.waitForExistence(timeout: 8))
        earlier.tap()
        let first = app.buttons["year-month-1"]
        XCTAssertTrue(first.waitForExistence(timeout: 8))
        XCTAssertTrue(first.label.hasPrefix("January 2025: "), first.label)
        XCTAssertFalse(earlier.isEnabled, "nothing is recorded before 2025")
        shot(app, "year-before", theme)
        app.terminate()
    }
}
