// A made-up ski day in -demo mode (ST-179): on Today beside the lifting, in the
// Endurance list, and on its own page with its runs, their names from the map on
// the phone, and one run brought out. Light and dark; screenshots are attached.
import XCTest

final class SkiDayTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testSkiDayLight() { walk("light") }
    func testSkiDayDark() { walk("dark") }

    /// Asked for on the day's own page, made without the 3D view, and played there.
    func testFilm() {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-light", "-short-film"]
        app.launchEnvironment["DEMO_MAP"] = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("MapPack", isDirectory: true).path
        app.launch()
        tapWhenReady(app.buttons["tab-record"])
        tapWhenReady(app.buttons["Endurance"])
        tapWhenReady(app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Ski day' AND label CONTAINS '2,280 m'")).firstMatch)
        let ask = app.buttons["film-here"]
        XCTAssertTrue(ask.waitForExistence(timeout: 8))
        XCTAssertEqual(ask.label, "Make a film")
        reach(ask, in: app)
        ask.tapAtRest()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'film of this ski day'")).firstMatch.waitForExistence(timeout: 8))
        shot(app, "ski-film-sheet", "light")
        tapWhenReady(app.buttons["film-make"])
        XCTAssertTrue(app.buttons["film-ready"].firstMatch.waitForExistence(timeout: 300), "no film: \(app.debugDescription)")
        tapWhenReady(app.buttons["film-close"])
        let ready = NSPredicate(format: "label == 'Film ready'")
        wait(for: [expectation(for: ready, evaluatedWith: ask)], timeout: 8)
        ask.tap()
        XCTAssertTrue(app.buttons["film-share"].waitForExistence(timeout: 8))
        shot(app, "ski-film", "light", after: 2)
        app.terminate()
    }

    private func shot(_ app: XCUIApplication, _ name: String, _ theme: String, after: TimeInterval = 1) {
        Thread.sleep(forTimeInterval: after)
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = "\(name)-\(theme)"
        a.lifetime = .keepAlways
        add(a)
    }

    private func tapWhenReady(_ e: XCUIElement) {
        XCTAssertTrue(e.waitForExistence(timeout: 8), "\(e) missing")
        e.tap()
    }

    /// The page under an open map has a playhead of its own.
    private func topmost(_ all: XCUIElementQuery) -> XCUIElement {
        XCTAssertTrue(all.firstMatch.waitForExistence(timeout: 8))
        // The map's own comes a moment after the map, before or after the page's.
        // The page's is covered, so it cannot be tapped.
        for _ in 0..<20 {
            if let own = all.allElementsBoundByIndex.first(where: \.isHittable) { return own }
            Thread.sleep(forTimeInterval: 0.5)
        }
        return all.firstMatch
    }

    private func reach(_ e: XCUIElement, in app: XCUIApplication) {
        for _ in 0..<8 {
            guard !(e.exists && e.isHittable) else { break }
            app.swipeUp()
        }
        XCTAssertTrue(e.exists && e.isHittable, "\(e) out of reach")
    }

    private func walk(_ theme: String) {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-\(theme)"]
        // As in TrailMapTests: the simulator reads this Mac's disk.
        app.launchEnvironment["DEMO_MAP"] = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("MapPack", isDirectory: true).path
        app.launch()

        // Today: a line under the lifting, which opens the day.
        let today = app.buttons["done-activity-a-ski"]
        XCTAssertTrue(today.waitForExistence(timeout: 10))
        reach(today, in: app)
        XCTAssertGreaterThanOrEqual(today.frame.height, 44)
        shot(app, "ski-today", theme)
        today.tap()
        let descent = app.descendants(matching: .any)["ski-descent"].firstMatch
        XCTAssertTrue(descent.waitForExistence(timeout: 8))
        XCTAssertTrue(descent.label.contains("2,280 m") && descent.label.contains("from the watch"), descent.label)
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(descent.waitForNonExistence(timeout: 5))

        // The list, then the page.
        tapWhenReady(app.buttons["tab-record"])
        tapWhenReady(app.buttons["Endurance"])
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Ski day' AND label CONTAINS '2,280 m'")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 8))
        shot(app, "ski-list", theme)
        row.tap()
        XCTAssertTrue(app.buttons["run-map"].waitForExistence(timeout: 8))
        shot(app, "ski-page", theme, after: 4)

        // A run named from the map, brought out and put back.
        let run = app.buttons["ski-row-9"]
        reach(run, in: app)
        XCTAssertGreaterThanOrEqual(run.frame.height, 44)
        let named = expectation(for: NSPredicate(format: "label CONTAINS 'Run 5' AND label CONTAINS 'Drop Stone' AND label CONTAINS 'expert'"), evaluatedWith: run)
        wait(for: [named], timeout: 8)
        XCTAssertTrue(app.buttons["ski-row-7"].label.contains("Off the marked runs"), "between the pistes it says so")
        let climb = app.buttons["ski-row-8"]
        XCTAssertTrue(climb.label.contains("Climb 1") && climb.label.contains("320 m up"), climb.label)
        shot(app, "ski-runs", theme)
        run.tap()
        let whole = app.buttons["ski-whole-day"]
        XCTAssertTrue(whole.waitForExistence(timeout: 5))
        shot(app, "ski-run-picked", theme, after: 3)

        // The credits open by themselves, not the map under them.
        app.buttons["map-credits"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label CONTAINS 'Open Database License'")).firstMatch.waitForExistence(timeout: 5))
        shot(app, "ski-credits", theme)
        app.buttons["Close"].firstMatch.tap()

        // The painted trail map in both its styles, then the flat map, with a
        // switch for skiing.
        tapWhenReady(app.buttons["run-map"])
        let painted = app.descendants(matching: .any)["ski-picture"].firstMatch
        XCTAssertTrue(painted.waitForExistence(timeout: 60), "the resort is painted")
        shot(app, "ski-trail-map-golden", theme)
        // A part off, and the picture is drawn without it; it is remembered.
        func shows(_ what: String) {
            let drawn = expectation(for: NSPredicate(format: "value CONTAINS %@", what), evaluatedWith: painted)
            wait(for: [drawn], timeout: 60)
        }
        app.chooseOnMap("What the map shows")
        let names = app.switches["ski-part-dayNames"].firstMatch, parts = app.scrollViews["ski-picture-sheet"]
        XCTAssertTrue(parts.waitForExistence(timeout: 5))
        shot(app, "ski-parts", theme)
        for _ in 0..<4 {
            guard !(names.isHittable && names.frame.maxY < app.frame.maxY - 40) else { break }
            parts.swipeUp()
        }
        XCTAssertEqual(names.value as? String, "1")
        names.switches.firstMatch.tap()
        XCTAssertEqual(names.value as? String, "0")
        shows("Names of your runs and lifts")
        for _ in 0..<3 {
            guard !app.buttons["ski-picture-look"].firstMatch.isHittable else { break }
            parts.swipeDown()
        }
        tapWhenReady(app.buttons["ski-picture-look"].firstMatch)
        tapWhenReady(app.buttons["Frost"].firstMatch)
        shows("Frost, without")
        // Back on, for whoever opens the map next.
        for _ in 0..<4 {
            guard !(names.isHittable && names.frame.maxY < app.frame.maxY - 40) else { break }
            parts.swipeUp()
        }
        names.switches.firstMatch.tap()
        XCTAssertEqual(names.value as? String, "1")
        app.buttons["Close"].firstMatch.tap()

        // The playhead: a moment of the day on the picture, then on the other maps.
        let playhead = app.descendants(matching: .any)["playhead"].firstMatch
        XCTAssertTrue(playhead.waitForExistence(timeout: 5))
        XCTAssertGreaterThanOrEqual(playhead.frame.height, 44)
        playhead.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5)).press(forDuration: 0.05, thenDragTo: playhead.coordinate(withNormalizedOffset: CGVector(dx: 0.09, dy: 0.5)))
        playhead.coordinate(withNormalizedOffset: CGVector(dx: 0.09, dy: 0.5)).tap()
        XCTAssertTrue((playhead.value as? String ?? "").contains("km/h"), "\(playhead.value ?? "")")
        shot(app, "ski-trail-map-frost", theme)
        tapWhenReady(app.buttons["map-2d"])
        XCTAssertTrue(app.mapMenuHas("Show where I am"))
        XCTAssertFalse(app.mapMenuHas("Colour the route by"), "one run brought out keeps its own colour")
        shot(app, "ski-map", theme, after: 4)
        app.chooseOnMap("What the map shows")
        let part = app.switches["map-part-ski"].firstMatch
        let sheet = app.scrollViews["map-look-sheet"]
        XCTAssertTrue(sheet.waitForExistence(timeout: 5))
        for _ in 0..<4 {
            guard !(part.exists && part.isHittable) else { break }
            sheet.swipeUp()
        }
        XCTAssertEqual(part.value as? String, "1")
        part.switches.firstMatch.tap()
        XCTAssertEqual(part.value as? String, "0")
        part.switches.firstMatch.tap()
        XCTAssertEqual(part.value as? String, "1")
        app.buttons["Close"].tap()
        app.buttons["Done"].tap()

        tapWhenReady(whole)
        XCTAssertTrue(whole.waitForNonExistence(timeout: 5))

        // The whole day on the painted map, by speed. That tap can scroll the
        // page, and the middle of a half-hidden map is not the map.
        for _ in 0..<3 { app.swipeDown() }
        tapWhenReady(app.buttons["run-map"])
        app.chooseOnMap("Colour the route by", "Speed")
        XCTAssertTrue(app.descendants(matching: .any)["tint-legend"].firstMatch.waitForExistence(timeout: 5))
        tapWhenReady(app.buttons["playhead-best"])
        tapWhenReady(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Fastest, '")).firstMatch)
        shot(app, "ski-trail-map-speed", theme, after: 2)
        app.chooseOnMap("Colour the route by", "One colour")
        app.buttons["Done"].tap()
        app.terminate()
    }
}
