// The made-up ski season in -demo mode (ST-179): from the Endurance list to the
// season, its totals, a day with nothing known, the runs by name, another
// winter, and a day's own page. Light, dark and very large text; screenshots
// are attached.
import XCTest

final class SkiSeasonTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testSkiSeasonLight() { walk("light") }
    func testSkiSeasonDark() { walk("dark") }

    func testSkiSeasonLargeText() {
        let app = open("light", "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityXL")
        shot(app, "ski-season", "large")
        for id in ["ski-season-top", "ski-season-day-s-bare"] {
            let e = app.buttons[id]
            reach(e, in: app)
            XCTAssertGreaterThanOrEqual(e.frame.minX, 0)
            XCTAssertLessThanOrEqual(e.frame.maxX, app.frame.maxX + 1, "\(id) runs off the side")
            shot(app, id, "large")
        }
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

    private func reach(_ e: XCUIElement, in app: XCUIApplication) {
        // Toward it: a swipe for the thing above may have gone past this one, more so
        // when a film from an earlier test still has its chip over the tabs.
        for _ in 0..<16 {
            guard !(e.exists && e.isHittable) else { break }
            if e.exists, e.frame.midY < app.frame.midY { app.swipeDown(velocity: .slow) } else { app.swipeUp(velocity: .slow) }
        }
        XCTAssertTrue(e.exists && e.isHittable, "\(e) out of reach")
    }

    /// Opens the season from the Record tab.
    private func open(_ theme: String, _ more: String...) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-\(theme)"] + more
        // As in TrailMapTests: the simulator reads this Mac's disk.
        app.launchEnvironment["DEMO_MAP"] = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("MapPack", isDirectory: true).path
        app.launch()
        tapWhenReady(app.buttons["tab-record"])
        tapWhenReady(app.buttons["Endurance"])
        let entry = app.descendants(matching: .any)["ski-season"].firstMatch
        XCTAssertTrue(entry.waitForExistence(timeout: 8))
        XCTAssertGreaterThanOrEqual(entry.frame.height, 44)
        shot(app, "ski-season-entry", more.isEmpty ? theme : "large")
        reach(entry, in: app)
        entry.tapAtRest()
        XCTAssertTrue(app.staticTexts["ski-season-count"].waitForExistence(timeout: 8))
        return app
    }

    private func walk(_ theme: String) {
        let app = open(theme)
        XCTAssertEqual(app.staticTexts["ski-season-count"].label, "4 ski days")
        let descent = app.descendants(matching: .any)["ski-season-descent"].firstMatch
        XCTAssertTrue(descent.label.contains("5,490 m") && descent.label.contains("from 3 of 4 days, 1 unknown"), descent.label)
        shot(app, "ski-season", theme)

        let top = app.buttons["ski-season-top"]
        reach(top, in: app)
        XCTAssertGreaterThanOrEqual(top.frame.height, 44)
        XCTAssertTrue(top.label.contains("68 km/h"), top.label)

        // Named from the map on the phone.
        let first = app.descendants(matching: .any)["ski-season-run-0"].firstMatch
        XCTAssertTrue(first.waitForExistence(timeout: 10))
        XCTAssertTrue(first.label.contains("Fern Way") && first.label.contains("4 times on 2 days"), first.label)
        reach(first, in: app)
        shot(app, "ski-season-runs", theme)

        // A day nobody has figures for is there, and says so.
        let bare = app.buttons["ski-season-day-s-bare"]
        reach(bare, in: app)
        XCTAssertTrue(bare.label.contains("metres down unknown") && !bare.label.contains(" 0 "), bare.label)
        let tour = app.buttons["ski-season-day-s-tour"]
        reach(tour, in: app)
        XCTAssertTrue(tour.label.contains("900 m up, 910 m down"), tour.label)
        shot(app, "ski-season-days", theme)

        // A day opens its own page, and back is the season.
        let day = app.buttons["ski-season-day-a-ski"]
        for _ in 0..<4 {
            guard !(day.exists && day.isHittable) else { break }
            app.swipeDown()
        }
        XCTAssertGreaterThanOrEqual(day.frame.height, 44)
        day.tap()
        XCTAssertTrue(app.descendants(matching: .any)["ski-descent"].firstMatch.waitForExistence(timeout: 8))
        shot(app, "ski-season-opened-day", theme, after: 3)
        app.navigationBars.buttons.element(boundBy: 0).tap()

        // The winter before.
        let choose = app.buttons["ski-season-choose"]
        XCTAssertTrue(choose.waitForExistence(timeout: 8))
        // Clear of the bar: behind it, it is still called hittable, and the tap lands on the bar.
        let bar = app.navigationBars.firstMatch
        for _ in 0..<8 {
            guard !choose.isHittable || (bar.exists && choose.frame.minY < bar.frame.maxY) else { break }
            app.swipeDown()
        }
        XCTAssertTrue(choose.isHittable && !(bar.exists && choose.frame.minY < bar.frame.maxY), "the season's menu is not reached")
        XCTAssertGreaterThanOrEqual(choose.frame.height, 44 - 0.001) // 43.99999999999999 is 44
        // "Season, 2026/27": the one before it is "2025/26".
        let year = Int(choose.label.suffix(7).prefix(4)) ?? 0
        choose.tap()
        tapWhenReady(app.buttons["\(year - 1)/\(String(format: "%02d", year % 100))"].firstMatch)
        let one = expectation(for: NSPredicate(format: "label == '1 ski day'"), evaluatedWith: app.staticTexts["ski-season-count"])
        wait(for: [one], timeout: 8)
        shot(app, "ski-season-before", theme)
        app.terminate()
    }
}
