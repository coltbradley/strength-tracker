// The Record tab: everything in one list, and what each filter keeps of it.

import XCTest

final class RecordFiltersTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testFiltersLight() { walk("light") }
    func testFiltersDark() { walk("dark") }

    /// Nothing of the filters is cut off or out of reach in the largest words.
    func testVeryLargeWords() {
        let app = open("light", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXXXL")
        shot(app, "record-large", "light")
        for side in ["Strength", "Endurance"] {
            tapWhenReady(app.buttons[side])
            XCTAssertTrue(app.buttons[side].isSelected)
        }
        tapWhenReady(app.buttons["Ski"])
        let chip = app.buttons["filter-on-kind"]
        XCTAssertTrue(chip.waitForExistence(timeout: 5))
        XCTAssertLessThanOrEqual(chip.frame.maxX, app.frame.maxX)
        shot(app, "record-large-ski", "light")
    }

    private func walk(_ theme: String) {
        let app = open(theme)
        let workouts = app.buttons.matching(identifier: "history-row")
        let activities = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'activity-a-'"))
        let chips = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'filter-on-'"))

        // Everything together, with nothing narrowed.
        XCTAssertTrue(app.buttons["All"].isSelected)
        XCTAssertTrue(activities.firstMatch.waitForExistence(timeout: 8))
        XCTAssertTrue(app.descendants(matching: .any)["record-week"].firstMatch.exists)
        for _ in 0..<6 {
            guard !workouts.firstMatch.exists else { break }
            app.swipeUp()
        }
        XCTAssertTrue(workouts.firstMatch.waitForExistence(timeout: 5), "workouts and runs are in one list")
        XCTAssertFalse(app.buttons["filters-clear"].exists)
        for _ in 0..<6 {
            guard !app.textFields["record-search"].isHittable else { break }
            app.swipeDown()
        }
        shot(app, "record-all", theme)

        // Strength: the goals at the top, and the workouts with one lift.
        tapWhenReady(app.buttons["Strength"])
        XCTAssertTrue(app.buttons["Strength"].isSelected && !app.buttons["All"].isSelected)
        XCTAssertTrue(app.buttons["lift-ex-squat"].waitForExistence(timeout: 5), "a goal is one tap away")
        XCTAssertTrue(activities.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["open-lifts"].exists && app.buttons["open-library"].exists)
        shot(app, "record-strength", theme)
        tapWhenReady(app.buttons["filter-lift"])
        let find = app.textFields["pick-lift-search"]
        startTyping(find)
        find.typeText("squat")
        shot(app, "record-pick-lift", theme)
        tapWhenReady(app.buttons["pick-lift-ex-squat"])
        let lift = app.buttons["filter-on-lift"]
        XCTAssertTrue(lift.waitForExistence(timeout: 5))
        XCTAssertTrue(lift.isSelected)
        XCTAssertTrue(workouts.matching(NSPredicate(format: "label CONTAINS 'of Barbell Squat'")).firstMatch.waitForExistence(timeout: 5))
        shot(app, "record-one-lift", theme)
        tapWhenReady(app.buttons["filters-clear"])
        XCTAssertTrue(chips.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Strength"].isSelected, "the side stays")

        // Endurance: one kind, taken away again by its chip.
        tapWhenReady(app.buttons["Endurance"])
        XCTAssertTrue(workouts.firstMatch.waitForNonExistence(timeout: 5))
        shot(app, "record-endurance", theme)
        tapWhenReady(app.buttons["Ski"])
        XCTAssertTrue(app.buttons["activity-a-ski"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["activity-a-trail"].waitForNonExistence(timeout: 5))
        tapWhenReady(app.buttons["filter-on-kind"])
        XCTAssertTrue(app.buttons["Runs"].waitForExistence(timeout: 5))
        tapWhenReady(app.buttons["Runs"])
        tapWhenReady(app.buttons["Track"])
        XCTAssertTrue(app.buttons["activity-a-track"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["activity-a-trail"].exists)
        shot(app, "record-track", theme)

        // With a stretch of time, and kept while another tab is up.
        tapWhenReady(app.buttons["record-dates"])
        // A row of the system's own menu, whose height is not ours.
        XCTAssertTrue(app.buttons["Last 3 months"].waitForExistence(timeout: 5))
        app.buttons["Last 3 months"].tap()
        XCTAssertTrue(app.buttons["filter-on-span"].waitForExistence(timeout: 5))
        XCTAssertEqual(chips.count, 3)
        tapWhenReady(app.buttons["tab-train"])
        tapWhenReady(app.buttons["tab-record"])
        XCTAssertTrue(app.buttons["filter-on-ground"].waitForExistence(timeout: 5))

        // An opened page has no filters, and only the way back.
        tapWhenReady(app.buttons["filters-clear"])
        let run = app.buttons["activity-a-trail"]
        for _ in 0..<8 {
            guard !(run.waitForExistence(timeout: 2) && run.isHittable) else { break }
            app.swipeUp()
        }
        tapWhenReady(run)
        XCTAssertTrue(app.buttons["Overview"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Endurance"].waitForNonExistence(timeout: 5) && app.buttons["record-dates"].waitForNonExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["Endurance"].waitForExistence(timeout: 5))

        // The search goes with the filters, and says when there is nothing.
        tapWhenReady(app.buttons["All"])
        let search = app.textFields["record-search"]
        startTyping(search)
        search.typeText("trail")
        XCTAssertTrue(run.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["activity-a-ski"].exists)
        tapWhenReady(app.buttons["Strength"])
        XCTAssertTrue(app.staticTexts["Nothing here matches “trail”."].waitForExistence(timeout: 5))
    }

    private func open(_ theme: String, _ more: String...) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-\(theme)"] + more
        app.launch()
        tapWhenReady(app.buttons["tab-record"])
        XCTAssertTrue(app.textFields["record-search"].waitForExistence(timeout: 8))
        return app
    }

    private func tapWhenReady(_ e: XCUIElement) {
        XCTAssertTrue(e.waitForExistence(timeout: 8), "\(e) missing")
        XCTAssertGreaterThanOrEqual(e.frame.height, 43.5)
        e.tap()
    }

    /// The box round a line of text takes the touch: 14 points under the line is still in it.
    private func startTyping(_ field: XCUIElement) {
        XCTAssertTrue(field.waitForExistence(timeout: 8), "\(field) missing")
        field.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5)).withOffset(CGVector(dx: 0, dy: 14)).tap()
    }

    private func shot(_ app: XCUIApplication, _ name: String, _ theme: String) {
        sleep(1)
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = "\(name)-\(theme)"
        a.lifetime = .keepAlways
        add(a)
    }
}
