import XCTest

final class UserFlowUITests: LoginUITestBase {
    func testSignupOnboardingGuideThenTodoLifecycle() throws {
        try completeOnboardingToHome()
        assertGuideTodosVisibleOnHome()

        let row = try firstEnabledRow()
        let resting = settledFrame(of: row)

        row.tap()

        let complete = require(app.buttons["todo-complete-button"], id: "todo-complete-button")
        let completeReady = expectation(
            for: NSPredicate(format: "isEnabled == true"),
            evaluatedWith: complete
        )
        wait(for: [completeReady], timeout: 60)
        let expanded = settledFrame(of: row)
        XCTAssertEqual(expanded.minY, resting.minY, accuracy: 2, "Expanding must not move the row")

        let tabTop = floatingTabBarItems().map { $0.frame.minY }.min() ?? 0
        XCTAssertGreaterThanOrEqual(
            tabTop - complete.frame.maxY, 0,
            "The action row must not slide under the tab bar"
        )
        capture("flow-expanded-row")

        complete.tap()
        let save = require(
            app.buttons["todo-completion-date-save"],
            id: "todo-completion-date-save",
            timeout: 10
        )
        let undo = app.buttons["todo-completion-undo-button"]
        let toastAppeared = expectation(
            for: NSPredicate(format: "exists == true"),
            evaluatedWith: undo
        )
        save.tap()
        wait(for: [toastAppeared], timeout: 30)
        capture("flow-toast")

        require(
            app.buttons["todo-completion-undo-button"],
            id: "todo-completion-undo-button",
            timeout: 10
        )
        capture("flow-completed-toast")

        undo.tap()
        XCTAssertTrue(
            undo.waitForNonExistence(timeout: 10),
            "Undo must dismiss the completion toast"
        )
        XCTAssertTrue(
            complete.waitForNonExistence(timeout: 10),
            "Undo must close the action panel"
        )

        // Stage A: a custom Todo dated next week.
        createNextWeekTodo(title: Self.customTodoTitle)
        let createdRow = homeRow(containingTitle: Self.customTodoTitle)
        XCTAssertTrue(
            createdRow.waitForExistence(timeout: 60),
            "The custom Todo must appear in the Home pending list"
        )
        capture("flow-custom-todo-created")
        let todoId = todoIdentifier(of: createdRow)
        let expectedWeekStart = nextWeekStart()
        assertWeekText(of: todoId, weekStartingAt: expectedWeekStart, stage: "created")

        // Stage B: edit that Todo, then push its date by a day, a week and a month at once.
        editCustomTodo(createdRow, storedTitle: Self.customTodoTitle, newTitle: Self.editedTodoTitle)
        let editedRow = homeRow(containingTitle: Self.editedTodoTitle)
        XCTAssertTrue(editedRow.waitForExistence(timeout: 60), "The edited title must be visible on Home")
        XCTAssertFalse(
            editedRow.label.contains(Self.customTodoTitle),
            "The row must show only the new title, got: \(editedRow.label)"
        )
        capture("flow-custom-todo-edited")

        let createdDateText = dateText(of: todoId).label
        pushScheduleForward(todoId: todoId, row: editedRow)
        assertWeekText(
            of: todoId,
            weekStartingAt: shiftedWeekStart(from: expectedWeekStart),
            stage: "shifted"
        )
        XCTAssertNotEqual(
            dateText(of: todoId).label,
            createdDateText,
            "One confirm of +1 day +1 week +1 month must move the visible date"
        )
        capture("flow-custom-todo-shifted")

        returnToHomeIfNeeded()
        let guideRow = firstGuideGeneratedRow()
        XCTAssertTrue(
            guideRow.waitForExistence(timeout: 10),
            "A guide-generated Todo row must be addressable by its todo-row identifier"
        )
        let guideTodoId = todoIdentifier(of: guideRow)
        XCTAssertEqual(
            guideTodoId.components(separatedBy: "__").count, 3,
            "A guide Todo id must be <guideId>__<memberId>__<itemId>, got: \(guideTodoId)"
        )
        let guideTitle = guideRow.label
        let guideDateBefore = dateText(of: guideTodoId).label
        shiftGuideTodoByOneWeek(todoId: guideTodoId, row: guideRow)

        let shiftedGuideRow = homeRow(withRowIdentifier: "todo-row-\(guideTodoId)")
        XCTAssertTrue(
            shiftedGuideRow.waitForExistence(timeout: 60),
            "The shifted guide Todo must stay on Home"
        )
        XCTAssertEqual(
            shiftedGuideRow.label, guideTitle,
            "The shifted guide Todo must keep its title, got: \(shiftedGuideRow.label)"
        )
        assertDateTextChanged(of: guideTodoId, from: guideDateBefore, stage: "guide")
        capture("flow-guide-todo-shifted")

        try verifyContentsGuidePreviewBoundary()
    }

    // MARK: - Stage A / Stage B helpers

    private static let customTodoTitle = "Custom next week todo"
    private static let editedTodoTitle = "Shifted week todo"
    private static let editedTodoMemo = "Moved a day, a week and a month in one confirm"

