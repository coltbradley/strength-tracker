// Walks the main flows in -demo mode and saves a screenshot of each screen,
// in light and dark, for side-by-side review with the PWA. Writes PNGs to
// $SCREENSHOT_DIR (pass TEST_RUNNER_SCREENSHOT_DIR to xcodebuild); without it
// the screenshots are only attached to the test result.
import XCTest

final class WalkthroughScreenshots: XCTestCase {
    override func setUp() { continueAfterFailure = false }

    func testWalkthroughLight() throws { try walk(.light) }
    func testWalkthroughDark() throws { try walk(.dark) }

    func shot(_ app: XCUIApplication, _ name: String, _ mode: XCUIDevice.Appearance) {
        let png = app.screenshot().pngRepresentation
        let a = XCTAttachment(data: png, uniformTypeIdentifier: "public.png")
        a.name = "\(name)-\(mode == .dark ? "dark" : "light")"
        a.lifetime = .keepAlways
        add(a)
        if let dir = ProcessInfo.processInfo.environment["SCREENSHOT_DIR"] {
            try? png.write(to: URL(fileURLWithPath: dir).appendingPathComponent("\(a.name!).png"))
        }
    }

    func tapWhenReady(_ e: XCUIElement) {
        XCTAssertTrue(e.waitForExistence(timeout: 8), "\(e) missing")
        e.tap()
    }

