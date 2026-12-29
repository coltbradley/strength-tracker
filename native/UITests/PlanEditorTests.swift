// The plan editor in -demo mode (FixturePlans applies each call the way the
// server does): plan an empty day, add a superset pair and a single exercise,
// section one, move one, save the day as a workout and drop it onto another
// date; and a day a session refers to says it is locked before anyone types.
import XCTest

final class PlanEditorTests: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func shot(_ app: XCUIApplication, _ name: String) {
        let a = XCTAttachment(data: app.screenshot().pngRepresentation, uniformTypeIdentifier: "public.png")
        a.name = name
        a.lifetime = .keepAlways
        add(a)
        if let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] {
            try? app.screenshot().pngRepresentation.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(name).png"))
        }
    }

    func tap(_ e: XCUIElement, _ app: XCUIApplication? = nil) {
        if !e.waitForExistence(timeout: 8), let app {
            for _ in 0..<4 {
                guard !e.exists else { break }
                app.swipeUp()
            }
        }
        XCTAssertTrue(e.waitForExistence(timeout: 4), "\(e) missing")
        if let app, !e.isHittable { app.swipeUp() }
        e.tap()
    }

    /// Dates in this week (Mon..Sun) with nothing planned in the demo.
    func emptyDates() -> [String] {
        var cal = Calendar(identifier: .gregorian)
        cal.firstWeekday = 2
        let today = cal.startOfDay(for: Date())
        let monday = cal.date(from: cal.dateComponents([.yearForWeekOfYear, .weekOfYear], from: today))!
        let f = DateFormatter()
        f.dateFormat = "yyyy-MM-dd"
        f.locale = Locale(identifier: "en_US_POSIX")
        let taken = Set([-6, -5, -4, 0].map { f.string(from: cal.date(byAdding: .day, value: $0, to: today)!) })
        return (0..<7).map { f.string(from: cal.date(byAdding: .day, value: $0, to: monday)!) }.filter { !taken.contains($0) }
    }

    func testPlanEditDayAndTemplate() throws {
        let app = XCUIApplication()
        app.launchArguments = ["-demo"]
        app.launch()
        tap(app.buttons["tab-program"])
        let dates = emptyDates()
        try XCTSkipIf(dates.count < 2, "this week has no two empty demo dates")

        // A day a session refers to: locked, said up front.
        tap(app.buttons.matching(identifier: "edit-pw-fixture-1").firstMatch, app)
        XCTAssertTrue(app.descendants(matching: .any)["plan-locked"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["plan-add"].exists, "a locked day offers no add")
        XCTAssertFalse(app.buttons["plan-rename"].exists, "nor a new name")
        shot(app, "plan-01-locked")
        tap(app.buttons["plan-done"])

        // Plan an empty day and build it.
        tap(app.buttons["day-\(dates[0])"], app)
        tap(app.buttons["plan-day"], app)
        tap(app.buttons["plan-add"])
        let search = app.textFields["add-search"]
        tap(search)
        search.typeText("Dips")
        tap(app.buttons["add-pick-ex-dip"])
        tap(app.buttons["add-superset"])
        tap(app.buttons["A (new)"])
        tap(app.buttons["add-save"])
        tap(search)
        search.typeText("Curl")
        tap(app.buttons["add-pick-ex-curl"])
        tap(app.buttons["add-save"])
        XCTAssertTrue(app.staticTexts["Superset A"].waitForExistence(timeout: 5), "the pair landed as one superset")
        shot(app, "plan-02-superset")

        tap(app.buttons["plan-add"])
        tap(search)
        search.typeText("Plank")
        tap(app.buttons["add-pick-ex-plank"])
        tap(app.buttons["add-save"])
        XCTAssertTrue(app.staticTexts["Plank"].waitForExistence(timeout: 5))

        // Put the plank under Activations: it moves to the top of the day.
        let plankRow = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'rx-' AND label CONTAINS 'Plank'")).firstMatch
        tap(plankRow)
        let section = app.textFields["row-section"]
        tap(section)
        section.typeText("Activations")
        tap(app.buttons["row-save"])
        XCTAssertTrue(app.buttons["section-Activations"].waitForExistence(timeout: 5))
        let headings = app.buttons["section-Activations"].frame.minY
        XCTAssertLessThan(headings, app.staticTexts["Superset A"].frame.minY, "activations run first")
        shot(app, "plan-03-sectioned")

        // Save it as a workout, then drop it onto another empty date.
        tap(app.buttons["plan-save-template"], app)
        tap(app.alerts.buttons["Save"])
        tap(app.buttons["plan-done"])
        tap(app.buttons["day-\(dates[1])"], app)
        tap(app.buttons["plan-from-template"], app)
        let saved = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'template-'")).firstMatch
        XCTAssertTrue(saved.waitForExistence(timeout: 5))
        shot(app, "plan-04-saved-workouts")
        saved.tap()
        XCTAssertTrue(app.staticTexts["Plank"].waitForExistence(timeout: 5), "the copy carries the day's exercises")
        shot(app, "plan-05-applied")
    }
}
