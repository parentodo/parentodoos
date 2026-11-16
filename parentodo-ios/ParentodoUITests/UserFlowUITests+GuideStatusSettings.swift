import XCTest

enum StatusPeriodChip: String, CaseIterable {
    case allTime = "All Time"
    case thisYear = "This Year"
    case thisMonth = "This Month"
    case thisWeek = "This Week"

    var identifier: String {
        "status-period-" + rawValue.lowercased().replacingOccurrences(of: " ", with: "-")
    }
}

struct BackToSchoolGuideContext {
    let memberId: String

    var subscriptionId: String { "us_ca_back_to_school__\(memberId)" }
    let firstItemId = "us_ca_bts_01"
    let lastItemId = "us_ca_bts_06"
    var firstTodoId: String { todoId(of: firstItemId) }

    func todoId(of itemId: String) -> String { "\(subscriptionId)__\(itemId)" }
    var removeIdentifier: String { "setting-guide-remove-us_ca_back_to_school" }
}

struct StatusDue {
    let completed: Int
    let total: Int
    let percent: Int
    let memberRows: Int
}

extension UserFlowUITests {
    func assertStatusAfterCompletion() {
        require(app.buttons["tab-status"], id: "tab-status").tap()
        assertOnlySelectedTab("tab-status")
        let one = StatusDue(completed: 1, total: 1, percent: 100, memberRows: 1)
        assertStatus(period: .thisMonth, due: one)
        assertStatus(period: .thisWeek, due: one)
        assertStatus(period: .thisYear, due: one)
        assertStatus(
            period: .allTime,
            due: StatusDue(completed: 1, total: 8, percent: 12, memberRows: 1)
        )
        capture("flow-status-completed")
    }

    func assertStatus(period: StatusPeriodChip, due: StatusDue) {
        selectStatusPeriod(period)

        let completed = require(
            app.descendants(matching: .any)["status-completed-value"],
            id: "status-completed-value"
        )
        XCTAssertEqual(
            completed.label,
            "\(due.completed)/\(due.total)",
            "\(period.rawValue) completed count must match the fixture"
        )

        let archived = require(
            app.descendants(matching: .any)["status-archived-value"],
            id: "status-archived-value"
        )
        XCTAssertEqual(
            archived.label,
            "0/\(due.total)",
            "\(period.rawValue) archived count must match the fixture"
        )

        let percentage = require(
            app.descendants(matching: .any)["status-percentage"],
            id: "status-percentage"
        )
        XCTAssertEqual(
            percentage.value as? String,
            "\(due.percent) percent",
            "\(period.rawValue) accessible percent must equal the displayed percent"
        )

        assertMemberRowCount(due.memberRows, period: period)
    }

    func selectStatusPeriod(_ period: StatusPeriodChip) {
        let chip = require(app.buttons[period.identifier], id: period.identifier)
        for _ in 0..<4 {
            if chip.isHittable { break }
            app.swipeDown()
        }
        XCTAssertTrue(chip.isHittable, "\(period.identifier) must be reachable")
        chip.tap()
    }

