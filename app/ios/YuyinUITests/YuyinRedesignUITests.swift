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
        // Status home: three state cards + latest transcripts.
        XCTAssertTrue(app.staticTexts["Connections"].waitForExistence(timeout: 12), app.debugDescription)
        XCTAssertTrue(app.staticTexts["Latest transcripts"].exists)
        XCTAssertEqual(app.tabBars.buttons.count, 3, app.debugDescription)

        // Favorite the first transcript directly from the list, then un-save it.
        let save = app.buttons["Save as inspiration"].firstMatch
        XCTAssertTrue(save.waitForExistence(timeout: 5), app.debugDescription)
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
        XCTAssertTrue(app.staticTexts["All features"].waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.staticTexts["Device center"].exists)
        XCTAssertTrue(app.staticTexts["Insights & sparks"].exists)

        app.staticTexts["Device center"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Device center"].waitForExistence(timeout: 8), app.debugDescription)
        let done = app.buttons["Done"].firstMatch
        XCTAssertTrue(done.waitForExistence(timeout: 4), app.debugDescription)
        done.tap()
        XCTAssertTrue(app.staticTexts["All features"].waitForExistence(timeout: 6), app.debugDescription)

        app.staticTexts["Insights & sparks"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Insights & sparks"].waitForExistence(timeout: 8), app.debugDescription)
        XCTAssertTrue(app.buttons["Done"].firstMatch.waitForExistence(timeout: 4), app.debugDescription)
        app.buttons["Done"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["All features"].waitForExistence(timeout: 6), app.debugDescription)

        // Back to the first tab; the three top-level destinations must still work.
        app.tabBars.buttons.element(boundBy: 0).tap()
        XCTAssertTrue(app.staticTexts["Connections"].waitForExistence(timeout: 8), app.debugDescription)
    }
}
