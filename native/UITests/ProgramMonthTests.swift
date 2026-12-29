// The month in Program in -demo mode: the switch keeps the day, a day opens
// under the grid with what it can do in the week, months turn by arrow and by
// swipe, and "Today" comes back. Screenshots in light and dark. Made-up data only.
import XCTest

final class ProgramMonthTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testMonthLight() { walk("light") }
    func testMonthDark() { walk("dark") }

    /// In the largest type the month is a list, and a day still opens.
    func testMonthInLargeType() {
        let app = launch(["-demo", "-light", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL"])
        let today = app.buttons["month-day-\(iso(0))"]
        reveal(today, app)
        shot(app, "program-month-large", "light")
    }

    private func iso(_ offset: Int) -> String {
        let f = DateFormatter()
        f.calendar = Calendar(identifier: .gregorian)
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd"
        return f.string(from: Calendar.current.date(byAdding: .day, value: offset, to: Date())!)
    }

    private func shot(_ app: XCUIApplication, _ name: String, _ theme: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = "\(name)-\(theme)"
        a.lifetime = .keepAlways
        add(a)
    }

    private func reveal(_ e: XCUIElement, _ app: XCUIApplication) {
        XCTAssertTrue(e.waitForExistence(timeout: 8), "\(e) missing")
        for _ in 0..<20 {
            guard !e.isHittable else { break }
            if e.frame.minY < 120 { app.swipeDown() } else { app.swipeUp() }
        }
        XCTAssertTrue(e.isHittable, "\(e) cannot be reached")
    }

    /// Program, with its draft out of the way and the month chosen.
    private func launch(_ arguments: [String]) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = arguments
        app.launch()
        XCTAssertTrue(app.buttons["tab-program"].waitForExistence(timeout: 10))
        app.buttons["tab-program"].tap()
        let month = app.segmentedControls.buttons["Month"]
        reveal(month, app)
        month.tap()
        XCTAssertTrue(app.staticTexts["program-month"].waitForExistence(timeout: 5))
        return app
    }

    private func walk(_ theme: String) {
        let app = launch(["-demo", "-\(theme)"])
        let name = app.staticTexts["program-month"], thisMonth = name.label

        // Today is chosen, says itself in one sentence, and can be started.
        let today = app.buttons["month-day-\(iso(0))"]
        XCTAssertTrue(today.isSelected)
        XCTAssertTrue(today.label.contains("today") && today.label.contains("Full Body · Squat Focus"), today.label)
        reveal(app.buttons["program-start"], app)
        shot(app, "program-month", theme)

        // Another month and back, by arrow and by swipe.
        reveal(app.buttons["month-after"], app)
        app.buttons["month-after"].tap()
        XCTAssertNotEqual(name.label, thisMonth)
        shot(app, "program-month-next", theme)
        XCTAssertTrue(app.buttons["month-today"].exists)
        app.buttons["month-before"].tap()
        XCTAssertEqual(name.label, thisMonth)
        XCTAssertFalse(app.buttons["month-today"].exists)
        reveal(today, app)
        let row = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 0, dy: today.frame.midY))
        let width = app.frame.width
        row.withOffset(CGVector(dx: width * 0.8, dy: 0)).press(forDuration: 0.05, thenDragTo: row.withOffset(CGVector(dx: width * 0.2, dy: 0)))
        XCTAssertNotEqual(name.label, thisMonth)
        app.buttons["month-today"].tap()
        XCTAssertEqual(name.label, thisMonth, "a swipe turns the month and chooses no day")
        XCTAssertTrue(today.isSelected)

        // Lifting done without a plan is on its day, and opens as any finished session.
        let free = app.buttons["month-day-\(iso(-13))"]
        if free.exists {
            XCTAssertTrue(free.label.contains("Lifting done"), free.label)
            reveal(free, app)
            free.tap()
            reveal(app.buttons["done-lifting-past-2"], app)
            shot(app, "program-month-unplanned", theme)
            app.buttons["done-lifting-past-2"].tap()
            XCTAssertTrue(app.buttons["Done"].waitForExistence(timeout: 5))
            app.buttons["Done"].tap()
        }

        // A day that is done opens its session, and the week opens on the same day.
        let done = app.buttons["month-day-\(iso(-6))"]
        if done.exists {
            reveal(done, app)
            done.tap()
            XCTAssertTrue(app.buttons["open-pw-a"].waitForExistence(timeout: 5))
            let week = app.segmentedControls.buttons["Week"]
            reveal(week, app)
            week.tap()
            XCTAssertTrue(app.buttons["day-\(iso(-6))"].waitForExistence(timeout: 5))
            XCTAssertTrue(app.buttons["day-\(iso(-6))"].isSelected)
            XCTAssertTrue(app.buttons["open-pw-a"].exists)
        }
    }
}
