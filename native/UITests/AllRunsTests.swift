// The map of every run, a planned run's page and a held run, in -demo mode
// (ST-179, ST-53). Screenshots are attached in light and dark. Made-up data only.
import XCTest

final class AllRunsTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testAllRunsLight() { walk("light") }
    func testAllRunsDark() { walk("dark") }

    private func shot(_ app: XCUIApplication, _ name: String, _ theme: String, after: TimeInterval = 1) {
        Thread.sleep(forTimeInterval: after)
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = "\(name)-\(theme)"
        a.lifetime = .keepAlways
        add(a)
    }

    private func tapWhenReady(_ e: XCUIElement) {
        XCTAssertTrue(e.waitForExistence(timeout: 10), "\(e) missing")
        e.tap()
    }

    private func reveal(_ e: XCUIElement, _ app: XCUIApplication) {
        XCTAssertTrue(e.waitForExistence(timeout: 10), "\(e) missing")
        for _ in 0..<6 {
            guard !e.isHittable else { break }
            app.swipeUp()
        }
        XCTAssertTrue(e.isHittable, "\(e) cannot be reached")
    }

    private func walk(_ theme: String) {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-\(theme)", "-run-held"]
        app.launchEnvironment["DEMO_MAP"] = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("MapPack", isDirectory: true).path
        app.launch()

        // Today: running is held in the server's words, lifting is not touched.
        let hold = app.descendants(matching: .any)["run-hold"].firstMatch
        XCTAssertTrue(hold.waitForExistence(timeout: 10))
        XCTAssertTrue(hold.label.contains("Hold running"), hold.label)
        XCTAssertTrue(app.buttons["start-pw-fixture-1"].exists)
        let openRun = app.buttons["open-planned-run"].firstMatch
        reveal(openRun, app)
        XCTAssertGreaterThanOrEqual(openRun.frame.height, 44)
        openRun.tap()
        XCTAssertTrue(app.staticTexts["planned-run-title"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["planned-run-done"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH 'Revision 2'")).firstMatch.exists)
        shot(app, "planned-run", theme)
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["planned-run-title"].waitForNonExistence(timeout: 5))

        // The same page from Program.
        app.buttons["tab-program"].tap()
        let row = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'planned-run-'")).firstMatch
        reveal(row, app)
        row.tap()
        XCTAssertTrue(app.staticTexts["planned-run-title"].waitForExistence(timeout: 8))
        app.buttons["Done"].tap()
        XCTAssertTrue(app.staticTexts["planned-run-title"].waitForNonExistence(timeout: 5))

        // Every run on one map, then one year of them.
        tapWhenReady(app.buttons["tab-record"])
        tapWhenReady(app.buttons["Endurance"])
        tapWhenReady(app.buttons["open-map"])
        let facts = app.buttons["all-runs-facts"]
        XCTAssertTrue(facts.waitForExistence(timeout: 10))
        XCTAssertTrue(facts.label.contains("5 runs · 59.3 km"), facts.label)
        XCTAssertFalse(facts.label.contains("%"))
        shot(app, "all-runs", theme, after: 4)
        tapWhenReady(app.buttons["all-runs-year"])
        tapWhenReady(app.buttons["2025"])
        let two = NSPredicate(format: "label CONTAINS '2 runs'")
        XCTAssertEqual(XCTWaiter().wait(for: [expectation(for: two, evaluatedWith: facts)], timeout: 8), .completed)
        shot(app, "all-runs-2025", theme, after: 2)
        tapWhenReady(app.buttons["all-runs-year"])
        tapWhenReady(app.buttons["All years"])

        // A finger across the map meets a line, which says whose it is.
        let list = app.descendants(matching: .any)["all-runs-list"].firstMatch
        for y in [0.4, 0.5] {
            for x in stride(from: 0.08, through: 0.8, by: 0.08) where !list.exists {
                app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)).tap()
                _ = list.waitForExistence(timeout: 1)
            }
        }
        XCTAssertTrue(list.exists, "no line was met")
        shot(app, "all-runs-tapped", theme)
        app.buttons["Close"].tap()
        XCTAssertTrue(list.waitForNonExistence(timeout: 5))

        // The whole list, and one run opened from it.
        tapWhenReady(facts)
        tapWhenReady(app.buttons["all-runs-run-a-trail"])
        tapWhenReady(app.buttons["Splits"])
        XCTAssertTrue(app.staticTexts["Biggest climbs"].waitForExistence(timeout: 8))
        app.terminate()
    }
}
