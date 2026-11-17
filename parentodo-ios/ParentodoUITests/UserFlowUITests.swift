import XCTest

final class UserFlowUITests: LoginUITestBase {
    static let customTodoTitle = "Custom next week todo"
    static let editedTodoTitle = "Shifted week todo"
    static let editedTodoMemo = "Moved a day, a week and a month in one confirm"

    func testSignupOnboardingGuideThenTodoLifecycle() throws {
        try completeOnboardingToHome()
        assertGuideTodosVisibleOnHome()
        assertOnlySelectedTab("tab-home")

        let row = try firstEnabledRow()
        let resting = settledFrame(of: row)
        assertRowReachesSideBar(row)
        capture("width-home")

        row.tap()

        let complete = require(app.buttons["todo-complete-button"], id: "todo-complete-button")
        let completeReady = expectation(
            for: NSPredicate(format: "isEnabled == true"),
            evaluatedWith: complete
        )
        wait(for: [completeReady], timeout: 60)
        let expanded = settledFrame(of: row)
        XCTAssertEqual(expanded.minY, resting.minY, accuracy: 2, "Expanding must not move the row")

        // The system tab bar sits along the bottom, or along the side on iPhone Duo.
        for item in tabBarItems() {
            XCTAssertFalse(
                item.frame.intersects(complete.frame),
                "The action row must not slide under the tab bar item \(item.identifier)"
            )
        }

        complete.tap()
        let save = require(
            app.buttons["todo-completion-date-save"],
            id: "todo-completion-date-save",
            timeout: 10
        )
        save.tap()
        XCTAssertTrue(
            complete.waitForNonExistence(timeout: 30),
            "Completing must remove the row from the pending list and close the action panel"
        )

        assertStatusAfterCompletion()
        require(app.buttons["tab-home"], id: "tab-home").tap()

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
        closeContentsGuideAssignment()

        let guideCreatesBeforeSave = try guideCreateCount()
        let savedGuide = saveBackToSchoolGuide()
        assertBackToSchoolTodoOnHome(savedGuide, previousTodoIds: [todoId, guideTodoId])
        relaunchOnSameFamily()
        assertSingleBackToSchoolTodoAfterRelaunch(
            savedGuide,
            previousTodoIds: [todoId, guideTodoId],
            guideCreatesBeforeSave: guideCreatesBeforeSave
        )

        unsubscribeBackToSchoolGuide(savedGuide)
        try assertBackToSchoolTodoSurvivesUnsubscribe(savedGuide)
        let guideCreatesBeforeResubscribe = try guideCreateCount()
        resubscribeBackToSchoolGuide(savedGuide)
        try assertNoDuplicateBackToSchoolTodos(savedGuide, guideCreatesBeforeResubscribe: guideCreatesBeforeResubscribe)

        let overdueSeed = try UITestEmulator.seedOverdueTodos()
        assertRescheduleHandlesOverdueTodo(overdueSeed)
    }
}
