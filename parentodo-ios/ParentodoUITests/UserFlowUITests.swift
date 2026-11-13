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
