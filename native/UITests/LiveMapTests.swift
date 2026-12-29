// The map a phone makes around a run, from the real map servers. Run by hand
// (TEST_RUNNER_LIVE_MAPS=1): a server that is down is no fault of the app, so
// CI does not ask them. The runs are the made-up ones.
import XCTest

final class LiveMapTests: XCTestCase {
    func testTheMapComesByItself() throws {
        try XCTSkipUnless(ProcessInfo.processInfo.environment["LIVE_MAPS"] != nil, "asks real servers")
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-demo"]
        app.launchEnvironment["LIVE_MAPS"] = "1"
        app.launch()
        for id in ["tab-record", "Endurance"] {
            XCTAssertTrue(app.buttons[id].waitForExistence(timeout: 20))
            app.buttons[id].tap()
        }
        let run = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Long trail run'")).firstMatch
        for _ in 0..<6 {
            guard !(run.waitForExistence(timeout: 2) && run.isHittable) else { break }
            app.swipeUp()
        }
        run.tap()
        let map = app.buttons["run-map"].firstMatch
        XCTAssertTrue(map.waitForExistence(timeout: 90), "no map came: \(app.debugDescription)")
        Thread.sleep(forTimeInterval: 4)
        keep(app, "live-page")
        map.tap()
        XCTAssertTrue(app.buttons["map-more"].waitForExistence(timeout: 10))
        Thread.sleep(forTimeInterval: 5)
        keep(app, "live-map")
    }

    private func keep(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot())
        a.name = name
        a.lifetime = .keepAlways
        add(a)
    }
}