    func walk(_ mode: XCUIDevice.Appearance) throws {
        XCUIDevice.shared.appearance = mode
        let theme = mode == .dark ? "-dark" : "-light"

        let login = XCUIApplication()
        login.launchArguments = ["-login", theme]
        login.launch()
        XCTAssertTrue(login.textFields["login-email"].waitForExistence(timeout: 8))
        shot(login, "01-sign-in", mode)
        login.terminate()

        let app = XCUIApplication()
        app.launchArguments = ["-demo", theme]
        // A real piece of map, small enough to keep here. The simulator reads this Mac's disk.
        app.launchEnvironment["DEMO_MAP"] = URL(fileURLWithPath: #filePath).deletingLastPathComponent()
            .appendingPathComponent("MapPack", isDirectory: true).path
        app.launch()
        XCTAssertTrue(app.buttons["start-pw-fixture-1"].waitForExistence(timeout: 10))
        // One line says what waits and why. A yes is saved and moves nothing.
        let line = app.buttons["today-line"]
        XCTAssertTrue(line.waitForExistence(timeout: 8))
        XCTAssertTrue(line.label.contains("volume down 40%"), line.label)
        shot(app, "02-today", mode)
        line.tap()
        XCTAssertTrue(app.buttons["today-line-accept"].waitForExistence(timeout: 5))
        shot(app, "02-today-line", mode)
        app.buttons["today-line-accept"].tap()
        XCTAssertTrue(app.staticTexts["today-line-answered"].waitForExistence(timeout: 5))
        app.buttons["today-line-done"].tap()
        XCTAssertTrue(app.buttons["today-line-done"].waitForNonExistence(timeout: 5))

        // The coach's proposed injury history: a yes/no, not a fact until yes.
        // It is asked under the workout, never over it.
        XCTAssertTrue(app.buttons["start-pw-fixture-1"].isHittable, "the workout starts without scrolling")
        XCTAssertTrue(app.buttons["proposal-yes"].waitForExistence(timeout: 5))
        for _ in 0..<5 {
            guard !app.buttons["proposal-yes"].isHittable else { break }
            app.swipeUp(velocity: .slow)
        }
        shot(app, "02a-injury-proposal", mode)
        tapWhenReady(app.buttons["proposal-yes"])
        XCTAssertTrue(app.buttons["proposal-yes"].waitForNonExistence(timeout: 5))

        for _ in 0..<5 {
            guard !app.buttons["check-in"].isHittable else { break }
            app.swipeDown(velocity: .slow)
        }
        tapWhenReady(app.buttons["check-in"])
        tapWhenReady(app.buttons["Still there"])   // the open left-knee episode
        XCTAssertTrue(app.staticTexts["pain-match"].waitForExistence(timeout: 5))
        // How much it hurts: optional, all eleven answers as large as a finger, and taken back by a second tap.
        XCTAssertTrue(app.staticTexts["0 is no pain, 10 is the worst pain. Optional."].exists)
        for n in ["pain-0", "pain-10", "pain-3"] {
            tapWhenReady(app.buttons[n])
            XCTAssertTrue(app.buttons[n].isSelected, n)
            XCTAssertGreaterThanOrEqual(min(app.buttons[n].frame.width, app.buttons[n].frame.height), 43.5, n)
        }
        XCTAssertFalse(app.buttons["pain-0"].isSelected)
        app.buttons["pain-3"].tap()
        XCTAssertFalse(app.buttons["pain-3"].isSelected)
        app.buttons["pain-3"].tap()
        tapWhenReady(app.buttons["impact-modified"])
        tapWhenReady(app.buttons["tag-slept_badly"])
        shot(app, "02b-check-in-pain", mode)
        tapWhenReady(app.buttons["checkin-save"])
        XCTAssertTrue(app.staticTexts["checkin-line"].waitForExistence(timeout: 5), "a check-in gives a line back")
        shot(app, "02b-check-in-saved", mode)
        tapWhenReady(app.buttons["checkin-done"])
        XCTAssertTrue(app.buttons["start-pw-fixture-1"].waitForExistence(timeout: 5))

        // Program tab: the coach's draft, then this week.
        tapWhenReady(app.buttons["tab-program"])
        XCTAssertTrue(app.staticTexts["draft-name"].waitForExistence(timeout: 5))
        shot(app, "02c-program-draft", mode)
        app.swipeUp()
        shot(app, "02d-program-week", mode)
        app.swipeDown()
        XCTAssertFalse(app.buttons["draft-confirm"].isEnabled, "a claimed coach's program waits for the lifter's word")
        tapWhenReady(app.descendants(matching: .any)["draft-attest"].firstMatch)
        tapWhenReady(app.buttons["draft-confirm"])
        XCTAssertTrue(app.staticTexts["draft-name"].waitForNonExistence(timeout: 5))
        tapWhenReady(app.buttons["tab-train"])
        XCTAssertTrue(app.buttons["start-pw-fixture-1"].waitForExistence(timeout: 5))

        // Coach: one turn, streamed.
        tapWhenReady(app.buttons["open-coach"])
        XCTAssertTrue(app.buttons["coach-attach"].waitForExistence(timeout: 5), "photos and files can be attached")
        let input = app.textFields["coach-input"].exists ? app.textFields["coach-input"] : app.textViews["coach-input"]
        XCTAssertTrue(input.waitForExistence(timeout: 5))
        input.tap()
        input.typeText("How should I go today?")
        tapWhenReady(app.buttons["coach-send"])
        XCTAssertTrue(app.staticTexts.containing(NSPredicate(format: "label CONTAINS 'bar speed drops'")).firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(app.staticTexts["112.5 kg"].waitForExistence(timeout: 5), "a table is drawn as cells, not as pipes")
        XCTAssertTrue(app.staticTexts["3*5"].exists, "a set scheme is not read as italics")
        XCTAssertTrue(app.descendants(matching: .any).containing(NSPredicate(format: "label CONTAINS '(example.com)'")).firstMatch.exists,
                      "a link shows the host it opens")
        shot(app, "02e-coach", mode)
        tapWhenReady(app.buttons["Close"])

        tapWhenReady(app.buttons["start-pw-fixture-1"])
        XCTAssertTrue(app.buttons["log-set"].waitForExistence(timeout: 8))
        shot(app, "03-focus", mode)

        XCTAssertTrue(app.staticTexts["plate-text"].exists, "the plate picture is drawn for a barbell")
        XCTAssertTrue(app.staticTexts["last-time"].waitForExistence(timeout: 5), "Last time is shown")
        // The rack is taken: what would do instead, and back without choosing.
        tapWhenReady(app.buttons["session-menu"])
        tapWhenReady(app.buttons["Swap this lift"])
        XCTAssertTrue(app.buttons["swap-ex-legpress"].waitForExistence(timeout: 8))
        shot(app, "03b-something-else", mode)
        app.buttons["Cancel"].firstMatch.tap()
        app.buttons["log-set"].tap()
        sleep(2) // the demo transport acknowledges after a moment: On this phone -> Saved
        shot(app, "04-rest-last-set", mode)

        // Note on the last set.
        tapWhenReady(app.buttons["note"])
        let note = app.textViews["note-text"].exists ? app.textViews["note-text"] : app.textFields["note-text"]
        XCTAssertTrue(note.waitForExistence(timeout: 5))
        note.tap()
        note.typeText("Bar speed good")
        // A late keyboard moves the sheet.
        let save = app.buttons["note-save"]
        XCTAssertTrue(save.waitForExistence(timeout: 5))
        for _ in 0..<12 {
            let before = save.frame
            Thread.sleep(forTimeInterval: 0.5)
            if save.frame == before, app.keyboards.firstMatch.exists { break }
        }
        shot(app, "05-note", mode)
        tapWhenReady(app.buttons["note-save"])
        XCTAssertTrue(app.staticTexts["last-set-note"].waitForExistence(timeout: 5))

        tapWhenReady(app.buttons["mode-list"])
        shot(app, "06-list", mode)
        tapWhenReady(app.buttons["change-order"])
        XCTAssertTrue(app.buttons["move-down-ex-squat"].waitForExistence(timeout: 5))
        shot(app, "06b-order", mode)
        tapWhenReady(app.buttons["order-done"])

        // Superset: Romanian Deadlift (A1) then Face Pull (A2), member by member.
        tapWhenReady(app.descendants(matching: .any)["entry-ex-rdl"].firstMatch)
        XCTAssertTrue(app.staticTexts["focus-title"].waitForExistence(timeout: 5))
        shot(app, "07-superset-a1", mode)
        app.buttons["log-set"].tap()
        sleep(1)
        shot(app, "08-superset-a2", mode)
        app.buttons["log-set"].tap()
        sleep(1)

        // Per-hand dumbbells, this workout in lb.
        tapWhenReady(app.buttons["mode-list"])
        let row = app.descendants(matching: .any)["entry-ex-row"].firstMatch
        if !row.isHittable { app.swipeUp() }
        tapWhenReady(row)
        tapWhenReady(app.buttons["session-menu"])
        tapWhenReady(app.buttons["lb"])
        sleep(1)
        shot(app, "09-per-hand-lb", mode)
        app.buttons["log-set"].tap()
        sleep(2)
        shot(app, "10-per-hand-logged", mode)

        tapWhenReady(app.buttons["fix-last-card"])
        XCTAssertTrue(app.textFields["fix-load"].waitForExistence(timeout: 5))
        shot(app, "11-fix-last", mode)
        app.buttons["Cancel"].tap()

        // Skip the rest of the rows, with a reason; written at Finish.
        tapWhenReady(app.buttons["skip"])
        let reason = app.textFields["skip-reason"]
        XCTAssertTrue(reason.waitForExistence(timeout: 5))
        reason.tap()
        reason.typeText("Grip gone")
        shot(app, "12-skip", mode)
        // The keyboard lifts the sheet: touched on the way, the button is missed.
        let confirm = app.buttons["skip-confirm"]
        XCTAssertTrue(confirm.waitForExistence(timeout: 5))
        var place = CGRect.null
        for _ in 0..<12 {
            guard confirm.frame != place else { break }
            place = confirm.frame; Thread.sleep(forTimeInterval: 0.5)
        }
        confirm.tap()
        XCTAssertTrue(confirm.waitForNonExistence(timeout: 5), "the skip was not taken")

        tapWhenReady(app.buttons["session-menu"])
        tapWhenReady(app.buttons["Finish session"])
        XCTAssertTrue(app.buttons["finish"].waitForExistence(timeout: 5))
        let summary = app.staticTexts["workout-summary"]
        XCTAssertTrue(summary.waitForExistence(timeout: 8), "the finish says how it went against last time")
        let said = summary.label
        XCTAssertTrue(said.contains("last time") && !said.contains("%"), said)
        shot(app, "13-finish", mode)
        app.buttons["finish"].tap()
        XCTAssertTrue(app.buttons["session-done"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "identifier == 'workout-summary' AND label == %@", said)).firstMatch
            .waitForExistence(timeout: 8), "the workout's own page says the same: \(said)")
        shot(app, "13a-finished", mode)
        app.buttons["session-done"].tap()

        tapWhenReady(app.buttons["tab-record"])
        sleep(1)
        shot(app, "14-record", mode)

        // Every lift, and from there the library: the lifter's own first, and one exercise's page.
        app.buttons["Lifts"].tap()
        tapWhenReady(app.buttons["open-library"])
        tapWhenReady(app.buttons["library-own-ex-squat"])
        XCTAssertTrue(app.buttons["exercise-own"].waitForExistence(timeout: 5))
        shot(app, "14a-exercise", mode)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.textFields["library-search"].waitForExistence(timeout: 5))
        shot(app, "14b-library", mode)
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.textFields["lifts-search"].waitForExistence(timeout: 5))
        shot(app, "14c-lifts", mode)

