// A section that closes: the planned day's exercises on Program, closed, left
// and come back to, in -demo mode. It is opened again at the end, because the
// choice stays on the device. Made-up data only.
import XCTest

final class FoldTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    private func launch() -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-light"]
        app.launch()
        XCTAssertTrue(app.buttons["tab-program"].waitForExistence(timeout: 10))
        return app
    }

    private func lifts(_ app: XCUIApplication) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'plan-lift-'")).firstMatch
    }

    private func header(_ app: XCUIApplication) -> XCUIElement { app.descendants(matching: .any)["fold-plan-day"].firstMatch }

    private func tapHeader(_ app: XCUIApplication) {
        let e = header(app)
        XCTAssertTrue(e.waitForExistence(timeout: 8))
        for _ in 0..<4 {
            guard !e.isHittable else { break }
            app.swipeUp(velocity: .slow)
        }
        XCTAssertGreaterThanOrEqual(e.frame.height, 43.9)
        e.tap()
    }

    private func isClosed(_ app: XCUIApplication) -> Bool { (header(app).value as? String)?.hasPrefix("Collapsed") == true }

    func testAClosedSectionStaysClosed() {
        var app = launch()
        app.buttons["tab-program"].tap()
        XCTAssertTrue(header(app).waitForExistence(timeout: 8))
        // Left closed by a run that failed.
        if isClosed(app) { tapHeader(app) }
        XCTAssertTrue(lifts(app).waitForExistence(timeout: 8))

        tapHeader(app)
        XCTAssertTrue(lifts(app).waitForNonExistence(timeout: 5))
        XCTAssertTrue(isClosed(app))
        // It says which lifts, not only that there are some.
        XCTAssertGreaterThan((header(app).value as? String ?? "").count, "Collapsed. ".count)

        // Another tab, and back.
        app.buttons["tab-trends"].tap()
        XCTAssertTrue(app.staticTexts["Worth noticing"].firstMatch.waitForExistence(timeout: 10))
        app.buttons["tab-program"].tap()
        XCTAssertTrue(header(app).waitForExistence(timeout: 8))
        XCTAssertTrue(isClosed(app))

        // The app closed, and opened again.
        app.terminate()
        app = launch()
        app.buttons["tab-program"].tap()
        XCTAssertTrue(header(app).waitForExistence(timeout: 8))
        XCTAssertTrue(isClosed(app))
        tapHeader(app)
        XCTAssertTrue(lifts(app).waitForExistence(timeout: 5))
    }
}
