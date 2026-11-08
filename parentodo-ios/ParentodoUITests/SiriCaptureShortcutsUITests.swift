import XCTest

/// Drives the system Shortcuts app so the capture intent is registered and dispatched by iOS
/// instead of being called from test code. Siri has no runtime in the simulator, so this is the
/// highest layer the simulator can prove.
@MainActor
final class SiriCaptureShortcutsUITests: XCTestCase {
    override func setUp() {
        continueAfterFailure = false
    }

    func testParenTodoCaptureActionIsDiscoverableInShortcuts() {
        let shortcuts = XCUIApplication(bundleIdentifier: "com.apple.shortcuts")
        shortcuts.launch()
        dismissOnboarding(shortcuts)
        popToRoot(shortcuts)

        let appEntry = shortcuts.buttons.matching(
            NSPredicate(format: "label BEGINSWITH 'ParenTodo'")
        ).firstMatch
        if appEntry.waitForExistence(timeout: 8) {
            appEntry.tap()
            let listed = shortcuts.staticTexts["말로 할 일 추가"].firstMatch
            XCTAssertTrue(
                listed.waitForExistence(timeout: 25),
                "The capture shortcut is not listed under ParenTodo. "
                    + "buttons=\(buttonInventory(shortcuts))"
            )
            return
        }

        let create = shortcuts.buttons["main.button.newshortcut"].firstMatch
        XCTAssertTrue(
            create.waitForExistence(timeout: 10),
            "Shortcuts has no create button. buttons=\(buttonInventory(shortcuts))"
        )
        create.tap()

        let addAction = shortcuts.buttons["Add Action"].firstMatch
        if addAction.waitForExistence(timeout: 10) {
            addAction.tap()
        }

        let search = shortcuts.searchFields.firstMatch
        XCTAssertTrue(
            search.waitForExistence(timeout: 15),
            "Shortcuts has no action search field. buttons=\(buttonInventory(shortcuts))"
        )
        search.tap()
        search.typeText("ParenTodo")

        let action = shortcuts.staticTexts["기간으로 할 일 추가"].firstMatch
        XCTAssertTrue(
            action.waitForExistence(timeout: 20),
            "ParenTodo capture action is not in the picker. "
                + "buttons=\(buttonInventory(shortcuts))"
        )
    }

    private func dismissOnboarding(_ app: XCUIApplication) {
        for _ in 0..<3 {
            let labels = ["Continue", "Done", "Get Started", "Next"]
            let button = labels
                .map { app.buttons[$0].firstMatch }
                .first { $0.exists && $0.isHittable }
            guard let button else { return }
            button.tap()
            _ = app.buttons["main.button.newshortcut"].firstMatch.waitForExistence(timeout: 2)
        }
    }

    private func popToRoot(_ app: XCUIApplication) {
        for _ in 0..<3 {
            let back = app.buttons["Back"].firstMatch
            guard back.exists, back.isHittable else { return }
            back.tap()
            _ = app.buttons["main.button.newshortcut"].firstMatch.waitForExistence(timeout: 2)
        }
    }

    private func buttonInventory(_ app: XCUIApplication) -> String {
        app.buttons.allElementsBoundByIndex
            .prefix(25)
            .map { "\($0.identifier)|\($0.label)" }
            .joined(separator: " ;; ")
    }
}