        // A lift: its records, and a goal moved, unpinned and put back (ST-155).
        tapWhenReady(app.buttons["lift-ex-squat"])
        XCTAssertTrue(app.staticTexts["Barbell Squat"].waitForExistence(timeout: 5))
        let goal = app.buttons["goal-row"]
        XCTAssertTrue(goal.waitForExistence(timeout: 5))
        shot(app, "15-lift", mode)
        for _ in 0..<3 {
            guard !goal.isHittable else { break }
            app.swipeUp()
        }
        goal.tap()
        XCTAssertTrue(app.staticTexts["135 kg"].waitForExistence(timeout: 5))
        if !app.buttons["goal-unpin"].isHittable { app.swipeUp() }
        app.buttons["goal-up"].tap()
        XCTAssertTrue(app.staticTexts["137.5 kg"].waitForExistence(timeout: 5))
        shot(app, "15-lift-goal", mode)
        app.buttons["goal-unpin"].tap()
        tapWhenReady(app.buttons["goal-undo"])
        XCTAssertTrue(app.staticTexts["137.5 kg"].waitForExistence(timeout: 5))
        // Back to the lifts, and to the record.
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.textFields["lifts-search"].waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()

        // Runs, from made-up reads (ST-179).
        tapWhenReady(app.buttons["Endurance"])
        let run = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Long trail run'")).firstMatch
        XCTAssertTrue(app.buttons["add-activity"].waitForExistence(timeout: 5))
        shot(app, "17-runs", mode)
        for _ in 0..<6 {
            guard !(run.waitForExistence(timeout: 2) && run.isHittable) else { break }
            app.swipeUp()
        }
        run.tap()
        let map = app.buttons["run-map"]
        XCTAssertTrue(map.waitForExistence(timeout: 5), "no map on the run: \(app.debugDescription)")
        Thread.sleep(forTimeInterval: 4) // the map draws after it appears
        shot(app, "18-run", mode)
        tapWhenReady(map)
        XCTAssertTrue(app.buttons["map-more"].waitForExistence(timeout: 8))
        Thread.sleep(forTimeInterval: 4)
        shot(app, "18-run-map", mode)
        app.buttons["Done"].tap()
        tapWhenReady(app.buttons["Charts"])
        app.swipeUp()
        shot(app, "19-run-charts", mode)
        app.swipeDown()
        app.navigationBars.buttons.firstMatch.tap()

