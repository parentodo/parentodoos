import XCTest

extension UserFlowUITests {
    func relaunchOnSameFamily() {
        app.terminate()
        app.launchArguments.removeAll { $0 == "--resetAuth" }
        app.launch()
        XCTAssertTrue(
            app.buttons["tab-home"].waitForExistence(timeout: 300),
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
        XCTAssertTrue(row.waitForExistence(timeout: 300), "The saved Guide Todo must survive the relaunch")
        XCTAssertEqual(
            app.descendants(matching: .any).matching(identifier: rowId).count,
            1,
            "Relaunch must show one copy of the deterministic Guide Todo"
        )
        for todoId in previousTodoIds {
            let previous = homeRow(withRowIdentifier: "todo-row-\(todoId)")
            XCTAssertTrue(
                previous.waitForExistence(timeout: 150),
                "The existing Todo \(todoId) must survive the relaunch"
            )
        }
        capture("flow-guide-relaunched")
    }

    func unsubscribeBackToSchoolGuide(_ guide: BackToSchoolGuideContext) {
        require(app.buttons["tab-settings"], id: "tab-settings").tap()

        let remove = require(app.buttons[guide.removeIdentifier], id: guide.removeIdentifier)
        capture("width-settings")
        bringIntoView(remove, scrollingFrom: app)
        remove.tap()
        XCTAssertTrue(
            remove.waitForNonExistence(timeout: 150),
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
            serverCopies == 1 && row.waitForExistence(timeout: 300),
            "Unsubscribing must preserve the existing Todo row (pending server copies: \(serverCopies))"
        )
    }

    func resubscribeBackToSchoolGuide(_ guide: BackToSchoolGuideContext) {
        require(app.buttons["tab-guides"], id: "tab-guides").tap()

        let card = require(
            app.buttons["contents-guide-card-us_ca_back_to_school"],
            id: "contents-guide-card-us_ca_back_to_school",
            timeout: 60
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
            save.waitForNonExistence(timeout: 150),
            "Confirming the resubscribe must close the Guide assignment step"
        )
    }
}