    private func createNextWeekTodo(title: String) {
        require(app.buttons["home-add-todo-header-button"], id: "home-add-todo-header-button").tap()

        let nextWeekChip = require(app.buttons["edit-chip-next-week"], id: "edit-chip-next-week")
        let todayChip = require(app.buttons["edit-chip-today"], id: "edit-chip-today")
        for _ in 0..<3 where !nextWeekChip.isHittable {
            todayChip.swipeLeft()
        }
        XCTAssertTrue(nextWeekChip.isHittable, "The next week chip must be reachable")
        nextWeekChip.tap()
        let selected = expectation(
            for: NSPredicate(format: "isSelected == true"),
            evaluatedWith: nextWeekChip
        )
        wait(for: [selected], timeout: 10)

        let titleField = require(app.textFields["new-edit-title"], id: "new-edit-title")
        replaceText(in: titleField, with: title)

        let save = require(app.buttons["dual-next"], id: "dual-next")
        bringIntoView(save, scrollingFrom: titleField)
        save.tap()
        XCTAssertTrue(titleField.waitForNonExistence(timeout: 30), "Saving must close the New Todo form")
    }

    private func editCustomTodo(_ row: XCUIElement, storedTitle: String, newTitle: String) {
        row.tap()

        let editButton = require(app.buttons["todo-edit-button"], id: "todo-edit-button")
        bringIntoView(editButton, scrollingFrom: row)
        editButton.tap()

        let titleField = require(app.textFields["new-edit-title"], id: "new-edit-title")
        XCTAssertEqual(
            titleField.value as? String,
            storedTitle,
            "The edit form must open with the stored title"
        )
        replaceText(in: titleField, with: newTitle)

        let memoField = require(app.descendants(matching: .any)["todo-edit-memo"], id: "todo-edit-memo")
        bringIntoView(memoField, scrollingFrom: titleField)
        replaceText(in: memoField, with: Self.editedTodoMemo)

        let save = require(app.buttons["dual-next"], id: "dual-next")
        bringIntoView(save, scrollingFrom: memoField)
        save.tap()
        XCTAssertTrue(titleField.waitForNonExistence(timeout: 30), "Saving must close the edit form")
    }

    private func returnToHomeIfNeeded() {
        let rows = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "todo-row-")
        )
        if rows.firstMatch.waitForExistence(timeout: 5) { return }
        require(app.buttons["tab-home"], id: "tab-home").tap()
        XCTAssertTrue(
            rows.firstMatch.waitForExistence(timeout: 30),
            "Home must list Todo rows after returning to the Home tab"
        )
    }

    /// A Guide Todo asks what a shift moves before it writes, so the stepper step's
    /// confirm advances to that choice and a second confirm applies it. The smallest
    /// option moves only this row and keeps the row identity this stage asserts on.
    private func shiftGuideTodoByOneWeek(todoId: String, row: XCUIElement) {
        let date = dateText(of: todoId)
        bringIntoView(date, scrollingFrom: row)
        date.tap()

        let weekPlus = require(app.buttons["schedule-edit-week-plus"], id: "schedule-edit-week-plus")
        bringIntoView(weekPlus, scrollingFrom: date)
        weekPlus.tap()
        confirmScheduleEdit()

        let soloRelative = require(
            app.buttons["schedule-edit-mode-solo-relative"],
            id: "schedule-edit-mode-solo-relative"
        )
        bringIntoView(soloRelative, scrollingFrom: app)
        soloRelative.tap()

        XCTAssertTrue(
            confirmScheduleEdit().waitForNonExistence(timeout: 30),
            "One confirm must apply the guide shift and close the schedule editor"
        )
    }

    @discardableResult
    private func confirmScheduleEdit() -> XCUIElement {
        let confirm = require(app.buttons["schedule-edit-confirm"], id: "schedule-edit-confirm")
        let ready = expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: confirm)
        wait(for: [ready], timeout: 20)
        confirm.tap()
        return confirm
    }

    private func pushScheduleForward(todoId: String, row: XCUIElement) {
        let date = dateText(of: todoId)
        bringIntoView(date, scrollingFrom: row)
        date.tap()

        let dayPlus = require(app.buttons["schedule-edit-day-plus"], id: "schedule-edit-day-plus")
        dayPlus.tap()

        let weekPlus = require(app.buttons["schedule-edit-week-plus"], id: "schedule-edit-week-plus")
        bringIntoView(weekPlus, scrollingFrom: dayPlus)
        weekPlus.tap()

        let monthPlus = require(app.buttons["schedule-edit-month-plus"], id: "schedule-edit-month-plus")
        capture("shift-step-before-month")
        bringIntoView(monthPlus, scrollingFrom: weekPlus)
        monthPlus.tap()

        let confirm = require(app.buttons["schedule-edit-confirm"], id: "schedule-edit-confirm")
        let ready = expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: confirm)
        wait(for: [ready], timeout: 20)
        confirm.tap()
        XCTAssertTrue(
            confirm.waitForNonExistence(timeout: 30),
            "One confirm must apply the combined shift and close the schedule editor"
        )
    }

    private func replaceText(in field: XCUIElement, with text: String) {
        XCTAssertTrue(field.isHittable, "\(field.identifier) must be hittable before typing")
        field.tap()
        field.typeKey("a", modifierFlags: .command)
        field.typeText(text)
        XCTAssertEqual(field.value as? String, text, "The field must hold only the replacement text")
    }
}