        // A track run as the workout it was: its reps race, and one says more.
        let track = app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS 'Track'")).firstMatch
        for _ in 0..<6 {
            guard !(track.waitForExistence(timeout: 2) && track.isHittable) else { break }
            app.swipeUp()
        }
        track.tap()
        XCTAssertTrue(app.staticTexts["2 × 800 m, 4 × 400 m"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Strength"].exists, "an opened page has the screen to itself")
        shot(app, "19a-track", mode)
        tapWhenReady(app.buttons["race-play"])
        sleep(3)
        shot(app, "19b-track-race", mode)
        let rep = app.buttons["rep-1"]
        for _ in 0..<3 {
            guard !(rep.waitForExistence(timeout: 2) && rep.isHittable) else { break }
            app.swipeUp()
        }
        rep.tap()
        shot(app, "19c-track-rep", mode)
        app.navigationBars.buttons.firstMatch.tap()
        tapWhenReady(app.buttons["Strength"])

        // A finished session: what was skipped and why, and a set's note.
        // Once sent, the workout just finished is the server's to list, and the
        // demo's server never does; until then it is a row above this one.
        let rows = app.buttons.matching(identifier: "history-row")
        let upper = rows.matching(NSPredicate(format: "label CONTAINS 'Upper A'"))
        XCTAssertTrue(upper.firstMatch.waitForExistence(timeout: 5), "no past session listed")
        // The oldest of them: the one just finished may still be above it.
        for _ in 0..<4 {
            guard !upper.element(boundBy: upper.count - 1).isHittable else { break }
            app.swipeUp()
        }
        let past = upper.element(boundBy: upper.count - 1)
        tapWhenReady(past)
        XCTAssertTrue(app.staticTexts["Left knee felt fine, stopped a rep early."].waitForExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Face Pull · Cable station busy"].exists)
        shot(app, "16-past-session", mode)
        tapWhenReady(app.buttons["session-share"])
        XCTAssertTrue(app.descendants(matching: .any)["session-picture"].firstMatch.waitForExistence(timeout: 5))
        shot(app, "16b-share-picture", mode)
        app.buttons["picture-close"].tap()
        // A lift's "Lift history" leads to its page.
        for _ in 0..<3 {
            guard !app.buttons["session-lift-ex-squat"].isHittable else { break }
            app.swipeUp()
        }
        app.buttons["session-lift-ex-squat"].tap()
        XCTAssertTrue(app.descendants(matching: .any)["lift-lead"].firstMatch.waitForExistence(timeout: 5))

        // The week as one page, from Trends.
        tapWhenReady(app.buttons["tab-trends"])
        let review = app.buttons["open-week-review"]
        for _ in 0..<12 {
            guard !(review.waitForExistence(timeout: 1) && review.isHittable) else { break }
            app.swipeUp()
        }
        review.tap()
        XCTAssertTrue(app.staticTexts["What you did"].waitForExistence(timeout: 8))
        shot(app, "20-week-review", mode)
        app.swipeUp()
        shot(app, "20a-week-review-coming", mode)
        app.terminate()
    }
}
