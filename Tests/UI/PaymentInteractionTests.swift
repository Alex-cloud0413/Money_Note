import XCTest

@MainActor
final class PaymentInteractionTests: XCTestCase {
    private let app = XCUIApplication(bundleIdentifier: "com.gaoyiming.MoneyNote.SettingsRegression")

    private func tap(_ control: XCUIElement) {
        XCTAssertTrue(control.waitForExistence(timeout: 5), control.description)
        for _ in 0..<4 where !control.isHittable { app.swipeUp() }
        XCTAssertTrue(control.isHittable)
        control.tap()
    }

    func testUnpaidInstallmentOnlyImpactsCashAfterConfirmation() {
        continueAfterFailure = false
        app.launchArguments = ["--preview-data"]
        app.launch()
        defer { app.terminate() }
        let buttons = app.buttons
        for id in ["addTransaction", "清空", "9", "0", "entryNext", "娱乐"] { tap(buttons[id]) }
        tap(app.switches["分期"])
        tap(buttons["分期付款"])
        let first = app.switches["entryFirstPaid"]
        XCTAssertTrue(first.waitForExistence(timeout: 4))
        XCTAssertEqual(first.value as? String, "0")
        tap(buttons["saveTransaction"])
        tap(buttons["关闭提示"])
        tap(buttons["mainTab-1"])
        tap(app.segmentedControls["statsMetric"].buttons["实际支出"])
        let category = buttons["category-娱乐"]
        XCTAssertFalse(category.exists)
        tap(buttons["mainTab-0"])
        tap(buttons["dayAllocationToggle"].firstMatch)
        let pending = buttons.matching(NSPredicate(format: "label CONTAINS %@", "待付")).firstMatch
        tap(pending)
        tap(buttons["entryNext"])
        tap(buttons["娱乐"])
        tap(app.switches["entryConfirmedPaid"])
        tap(buttons["saveTransaction"])
        tap(buttons["关闭提示"])
        tap(buttons["mainTab-1"])
        tap(app.segmentedControls["statsMetric"].buttons["实际支出"])
        XCTAssertTrue(category.waitForExistence(timeout: 4))
        XCTAssertTrue(category.label.contains("30.00"), category.label)
    }
}
