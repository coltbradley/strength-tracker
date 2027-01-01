// A still picture of a run in -demo mode: every layout and look is drawn as it
// would be sent, the map is moved by hand, and the picture goes to the share
// sheet. Then the line alone, which needs no map. Made-up data only.
import XCTest

final class RoutePictureTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testPictureOnTheMap() {
        let app = open("light", map: true)
        app.chooseOnMap("Share picture")
        let picture = app.descendants(matching: .any)["route-picture"].firstMatch
        XCTAssertTrue(picture.waitForExistence(timeout: 10), "no picture: \(app.debugDescription)")
        ready(app)
        // What another test chose is still kept on this phone.
        app.buttons["route-picture-layout-plain"].firstMatch.tap()
        app.buttons["Light"].firstMatch.tap()
        app.buttons["4:5"].firstMatch.tap()

        for layout in ["plain", "large", "poster", "map", "over"] {
            app.buttons["route-picture-layout-\(layout)"].firstMatch.tap()
            Thread.sleep(forTimeInterval: 2)
            shot(app, "picture-\(layout)", "light")
        }
        let before = picture.screenshot().pngRepresentation
        let hold = picture.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3))
        hold.press(forDuration: 0.1, thenDragTo: picture.coordinate(withNormalizedOffset: CGVector(dx: 0.75, dy: 0.35)))
        picture.pinch(withScale: 1.6, velocity: 1)
        Thread.sleep(forTimeInterval: 1.5)
        XCTAssertNotEqual(before, picture.screenshot().pngRepresentation, "a finger does not move the map")
        shot(app, "picture-moved", "light")
        app.buttons["route-picture-whole"].firstMatch.tap()

        part(app, "Map")
        for look in ["poster", "ink", "painted", "summer", "paper"] {
            let button = app.buttons["route-picture-look-\(look)"].firstMatch
            for _ in 0..<4 where !button.isHittable { app.buttons["route-picture-look-ink"].firstMatch.swipeLeft(velocity: .slow) }
            button.tap()
            ready(app)
            shot(app, "picture-look-\(look)", "light")
        }
        let paint = app.buttons["route-picture-tint"].firstMatch
        if !paint.isHittable { app.scrollViews.element(boundBy: app.scrollViews.count - 1).swipeUp(velocity: .slow) }
        paint.tapAtRest()
        app.buttons["Heart rate"].firstMatch.tapAtRest()
        Thread.sleep(forTimeInterval: 2)
        shot(app, "picture-painted-by-heart-rate", "light")
        XCTAssertEqual(app.switches["route-picture-hide-ends"].firstMatch.value as? String, "1", "the ends are left off unless asked for")

        part(app, "Numbers")
        app.buttons["route-picture-figure-pace"].firstMatch.tap()
        app.buttons["Splits"].firstMatch.tap()
        shot(app, "picture-numbers", "light")
        send(app, "light")
        app.buttons["route-picture-close"].firstMatch.tap()
        XCTAssertTrue(app.buttons["map-more"].waitForExistence(timeout: 8))
        app.terminate()
    }

    func testPictureLineOnlyDark() {
        let app = open("dark", map: false)
        let here = app.buttons["picture-here"].firstMatch
        // While the page slides in, whether it can be pressed has no answer.
        XCTAssertTrue(app.buttons["Overview"].waitForExistence(timeout: 8))
        XCTAssertTrue(app.buttons["Endurance"].waitForNonExistence(timeout: 5))
        for _ in 0..<4 where !(here.exists && here.isHittable) { app.swipeUp(velocity: .slow) }
        XCTAssertTrue(here.waitForExistence(timeout: 8), "no picture without a map: \(app.debugDescription)")
        here.tapAtRest()
        XCTAssertTrue(app.descendants(matching: .any)["route-picture"].firstMatch.waitForExistence(timeout: 8))
        shot(app, "picture-line", "dark")
        app.buttons["route-picture-layout-poster"].firstMatch.tap()
        app.buttons["Story"].firstMatch.tap()
        app.buttons["Dark"].firstMatch.tap()
        shot(app, "picture-line-story", "dark")
        part(app, "Map")
        XCTAssertFalse(app.buttons["route-picture-look-ink"].exists, "a look without its map")
        shot(app, "picture-line-map", "dark")
        send(app, "dark")
        app.terminate()
    }

    private func part(_ app: XCUIApplication, _ name: String) { app.segmentedControls["route-picture-part"].buttons[name].tap() }

    /// The map wears what was asked for.
    private func ready(_ app: XCUIApplication) {
        let share = app.buttons["route-picture-share"].firstMatch
        let can = XCTNSPredicateExpectation(predicate: NSPredicate(format: "isEnabled == true"), object: share)
        XCTAssertEqual(XCTWaiter().wait(for: [can], timeout: 90), .completed, "no map: \(app.debugDescription)")
        Thread.sleep(forTimeInterval: 3)
    }

    private func send(_ app: XCUIApplication, _ theme: String) {
        app.buttons["route-picture-share"].firstMatch.tap()
        let sheet = app.otherElements["ActivityListView"].firstMatch
        XCTAssertTrue(sheet.waitForExistence(timeout: 90), "no share sheet: \(app.debugDescription)")
        Thread.sleep(forTimeInterval: 2)
        shot(app, "picture-sent", theme)
        let close = app.buttons["header.closeButton"].firstMatch.exists ? app.buttons["header.closeButton"].firstMatch : app.buttons["Close"].firstMatch
        close.tap()
        XCTAssertTrue(sheet.waitForNonExistence(timeout: 8))
    }

    private func shot(_ app: XCUIApplication, _ name: String, _ theme: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = "\(name)-\(theme)"
        a.lifetime = .keepAlways
        add(a)
    }

    private func open(_ theme: String, map: Bool) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-\(theme)"]
        if map {
            app.launchEnvironment["DEMO_MAP"] = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
                .appendingPathComponent("MapPack", isDirectory: true).path
        }
        app.launch()
        tapWhenReady(app.buttons["tab-record"])
        tapWhenReady(app.buttons["Endurance"])
        let run = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Long trail run'")).firstMatch
        for _ in 0..<6 {
            guard !(run.waitForExistence(timeout: 2) && run.isHittable) else { break }
            app.swipeUp()
        }
        tapWhenReady(run)
        guard map else { return app }
        tapWhenReady(app.buttons["run-map"])
        tapWhenReady(app.buttons["map-3d"])
        let drawn = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value == 'Drawn'"), object: app.descendants(matching: .any)["run-terrain"].firstMatch)
        XCTAssertEqual(XCTWaiter().wait(for: [drawn], timeout: 90), .completed, "not drawn: \(app.debugDescription)")
        Thread.sleep(forTimeInterval: 3)
        return app
    }

    private func tapWhenReady(_ e: XCUIElement) {
        XCTAssertTrue(e.waitForExistence(timeout: 8), "\(e) missing")
        e.tapAtRest()
    }
}
