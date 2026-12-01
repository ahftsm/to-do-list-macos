import XCTest

final class PlannerUITests: XCTestCase {
    @MainActor
    func testCaptureTaskAndExpandPlanner() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test"]
        app.launch()

        let newTask = app.buttons["New Task"].firstMatch
        XCTAssertTrue(newTask.waitForExistence(timeout: 8))
        newTask.click()
        let title = app.textFields["Title"].firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 3))
        title.click()
        title.typeText("Review mockups")
        app.buttons["Save"].firstMatch.click()
        app.buttons["Expand Planner"].firstMatch.click()
        let captured = app.staticTexts.containing(NSPredicate(format: "label CONTAINS %@", "Review mockups")).firstMatch
        XCTAssertTrue(captured.waitForExistence(timeout: 4))
    }

    @MainActor
    func testSettingsAndFreshStore() {
        let app = XCUIApplication()
        app.launchArguments = ["--ui-test"]
        app.launch()
        XCTAssertTrue(app.staticTexts["No time blocks"].waitForExistence(timeout: 5))
        app.buttons["Expand Planner"].firstMatch.click()
        app.buttons["Settings"].firstMatch.click()
        XCTAssertTrue(app.windows["To-Do List Settings"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.switches["Reveal at right edge"].exists || app.checkBoxes["Reveal at right edge"].exists)
        XCTAssertTrue(app.buttons["Reveal Data Folder"].exists)
    }
}
