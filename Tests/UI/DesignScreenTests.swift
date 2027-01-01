import XCTest
@MainActor final class DesignScreenTests: XCTestCase {
    private let app = XCUIApplication(bundleIdentifier: "com.gaoyiming.MoneyNote.SettingsRegression")
    private func shot(_ name: String) {
        let file = XCTAttachment(screenshot: app.screenshot())
        file.name = name
        file.lifetime = .keepAlways
        add(file)
    }
    func testLargeTextMonthlyAmountsFit() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = ["--preview-data", "--visual-sample",
                               "-UIPreferredContentSizeCategoryName", "UICTContentSizeCategoryAccessibilityL"]
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["addTransaction"].waitForExistence(timeout: 15))
        let all = app.descendants(matching: .any)
        let expense = all.matching(NSPredicate(format: "label == %@", "当月支出")).firstMatch
        let income = all.matching(NSPredicate(format: "label == %@", "当月收入")).firstMatch
        shot("large-text")
        XCTAssertEqual(expense.frame.midY, income.frame.midY, accuracy: 1)
        XCTAssertLessThan(expense.frame.maxX, income.frame.minX)
        XCTAssertLessThanOrEqual(income.frame.maxX, app.frame.maxX)
        XCTAssertTrue((income.value as? String)?.contains("13,050.00") == true)
    }
    func testScreens() {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = ["--preview-data", "--visual-sample", "-transactionDraft", "", "-pinnedCategoryNames", "餐饮\n交通"]
        app.launch()
        defer { app.terminate() }
        XCTAssertTrue(app.buttons["addTransaction"].waitForExistence(timeout: 15))
        shot("details")
        app.buttons["mainTab-1"].tap()
        XCTAssertTrue(app.segmentedControls["statsMetric"].waitForExistence(timeout: 5))
        shot("statistics")
        app.buttons["mainTab-2"].tap()
        XCTAssertTrue(app.buttons["calibrateCash"].waitForExistence(timeout: 5))
        shot("review")
        app.buttons["mainTab-0"].tap()
        app.buttons["设置"].tap()
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 5))
        shot("settings")
        app.buttons["完成"].tap()
        app.buttons["addTransaction"].tap()
        XCTAssertTrue(app.buttons["entryNext"].waitForExistence(timeout: 5))
        app.buttons["清空"].tap()
        app.buttons["8"].tap()
        app.buttons["6"].tap()
        shot("entry")
        app.buttons["entryNext"].tap()
        XCTAssertTrue(app.staticTexts["一级分类"].waitForExistence(timeout: 5))
        shot("categories")
    }
}
