// The offline map in -demo mode (ST-179): opened by itself from the Endurance
// list, then a run's own map with its steepness, in light and dark. The locate
// button is seen, never tapped: the system's own question would follow.
// Screenshots are attached. Made-up data only.
import XCTest

final class TrailMapTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testTrailMapLight() { walk("light") }
    func testTrailMapDark() { walk("dark") }

    private func shot(_ app: XCUIApplication, _ name: String, _ theme: String) {
        Thread.sleep(forTimeInterval: 4) // the map draws after it appears
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = "\(name)-\(theme)"
        a.lifetime = .keepAlways
        add(a)
    }

    private func tapWhenReady(_ e: XCUIElement) {
        XCTAssertTrue(e.waitForExistence(timeout: 8), "\(e) missing")
        e.tap()
    }

    private func walk(_ theme: String) {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-\(theme)"]
        // As in WalkthroughScreenshots: the simulator reads this Mac's disk.
        app.launchEnvironment["DEMO_MAP"] = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("MapPack", isDirectory: true).path
        app.launch()
        tapWhenReady(app.buttons["tab-record"])
        tapWhenReady(app.buttons["Endurance"])

        // The map by itself: no run, so nothing to colour.
        tapWhenReady(app.buttons["open-map"])
        let locate = app.buttons["map-locate"]
        XCTAssertTrue(locate.waitForExistence(timeout: 8))
        XCTAssertGreaterThanOrEqual(locate.frame.height, 44)
        XCTAssertFalse(app.buttons["map-tint"].exists)
        shot(app, "trail-map", theme)

        // Another look, and a part turned off and on again.
        tapWhenReady(app.buttons["map-look"])
        tapWhenReady(app.buttons["map-look-\(theme == "dark" ? "ink" : "poster")"])
        shot(app, "trail-map-look", theme)
        // Light on a dark phone too, and the picker says so.
        for _ in 0..<3 where !app.buttons["map-look-sunlight"].isHittable { app.scrollViews["map-look-sheet"].swipeUp() }
        tapWhenReady(app.buttons["map-look-sunlight"])
        XCTAssertTrue(app.staticTexts["map-look-note"].waitForExistence(timeout: 5))
        shot(app, "trail-map-sunlight", theme)
        let contours = app.switches["map-part-contours"].firstMatch
        // The sheet is swiped, not the map above it.
        let sheet = app.scrollViews["map-look-sheet"]
        // All of the switch: one cut off by the screen's edge counts as hittable, and the tap misses.
        for _ in 0..<3 where !(contours.isHittable && contours.frame.maxY < app.frame.maxY - 40) { sheet.swipeUp() }
        XCTAssertEqual(contours.value as? String, "1")
        contours.switches.firstMatch.tap()
        XCTAssertEqual(contours.value as? String, "0")
        contours.switches.firstMatch.tap()
        for _ in 0..<3 where !app.buttons["map-look-standard"].isHittable { sheet.swipeDown() }
        tapWhenReady(app.buttons["map-look-standard"])
        app.buttons["Close"].tap()
        app.buttons["Done"].tap()
        XCTAssertTrue(locate.waitForNonExistence(timeout: 5))

        // A run: its climbs in words, then its map by steepness and back.
        let run = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Long trail run'")).firstMatch
        for _ in 0..<6 where !(run.waitForExistence(timeout: 2) && run.isHittable) { app.swipeUp() }
        tapWhenReady(run)
        let map = app.buttons["run-map"]
        XCTAssertTrue(map.waitForExistence(timeout: 8))
        // Its page alone: the record's own switch is gone, and the page has one of its parts.
        XCTAssertFalse(app.buttons["Strength"].exists)
        tapWhenReady(app.buttons["Splits"])
        XCTAssertTrue(app.staticTexts["Biggest climbs"].waitForExistence(timeout: 5))
        // The watch's own laps first; a switch shows the splits, ten and then all of them.
        let tables = app.descendants(matching: .any)["laps-or-splits"].firstMatch
        XCTAssertTrue(tables.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["split-1"].exists)
        tapWhenReady(tables.buttons["Splits"])
        XCTAssertTrue(app.buttons["split-1"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["split-1"].label.hasPrefix("Km 1, "), app.buttons["split-1"].label)
        shot(app, "run-splits", theme)
        XCTAssertFalse(app.buttons["split-25"].exists)
        let all = app.buttons["splits-all"]
        for _ in 0..<4 where !all.isHittable { app.swipeUp() }
        tapWhenReady(all)
        XCTAssertTrue(app.buttons["split-25"].waitForExistence(timeout: 5))
        // One of them on the map: the playhead stands where it began.
        let one = app.buttons["split-8"]
        for _ in 0..<4 where !one.isHittable { app.swipeDown() }
        tapWhenReady(one)
        let began = app.descendants(matching: .any).matching(identifier: "playhead").matching(NSPredicate(format: "value CONTAINS 'Pace'")).firstMatch
        XCTAssertTrue(began.waitForExistence(timeout: 5))
        XCTAssertTrue(map.waitForExistence(timeout: 5) && map.isHittable, "the page is back at its map")
        shot(app, "run-split-on-map", theme)
        tapWhenReady(app.buttons["playhead-clear"].firstMatch)
        tapWhenReady(map)
        let colour = app.buttons["map-tint"], legend = app.descendants(matching: .any)["tint-legend"].firstMatch
        XCTAssertTrue(colour.waitForExistence(timeout: 8))
        XCTAssertFalse(legend.exists, "the map opens plain")
        for kind in ["Pace", "Heart rate", "Steepness"] {
            colour.tap()
            tapWhenReady(app.buttons[kind].firstMatch)
            XCTAssertTrue(legend.waitForExistence(timeout: 5))
            shot(app, "trail-map-\(kind.lowercased().replacingOccurrences(of: " ", with: "-"))", theme)
        }
        // One tap and the playhead is at the day's best.
        // The page under the map has a playhead of its own.
        let best = app.buttons.matching(identifier: "highlight-Fastest minute")
        XCTAssertTrue(best.firstMatch.waitForExistence(timeout: 8))
        // The map's own comes a moment after the map, before or after the page's.
        // The page's is covered, so it cannot be tapped.
        var own: XCUIElement?
        for _ in 0..<20 where own == nil {
            own = best.allElementsBoundByIndex.first(where: \.isHittable)
            if own == nil { Thread.sleep(forTimeInterval: 0.5) }
        }
        XCTAssertNotNil(own, "the map has no best minute to tap")
        own?.tap()
        let moved = app.descendants(matching: .any).matching(identifier: "playhead").matching(NSPredicate(format: "value CONTAINS 'Pace'")).firstMatch
        XCTAssertTrue(moved.waitForExistence(timeout: 5))
        shot(app, "trail-map-highlight", theme)
        // Remembered, until it is one colour again.
        app.buttons["Done"].tap()
        tapWhenReady(map)
        XCTAssertTrue(legend.waitForExistence(timeout: 8), "the choice is remembered")
        colour.tap()
        tapWhenReady(app.buttons["One colour"].firstMatch)
        XCTAssertTrue(legend.waitForNonExistence(timeout: 5))
        app.buttons["Done"].tap()

        tapWhenReady(app.buttons["Splits"])
        for _ in 0..<6 where !app.staticTexts["Biggest climbs"].isHittable { app.swipeUp() }
        shot(app, "run-climbs", theme)
        app.terminate()
    }
}
