// The form of a made-up run in -demo mode: the card on the run's page, the page
// behind it with a finger on its lines, and the months. A light and a dark
// pass; screenshots are attached.
import XCTest

final class RunFormTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testRunForm() {
        for theme in ["light", "dark"] { walk(theme) }
    }

    private func walk(_ theme: String) {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-\(theme)"]
        app.launch()
        tapWhenReady(app.buttons["tab-record"])
        tapWhenReady(app.buttons["Endurance"])
        let run = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Long trail run'")).firstMatch
        reach(run, in: app)
        run.tapAtRest()

        let open = app.buttons["open-run-form"]
        reach(open, in: app)
        XCTAssertGreaterThanOrEqual(open.frame.height, 44)
        XCTAssertTrue(app.staticTexts["form-late-line"].exists)
        shot(app, "form-card", theme)
        open.tap()

        let late = app.staticTexts["form-late"]
        XCTAssertTrue(late.waitForExistence(timeout: 8))
        XCTAssertTrue(late.label.contains("on the ground"), late.label)
        shot(app, "form-late", theme)
        let moment = app.descendants(matching: .any)["form-moment"].firstMatch
        reach(moment, in: app)
        app.swipeUp(velocity: .slow)
        shot(app, "form-through", theme)
        let measure = app.descendants(matching: .any)["form-speed-measure"].firstMatch
        reach(measure, in: app)
        app.swipeUp(velocity: .slow)
        shot(app, "form-speed", theme)

        let months = app.buttons["open-form-months"]
        reach(months, in: app)
        months.tapAtRest()
        XCTAssertTrue(app.descendants(matching: .any)["form-trend-cadence"].firstMatch.waitForExistence(timeout: 8))
        shot(app, "form-months", theme)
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
        for _ in 0..<14 {
            guard !(e.waitForExistence(timeout: 2) && e.isHittable) else { break }
            app.swipeUp()
        }
        XCTAssertTrue(e.exists && e.isHittable, "\(e) out of reach")
    }

    private func tapWhenReady(_ e: XCUIElement) {
        XCTAssertTrue(e.waitForExistence(timeout: 8), "\(e) missing")
        e.tap()
    }
}
