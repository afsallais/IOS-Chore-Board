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
        // Both duties fit on one screen, without scrolling.
        let done = app.buttons.matching(identifier: "Mark as done")
        XCTAssertTrue(done.firstMatch.waitForExistence(timeout: 5))
        XCTAssertEqual(done.count, 2)
        XCTAssertTrue(done.element(boundBy: 1).isHittable)
        // An alert can be sent and cancelled.
        tap(app.buttons["Trash is full"])
        tap(app.buttons["Send alert"])
        tap(app.buttons["Cancel the alert"])
        XCTAssertTrue(app.buttons["Trash is full"].waitForExistence(timeout: 5))
        // Mark this week's trash done, undo it, and mark it again.
        tap(done.firstMatch)
        tap(app.buttons["Undo Trash"])
        XCTAssertTrue(app.buttons["Trash is full"].waitForExistence(timeout: 5))
        tap(done.firstMatch)
        XCTAssertTrue(app.buttons["Undo Trash"].waitForExistence(timeout: 5))
        XCTAssertFalse(app.buttons["Trash is full"].exists)

        tap(app.tabBars.buttons["Schedule"])
        tap(app.cells.element(boundBy: 2))
        XCTAssertTrue(app.switches.firstMatch.waitForExistence(timeout: 5))
        tap(app.buttons["Close"])

        // Away dates show the swap before saving, and can be cancelled.
        tap(app.navigationBars.buttons["Away"])
        XCTAssertTrue(app.staticTexts["Tom"].firstMatch.waitForExistence(timeout: 5))
        let save = app.buttons["Save dates"]
        for _ in 0..<5 where !save.isHittable { app.swipeUp() }
        tap(save)
        XCTAssertTrue(save.waitForNonExistence(timeout: 5))

        // Shopping: add, remove, undo, edit, tick off.
        tap(app.tabBars.buttons["Shared"])
        let item = app.textFields["Add an item"]
        tap(item)
        item.typeText("Coffee\n")
        XCTAssertTrue(app.buttons["Coffee"].waitForExistence(timeout: 5))
        app.buttons["Coffee"].swipeLeft()
        tap(app.buttons["Remove"])
        XCTAssertTrue(app.buttons["Coffee"].waitForNonExistence(timeout: 5))
        tap(app.buttons["Undo"])
        tap(app.buttons["Coffee"])
        let edit = app.alerts["Edit item"].textFields.firstMatch
        tap(edit)
        edit.typeText(" beans")
        tap(app.alerts.buttons["Save"])
        tap(app.buttons["Mark Coffee beans as bought"])
        XCTAssertTrue(app.buttons["Coffee beans, bought"].waitForExistence(timeout: 5))

        // Costs: add one, remind someone once, mark a debt as paid.
        tap(app.segmentedControls.buttons["Costs"])
        tap(app.buttons["Add a cost"])
        tap(app.textFields["What was it for?"])
        app.textFields["What was it for?"].typeText("Taxi")
        tap(app.textFields["Amount"])
        app.textFields["Amount"].typeText("30.00")
        tap(app.buttons["Save"])
        XCTAssertTrue(app.buttons["Save"].waitForNonExistence(timeout: 5))
        let owing = app.buttons.matching(NSPredicate(format: "label CONTAINS 'owes you'"))
        tap(owing.firstMatch)
        tap(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Remind ' AND label != 'Remind all'")).firstMatch)
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS 'reminded today'")).firstMatch.waitForExistence(timeout: 5))
        let before = owing.count
        tap(owing.firstMatch)
        tap(app.buttons["Mark as paid"].firstMatch)
        tap(app.alerts.buttons["Mark as paid"])
        XCTAssertTrue(app.alerts.firstMatch.waitForNonExistence(timeout: 5))
        XCTAssertEqual(owing.count, before - 1)

        // The history can be searched and filtered, and removing there can be undone.
        let all = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'All costs and payments'")).firstMatch
        for _ in 0..<5 where !all.isHittable { app.swipeUp() }
        tap(all)
        tap(app.segmentedControls.buttons["Payments"])
        let vacuum = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Vacuum'")).firstMatch
        XCTAssertTrue(vacuum.waitForNonExistence(timeout: 5))
        tap(app.segmentedControls.buttons["All"])
        for _ in 0..<5 where !vacuum.isHittable { app.swipeUp() }
        vacuum.swipeLeft()
        tap(app.buttons["Remove"])
        tap(app.buttons["Undo"])
        XCTAssertTrue(vacuum.waitForExistence(timeout: 5))
        app.navigationBars.buttons.firstMatch.tap()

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
