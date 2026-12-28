// A race's page from Season, in -demo mode: the race to come, one that was run
// with its map, a race added and taken away again, and a run that is called a
// race. Screenshots are attached in light and dark. Made-up data only.
import XCTest

final class RacePageTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testRacesLight() { races("light") }
    func testRacesDark() { races("dark") }

    private func shot(_ app: XCUIApplication, _ name: String, _ theme: String) {
        Thread.sleep(forTimeInterval: 1)
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = "\(name)-\(theme)"
        a.lifetime = .keepAlways
        add(a)
    }

    /// Below the title bar and in sight, then pressed; it must be a finger's height.
    private func press(_ e: XCUIElement, _ app: XCUIApplication) {
        _ = e.waitForExistence(timeout: 8)
        for _ in 0..<20 {
            let bar = app.navigationBars.firstMatch
            if e.exists, e.isHittable, !bar.exists || e.frame.minY >= bar.frame.maxY { break }
            if e.exists, bar.exists, e.frame.minY < bar.frame.maxY { app.swipeDown(velocity: .slow) } else { app.swipeUp(velocity: .slow) }
        }
        XCTAssertTrue(e.exists && e.isHittable, "\(e) out of reach")
        XCTAssertGreaterThanOrEqual(e.frame.height, 43.9, "\(e)")
        e.tap()
    }

    private func back(_ app: XCUIApplication) { app.navigationBars.buttons.firstMatch.tap() }

    private func races(_ theme: String) {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-\(theme)"]
        app.launch()
        XCTAssertTrue(app.buttons["tab-trends"].waitForExistence(timeout: 10))
        app.buttons["tab-trends"].tap()
        press(app.buttons["open-season"], app)
        XCTAssertTrue(app.buttons["race-add"].waitForExistence(timeout: 8))
        shot(app, "races", theme)

        press(app.buttons["race-race-next"], app)
        XCTAssertTrue(app.descendants(matching: .any)["on-track-headline"].firstMatch.waitForExistence(timeout: 8))
        shot(app, "race-before", theme)
        app.swipeUp()
        shot(app, "race-before-plan", theme)
        back(app)

        press(app.buttons["race-race-ridge"], app)
        let run = app.buttons["race-open-run"]
        XCTAssertTrue(run.waitForExistence(timeout: 8))
        shot(app, "race-after", theme)
        press(run, app)
        // The run knows which race it was.
        XCTAssertTrue(app.buttons["run-open-race"].waitForExistence(timeout: 8))
        back(app)
        XCTAssertTrue(run.waitForExistence(timeout: 5))
        back(app)

        press(app.buttons["race-add"], app)
        let name = app.textFields["race-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 8))
        // Without a name it is not saved, and says so.
        app.buttons["race-save"].tap()
        XCTAssertTrue(app.staticTexts["race-form-problem"].waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Lake Ultra")
        shot(app, "race-form", theme)
        app.buttons["race-save"].tap()
        XCTAssertTrue(name.waitForNonExistence(timeout: 5))
        let mine = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Lake Ultra'")).firstMatch
        press(mine, app)
        press(app.buttons["race-remove"], app)
        shot(app, "race-remove", theme)
        let sure = app.buttons.matching(NSPredicate(format: "label == 'Remove race' AND identifier != 'race-remove'")).firstMatch
        XCTAssertTrue(sure.waitForExistence(timeout: 5))
        sure.tap()
        XCTAssertTrue(app.staticTexts["No such race"].waitForExistence(timeout: 5))
        back(app)
        XCTAssertTrue(mine.waitForNonExistence(timeout: 5))
    }
}
