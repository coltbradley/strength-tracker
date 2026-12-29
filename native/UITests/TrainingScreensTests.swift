// The Trends tab with the screens behind it, and the training week opened from
// Program, in -demo mode. Screenshots are attached in light and dark. Made-up
// data only.
import XCTest

final class TrainingScreensTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testWeekLight() { week("light") }
    func testWeekDark() { week("dark") }
    func testSeasonLight() { season("light") }
    func testSeasonDark() { season("dark") }
    func testLiftsLight() { lifts("light") }
    func testLiftsDark() { lifts("dark") }
    func testZonesLight() { zones("light") }
    func testZonesDark() { zones("dark") }
    func testRunTotalsLight() { runTotals("light") }
    func testRunTotalsDark() { runTotals("dark") }
    func testBodyLight() { body("light") }
    func testBodyDark() { body("dark") }

    private func shot(_ app: XCUIApplication, _ name: String, _ theme: String) {
        Thread.sleep(forTimeInterval: 1)
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = "\(name)-\(theme)"
        a.lifetime = .keepAlways
        add(a)
    }

    /// In sight. One scrolled behind the title bar still counts as hittable, and
    /// the bar takes the tap.
    private func clear(_ e: XCUIElement, _ app: XCUIApplication) -> Bool {
        guard e.exists, e.isHittable else { return false }
        let bar = app.navigationBars.firstMatch
        return !bar.exists || e.frame.midY < bar.frame.minY || e.frame.minY >= bar.frame.maxY || bar.frame.contains(e.frame)
    }

    private func reveal(_ e: XCUIElement, _ app: XCUIApplication, swipes: Int = 25) {
        _ = e.waitForExistence(timeout: 1)
        for _ in 0..<swipes {
            guard !clear(e, app) else { break }
            let bar = app.navigationBars.firstMatch
            if e.exists, bar.exists, e.frame.minY < bar.frame.maxY { app.swipeDown(velocity: .slow) } else { app.swipeUp() }
        }
    }

    /// Down the page until `e` can be pressed; it must be a finger's height.
    private func press(_ e: XCUIElement, _ app: XCUIApplication, swipes: Int = 25) {
        reveal(e, app, swipes: swipes)
        // A read that ends now moves the page, and the tap lands beside it.
        for _ in 0..<20 {
            let before = e.exists ? e.frame : .null
            Thread.sleep(forTimeInterval: 0.3)
            if e.exists, e.frame == before { break }
        }
        reveal(e, app, swipes: swipes)
        XCTAssertTrue(clear(e, app), "\(e) out of reach")
        XCTAssertGreaterThanOrEqual(e.frame.height, 43.9, "\(e)")
        e.tap()
    }

    private func back(_ app: XCUIApplication) { app.navigationBars.buttons.firstMatch.tap() }

    /// Nothing may be wider than the phone.
    private func fits(_ e: XCUIElement, _ app: XCUIApplication) {
        XCTAssertGreaterThanOrEqual(e.frame.minX, 0, "\(e)")
        XCTAssertLessThanOrEqual(e.frame.maxX, app.frame.maxX, "\(e)")
    }

    private func launch(_ theme: String) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-\(theme)"]
        app.launch()
        XCTAssertTrue(app.buttons["tab-program"].waitForExistence(timeout: 10))
        return app
    }

    /// Trends, with what is worth noticing first and inside the screen.
    private func trends(_ theme: String) -> XCUIApplication {
        let app = launch(theme)
        app.buttons["tab-trends"].tap()
        let first = app.staticTexts["Worth noticing"].firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        fits(first, app)
        return app
    }

    /// Program: the week, the one before it, and back to this one.
    private func week(_ theme: String) {
        let app = launch(theme)
        app.buttons["tab-program"].tap()
        press(app.buttons["open-training-week"], app)
        let earlier = app.buttons["Earlier week"]
        XCTAssertTrue(earlier.waitForExistence(timeout: 8))
        XCTAssertTrue(app.staticTexts["Totals"].waitForExistence(timeout: 8))
        shot(app, "week", theme)
        app.swipeUp()
        shot(app, "week-totals", theme)
        press(earlier, app, swipes: 0)
        XCTAssertTrue(app.buttons["This week"].isEnabled)
        shot(app, "week-earlier", theme)
        press(app.buttons["This week"], app, swipes: 0)
        app.buttons["Done"].tap()
        XCTAssertTrue(earlier.waitForNonExistence(timeout: 5))
    }

    private func season(_ theme: String) {
        let app = trends(theme)
        shot(app, "trends", theme)
        press(app.buttons["open-season"], app)
        XCTAssertTrue(app.staticTexts["Phases"].waitForExistence(timeout: 8))
        shot(app, "season", theme)
        // A phase that has started leads to what it did.
        press(app.buttons["open-phase-report"].firstMatch, app)
        XCTAssertTrue(app.descendants(matching: .any)["block-summary"].firstMatch.waitForExistence(timeout: 8))
        shot(app, "season-phase-report", theme)
        back(app)
        XCTAssertTrue(app.navigationBars["Races and season"].waitForExistence(timeout: 5))
        app.swipeUp()
        shot(app, "season-phases", theme)
        back(app)
        XCTAssertTrue(app.navigationBars["Trends"].waitForExistence(timeout: 5))
    }

    private func lifts(_ theme: String) {
        behind("open-strength", "Strength", theme) { app in
            let all = app.buttons["open-lift-trends"]
            reveal(all, app)
            press(all, app)
            XCTAssertTrue(app.navigationBars["Lifts and records"].waitForExistence(timeout: 8))
            shot(app, "open-lift-trends", theme)
            back(app)
            XCTAssertTrue(app.navigationBars["Strength"].waitForExistence(timeout: 5))
        }
    }
    /// Two deep: the running page, then the zones on top of it.
    private func zones(_ theme: String) {
        behind("open-running", "Running", theme) { app in
            press(app.buttons["open-zones"], app)
            XCTAssertTrue(app.navigationBars["Zones"].waitForExistence(timeout: 8))
            shot(app, "open-zones", theme)
            back(app)
            XCTAssertTrue(app.navigationBars["Running"].waitForExistence(timeout: 5))
        }
    }
    /// In Record, over the runs: time and distance run lead the card. Each range changes both, and
    /// a tap on a number draws it.
    private func runTotals(_ theme: String) {
        let app = launch(theme)
        app.buttons["tab-record"].tap()
        XCTAssertTrue(app.buttons["Endurance"].waitForExistence(timeout: 8))
        app.buttons["Endurance"].tap()
        let time = app.buttons["run-time"], distance = app.buttons["run-distance"]
        reveal(distance, app)
        app.buttons["This week"].firstMatch.tap()
        XCTAssertTrue(time.label.contains("72 min"), time.label)
        XCTAssertTrue(time.label.contains("so far"), time.label)
        XCTAssertTrue(distance.label.contains("12.3 km"), distance.label)
        fits(time, app)
        fits(distance, app)
        press(time, app)
        XCTAssertTrue(time.isSelected)
        shot(app, "run-totals-week", theme)
        press(distance, app)
        XCTAssertTrue(distance.isSelected && !time.isSelected)
        for range in ["4 weeks", "3 months", "Year"] {
            let before = time.label
            // Not the way to the year, which has the same name.
            app.buttons.matching(NSPredicate(format: "label == %@ AND identifier != 'open-year'", range)).firstMatch.tap()
            XCTAssertTrue(time.waitForExistence(timeout: 5))
            XCTAssertNotEqual(time.label, before)
            XCTAssertTrue(distance.isSelected, "the chart keeps to the number that was tapped")
            shot(app, "run-totals-\(range.replacingOccurrences(of: " ", with: "-").lowercased())", theme)
        }
        // Left as the other tests find it.
        app.buttons["This week"].firstMatch.tap()
        time.tap()
    }

    private func body(_ theme: String) {
        behind("open-body", "Body", theme) { app in
            for span in ["Today", "7 days", "30 days", "3 months", "Year"] {
                choose(span, app)
                XCTAssertTrue(app.staticTexts["body-reading"].waitForExistence(timeout: 5), "\(span) opens with no sentence")
                shot(app, "open-body-\(span.replacingOccurrences(of: " ", with: ""))", theme)
                // The switch stays while the page scrolls.
                app.swipeUp()
                shot(app, "open-body-\(span.replacingOccurrences(of: " ", with: ""))-more", theme)
                XCTAssertTrue(self.span(app).isHittable, "the switch went away")
                app.swipeDown()
            }
            // The range chosen last is the one it opens on.
            choose("30 days", app)
            back(app)
            press(app.buttons["open-body"], app)
            let kept = app.buttons["30 days"].firstMatch
            XCTAssertTrue(kept.waitForExistence(timeout: 8) || span(app).label.contains("30 days") || (span(app).value as? String)?.contains("30 days") == true)
            // In a row of five the chosen one is marked; a menu names only that one.
            if isRow(app) { XCTAssertTrue(kept.isSelected) }
        }
    }

    /// Five words in a row, or at the largest text one button that opens them as a menu.
    private func isRow(_ app: XCUIApplication) -> Bool { app.segmentedControls["body-span"].exists || app.segmentedControls.firstMatch.exists }

    private func span(_ app: XCUIApplication) -> XCUIElement {
        isRow(app) ? app.buttons["Today"].firstMatch : app.descendants(matching: .any)["body-span"].firstMatch
    }

    private func choose(_ name: String, _ app: XCUIApplication) {
        XCTAssertTrue(app.descendants(matching: .any)["body-span"].firstMatch.waitForExistence(timeout: 8) || app.segmentedControls.firstMatch.exists)
        if !isRow(app) { span(app).tap() }
        // In the open menu the item is the last of that name: the button has the chosen one's too.
        let all = app.buttons.matching(NSPredicate(format: "label == %@", name))
        XCTAssertTrue(all.firstMatch.waitForExistence(timeout: 5), "no \(name)")
        all.element(boundBy: isRow(app) ? 0 : all.count - 1).tap()
    }

    /// A screen behind a card, and back.
    private func behind(_ name: String, _ title: String, _ theme: String, then: (XCUIApplication) -> Void = { _ in }) {
        let app = trends(theme)
        let link = app.buttons[name]
        reveal(link, app)
        shot(app, "trends-\(name)", theme)
        press(link, app)
        XCTAssertTrue(app.navigationBars[title].waitForExistence(timeout: 8), "\(name) did not open \(title)")
        shot(app, name, theme)
        then(app)
        back(app)
        XCTAssertTrue(app.navigationBars["Trends"].waitForExistence(timeout: 5))
    }
}