    func assertMemberRowCount(_ expected: Int, period: StatusPeriodChip) {
        let rows = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "status-member-value-")
        )
        for _ in 0..<3 {
            if rows.count >= expected { break }
            app.swipeUp()
        }
        XCTAssertEqual(
            rows.count,
            expected,
            "\(period.rawValue) Member rows must match the groups present in the statistics"
        )
    }

    func closeContentsGuideAssignment() {
        let close = require(
            app.buttons["contents-guide-assignment-close"],
            id: "contents-guide-assignment-close"
        )
        close.tap()
        XCTAssertTrue(
            close.waitForNonExistence(timeout: 30),
            "Close must dismiss the Guide assignment step"
        )
    }

    func saveBackToSchoolGuide() -> BackToSchoolGuideContext {
        require(app.buttons["tab-guides"], id: "tab-guides").tap()

        let card = require(
            app.buttons["contents-guide-card-us_ca_back_to_school"],
            id: "contents-guide-card-us_ca_back_to_school",
            timeout: 5
        )
        if !card.isHittable {
            app.swipeUp()
        }
        XCTAssertTrue(card.isHittable, "The back-to-school Guide card must be reachable")
        card.tap()

        require(
            app.buttons["contents-guide-preview-confirm"],
            id: "contents-guide-preview-confirm"
        ).tap()

        let child = require(
            app.buttons.matching(
                NSPredicate(format: "identifier BEGINSWITH %@", "contents-guide-child-")
            ).firstMatch,
            id: "contents-guide-child-<memberId>"
        )
        let memberId = String(child.identifier.dropFirst("contents-guide-child-".count))
        XCTAssertFalse(child.isSelected, "No child may be selected before the tap")
        child.tap()
        // Selection and the birth date picker render in the same pass, so once the
        // child reads as selected a missing birth date would already show the picker.
        let selected = expectation(for: NSPredicate(format: "isSelected == true"), evaluatedWith: child)
        wait(for: [selected], timeout: 10)
        XCTAssertFalse(
            app.descendants(matching: .any)["contents-birthdate-picker"].exists,
            "The fixture child must already have the birth date this Guide anchors on"
        )

        let save = require(
            app.buttons["contents-guide-assignment-save"],
            id: "contents-guide-assignment-save"
        )
        waitUntilEnabled(save)
        capture("flow-guide-assignment")
        save.tap()

        let confirmation = requireSaveConfirmation()
        confirmation.tap()
        XCTAssertTrue(
            save.waitForNonExistence(timeout: 30),
            "Confirming the save must close the Guide assignment step"
        )

        return BackToSchoolGuideContext(memberId: memberId)
    }

    /// The success alert mirrors one action into a button that contains a copy of
    /// itself, so the inner node is the only tappable owner of the identifier.
    func requireSaveConfirmation(timeout: TimeInterval = 30) -> XCUIElement {
        let identifier = "contents-guide-save-confirm"
        let inner = app.alerts.buttons
            .matching(identifier: identifier)
            .children(matching: .button)
            .matching(identifier: identifier)
        let appeared = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "count == 1"),
            object: inner
        )
        guard XCTWaiter().wait(for: [appeared], timeout: timeout) == .completed else {
            attachCurrentUIState(named: "missing-contents-guide-save-confirm")
            XCTFail("One inner \(identifier) button must own the alert action; the tree is attached")
            return app.buttons[identifier]
        }
        XCTAssertEqual(
            inner.count,
            1,
            "The alert action must have exactly one inner element owning \(identifier)"
        )
        return inner.element
    }

    func waitUntilEnabled(_ element: XCUIElement, timeout: TimeInterval = 10) {
        let ready = expectation(
            for: NSPredicate(format: "isEnabled == true"),
            evaluatedWith: element
        )
        wait(for: [ready], timeout: timeout)
    }

    func assertBackToSchoolTodoOnHome(
        _ guide: BackToSchoolGuideContext,
        previousTodoIds: [String]
    ) {
        require(app.buttons["tab-home"], id: "tab-home").tap()

        let row = homeRow(withRowIdentifier: "todo-row-\(guide.firstTodoId)")
        XCTAssertTrue(
            row.waitForExistence(timeout: 60),
            "The saved Guide Todo \(guide.firstTodoId) must appear on Home"
        )
        XCTAssertTrue(
            row.label.contains("Check school supply list"),
            "The saved Guide Todo must keep its item title, got: \(row.label)"
        )
        assertGuideWindow(guide)

        for todoId in previousTodoIds {
            let previous = homeRow(withRowIdentifier: "todo-row-\(todoId)")
            XCTAssertTrue(
                previous.waitForExistence(timeout: 30),
                "The existing Todo \(todoId) must survive the Guide save"
            )
        }
        capture("flow-guide-saved")
    }

    func assertGuideWindow(_ guide: BackToSchoolGuideContext) {
        let expected = expectedBackToSchoolWindowLabel()
        let element = dateText(of: guide.firstTodoId)
        let settled = expectation(
            for: NSPredicate(format: "label == %@", expected),
            evaluatedWith: element
        )
        guard XCTWaiter.wait(for: [settled], timeout: 30) == .completed else {
            attachCurrentUIState(named: "guide-window")
            XCTFail("The saved Guide window '\(element.label)' must equal '\(expected)'")
            return
        }
    }

    func expectedBackToSchoolWindowLabel() -> String {
        let calendar = uiCalendar()
        let birth = calendar.date(from: DateComponents(year: 2021, month: 6, day: 15))!
        let entryYear = calendar.component(.year, from: birth) + 6
        let entry = calendar.date(from: DateComponents(year: entryYear, month: 9, day: 1))!
        let start = calendar.date(byAdding: .month, value: -2, to: entry)!
        let end = calendar.date(byAdding: .day, value: 21, to: start)!
        let days = calendar.dateComponents([.day], from: start, to: end).day!
        let monthFormatter = DateFormatter()
        monthFormatter.locale = Locale(identifier: "en_US")
        let month = monthFormatter.shortMonthSymbols[calendar.component(.month, from: start) - 1]
        let day = calendar.component(.day, from: start)
        let year = calendar.component(.year, from: start)
        let prefix = year == calendar.component(.year, from: Date()) ? "" : "\(year). "
        let duration = days % 7 == 0 ? "\(days / 7) weeks" : "\(days) days"
        return "\(prefix)\(month) \(day), ~\(duration)"
    }

    func relaunchOnSameFamily() {
        app.terminate()
        app.launchArguments.removeAll { $0 == "--resetAuth" }
        app.launch()
        XCTAssertTrue(
            app.buttons["tab-home"].waitForExistence(timeout: 60),
            "The relaunched app must restore the signed-in family"
        )
    }

    func assertSingleBackToSchoolTodoAfterRelaunch(
        _ guide: BackToSchoolGuideContext,
        previousTodoIds: [String],
        guideCreatesBeforeSave: Int
    ) {
        waitForGuideCreates(acknowledged: guideCreatesBeforeSave + 1, context: "relaunch")
        let rowId = "todo-row-\(guide.firstTodoId)"
        let row = homeRow(withRowIdentifier: rowId)
        XCTAssertTrue(row.waitForExistence(timeout: 60), "The saved Guide Todo must survive the relaunch")
        XCTAssertEqual(
            app.descendants(matching: .any).matching(identifier: rowId).count,
            1,
            "Relaunch must show one copy of the deterministic Guide Todo"
        )
        for todoId in previousTodoIds {
            let previous = homeRow(withRowIdentifier: "todo-row-\(todoId)")
            XCTAssertTrue(
                previous.waitForExistence(timeout: 30),
                "The existing Todo \(todoId) must survive the relaunch"
            )
        }
        capture("flow-guide-relaunched")
    }

    func unsubscribeBackToSchoolGuide(_ guide: BackToSchoolGuideContext) {
        require(app.buttons["tab-settings"], id: "tab-settings").tap()

        let remove = require(app.buttons[guide.removeIdentifier], id: guide.removeIdentifier)
        bringIntoView(remove, scrollingFrom: app)
        remove.tap()
        XCTAssertTrue(
            remove.waitForNonExistence(timeout: 30),
            "Unsubscribing must remove the Guide row from Settings"
        )
        let removalButtons = app.buttons.matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "setting-guide-remove-")
        )
        XCTAssertEqual(
            removalButtons.count,
            1,
            "Only the Guide that is still subscribed should keep a Remove button"
        )
        capture("flow-guide-unsubscribed")
    }

    /// Settings drops the Guide row only after the server applied the unsubscribe,
    /// so the server read here already sees whatever the unsubscribe did to the Todo.
    func assertBackToSchoolTodoSurvivesUnsubscribe(_ guide: BackToSchoolGuideContext) throws {
        let serverCopies = try UITestEmulator.pendingGuideTodoCount(
            subscriptionId: guide.subscriptionId,
            itemId: guide.firstItemId
        )
        require(app.buttons["tab-home"], id: "tab-home").tap()
        let row = homeRow(withRowIdentifier: "todo-row-\(guide.firstTodoId)")
        XCTAssertTrue(
            serverCopies == 1 && row.waitForExistence(timeout: 60),
            "Unsubscribing must preserve the existing Todo row (pending server copies: \(serverCopies))"
        )
    }

    func resubscribeBackToSchoolGuide(_ guide: BackToSchoolGuideContext) {
        require(app.buttons["tab-guides"], id: "tab-guides").tap()

        let card = require(
            app.buttons["contents-guide-card-us_ca_back_to_school"],
            id: "contents-guide-card-us_ca_back_to_school",
            timeout: 5
        )
        if !card.isHittable {
            app.swipeUp()
        }
        card.tap()

        require(
            app.buttons["contents-guide-preview-confirm"],
            id: "contents-guide-preview-confirm"
        ).tap()

        let child = require(
            app.buttons["contents-guide-child-\(guide.memberId)"],
            id: "contents-guide-child-\(guide.memberId)"
        )
        child.tap()

        let save = require(
            app.buttons["contents-guide-assignment-save"],
            id: "contents-guide-assignment-save"
        )
        waitUntilEnabled(save)
        save.tap()

        let confirmation = requireSaveConfirmation()
        confirmation.tap()
        XCTAssertTrue(
            save.waitForNonExistence(timeout: 30),
            "Confirming the resubscribe must close the Guide assignment step"
        )
    }

    /// The save confirmation shows once the guideCreate operation is queued, before the
    /// server applies it, so the counts wait for the server to acknowledge the resubscribe.
    func assertNoDuplicateBackToSchoolTodos(
        _ guide: BackToSchoolGuideContext,
        guideCreatesBeforeResubscribe: Int
    ) throws {
        waitForGuideCreates(acknowledged: guideCreatesBeforeResubscribe + 1, context: "resubscribe")
        require(app.buttons["tab-home"], id: "tab-home").tap()
        try assertSingleTodoRow(guide, itemId: guide.firstItemId)
        try assertSingleTodoRow(guide, itemId: guide.lastItemId)
        capture("flow-guide-resubscribed")
    }

    func assertSingleTodoRow(_ guide: BackToSchoolGuideContext, itemId: String) throws {
        let todoId = guide.todoId(of: itemId)
        let serverCopies = try UITestEmulator.pendingGuideTodoCount(
            subscriptionId: guide.subscriptionId,
            itemId: itemId
        )
        let rowId = "todo-row-\(todoId)"
        let row = homeRow(withRowIdentifier: rowId)
        XCTAssertTrue(row.waitForExistence(timeout: 60), "\(todoId) must still be on Home")
        let homeCopies = app.descendants(matching: .any).matching(identifier: rowId).count
        XCTAssertEqual(
            [homeCopies, serverCopies],
            [1, 1],
            "Resubscribing must not duplicate \(todoId) (Home copies, pending server copies)"
        )
    }

    func guideCreateCount() throws -> Int {
        try UITestEmulator.operationStates(type: "guideCreate").count
    }

    /// Waits until the server has acknowledged `expected` guideCreate operations and none is queued.
    func waitForGuideCreates(acknowledged expected: Int, context: String, timeout: TimeInterval = 60) {
        let deadline = Date().addingTimeInterval(timeout)
        var states: [String] = []
        repeat {
            states = (try? UITestEmulator.operationStates(type: "guideCreate")) ?? []
            if states.filter({ $0 == "acknowledged" }).count >= expected, !states.contains("queued") { break }
            Thread.sleep(forTimeInterval: 0.5)
        } while Date() < deadline
        XCTAssertFalse(states.contains("rejected"), "No guideCreate may be rejected (\(context)): \(states)")
        XCTAssertGreaterThanOrEqual(
            states.filter { $0 == "acknowledged" }.count, expected,
            "The server must acknowledge \(expected) guideCreate operations before the \(context) counts: \(states)"
        )
    }
}
