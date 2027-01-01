import XCTest

@MainActor
final class ReviewInteractionTests: XCTestCase {
    let app = XCUIApplication(bundleIdentifier: "com.gaoyiming.MoneyNote.SettingsRegression")
    override func setUpWithError() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = ["--preview-data", "--review-fixture"]
        app.launch()
        XCTAssertTrue(app.buttons["reviewAlert"].waitForExistence(timeout: 12), app.debugDescription)
    }
    override func tearDownWithError() throws { app.terminate() }

    private func reach(_ e: XCUIElement) -> XCUIElement {
        for _ in 0..<5 {
            if e.exists && e.isHittable { return e }
            app.swipeUp()
        }
        XCTAssertTrue(e.isHittable, app.debugDescription)
        return e
    }

    func testDismissKeepsInsightAndCandidateNeedsConfirmation() {
        app.buttons["关闭复盘提醒"].tap()
        XCTAssertTrue(app.buttons["reviewAlert"].waitForNonExistence(timeout: 4))
        app.buttons["mainTab-2"].tap()
        XCTAssertTrue(app.staticTexts["财务概览"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["原则执行情况"].exists)
        let insight = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "测试消费提醒")).firstMatch
        reach(insight).tap()
        XCTAssertTrue(app.buttons["confirmProposal"].waitForExistence(timeout: 4))
        reach(app.buttons["confirmProposal"]).tap()
        XCTAssertTrue(app.navigationBars["确认新原则"].waitForExistence(timeout: 4))
        app.buttons["取消"].tap()
        XCTAssertTrue(app.buttons["confirmProposal"].waitForExistence(timeout: 4))
        reach(app.buttons["confirmProposal"]).tap()
        XCTAssertTrue(app.navigationBars["确认新原则"].waitForExistence(timeout: 4))
        app.buttons["确认"].tap()
        XCTAssertTrue(app.buttons["confirmProposal"].waitForNonExistence(timeout: 4))
        app.navigationBars.buttons.element(boundBy: 0).tap()
        app.swipeDown()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "每月检查续费项目")).firstMatch.waitForExistence(timeout: 4))
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.lifetime = .keepAlways
        screenshot.name = "review-page"
        add(screenshot)
    }

    func testCashCalibrationAndModelSetupRemainOptIn() {
        app.buttons["mainTab-2"].tap()
        reach(app.buttons["calibrateCash"]).tap()
        let input = app.textFields["reviewCash"]
        XCTAssertTrue(input.waitForExistence(timeout: 4))
        input.tap()
        input.typeText("12000")
        app.buttons["保存"].tap()
        XCTAssertTrue(app.buttons["calibrateCash"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["calibrateCash"].label.contains("12,000"), app.debugDescription)
        reach(app.buttons["calibrateCash"]).tap()
        XCTAssertTrue(input.waitForExistence(timeout: 4))
        input.tap()
        input.typeText("3200.45")
        app.buttons["保存"].tap()
        XCTAssertTrue(app.buttons["calibrateCash"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["calibrateCash"].label.contains("3,200.45"))
        app.buttons["reviewSettings"].tap()
        XCTAssertTrue(app.buttons["reviewEnable"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["reviewEnable"].isEnabled)
        app.buttons["模型设置"].tap()
        XCTAssertTrue(app.buttons["saveReviewModels"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts["API Key 仅保存在本机钥匙串"].exists || app.staticTexts["API Key"].exists)
    }

    func testMonthlyIncomeCanBeEditedWithoutChangingCashOrEnablingAI() {
        app.buttons["mainTab-2"].tap()
        let cash = app.buttons["calibrateCash"]
        XCTAssertTrue(cash.waitForExistence(timeout: 4))
        let before = cash.label
        app.buttons["reviewSettings"].tap()
        let link = app.descendants(matching: .any)["monthlyIncomes"].firstMatch
        XCTAssertTrue(link.waitForExistence(timeout: 4))
        link.tap()
        let parts = Calendar.current.dateComponents([.year, .month], from: .now)
        let target = app.buttons[String(format: "income-%04d-%02d", parts.year!, parts.month!)]
        XCTAssertTrue(target.waitForExistence(timeout: 4))
        reach(target).tap()
        let amount = app.textFields["monthlyEstimate"]
        XCTAssertTrue(amount.waitForExistence(timeout: 4))
        amount.tap()
        amount.typeText("8800.25")
        app.buttons["保存"].tap()
        XCTAssertTrue(target.waitForExistence(timeout: 4))
        XCTAssertTrue(target.label.contains("8,800.25"), target.label)
        reach(target).tap()
        XCTAssertTrue(app.staticTexts["原预测"].waitForExistence(timeout: 4))
        app.buttons["取消"].tap()
        app.navigationBars["每月预期收入"].buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["复盘设置"].waitForExistence(timeout: 4))
        XCTAssertFalse(app.buttons["reviewEnable"].isEnabled)
        app.buttons["关闭"].tap()
        XCTAssertTrue(cash.waitForExistence(timeout: 4))
        XCTAssertEqual(cash.label, before)
    }

    func testPreferenceRequiresExplicitConfirmation() {
        app.buttons["reviewAlert"].tap()
        reach(app.buttons["记住这个偏好"]).tap()
        XCTAssertTrue(app.navigationBars["记住这个偏好"].waitForExistence(timeout: 4))
        let text = app.descendants(matching: .any)["reviewText"].firstMatch
        XCTAssertTrue(text.waitForExistence(timeout: 3))
        text.tap()
        text.typeText("Test preference")
        app.buttons["确认"].tap()
        XCTAssertTrue(app.staticTexts["Test preference"].waitForExistence(timeout: 4))
        app.buttons["完成"].tap()
        app.buttons["mainTab-2"].tap()
        reach(app.buttons["管理原则"]).tap()
        XCTAssertTrue(app.buttons["Test preference"].waitForExistence(timeout: 4))
    }

    func testFeedbackAndHistoryRanges() {
        app.buttons["reviewAlert"].tap()
        reach(app.buttons["本次合理"]).tap()
        let alert = app.alerts.firstMatch
        XCTAssertTrue(alert.waitForExistence(timeout: 3))
        alert.buttons["确认"].tap()
        app.buttons["完成"].tap()
        XCTAssertTrue(app.buttons["reviewAlert"].waitForNonExistence(timeout: 4))
        app.buttons["mainTab-2"].tap()
        for name in ["本周", "本月", "本季度", "本年"] {
            let option = app.segmentedControls.buttons[name].firstMatch
            reach(option).tap()
            XCTAssertTrue(option.isSelected)
        }
    }
}
