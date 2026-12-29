// A run added from a file in -demo mode: the first try has no connection and
// the file is kept, the second lands, and the activity opens and is in the list.
// The file is endurance-sync's own made-up run; the demo's server is made up too.
import XCTest

final class ActivityFilesTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testAddARunLight() { walk("light") }
    func testAddARunDark() { walk("dark") }

    private func shot(_ app: XCUIApplication, _ name: String, _ theme: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = "\(name)-\(theme)"
        a.lifetime = .keepAlways
        add(a)
    }

    private func tapWhenReady(_ e: XCUIElement) {
        XCTAssertTrue(e.waitForExistence(timeout: 8), "\(e) missing")
        XCTAssertGreaterThanOrEqual(e.frame.height, 43.5)
        e.tap()
    }

    private func app(_ theme: String, files: [URL], _ more: String...) -> XCUIApplication {
        let app = XCUIApplication()
        app.launchArguments = ["-demo", "-\(theme)"] + more
        // As in RunTerrainTests: the simulator reads this Mac's disk.
        app.launchEnvironment["DEMO_FILES"] = files.map(\.path).joined(separator: ":")
        app.launch()
        tapWhenReady(app.buttons["tab-record"])
        app.buttons["Endurance"].tap()
        tapWhenReady(app.buttons["add-activity"])
        XCTAssertTrue(app.staticTexts["Add a run or ski day"].waitForExistence(timeout: 5))
        return app
    }

    private func walk(_ theme: String) {
        let here = URL(fileURLWithPath: #filePath)
        let run = here.deletingLastPathComponent().deletingLastPathComponent().deletingLastPathComponent()
            .appendingPathComponent("supabase/functions/endurance-sync/fixtures/synthetic-trail-run.fit")

        let app = app(theme, files: [run], "-upload-offline")
        shot(app, "add-activity-01-empty", theme)
        app.buttons["choose-activity-files"].tap()
        let retry = app.buttons["activity-try-again"]
        // The first test of all: the simulator has just started, and is slow.
        XCTAssertTrue(retry.waitForExistence(timeout: 45), "the file is kept when there is no connection")
        XCTAssertTrue(app.staticTexts["synthetic-trail-run.fit"].exists)
        shot(app, "add-activity-02-kept", theme)
        tapWhenReady(retry)

        // Added: the sheet closes and the activity is open.
        XCTAssertTrue(app.buttons["choose-activity-files"].waitForNonExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["Trail run"].waitForExistence(timeout: 8), "not opened: \(app.debugDescription)")
        shot(app, "add-activity-03-opened", theme)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.buttons["add-activity"].waitForExistence(timeout: 5))
        let row = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Trail run' AND label CONTAINS '3.6 km'")).firstMatch
        for _ in 0..<4 {
            guard !row.exists else { break }
            app.swipeUp()
        }
        XCTAssertTrue(row.exists, "the list was read again")
        app.terminate()

        // A file that is no run says so, beside one that is.
        let two = self.app(theme, files: [here, run])
        two.buttons["choose-activity-files"].tap()
        XCTAssertTrue(two.buttons["open-activity"].waitForExistence(timeout: 10))
        XCTAssertTrue(two.staticTexts["There is no finished run or ski day in this file."].exists)
        shot(two, "add-activity-04-results", theme)
        tapWhenReady(two.buttons["open-activity"])
        XCTAssertTrue(two.staticTexts["Trail run"].waitForExistence(timeout: 8))
        two.terminate()
    }
}
