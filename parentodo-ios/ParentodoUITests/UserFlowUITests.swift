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

        // Stage C: a guide-generated Todo keeps its row while its own date moves a week.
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

    private func require(_ element: XCUIElement, id: String, timeout: TimeInterval = 10) -> XCUIElement {
        if element.waitForExistence(timeout: timeout) { return element }
        let attachment = XCTAttachment(string: app.debugDescription)
        attachment.name = "missing-\(id)"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTFail("\(id) is not addressable by accessibility identifier; the tree is attached")
        return element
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

    private func homeRow(containingTitle title: String) -> XCUIElement {
        let row = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "todo-row-", title)
        ).firstMatch
        if row.waitForExistence(timeout: 10) { return row }
        for _ in 0..<6 {
            app.swipeUp()
            if row.waitForExistence(timeout: 3) { return row }
        }
        for _ in 0..<8 {
            app.swipeDown()
            if row.waitForExistence(timeout: 3) { return row }
        }
        return row
    }

    private func todoIdentifier(of row: XCUIElement) -> String {
        let prefix = "todo-row-"
        XCTAssertTrue(
            row.identifier.hasPrefix(prefix),
            "A Home row must carry the \(prefix) identifier, got: \(row.identifier)"
        )
        return String(row.identifier.dropFirst(prefix.count))
    }

    private func dateText(of todoId: String) -> XCUIElement {
        require(app.descendants(matching: .any)["todo-date-\(todoId)"], id: "todo-date-\(todoId)")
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

    /// Guide Todos carry `<guideId>__<memberId>__<itemId>` ids, so only a guide row
    /// matches a double underscore; a custom Todo id is a bare document id.
    private func firstGuideGeneratedRow() -> XCUIElement {
        let row = app.descendants(matching: .any).matching(
            NSPredicate(
                format: "identifier BEGINSWITH %@ AND identifier CONTAINS %@",
                "todo-row-", "__"
            )
        ).firstMatch
        for _ in 0..<6 where !row.waitForExistence(timeout: 2) {
            app.swipeUp()
        }
        for _ in 0..<8 where !row.waitForExistence(timeout: 2) {
            app.swipeDown()
        }
        return row
    }

    private func homeRow(withRowIdentifier identifier: String) -> XCUIElement {
        let row = app.descendants(matching: .any)[identifier]
        for _ in 0..<6 where !row.waitForExistence(timeout: 2) {
            app.swipeUp()
        }
        for _ in 0..<8 where !row.waitForExistence(timeout: 2) {
            app.swipeDown()
        }
        return row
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

    private func bringIntoView(_ element: XCUIElement, scrollingFrom anchor: XCUIElement) {
        XCTAssertTrue(element.waitForExistence(timeout: 10), "\(element.identifier) must exist")
        for _ in 0..<6 where !element.isHittable {
            anchor.swipeUp()
            let settled = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "isHittable == true"),
                object: element
            )
            _ = XCTWaiter().wait(for: [settled], timeout: 1)
        }
        XCTAssertTrue(element.isHittable, "\(element.identifier) must be hittable")
    }

    private func assertWeekText(of todoId: String, weekStartingAt start: Date, stage: String) {
        let element = dateText(of: todoId)
        let pattern = weekLabelPattern(for: start)
        let settles = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label MATCHES %@", pattern),
            object: element
        )
        guard XCTWaiter.wait(for: [settles], timeout: 30) != .completed else { return }
        attachCurrentUIState(named: "date-\(stage)")
        XCTFail("The \(stage) date text '\(element.label)' must show \(start); pattern: \(pattern)")
    }

    private func assertDateTextChanged(of todoId: String, from original: String, stage: String) {
        let element = dateText(of: todoId)
        let changed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label != %@", original),
            object: element
        )
        guard XCTWaiter.wait(for: [changed], timeout: 30) != .completed else { return }
        attachCurrentUIState(named: "date-\(stage)")
        XCTFail("The \(stage) date text '\(element.label)' must differ from '\(original)'")
    }

    /// Mirrors `WindowDisplayFormatter.formatWeek`: the ordinal of the week inside the month
    /// plus the month, in whichever language the app renders.
    private func weekLabelPattern(for start: Date) -> String {
        let calendar = uiCalendar()
        let components = calendar.dateComponents([.year, .month, .day], from: start)
        let day = components.day ?? 1
        let week = (day - 1) / 7 + 1
        let month = components.month ?? 1
        let year = components.year ?? 0
        let isCurrentYear = year == calendar.component(.year, from: Date())

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        let monthAlternatives = [
            formatter.shortMonthSymbols[month - 1].lowercased(),
            formatter.monthSymbols[month - 1].lowercased()
        ].joined(separator: "|")
        let monthPattern = "(\(monthAlternatives)|(?<![0-9])\(month)(?![0-9]))"

        var pattern = "(?i)^(?=.*(?<![0-9])\(week)(?![0-9]))(?=.*\(monthPattern)).*$"
        if !isCurrentYear {
            pattern = "(?i)^(?=.*(?<![0-9])\(week)(?![0-9]))(?=.*\(monthPattern))"
                + "(?=.*(?<![0-9])\(year)(?![0-9])).*$"
        }
        return pattern
    }

    /// Mirrors `DateSelection.resolveWeek(offset: 1)` under the locale the app launches with.
    private func nextWeekStart() -> Date {
        let calendar = uiCalendar()
        let week = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: Date())
        guard let weekStart = calendar.date(from: week),
              let start = calendar.date(byAdding: .weekOfYear, value: 1, to: weekStart) else {
            return Date()
        }
        return start
    }

    /// Mirrors `ScheduleEditViewModel.stepperShiftOffset` applied through
    /// `applyingAsSingleTodoOffset`: +1 month, +1 week and +1 day in one offset.
    private func shiftedWeekStart(from start: Date) -> Date {
        uiCalendar().date(
            byAdding: DateComponents(month: 1, day: 1, weekOfYear: 1),
            to: start
        ) ?? start
    }

    private func uiCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US")
        return calendar
    }

    private func firstEnabledRow() throws -> XCUIElement {
        let rows = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "todo-row-"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 30), "A Home todo row is required")
        let enabled = expectation(
            for: NSPredicate(format: "isEnabled == true"),
            evaluatedWith: rows.firstMatch
        )
        wait(for: [enabled], timeout: 30)
        return rows.firstMatch
    }

    private func settledFrame(of element: XCUIElement) -> CGRect {
        var last = element.frame
        for _ in 0..<20 {
            Thread.sleep(forTimeInterval: 0.15)
            let current = element.frame
            if current == last { return current }
            last = current
        }
        return last
    }
}
