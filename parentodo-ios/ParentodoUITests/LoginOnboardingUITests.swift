import Foundation
import XCTest

@MainActor
final class LoginOnboardingUITests: LoginUITestBase {

    // MARK: - Full Onboarding (Login → Child Profile → Guide Selection)

    func testFullOnboarding() throws {
        // === Step 1: Login ===
        try performLogin()

        // === Step 2: Invite Prompt → "No, start fresh" ===
        let noButton = app.buttons["invite-no-start-fresh"]
        assertExists(noButton, timeout: 10, message: "Invite prompt start-fresh button should appear")
        noButton.tap()

        // === Step 3: Child Count → choose one child → Next ===
        let childCount = app.buttons["onboarding-child-count-single"]
        assertExists(childCount, timeout: 5, message: "Child count option should appear")
        childCount.tap()

        let nextBtn = app.buttons["dual-next"]
        assertExists(nextBtn, timeout: 5, message: "Next button should appear on child count")
        nextBtn.tap()

        // === Step 4: Child Profile ===
        // Name field
        let nameField = app.textFields["onboarding-child-name"]
        assertExists(nameField, timeout: 5, message: "Child name field should appear")
        nameField.tap()
        nameField.typeText("Alex")
        dismissKeyboard(context: "child profile name")

        // The profile field's keyboard Next advances to the date picker. The
        // launch argument preselects a valid date, so confirm that date before
        // continuing to the remaining profile controls.
        let dateDone = app.buttons["onboarding-child-date-done"]
        if dateDone.waitForExistence(timeout: 3) {
            dateDone.tap()
        }

        // Birthday: pre-filled by --childBirthDate=2021/06/15 so the selected
        // Kindergarten Guide creates future Todos visible on Home.

        let boyButton = app.buttons["onboarding-child-gender-boy"]
        assertExists(boyButton, timeout: 3, message: "Child gender Boy control should appear")
        boyButton.tap()

        // Tap Next
        let profileNext = app.buttons["dual-next"]
        XCTAssertTrue(profileNext.waitForExistence(timeout: 3))
        profileNext.tap()

        // === Step 5: Guide Selection → select a California market guide ===
        let guideButton = app.buttons["onboarding-guide-us_ca_kindergarten_launch"]
        if !guideButton.waitForExistence(timeout: 5) {
            app.swipeUp()
        }
        assertExists(guideButton, timeout: 3, message: "Kindergarten guide should appear")
        guideButton.tap()

        let guidePreviewConfirm = app.buttons["onboarding-guide-preview-confirm"]
        XCTAssertTrue(guidePreviewConfirm.waitForExistence(timeout: 3))
        XCTAssertTrue(app.buttons["onboarding-guide-preview-close"].exists)
        guidePreviewConfirm.tap()

        // Tap Next to complete guide selection
        let guideNext = app.buttons["onboarding-guide-next"]
        XCTAssertTrue(guideNext.waitForExistence(timeout: 3))
        guideNext.tap()

        // === Step 6: Tutorial (if shown) → advance every page deterministically ===
        if app.buttons["onboarding-end-state"].waitForExistence(timeout: 5) {
            app.buttons["onboarding-end-state"].tap()
        }
        capture("figma-tutorial")

        let tutorialNext = app.buttons["tutorial-next"]
        let tutorialStart = app.buttons["tutorial-start"]
        for _ in 0..<8 {
            if tutorialStart.waitForExistence(timeout: 1) {
                break
            }
            if tutorialNext.exists {
                tutorialNext.tap()
            }
        }
        if tutorialStart.waitForExistence(timeout: 3) {
            tutorialStart.tap()
        }

        let attContinue = app.buttons["att-continue"]
        if attContinue.waitForExistence(timeout: 3) {
            attContinue.tap()
            dismissTrackingPromptIfPresent()
        }

        // === Step 7: Should be on Main screen now ===
        // Wait for the home tab content to appear
        let mainAppeared = app.buttons["tab-home"].waitForExistence(timeout: 10)

        if !mainAppeared {
            let screenshot = app.screenshot()
            let attachment = XCTAttachment(screenshot: screenshot)
            attachment.name = "onboarding-end-state"
            attachment.lifetime = .keepAlways
            add(attachment)
            let allLabels = app.staticTexts.allElementsBoundByIndex.map { $0.label }
            XCTFail("Did not reach main screen after onboarding. Labels: \(allLabels)")
        }

        assertGuideTodosVisibleOnHome()

        // The expanded row is scrolled to a top anchor so its action panel stays visible;
        // the list end reserves the floating tab bar's band, and the row must not scroll under it.
        let todoRowPredicate = NSPredicate(format: "identifier BEGINSWITH %@", "todo-row-")
        let firstTodoRow = app.descendants(matching: .any).matching(todoRowPredicate).firstMatch
        XCTAssertTrue(firstTodoRow.waitForExistence(timeout: 10), "A Home todo row is required for the expansion check")
        // A projected-but-uncommitted todo renders as .saving and HomeTodoRow disables the row,
        // so the drain must finish before the row can be expanded.
        let rowEnabled = expectation(for: NSPredicate(format: "isEnabled == true"), evaluatedWith: firstTodoRow)
        wait(for: [rowEnabled], timeout: 30)
        firstTodoRow.coordinate(withNormalizedOffset: CGVector(dx: 0.32, dy: 0.5)).tap()

        // The panel's action buttons inherit the row's accessibility identifier, so match by label.
        let completeButton = app.buttons.matching(NSPredicate(format: "label == %@", "Complete")).firstMatch
        if !completeButton.waitForExistence(timeout: 10) {
            attachCurrentUIState(named: "home-expanded-panel-missing")
        }
        XCTAssertTrue(completeButton.exists, "Expanded row should show the Complete action")
        capture("home-expanded-panel")

        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 3), "The floating tab bar should be exposed on Home")
        XCTAssertLessThanOrEqual(
            completeButton.frame.maxY,
            tabBar.frame.minY,
            "The expanded action row must stay above the floating tab bar"
        )

        try verifyContentsGuidePreviewBoundary()
    }

    // MARK: - Helpers
}
