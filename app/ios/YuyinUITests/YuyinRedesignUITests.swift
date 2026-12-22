import XCTest

final class YuyinRedesignUITests: XCTestCase {
    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        // The simulator's default language can vary by runner image. Use the app's own
        // test hook to make this test deterministic, then relaunch in English.
        app.launchArguments = ["-demo", "-shot", "-setlang", "en"]
        app.launch()
        sleep(2)
        app.terminate()
        app.launchArguments = ["-demo", "-shot"]
        app.launch()
    }

    override func tearDownWithError() throws {
        app?.terminate()
    }

    func testThreeTabsFavoriteAndLegacyHub() throws {
        // Status home: recording controls and latest transcripts.
        XCTAssertTrue(app.buttons["capture-toggle"].waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertTrue(app.staticTexts["Latest transcripts"].exists)
        let toggle = app.buttons["capture-toggle"]
        XCTAssertEqual(toggle.label, "Pause")
        toggle.tap()
        XCTAssertTrue(app.staticTexts["capture-state"].waitForExistence(timeout: 4))
        XCTAssertEqual(toggle.label, "Resume")
        toggle.tap()
        XCTAssertEqual(toggle.label, "Pause")
        let mark = app.buttons["capture-mark"]
        mark.tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "identifier == %@ AND label == %@", "capture-mark", "Marked")).firstMatch.waitForExistence(timeout: 4))
        let play = app.buttons["Play audio"].firstMatch
        XCTAssertTrue(play.waitForExistence(timeout: 5))
        play.tap()
        XCTAssertTrue(app.staticTexts["Demo audio unavailable"].waitForExistence(timeout: 5))
        let search = app.buttons["Search recent transcripts"]
        search.tap()
        let field = app.textFields["Search recent transcripts"]
        XCTAssertTrue(field.waitForExistence(timeout: 5))
        field.tap()
        field.typeText("zzzzzzqq")
        XCTAssertTrue(app.staticTexts["No matching transcripts"].waitForExistence(timeout: 6))
        app.buttons["Cancel"].firstMatch.tap()
        XCTAssertEqual(app.tabBars.buttons.count, 3, app.debugDescription)

        // Favorite the first transcript directly from the list, then un-save it.
        let save = app.buttons["Save as inspiration"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 5), app.debugDescription)
        for _ in 0..<4 { if save.isHittable { break }; app.swipeUp() }
        save.tap()
        let unsave = app.buttons["Unsave"].firstMatch
        XCTAssertTrue(unsave.waitForExistence(timeout: 5), app.debugDescription)
        unsave.tap()
        XCTAssertTrue(app.buttons["Save as inspiration"].firstMatch.waitForExistence(timeout: 5), app.debugDescription)

        // Summary tab: date-grouped timeline content should render from demo data.
        app.tabBars.buttons.element(boundBy: 1).tap()
        XCTAssertTrue(app.staticTexts["Planning dinner before heading out"].waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertTrue(app.staticTexts["Summary"].exists)

        // All tab: rows should exist and both hub sheets should open and close.
        app.tabBars.buttons.element(boundBy: 2).tap()
        XCTAssertTrue(app.staticTexts["Quick access"].waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.staticTexts["Device center"].exists)
        XCTAssertTrue(app.staticTexts["Insights & sparks"].exists)

        app.staticTexts["Device center"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Device center"].waitForExistence(timeout: 8), app.debugDescription)
        let done = app.buttons["Done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 4), app.debugDescription)
        done.tap()
        XCTAssertTrue(app.staticTexts["Quick access"].waitForExistence(timeout: 6), app.debugDescription)

        app.staticTexts["Insights & sparks"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Insights & sparks"].waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.buttons["Done"].firstMatch.waitForExistence(timeout: 4), app.debugDescription)
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Quick access"].waitForExistence(timeout: 6), app.debugDescription)

        // Back to the first tab; the three top-level destinations must still work.
        app.tabBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.buttons["capture-toggle"].waitForExistence(timeout: 8), app.debugDescription)
    }

    func testPendantFiltersEditHideAndCalendar() throws {
        XCTAssertTrue(app.buttons["capture-toggle"].waitForExistence(timeout: 12), app.debugDescription)

        // Bring the latest transcript controls into view.
        let onlyMine = app.buttons["Only mine"].firstMatch
        let edit = app.buttons["Edit"].firstMatch
        XCTAssertTrue(onlyMine.waitForExistence(timeout: 5), app.debugDescription)
        for _ in 0..<5 { if onlyMine.isHittable && edit.isHittable { break }; app.swipeUp() }
        onlyMine.tap()
        XCTAssertTrue(onlyMine.isSelected, app.debugDescription)

        // Enter editing: transcript rows expose edit and hide actions.
        edit.tap()
        let editLine = app.buttons["Edit transcript"].firstMatch
        let hideLine = app.buttons["Hide this transcript"].firstMatch
        XCTAssertTrue(editLine.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(hideLine.exists, app.debugDescription)
        hideLine.tap()

        // Hiding is soft and immediately undoable.
        XCTAssertTrue(app.staticTexts["Transcript hidden"].waitForExistence(timeout: 5), app.debugDescription)
        let undo = app.buttons["Undo"].firstMatch
        XCTAssertTrue(undo.waitForExistence(timeout: 3), app.debugDescription)
        undo.tap()
        XCTAssertTrue(app.buttons["Hide this transcript"].firstMatch.waitForExistence(timeout: 8), app.debugDescription)
        let done = app.buttons["Done"].firstMatch
        if done.waitForExistence(timeout: 3) { done.tap() }

        // Summary: calendar-selected day with day summary, segment summaries, and day editor.
        app.tabBars.buttons.element(boundBy: 1).tap()
        XCTAssertTrue(app.staticTexts["Summary"].waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertTrue(app.staticTexts["Day summary"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.staticTexts["Segment summaries"].exists, app.debugDescription)
        XCTAssertTrue(app.buttons["Today"].exists, app.debugDescription)

        let yesterday = Calendar.current.date(byAdding: .day, value: -1, to: Date())!
        let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyy-MM-dd"
        let yesterdayKey = f.string(from: yesterday)
        let dayCell = app.buttons[yesterdayKey].firstMatch
        if !dayCell.exists {
            app.buttons["calendar-toggle"].tap()
            if !dayCell.exists { app.buttons["Previous month"].tap() }
        }
        XCTAssertTrue(dayCell.waitForExistence(timeout: 5))
        if dayCell.exists {
            dayCell.tap()
            XCTAssertTrue(dayCell.isSelected, app.debugDescription)
            XCTAssertTrue(app.staticTexts["Day summary"].waitForExistence(timeout: 8), app.debugDescription)
        }

        app.buttons["Today"].tap()
        let source = app.buttons.matching(NSPredicate(format: "identifier BEGINSWITH 'scene-source-'")).firstMatch
        XCTAssertTrue(source.waitForExistence(timeout: 8))
        for _ in 0..<3 { if source.isHittable { break }; app.swipeUp() }
        source.tap()
        XCTAssertTrue(app.navigationBars["Transcript"].waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.buttons["Edit transcript"].firstMatch.waitForExistence(timeout: 6))
        XCTAssertFalse(app.buttons["Hide this block"].firstMatch.exists)
        app.buttons["Done"].firstMatch.tap()
        for _ in 0..<3 { if app.buttons["Edit day"].firstMatch.isHittable { break }; app.swipeDown() }
        let editDay = app.buttons["Edit day"].firstMatch
        XCTAssertTrue(editDay.waitForExistence(timeout: 8), app.debugDescription)
        for _ in 0..<3 { if editDay.isHittable { break }; app.swipeUp() }
        editDay.tap()
        XCTAssertTrue(app.navigationBars["Edit day"].waitForExistence(timeout: 10), app.debugDescription)
        XCTAssertTrue(app.buttons["Done"].firstMatch.waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(app.buttons["Edit transcript"].firstMatch.exists, app.debugDescription)
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Edit day"].waitForExistence(timeout: 8), app.debugDescription)

        // Leave the shared filter preference in its default state for other tests.
        app.tabBars.buttons.element(boundBy: 0).tap()
        let all = app.buttons["All"].firstMatch
        if all.waitForExistence(timeout: 3), !all.isSelected { all.tap() }
    }
}
