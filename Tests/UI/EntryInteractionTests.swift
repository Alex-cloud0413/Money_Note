import XCTest

@MainActor
final class EntryInteractionTests: XCTestCase {
    let app = XCUIApplication(bundleIdentifier: "com.gaoyiming.MoneyNote.SettingsRegression")
    override func setUpWithError() throws {
        continueAfterFailure = false
        XCUIDevice.shared.orientation = .portrait
        app.launchArguments = ["--preview-data", "-selectedLedger", "work", "-pinnedCategoryNames", "餐饮\n交通"]
        if name.contains("GlassTabBar") || name.contains("TabsShareMonth")
            || name.contains("SaveReturnsToTop") {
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
        let frames = (0..<3).map { app.buttons["mainTab-\($0)"].frame }
        for index in [1, 2, 0, 2, 1, 0] {
            let tab = app.buttons["mainTab-\(index)"]
            XCTAssertTrue(tab.isHittable)
            tab.tap()
            XCTAssertTrue(tab.isSelected)
            XCTAssertEqual(bar.frame.minY, initial.minY, accuracy: 1)
            XCTAssertEqual(bar.frame.width, initial.width, accuracy: 1)
            XCTAssertEqual(bar.frame.height, initial.height, accuracy: 1)
            for item in 0..<3 {
                let current = app.buttons["mainTab-\(item)"].frame
                XCTAssertEqual(current.midX, frames[item].midX, accuracy: 1)
                XCTAssertEqual(current.width, frames[item].width, accuracy: 1)
                XCTAssertEqual(current.height, frames[item].height, accuracy: 1)
            }
            if index == 1 || index == 2 { snapshot("controlled-glass-\(index)") }
        }
        let start = app.buttons["mainTab-0"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        let end = app.buttons["mainTab-2"].coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 0.1, thenDragTo: end)
        XCTAssertTrue(app.buttons["mainTab-2"].isSelected)
        app.buttons["mainTab-0"].tap()
        XCUIDevice.shared.orientation = .landscapeLeft
        snapshot("controlled-glass-landscape")
        let reachable = NSPredicate { _, _ in
            (0..<3).allSatisfy { appIndex in self.app.buttons["mainTab-\(appIndex)"].isHittable }
        }
        XCTAssertEqual(XCTWaiter.wait(for: [XCTNSPredicateExpectation(predicate: reachable, object: nil)], timeout: 5), .completed)
    }

    private func monthlyMetric(_ name: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label == %@", "当月" + name)).firstMatch
    }

    private func currency(_ text: String?) throws -> Double {
        try XCTUnwrap(text.flatMap { Double($0.filter { $0.isNumber || $0 == "." }) })
    }

    private func assertBudgetMatchesDetails() throws {
        let limit = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "预算 ")).firstMatch
        let remaining = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "剩余 ")).firstMatch
        XCTAssertTrue(limit.waitForExistence(timeout: 4))
        XCTAssertTrue(remaining.exists)
        let expense = try currency(monthlyMetric("支出").value as? String)
        XCTAssertEqual(try currency(remaining.label), try currency(limit.label) - expense, accuracy: 0.001)
    }

    func testUnifiedTransactionsRespectBusinessScopeAndSharedBudget() throws {
        // Launch with an old "work" preference. The new entry still starts in life.
        XCTAssertFalse(app.buttons["mainTab-3"].exists)
        XCTAssertFalse(app.buttons["ledgerPicker"].exists)
        XCTAssertEqual((0..<3).map { app.buttons["mainTab-\($0)"].label }, ["明细", "统计", "复盘"])
        let remaining = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "剩余 ")).firstMatch
        XCTAssertTrue(remaining.waitForExistence(timeout: 4))
        let before = try currency(remaining.label)
        let expense = monthlyMetric("支出").frame
        let income = monthlyMetric("收入").frame
        XCTAssertEqual(expense.midY, income.midY, accuracy: 1)
        XCTAssertEqual(expense.height, income.height, accuracy: 1)
        XCTAssertLessThan(expense.maxX, income.minX)
        XCTAssertLessThanOrEqual(income.maxX, app.frame.maxX)
        try assertBudgetMatchesDetails()
        snapshot("monthly-income-expense-and-budget")
        func startEntry() {
            visibleButton("addTransaction").tap()
            visibleButton("清空").tap()
            visibleButton("9").tap()
            visibleButton("entryNext").tap()
            XCTAssertTrue(app.staticTexts["一级分类"].waitForExistence(timeout: 3))
            visibleButton("娱乐").tap()
            XCTAssertTrue(app.switches["entryBusiness"].waitForExistence(timeout: 4))
            XCTAssertEqual(app.switches["entryBusiness"].value as? String, "0")
        }
        startEntry()
        app.switches["entryBusiness"].tap()
        visibleButton("saveTransaction").tap()
        XCTAssertTrue(app.buttons["关闭提示"].waitForExistence(timeout: 5))
        app.buttons["关闭提示"].tap()
        XCTAssertEqual(try currency(remaining.label), before - 9, accuracy: 0.001)
        try assertBudgetMatchesDetails()
        let work = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "个人事业", "娱乐")).firstMatch
        XCTAssertTrue(work.waitForExistence(timeout: 4))

        app.buttons["mainTab-1"].tap()
        let scope = app.segmentedControls["statsScope"]
        XCTAssertTrue(scope.waitForExistence(timeout: 4))
        XCTAssertTrue(scope.buttons["全部"].isSelected)
        let category = app.buttons["category-娱乐"]
        XCTAssertTrue(category.waitForExistence(timeout: 4))
        scope.buttons["生活"].tap()
        XCTAssertTrue(category.waitForNonExistence(timeout: 4))
        scope.buttons["个人事业"].tap()
        XCTAssertTrue(category.waitForExistence(timeout: 4))
        snapshot("stats-business")
        app.buttons["mainTab-0"].tap()
        startEntry()
        discardEntry()
        let spent = try XCTUnwrap(monthlyMetric("支出").value as? String)
        app.buttons["设置"].tap()
        let budget = app.descendants(matching: .any)["settingsBudget"].firstMatch
        XCTAssertTrue(budget.waitForExistence(timeout: 4))
        budget.tap()
        let recorded = app.descendants(matching: .any).matching(
            NSPredicate(format: "label CONTAINS %@", "已计入 " + spent)).firstMatch
        XCTAssertTrue(recorded.waitForExistence(timeout: 4))
        snapshot("shared-budget-in-settings")
    }

    func testPrepaidCostAndPaymentUseTheSameCategoryAndScope() throws {
        let baseline = try currency(monthlyMetric("支出").value as? String)
        XCTAssertFalse(app.staticTexts["实际支出"].exists)
        app.buttons["addTransaction"].tap()
        visibleButton("清空").tap()
        visibleButton("9").tap()
        visibleButton("0").tap()
        visibleButton("entryNext").tap()
        XCTAssertTrue(app.staticTexts["一级分类"].waitForExistence(timeout: 3))
        visibleButton("娱乐").tap()
        let installment = app.switches["分期"]
        XCTAssertTrue(installment.waitForExistence(timeout: 4))
        installment.tap()
        XCTAssertTrue(visibleButton("已付款平摊").isSelected)
        visibleButton("saveTransaction").tap()
        XCTAssertTrue(app.buttons["关闭提示"].waitForExistence(timeout: 5))
        app.buttons["关闭提示"].tap()
        XCTAssertEqual(try currency(monthlyMetric("支出").value as? String), baseline + 30, accuracy: 0.001)
        try assertBudgetMatchesDetails()
        let today = app.buttons["todayExpenseToggle"]
        XCTAssertTrue(today.label.contains("66.00"), today.label)
        today.tap()
        let shares = app.buttons["todayAllocationToggle"]
        XCTAssertTrue(shares.waitForExistence(timeout: 4))
        XCTAssertTrue(shares.label.contains("30.00"), shares.label)
        shares.tap()
        XCTAssertTrue(today.label.contains("66.00"))
        XCTAssertEqual(app.buttons.matching(identifier: "todayExpenseRow").count, 2)
        snapshot("details-cost-and-today")
        today.tap()
        app.buttons["mainTab-1"].tap()
        let metric = app.segmentedControls["statsMetric"]
        XCTAssertTrue(metric.waitForExistence(timeout: 4))
        let category = app.buttons["category-娱乐"]
        XCTAssertTrue(category.waitForExistence(timeout: 4))
        XCTAssertTrue(category.label.contains("30.00"), category.label)
        metric.buttons["实际支出"].tap()
        XCTAssertTrue(category.label.contains("90.00"), category.label)
        category.tap()
        XCTAssertTrue(app.navigationBars["娱乐"].waitForExistence(timeout: 4))
        let child = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "未分子类")).firstMatch
        XCTAssertTrue(child.waitForExistence(timeout: 4))
        XCTAssertTrue(child.label.contains("90.00"), child.label)
        child.tap()
        XCTAssertTrue(app.navigationBars["未分子类"].waitForExistence(timeout: 4))
        let item = app.buttons.matching(NSPredicate(format: "label CONTAINS %@ AND label CONTAINS %@", "娱乐", "90.00")).firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 4))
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

    func testSaveReturnsToTopWhenEditingAnOlderRecord() throws {
        // The previous month always has a long history, even on the first day of this month.
        app.buttons["上个月"].firstMatch.tap()
        let entries = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "性能验证记录"))
        XCTAssertTrue(entries.firstMatch.waitForExistence(timeout: 5))
        let add = app.buttons["addTransaction"]
        let top = add.frame.minY
        let initial = entries.firstMatch
        let initialLabel = initial.label
        let initialY = initial.frame.minY
        initial.swipeUp()
        let firstRow = app.buttons.matching(NSPredicate(format: "label == %@", initialLabel)).firstMatch
        XCTAssertTrue(!firstRow.exists || !firstRow.isHittable || firstRow.frame.minY < initialY - 50)
        // Avoid the pinned day header and the tab bar, which can cover partial rows.
        let middle = app.frame.height * 0.40 ... app.frame.height * 0.75
        let row = try XCTUnwrap(entries.allElementsBoundByIndex.first {
            middle.contains($0.frame.midY) && $0.isHittable && $0.label != initialLabel
        })
        row.tap()
        XCTAssertTrue(app.navigationBars["编辑账目"].waitForExistence(timeout: 3))
        // The iPad editor's shorter sheet scrolls the keypad above the bottom toolbar.
        if app.frame.width >= 800 { visibleButton("5").swipeUp() }
        visibleButton("清空").tap()
        visibleButton("7").tap()
        visibleButton("entryNext").tap()
        XCTAssertTrue(app.staticTexts["一级分类"].waitForExistence(timeout: 3))
        visibleButton("entryNext").tap()
        let save = app.buttons["saveTransaction"]
        XCTAssertTrue(save.waitForExistence(timeout: 3))
        XCTAssertTrue(save.isEnabled)
        save.tap()
        XCTAssertTrue(app.buttons["关闭提示"].waitForExistence(timeout: 5), app.debugDescription)
        XCTAssertTrue(add.isHittable)
        XCTAssertEqual(add.frame.minY, top, accuracy: 2)
        XCTAssertEqual(entries.firstMatch.label, initialLabel)
        XCTAssertEqual(entries.firstMatch.frame.minY, initialY, accuracy: 2)
        snapshot("saved-at-top")
    }

    private func addInstallment(daily: Bool = false) {
        let add = app.buttons["addTransaction"]
        let top = add.frame.minY
        add.tap()
        visibleButton("清空").tap()
        visibleButton("9").tap()
        visibleButton("0").tap()
        visibleButton("entryNext").tap()
        XCTAssertTrue(app.staticTexts["一级分类"].waitForExistence(timeout: 3))
        visibleButton("餐饮").tap()
        visibleButton("不分子类").tap()
        let toggle = app.switches["分期"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 3))
        toggle.tap()
        if daily { visibleButton("按天").tap() }
        visibleButton("saveTransaction").tap()
        XCTAssertTrue(app.buttons["关闭提示"].waitForExistence(timeout: 5))
        XCTAssertTrue(add.isHittable)
        XCTAssertEqual(add.frame.minY, top, accuracy: 2)
        app.buttons["关闭提示"].tap()
    }

    func testTodayGroupsDailyAndMonthlyAllocationsIndependently() throws {
        addInstallment()
        let day = app.buttons["dayAllocationToggle"]
        let today = app.buttons["todayAllocationToggle"]
        let todaySummary = app.buttons["todayExpenseToggle"]
        todaySummary.tap()
        today.tap()
        XCTAssertEqual(today.value as? String, "已展开")
        XCTAssertEqual(day.value as? String, "已收起")
        todaySummary.tap()

        addInstallment(daily: true)
        try assertBudgetMatchesDetails()
        let monthExpense = try currency(monthlyMetric("支出").value as? String)
        todaySummary.tap()
        let rows = app.buttons.matching(identifier: "todayExpenseRow")
        XCTAssertTrue(today.waitForExistence(timeout: 3))
        XCTAssertTrue(today.label.contains("2 笔"))
        XCTAssertEqual(today.value as? String, "已收起")
        XCTAssertEqual(rows.count, 1)
        XCTAssertTrue(rows.firstMatch.label.contains("巷口的早餐"))
        snapshot("allocations-collapsed")
        today.tap()
        XCTAssertEqual(today.value as? String, "已展开")
        XCTAssertEqual(rows.count, 3)
        XCTAssertTrue(rows.matching(NSPredicate(format: "label CONTAINS %@", "分期 1/3")).firstMatch.exists)
        XCTAssertTrue(rows.matching(NSPredicate(format: "label CONTAINS %@", "按天平摊 1/")).firstMatch.exists)
        snapshot("allocations-expanded")
        today.tap()
        XCTAssertEqual(rows.count, 1)
        XCTAssertEqual(today.value as? String, "已收起")
        app.buttons["mainTab-1"].tap()
        let total = app.descendants(matching: .any)["statsTotal"].firstMatch
        XCTAssertTrue(total.waitForExistence(timeout: 4))
        XCTAssertEqual(try currency(total.label), monthExpense, accuracy: 0.001)
    }

    func testInstallmentGroupCanDeleteFollowingAndAllWithUndo() throws {
        addInstallment()
        app.buttons["下个月"].firstMatch.tap()
        let disclosure = app.buttons["dayAllocationToggle"]
        XCTAssertTrue(disclosure.waitForExistence(timeout: 3))
        XCTAssertEqual(disclosure.value as? String, "已收起")
        XCTAssertTrue(disclosure.label.contains("1 笔"))
        XCTAssertTrue(disclosure.label.contains("30.00"))
        disclosure.tap()

        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", "分期 2/3")).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 5))
        row.swipeLeft()
        app.buttons["删除"].tap()
        let following = app.buttons["删除这一笔及后续（2 笔）"]
        XCTAssertTrue(following.waitForExistence(timeout: 3))
        following.tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 4))
        app.buttons["撤销"].tap()
        XCTAssertTrue(disclosure.waitForExistence(timeout: 4))
        if disclosure.value as? String == "已收起" { disclosure.tap() }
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
        XCTAssertTrue(disclosure.waitForExistence(timeout: 4))
        if disclosure.value as? String == "已收起" { disclosure.tap() }
        XCTAssertTrue(row.waitForExistence(timeout: 4))
    }

    func testTabsShareMonthAndSettingsCanClose() throws {
        XCTAssertTrue(app.buttons["上个月"].firstMatch.isHittable)
        app.buttons["上个月"].firstMatch.tap()
        let month = Calendar.current.date(byAdding: .month, value: -1, to: .now)!
        let title = month.formatted(.dateTime.year().month(.wide).locale(Locale(identifier: "zh_CN")))
        XCTAssertTrue(app.staticTexts[title].waitForExistence(timeout: 5), "Confirm the month changed before switching tabs")
        for index in [1, 2, 0] {
            app.buttons["mainTab-\(index)"].tap()
            if index != 2 { XCTAssertTrue(app.staticTexts[title].exists) }
            snapshot("tab-\(index)")
        }
        XCTAssertFalse(app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", "预算 ")).firstMatch.exists)
        app.buttons["设置"].tap()
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 5))
        let budget = app.descendants(matching: .any)["settingsBudget"].firstMatch
        XCTAssertTrue(budget.waitForExistence(timeout: 4))
        budget.tap()
        XCTAssertTrue(app.navigationBars["预算"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.staticTexts[title].exists)
        XCTAssertTrue(app.buttons["设置本月总预算"].exists)
        app.navigationBars["预算"].buttons.firstMatch.tap()
        XCTAssertTrue(app.navigationBars["设置"].waitForExistence(timeout: 4))
        XCTAssertTrue(app.buttons["完成"].isHittable)
        app.buttons["完成"].tap()
        XCTAssertTrue(app.buttons["addTransaction"].waitForExistence(timeout: 4))
    }
}
