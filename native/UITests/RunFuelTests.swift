// Fuel on a run's page in fixture mode, with no signal: the card, the sheet
// with its products, and the answer kept and waiting. Light and dark, and once
// at the largest text. Made-up data only; screenshots are attached.
import XCTest

final class RunFuelTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testFuelLight() { walk("light") }
    func testFuelDark() { walk("dark") }

    func testFuelAtTheLargestText() {
        let app = launch("light", ["-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL"])
        openCard(app)
        shot(app, "fuel-card-large", "light")
        app.buttons["fuel-enter"].tap()
        XCTAssertTrue(app.buttons["fuel-save"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["fuel-save"].isHittable)
        shot(app, "fuel-sheet-large", "light")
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
            guard !(e.exists && e.isHittable) else { break }
            app.swipeUp()
        }
        XCTAssertTrue(e.exists && e.isHittable, "\(e) out of reach")
    }

    private func launch(_ theme: String, _ more: [String] = []) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-uitest", "-\(theme)"] + more
        app.launch()
        return app
    }

    private func openCard(_ app: XCUIApplication) {
        XCTAssertTrue(app.buttons["tab-record"].waitForExistence(timeout: 10))
        app.buttons["tab-record"].tap()
        app.buttons["Endurance"].firstMatch.tap()
        let run = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Long trail run'")).firstMatch
        _ = run.waitForExistence(timeout: 8)
        reach(run, in: app)
        run.tapAtRest()
        let enter = app.buttons["fuel-enter"]
        reach(enter, in: app)
        // Clear of the part switch, which lies over the top of the page.
        for _ in 0..<4 {
            guard enter.frame.minY < 260 else { break }
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
            from.press(forDuration: 0.1, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.65)))
        }
    }

    private func walk(_ theme: String) {
        let app = launch(theme)
        openCard(app)
        let carbs = app.descendants(matching: .any)["fuel-carbs"].firstMatch
        XCTAssertEqual(carbs.label, "Carbs, 71.2 g per hour, 180 g in total")
        shot(app, "fuel-card", theme)

        // What was saved before stands in the plain fields; taps are added to it.
        app.buttons["fuel-enter"].tap()
        let gel = app.buttons["fuel-add-Gel"]
        XCTAssertTrue(gel.waitForExistence(timeout: 8))
        XCTAssertGreaterThanOrEqual(gel.frame.height, 44)
        XCTAssertFalse(app.buttons["fuel-save"].isEnabled, "nothing changed yet")
        for _ in 0..<3 { gel.tap() }
        app.buttons["fuel-remove-Gel"].tap()
        XCTAssertEqual(gel.value as? String, "2")
        let total = app.descendants(matching: .any)["fuel-total-carbs_g"].firstMatch
        XCTAssertTrue(total.label.contains("230 g") && total.label.contains("91 g/h"), total.label)
        shot(app, "fuel-sheet", theme)

        // A product made in place is counted once at once.
        app.buttons["fuel-add-product"].tap()
        let name = app.textFields["fuel-product-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 5))
        name.tap()
        name.typeText("Banana")
        app.textFields["fuel-product-carbs"].tap()
        app.textFields["fuel-product-carbs"].typeText("27")
        shot(app, "fuel-product", theme)
        // The number pad lies over the button.
        app.buttons["Done"].firstMatch.tap()
        reach(app.buttons["fuel-product-save"], in: app)
        app.buttons["fuel-product-save"].tap()
        let banana = app.buttons["fuel-add-Banana"]
        XCTAssertTrue(banana.waitForExistence(timeout: 5))
        XCTAssertEqual(banana.value as? String, "1")
        app.buttons["fuel-save"].tap()

        // Kept on the phone, and said to be.
        XCTAssertTrue(app.descendants(matching: .any)["fuel-waiting"].firstMatch.waitForExistence(timeout: 8))
        XCTAssertTrue(carbs.label.contains("257 g in total"), carbs.label)
        shot(app, "fuel-waiting", theme)

        // Opened again, the counts are there.
        app.buttons["fuel-enter"].tap()
        XCTAssertTrue(gel.waitForExistence(timeout: 8))
        XCTAssertEqual(gel.value as? String, "2")
        app.buttons["Cancel"].firstMatch.tap()

        app.buttons["fuel-history"].tap()
        XCTAssertTrue(app.staticTexts["5 of 6 runs say how many carbs you took"].waitForExistence(timeout: 8))
        shot(app, "fuel-history", theme)
    }
}
