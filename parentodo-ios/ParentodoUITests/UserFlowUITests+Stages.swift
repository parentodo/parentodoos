import XCTest

extension UserFlowUITests {
    func createNextWeekTodo(title: String) {
        require(app.buttons["home-add-todo-header-button"], id: "home-add-todo-header-button").tap()

        let nextWeekChip = require(app.buttons["edit-chip-next-week"], id: "edit-chip-next-week")
        let todayChip = require(app.buttons["edit-chip-today"], id: "edit-chip-today")
        for _ in 0..<3 {
            if nextWeekChip.isHittable { break }
            todayChip.swipeLeft()
        }
        XCTAssertTrue(nextWeekChip.isHittable, "The next week chip must be reachable")
        nextWeekChip.tap()
        let selected = expectation(
            for: NSPredicate(format: "isSelected == true"),
            evaluatedWith: nextWeekChip
        )
        wait(for: [selected], timeout: 60)

        let titleField = require(app.textFields["new-edit-title"], id: "new-edit-title")
        replaceText(in: titleField, with: title)

        let save = require(app.buttons["dual-next"], id: "dual-next")
        bringIntoView(save, scrollingFrom: titleField)
        save.tap()
        XCTAssertTrue(titleField.waitForNonExistence(timeout: 150), "Saving must close the New Todo form")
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
        XCTAssertTrue(titleField.waitForNonExistence(timeout: 150), "Saving must close the edit form")
    }

    func returnToHomeIfNeeded() {
        let rows = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "todo-row-")
        )
        if rows.firstMatch.waitForExistence(timeout: 5) { return } // bound-ok: probe before a swipe, tap or tab switch; it runs to its end whenever the element is not on screen yet
        require(app.buttons["tab-home"], id: "tab-home").tap()
        XCTAssertTrue(
            rows.firstMatch.waitForExistence(timeout: 150),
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
            confirmScheduleEdit().waitForNonExistence(timeout: 150),
            "One confirm must apply the guide shift and close the schedule editor"
        )
    }

    @discardableResult
    func confirmScheduleEdit() -> XCUIElement {
        let confirm = require(app.buttons["schedule-edit-confirm"], id: "schedule-edit-confirm")
        let ready = expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: confirm)
        wait(for: [ready], timeout: 100)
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
        bringIntoView(monthPlus, scrollingFrom: weekPlus)
        monthPlus.tap()

        let confirm = require(app.buttons["schedule-edit-confirm"], id: "schedule-edit-confirm")
        let ready = expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: confirm)
        wait(for: [ready], timeout: 100)
        confirm.tap()
        XCTAssertTrue(
            confirm.waitForNonExistence(timeout: 150),
            "One confirm must apply the combined shift and close the schedule editor"
        )
    }

    /// The Reschedule section is the only place an overdue pending Todo may sit.
    /// The rows ending today or already done/archived are seeded as decoys, so a
    /// count of 1 and the exact overdue identity together prove the filter.
    func assertRescheduleHandlesOverdueTodo(_ seed: OverdueTodoSeed) {
        require(app.buttons["tab-home"], id: "tab-home").tap()

        let header = require(
            app.buttons["home-reschedule-header"],
            id: "home-reschedule-header",
            timeout: 300
        )
        XCTAssertEqual(
            header.label.filter(\.isNumber),
            "1",
            "Only the overdue pending Todo may sit in Reschedule, got: \(header.label)"
        )

        let overdueRow = app.descendants(matching: .any)["todo-row-\(seed.overdueId)"]
        XCTAssertFalse(overdueRow.exists, "The Reschedule section must start collapsed")
        header.tap()
        XCTAssertTrue(
            overdueRow.waitForExistence(timeout: 150),
            "The overdue Todo \(seed.overdueId) must appear in the Reschedule section"
        )
        // The header count is the app's own filtered section list. A pending Todo
        // that ends today still renders on Home, so global row presence says
        // nothing about section membership.
        XCTAssertTrue(
            app.descendants(matching: .any)["todo-row-\(seed.todayEndId)"]
                .waitForExistence(timeout: 150),
            "The Todo ending today must stay on Home outside the Reschedule section"
        )
        XCTAssertEqual(
            header.label.filter(\.isNumber),
            "1",
            "A Todo ending today must not join the expanded Reschedule section"
        )
        capture("flow-reschedule-overdue")

        overdueRow.tap()
        let complete = require(app.buttons["todo-complete-button"], id: "todo-complete-button")
        waitUntilEnabled(complete)
        complete.tap()
        require(app.buttons["todo-completion-date-save"], id: "todo-completion-date-save").tap()
        XCTAssertTrue(
            overdueRow.waitForNonExistence(timeout: 150),
            "Completing the overdue Todo must remove its row from Reschedule"
        )
        XCTAssertTrue(
            header.waitForNonExistence(timeout: 150),
            "The Reschedule header must disappear when no overdue pending Todo remains"
        )
        capture("flow-reschedule-cleared")
    }

    func replaceText(in field: XCUIElement, with text: String) {
        XCTAssertTrue(field.isHittable, "\(field.identifier) must be hittable before typing")
        field.tap()
        field.typeKey("a", modifierFlags: .command)
        field.typeText(text)
        XCTAssertEqual(field.value as? String, text, "The field must hold only the replacement text")
    }
}
