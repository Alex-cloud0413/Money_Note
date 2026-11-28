import XCTest

@MainActor
final class EntryInteractionTests: XCTestCase {
    let app = XCUIApplication(bundleIdentifier: "com.gaoyiming.MoneyNote.SettingsRegression")
    override func setUpWithError() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = ["--preview-data", "-selectedLedger", "life", "-pinnedCategoryNames", "餐饮\n交通"]
        if name.contains("GlassTabBar") || name.contains("TabsShareMonth") || name.contains("EnteringLedger") {
            app.launchArguments.append("--stress-preview-data")
        }
        app.launch()
        app.activate()
        XCTAssertEqual(app.state, .runningForeground)
        XCTAssertTrue(app.buttons["addTransaction"].waitForExistence(timeout: 15))
    }
    override func tearDownWithError() throws {
        XCUIDevice.shared.orientation = .portrait
        app.terminate()
    }
    private func visibleButton(_ id: String) -> XCUIElement {
        for _ in 0..<8 {
            if let b = app.buttons.matching(identifier: id).allElementsBoundByIndex.first(where: { $0.isHittable }) { return b }
            app.swipeUp()
        }
        XCTFail("Button unreachable: \(id)\n\(app.debugDescription)")
        return app.buttons[id].firstMatch
    }
    private func snapshot(_ name: String) {
        let a = XCTAttachment(screenshot: app.screenshot()); a.name = name; a.lifetime = .keepAlways; add(a)
    }
    private func discardEntry() {
        app.buttons["entryCancel"].tap()
        let discard = app.buttons["放弃修改"]
        XCTAssertTrue(discard.waitForExistence(timeout: 3))
        discard.tap()
        XCTAssertTrue(app.buttons["addTransaction"].waitForExistence(timeout: 3))
    }

    func testAddEntrySharesPinnedCategoryRow() throws {
        let add = app.buttons["addTransaction"]
        let pins = app.buttons["pinnedCategorySummary"]
        XCTAssertTrue(pins.waitForExistence(timeout: 3))
        XCTAssertTrue(add.isHittable)
        XCTAssertTrue(pins.isHittable)
        XCTAssertEqual(add.frame.midY, pins.frame.midY, accuracy: 2)
        XCTAssertGreaterThan(add.frame.midX, app.frame.midX)
        XCTAssertGreaterThanOrEqual(add.frame.height, 44)
        XCTAssertGreaterThan(add.frame.minY, app.navigationBars["轻账记"].frame.maxY + 100)
        XCTAssertFalse(app.navigationBars["轻账记"].buttons["addTransaction"].exists)
        snapshot("entry-button-beside-pinned-categories")
        add.tap()
        XCTAssertTrue(app.buttons["entryNext"].waitForExistence(timeout: 3))
        visibleButton("清空").tap()
        visibleButton("1").tap()
        discardEntry()
    }

    func testGlassTabBarKeepsGeometryAndSelection() throws {
        let bar = app.descendants(matching: .any).matching(identifier: "mainTabBar").firstMatch
        XCTAssertTrue(bar.waitForExistence(timeout: 5))
        let initial = bar.frame
        let frames = (0..<4).map { app.buttons["mainTab-\($0)"].frame }
        for index in [1, 2, 3, 0, 3, 1, 0] {
            let tab = app.buttons["mainTab-\(index)"]
            XCTAssertTrue(tab.isHittable)
            tab.tap()
            XCTAssertTrue(tab.isSelected)
            XCTAssertEqual(bar.frame.minY, initial.minY, accuracy: 1)
            XCTAssertEqual(bar.frame.width, initial.width, accuracy: 1)
            XCTAssertEqual(bar.frame.height, initial.height, accuracy: 1)
            for item in 0..<4 {
                let current = app.buttons["mainTab-\(item)"].frame
                XCTAssertEqual(current.midX, frames[item].midX, accuracy: 1)
                XCTAssertEqual(current.width, frames[item].width, accuracy: 1)
                XCTAssertEqual(current.height, frames[item].height, accuracy: 1)
            }
            if index == 2 || index == 3 { snapshot("controlled-glass-\(index)") }
        }
        let start = app.buttons["mainTab-0"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = app.buttons["mainTab-3"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: end)
        XCTAssertTrue(app.buttons["mainTab-3"].isSelected)
        app.buttons["mainTab-0"].tap()
        XCUIDevice.shared.orientation = .landscapeLeft
        snapshot("controlled-glass-landscape")
        let reachable = NSPredicate { _, _ in
            (0..<4).allSatisfy { appIndex in self.app.buttons["mainTab-\(appIndex)"].isHittable }
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: reachable, object: nil)], timeout: 5), .completed)
    }

    func testEnteringLedgerReturnsToDetailTab() throws {
        app.buttons["mainTab-1"].tap()
        let enter = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "进入账本")).firstMatch
        XCTAssertTrue(enter.waitForExistence(timeout: 3))
        enter.tap()
        XCTAssertTrue(app.buttons["mainTab-0"].isSelected)
        XCTAssertTrue(app.buttons["addTransaction"].waitForExistence(timeout: 3))
    }

    func testKeypadCalculationAndChildCategoryReselection() throws {
        app.buttons["addTransaction"].tap()
        visibleButton("清空").tap()
        XCTAssertFalse(app.buttons["entryNext"].isEnabled)
        visibleButton("+").tap()
        XCTAssertTrue(app.staticTexts["¥0"].exists, "An operator cannot start an amount")
        for key in ["1", "2", ".", ".", "5", "乘以", "2"] { visibleButton(key).tap() }
        XCTAssertTrue(app.staticTexts["¥12.5×2"].exists, "Repeated decimal points must be ignored")
        visibleButton("entryNext").tap()
        XCTAssertTrue(app.staticTexts["¥25"].exists)
        visibleButton("删除最后一位").tap()
        XCTAssertTrue(app.staticTexts["¥2"].exists)
        visibleButton("5").tap()
        snapshot("entry-keypad-feedback")
        visibleButton("entryNext").tap()
        XCTAssertTrue(app.staticTexts["一级分类"].waitForExistence(timeout: 3))
        visibleButton("餐饮").tap()
        XCTAssertTrue(app.buttons["外卖"].waitForExistence(timeout: 3))
        app.buttons["外卖"].tap()
        XCTAssertTrue(app.buttons["saveTransaction"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["餐饮 · 外卖"].exists)
        visibleButton("entryBack").tap()
        XCTAssertTrue(app.staticTexts["一级分类"].waitForExistence(timeout: 3))
        visibleButton("交通").tap()
        XCTAssertTrue(app.buttons["公交地铁"].waitForExistence(timeout: 3))
        app.buttons["公交地铁"].tap()
        XCTAssertTrue(app.buttons["saveTransaction"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["交通 · 公交地铁"].exists)
        snapshot("entry-child-selected")
        visibleButton("entryBack").tap()
        visibleButton("entryBack").tap()
        XCTAssertTrue(app.staticTexts["¥25"].waitForExistence(timeout: 3))
        discardEntry()
    }

    func testCategoryWithoutChildrenAndReturningToParents() throws {
        app.buttons["addTransaction"].tap()
        visibleButton("清空").tap()
        visibleButton("8").tap()
        visibleButton("entryNext").tap()
        XCTAssertTrue(app.staticTexts["一级分类"].waitForExistence(timeout: 3))
        visibleButton("娱乐").tap()
        XCTAssertTrue(app.buttons["saveTransaction"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["娱乐"].exists)
        visibleButton("entryBack").tap()
        XCTAssertTrue(app.staticTexts["一级分类"].waitForExistence(timeout: 3))
        visibleButton("餐饮").tap()
        XCTAssertTrue(app.buttons["不分子类"].waitForExistence(timeout: 3), app.debugDescription)
        XCTAssertTrue(app.buttons["entryParentCategories"].isHittable)
        snapshot("entry-inline-child-choices")
        visibleButton("entryBack").tap()
        XCTAssertTrue(app.staticTexts["一级分类"].waitForExistence(timeout: 3))
        visibleButton("餐饮").tap()
        XCTAssertTrue(app.buttons["entryParentCategories"].waitForExistence(timeout: 3))
        app.buttons["entryParentCategories"].tap()
        XCTAssertTrue(app.staticTexts["一级分类"].waitForExistence(timeout: 3))
        XCTAssertFalse(app.buttons["saveTransaction"].exists)
        XCTAssertFalse(app.buttons["entryNext"].isEnabled)
        snapshot("entry-returned-to-parent-choices")
        visibleButton("购物").tap()
        XCTAssertTrue(app.buttons["不分子类"].waitForExistence(timeout: 3))
        app.buttons["不分子类"].tap()
        XCTAssertTrue(app.buttons["saveTransaction"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts["购物"].exists)
        discardEntry()
    }

    func testEntrySurvivesRotationAndBackNavigation() throws {
        XCTAssertTrue(app.buttons["addTransaction"].isHittable)
        app.buttons["addTransaction"].tap()
        XCTAssertTrue(app.buttons["entryNext"].waitForExistence(timeout: 5))
        visibleButton("清空").tap()
        visibleButton("2").tap(); visibleButton("5").tap()
        XCTAssertTrue(app.staticTexts["¥25"].exists)
        XCUIDevice.shared.orientation = .landscapeLeft
        snapshot("amount-landscape")
        XCTAssertTrue(app.staticTexts["¥25"].exists, "Resizing must retain the amount")
        visibleButton("entryNext").tap()
        XCTAssertTrue(app.staticTexts["一级分类"].waitForExistence(timeout: 5))
        visibleButton("entryBack").tap()
        XCTAssertTrue(app.staticTexts["¥25"].waitForExistence(timeout: 3))
        XCUIDevice.shared.orientation = .portrait
        visibleButton("entryNext").tap()
        visibleButton("餐饮").tap()
        XCTAssertTrue(app.buttons["不分子类"].waitForExistence(timeout: 4))
        app.buttons["不分子类"].tap()
        XCTAssertTrue(app.buttons["saveTransaction"].waitForExistence(timeout: 4))
        snapshot("entry-details")
        visibleButton("entryBack").tap()
        XCTAssertTrue(app.staticTexts["一级分类"].waitForExistence(timeout: 4))
        visibleButton("餐饮").tap(); app.buttons["不分子类"].tap()
        XCTAssertTrue(app.buttons["saveTransaction"].waitForExistence(timeout: 4))
        visibleButton("saveTransaction").tap()
        XCTAssertTrue(app.buttons["关闭提示"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["关闭提示"].isHittable)
        snapshot("saved-notice-safe-area")
        app.buttons["关闭提示"].tap()
        XCTAssertTrue(app.buttons["addTransaction"].exists)
    }
    func testTodayExpenseCanBeSwipedDeletedAndRestored() throws {
        let toggle = visibleButton("todayExpenseToggle")
        let todayRow = app.buttons.matching(identifier: "todayExpenseRow").firstMatch
        let breakfast = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "巷口的早餐"))
        XCTAssertEqual(toggle.value as? String, "已收起")
        XCTAssertFalse(todayRow.exists)
        XCTAssertTrue(breakfast.firstMatch.exists)

        toggle.tap()
        XCTAssertTrue(todayRow.waitForExistence(timeout: 5))
        XCTAssertEqual(toggle.value as? String, "已展开")
        todayRow.swipeLeft()
        let delete = app.buttons["删除"]
        XCTAssertTrue(delete.waitForExistence(timeout: 3))
        delete.tap()
        XCTAssertTrue(app.staticTexts["今天还没有支出"].waitForExistence(timeout: 5))
        XCTAssertFalse(todayRow.exists)
        XCTAssertTrue(breakfast.firstMatch.waitForNonExistence(timeout: 3))

        let undo = app.buttons["撤销"]
        XCTAssertTrue(undo.waitForExistence(timeout: 3))
        undo.tap()
        XCTAssertTrue(todayRow.waitForExistence(timeout: 5))
        toggle.tap()
        XCTAssertEqual(toggle.value as? String, "已收起")
        XCTAssertTrue(todayRow.waitForNonExistence(timeout: 3))
        XCTAssertTrue(breakfast.firstMatch.isHittable)
        breakfast.firstMatch.swipeLeft()
        XCTAssertTrue(delete.waitForExistence(timeout: 3))
    }

    func testInstallmentGroupCanDeleteFollowingAndAllWithUndo() throws {
        app.buttons["addTransaction"].tap()
        visibleButton("清空").tap()
        visibleButton("9").tap()
        visibleButton("0").tap()
        visibleButton("entryNext").tap()
        visibleButton("餐饮").tap()
        visibleButton("不分子类").tap()
        let toggle = app.switches["分期"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 3))
        toggle.tap()
        visibleButton("saveTransaction").tap()
        XCTAssertTrue(app.buttons["addTransaction"].waitForExistence(timeout: 5))
        if app.buttons["关闭提示"].exists { app.buttons["关闭提示"].tap() }
        app.buttons["下个月"].firstMatch.tap()

        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "分期 2/3")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.swipeLeft()
        app.buttons["删除"].tap()
        let following = app.buttons["删除这一笔及后续（2 笔）"]
        XCTAssertTrue(following.waitForExistence(timeout: 3))
        following.tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 4))
        app.buttons["撤销"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 4))

        snapshot("installment-undo-before-edit")
        row.tap()
        let group = app.buttons["showInstallmentGroup"]
        XCTAssertTrue(group.waitForExistence(timeout: 3), app.debugDescription)
        group.tap()
        XCTAssertTrue(app.navigationBars["整组分期"].waitForExistence(timeout: 3))
        XCTAssertTrue(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "首笔 ")).firstMatch.exists)
        XCTAssertEqual(app.buttons.matching(identifier: "installmentGroupRow").count, 3)
        app.buttons["deleteInstallmentGroup"].tap()
        let whole = app.buttons["删除整组分期（3 笔）"]
        XCTAssertTrue(whole.waitForExistence(timeout: 3))
        whole.tap()
        XCTAssertTrue(app.buttons["addTransaction"].waitForExistence(timeout: 5))
        XCTAssertTrue(row.waitForNonExistence(timeout: 3))
        app.buttons["撤销"].tap()
        XCTAssertTrue(row.waitForExistence(timeout: 4))
    }

    func testTabsShareMonthAndSettingsCanClose() throws {
        XCTAssertTrue(app.buttons["上个月"].firstMatch.isHittable)
        app.buttons["上个月"].firstMatch.tap()
        let month = Calendar.current.date(byAdding: .month, value: -1, to: .now)!
        let title = month.formatted(.dateTime.year().month(.wide).locale(Locale(identifier: "zh_CN")))
        XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 5), "Confirm the month changed before switching tabs")
        for tab in ["统计", "预算", "账本", "明细"] {
            app.buttons[tab].firstMatch.tap()
            if tab != "账本" { XCTAssertTrue(app.staticTexts[title].exists) }
            snapshot("tab-" + tab)
        }
        app.buttons["设置"].tap()
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 5))
        XCTAssertTrue(app.buttons["完成"].isHittable)
        app.buttons["完成"].tap()
        XCTAssertTrue(app.buttons["addTransaction"].waitForExistence(timeout: 4))
    }
}
