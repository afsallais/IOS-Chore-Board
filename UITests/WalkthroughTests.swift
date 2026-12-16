import XCTest

/// Taps through the app with a made-up household (`-demo`), so it never touches real data.
final class WalkthroughTests: XCTestCase {
    func testWalkthrough() {
        continueAfterFailure = false
        let app = XCUIApplication()
        app.launchArguments = ["-demo"]
        app.launch()

        // First launch asks for a name.
        tap(app.buttons["Priya"])
        // Mark this week's trash done, then undo is offered.
        tap(app.buttons["Mark as done"].firstMatch)
        XCTAssertTrue(app.staticTexts["✓ Done"].firstMatch.waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Trash is full"].exists)

        tap(app.tabBars.buttons["Schedule"])
        tap(app.cells.element(boundBy: 2))
        XCTAssertTrue(app.switches.firstMatch.waitForExistence(timeout: 5))
        tap(app.buttons["Close"])

        tap(app.tabBars.buttons["Points"])
        tap(app.buttons["Add extra work (+5)"])
        tap(app.buttons["Cleaned sofa"])
        tap(app.buttons["Save"])
        XCTAssertTrue(app.buttons["Save"].waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.staticTexts["Cleaned sofa"].waitForExistence(timeout: 5))

        tap(app.tabBars.buttons["Settings"])
        tap(app.buttons["People, dates and kitchen groups"])
        let field = app.textFields["Add a person"]
        tap(field)
        field.typeText("Zoe\n")
        tap(app.buttons["Save"])
        XCTAssertTrue(app.buttons["People, dates and kitchen groups"].waitForExistence(timeout: 5))

        // An empty kitchen group is refused with an explanation.
        tap(app.buttons["People, dates and kitchen groups"])
        let add = app.buttons["Add a kitchen group"]
        for _ in 0..<8 where !add.isHittable { app.swipeUp() }
        tap(add)
        tap(app.buttons["Save"])
        XCTAssertTrue(app.alerts["That didn't work"].waitForExistence(timeout: 5))
        app.alerts.buttons["OK"].tap()
    }

    private func tap(_ element: XCUIElement, line: UInt = #line) {
        XCTAssertTrue(element.waitForExistence(timeout: 15), "\(element) not found", line: line)
        element.tap()
    }
}
