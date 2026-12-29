// "On track" in -demo mode: Today's line and the card behind it with an earlier
// race to stand beside, the way from the season page to it with a coach's plan,
// and "Is this week big?". Light, dark and very large text; screenshots are attached.
import XCTest

final class OnTrackTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testEarlierRaceLight() { race("light") }
    func testEarlierRaceDark() { race("dark") }
    func testEarlierRaceLargeText() {
        race("light", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL")
    }

    func testPlanOnTheSeasonPage() {
        let app = launch("light", "-on-track-plan")
        tapWhenReady(app.buttons["tab-trends"])
        let season = app.buttons["open-season"]
        reach(season, in: app)
        season.tapAtRest()
        // One line on this page; the card is the race's.
        let link = app.buttons["open-on-track"]
        XCTAssertTrue(link.waitForExistence(timeout: 8))
        XCTAssertTrue(link.label.contains("Pine Ridge 50"), link.label)
        XCTAssertFalse(app.staticTexts["on-track-headline"].exists)
        shot(app, "on-track-season", "line")
        reach(link, in: app)
        link.tapAtRest()
        XCTAssertTrue(app.staticTexts["on-track-headline"].waitForExistence(timeout: 8))
        shot(app, "on-track-season", "plan")
        app.terminate()
    }

    private func race(_ theme: String, _ more: String...) {
        let app = launch(theme, "-on-track-race", more), name = more.isEmpty ? theme : "large"
        let row = app.buttons["on-track-row"]
        XCTAssertTrue(row.waitForExistence(timeout: 12))
        reach(row, in: app)
        XCTAssertGreaterThanOrEqual(row.frame.height, 44)
        XCTAssertTrue(row.label.contains("8 weeks to Pine Ridge 50"), row.label)
        shot(app, "on-track-today", name)
        row.tap()

        let headline = app.staticTexts["on-track-headline"]
        XCTAssertTrue(headline.waitForExistence(timeout: 8))
        XCTAssertTrue(headline.label.contains("your last build"), headline.label)
        shot(app, "on-track-card", name)
        let down = app.descendants(matching: .any)["on-track-descent"].firstMatch
        XCTAssertTrue(down.label.contains("The race goes down 1,900 m."), down.label)
        XCTAssertLessThanOrEqual(down.frame.maxX, app.frame.maxX + 1)

        // Beside something else, and it stays chosen.
        let compare = app.buttons["on-track-compare"]
        reach(compare, in: app)
        XCTAssertGreaterThanOrEqual(compare.frame.height, 44 - 0.001)
        shot(app, "on-track-card-end", name)
        compare.tapAtRest()
        tapWhenReady(app.buttons["My own 6 weeks before"].firstMatch)
        let own = expectation(for: NSPredicate(format: "NOT (label CONTAINS 'your last build')"), evaluatedWith: headline)
        wait(for: [own], timeout: 8)
        compare.tapAtRest()
        tapWhenReady(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Old Mill 50'")).firstMatch)
        let build = expectation(for: NSPredicate(format: "label CONTAINS 'your last build'"), evaluatedWith: headline)
        wait(for: [build], timeout: 8)

        let open = app.buttons["on-track-open-race"]
        reach(open, in: app)
        open.tapAtRest()
        XCTAssertTrue(app.navigationBars["Race"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Pine Ridge 50"].firstMatch.waitForExistence(timeout: 8), "the race has no page")
        shot(app, "on-track-race", name)
        app.terminate()
    }

    private func launch(_ theme: String, _ state: String, _ more: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-\(theme)", state] + more
        app.launch()
        return app
    }

    private func shot(_ app: XCUIApplication, _ name: String, _ theme: String) {
        Thread.sleep(forTimeInterval: 1)
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = "\(name)-\(theme)"
        a.lifetime = .keepAlways
        add(a)
    }

    private func tapWhenReady(_ e: XCUIElement) {
        XCTAssertTrue(e.waitForExistence(timeout: 8), "\(e) missing")
        e.tap()
    }

    private func reach(_ e: XCUIElement, in app: XCUIApplication) {
        // A long page makes its cards as they come into sight.
        _ = e.waitForExistence(timeout: 2)
        for _ in 0..<45 {
            guard !(e.exists && e.isHittable) else { break }
            if e.exists, e.frame.midY < app.frame.midY { app.swipeDown(velocity: .slow) } else { app.swipeUp(velocity: .slow) }
        }
        XCTAssertTrue(e.exists && e.isHittable, "\(e) out of reach")
    }
}
