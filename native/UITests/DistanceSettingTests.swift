// Miles in -demo mode: a run is read in kilometres, "Distance" in Settings is
// set to Miles, and the kept tab shows the same run in miles and feet at once;
// then a ski day in feet and mph. Made-up data only; screenshots are attached.
import XCTest

final class DistanceSettingTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testMilesReachARunAndASkiDay() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-light"]
        app.launch()

        openRun(app)
        XCTAssertTrue(says("/km", app).waitForExistence(timeout: 8))
        shot(app, "run-in-km")

        tapWhenReady(app.buttons["Settings"].firstMatch)
        let miles = app.buttons["mi"].firstMatch
        XCTAssertTrue(app.descendants(matching: .any)["settings-distance"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["km"].firstMatch.isSelected, "nobody's screen changes unasked")
        tapWhenReady(miles)
        XCTAssertTrue(miles.isSelected)
        shot(app, "settings-distance")
        tapWhenReady(app.buttons["settings-done"])

        // The tab was kept behind Settings: nothing of it is still in kilometres.
        openRun(app)
        // The facts are made only when they are scrolled to.
        let pace = says("9:55 /mi", app)
        for _ in 0..<10 {
            guard !pace.waitForExistence(timeout: 2) else { break }
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(pace.exists)
        XCTAssertTrue(says("15.3 mi", app).exists)
        // Lower on the page, and not made yet either.
        let down = says("4,429 ft", app)
        for _ in 0..<5 {
            guard !down.waitForExistence(timeout: 2) else { break }
            app.swipeUp(velocity: .slow)
        }
        XCTAssertTrue(down.exists)
        XCTAssertFalse(says("/km", app).exists)
        shot(app, "run-in-miles")

        // Tapped again, a tab goes back to its first page.
        tapWhenReady(app.buttons["tab-record"])
        tapWhenReady(app.buttons["Endurance"])
        let day = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Ski day' AND label CONTAINS '7,480 ft'")).firstMatch
        reach(day, in: app)
        day.tapAtRest()
        let top = says("39 mph", app)
        reach(top, in: app)
        XCTAssertFalse(says("km/h", app).exists)
        shot(app, "ski-day-in-mph")
    }

    private func openRun(_ app: XCUIApplication) {
        tapWhenReady(app.buttons["tab-record"])
        tapWhenReady(app.buttons["Endurance"])
        let run = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Long trail run'")).firstMatch
        reach(run, in: app)
        run.tapAtRest()
    }

    private func says(_ words: String, _ app: XCUIApplication) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", words)).firstMatch
    }

    private func reach(_ e: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<8 {
            guard !(e.waitForExistence(timeout: 2) && e.isHittable) else { break }
            app.swipeUp()
        }
        XCTAssertTrue(e.exists && e.isHittable, "\(e) out of reach")
    }

    private func tapWhenReady(_ e: XCUIElement) {
        XCTAssertTrue(e.waitForExistence(timeout: 8), "\(e) missing")
        e.tap()
    }

    private func shot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }
}
