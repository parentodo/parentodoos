import XCTest

final class UserFlowUITests: LoginUITestBase {
    static let customTodoTitle = "Custom next week todo"
    static let editedTodoTitle = "Shifted week todo"
    static let editedTodoMemo = "Moved a day, a week and a month in one confirm"

    func testSignupOnboardingThenTodoLifecycle() throws {
        try completeOnboardingToHome()
        XCTAssertTrue(
            app.descendants(matching: .any)["home-empty-state"].waitForExistence(timeout: 150),
            "A new v1 family must land on the empty Home state"
        )
        assertOnlySelectedTab("tab-home")

        let seed = try UITestEmulator.seedLegacyGuideTodos()
        let startRow = homeRow(withRowIdentifier: "todo-row-\(seed.startTodoId)")
        XCTAssertTrue(
            startRow.waitForExistence(timeout: 300),
            "The seeded legacy Guide Todo \(seed.startTodoId) must appear on Home"
        )
        let midRow = homeRow(withRowIdentifier: "todo-row-\(seed.midTodoId)")
        XCTAssertTrue(
            midRow.waitForExistence(timeout: 300),
            "The seeded legacy Guide Todo \(seed.midTodoId) must appear on Home"
        )
        let guideRow = firstGuideGeneratedRow()
        XCTAssertTrue(
            guideRow.waitForExistence(timeout: 60),
            "A seeded Guide Todo row must be addressable by its todo-row identifier"
        )
        XCTAssertEqual(
            todoIdentifier(of: guideRow).components(separatedBy: "__").count, 3,
            "A seeded Guide Todo id must be <guideId>__<memberId>__<itemId>, got: \(todoIdentifier(of: guideRow))"
        )

        let resting = settledFrame(of: startRow)
        assertRowReachesSideBar(startRow)
        capture("width-home")
        startRow.tap()

        let complete = require(app.buttons["todo-complete-button"], id: "todo-complete-button")
        waitUntilEnabled(complete)
        let expanded = settledFrame(of: startRow)
        XCTAssertEqual(expanded.minY, resting.minY, accuracy: 2, "Expanding must not move the row")

        assertActionRowClearsTabBar(complete)
        assertRootDialogHidesTabBar(
            openWith: require(app.buttons["todo-archive-button"], id: "todo-archive-button"),
            cancelId: "home-dialog-archive-cancel"
        )

        complete.tap()
        let save = require(
            app.buttons["todo-completion-date-save"],
            id: "todo-completion-date-save",
            timeout: 60
        )
        save.tap()
        XCTAssertTrue(
            startRow.waitForNonExistence(timeout: 150),
            "Completing must remove the row from the pending list and close the action panel"
        )

        assertStatusAfterCompletion()
        require(app.buttons["tab-home"], id: "tab-home").tap()

        let midTitle = midRow.label
        let midDateBefore = dateText(of: seed.midTodoId).label
        shiftGuideTodoByOneWeek(todoId: seed.midTodoId, row: midRow)

        let shiftedMidRow = homeRow(withRowIdentifier: "todo-row-\(seed.midTodoId)")
        XCTAssertTrue(
            shiftedMidRow.waitForExistence(timeout: 300),
            "The shifted Guide Todo must stay on Home"
        )
        XCTAssertEqual(
            shiftedMidRow.label, midTitle,
            "The shifted Guide Todo must keep its title, got: \(shiftedMidRow.label)"
        )
        assertDateTextChanged(of: seed.midTodoId, from: midDateBefore, stage: "guide")
        capture("flow-guide-todo-shifted")

        // Stage A: a custom Todo dated next week.
        createNextWeekTodo(title: Self.customTodoTitle)
        let createdRow = homeRow(containingTitle: Self.customTodoTitle)
        XCTAssertTrue(
            createdRow.waitForExistence(timeout: 300),
            "The custom Todo must appear in the Home pending list"
        )
        capture("flow-custom-todo-created")
        let todoId = todoIdentifier(of: createdRow)
        let expectedWeekStart = nextWeekStart()
        assertWeekText(of: todoId, weekStartingAt: expectedWeekStart, stage: "created")

        // Stage B: edit that Todo, then push its date by a day, a week and a month at once.
        editCustomTodo(createdRow, storedTitle: Self.customTodoTitle, newTitle: Self.editedTodoTitle)
        let editedRow = homeRow(containingTitle: Self.editedTodoTitle)
        XCTAssertTrue(editedRow.waitForExistence(timeout: 300), "The edited title must be visible on Home")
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

        relaunchOnSameFamily()
        for surviving in [todoId, seed.midTodoId] {
            let rowId = "todo-row-\(surviving)"
            let row = homeRow(withRowIdentifier: rowId)
            XCTAssertTrue(
                row.waitForExistence(timeout: 300),
                "The remaining Todo \(surviving) must survive the relaunch"
            )
            XCTAssertEqual(
                app.descendants(matching: .any).matching(identifier: rowId).count,
                1,
                "Relaunch must show one copy of \(surviving)"
            )
        }
        capture("flow-relaunched")

        let overdueSeed = try UITestEmulator.seedOverdueTodos()
        assertRescheduleHandlesOverdueTodo(overdueSeed)
    }
}
