import XCTest

extension UserFlowUITests {
    func createNextWeekTodo(title: String) {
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

    func editCustomTodo(_ row: XCUIElement, storedTitle: String, newTitle: String) {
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

    func returnToHomeIfNeeded() {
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
    func shiftGuideTodoByOneWeek(todoId: String, row: XCUIElement) {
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
    func confirmScheduleEdit() -> XCUIElement {
        let confirm = require(app.buttons["schedule-edit-confirm"], id: "schedule-edit-confirm")
        let ready = expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: confirm)
        wait(for: [ready], timeout: 20)
        confirm.tap()
        return confirm
    }

    func pushScheduleForward(todoId: String, row: XCUIElement) {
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

    func replaceText(in field: XCUIElement, with text: String) {
        XCTAssertTrue(field.isHittable, "\(field.identifier) must be hittable before typing")
        field.tap()
        field.typeKey("a", modifierFlags: .command)
        field.typeText(text)
        XCTAssertEqual(field.value as? String, text, "The field must hold only the replacement text")
    }
}
