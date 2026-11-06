import Foundation
import XCTest

/// UI test: log in + onboard a child + select guide.
///
/// The test owns its Firebase emulator data precondition: it resets Auth/Firestore
/// and seeds the password-fallback user before launch. The app still exercises
/// Firebase Auth + Firestore emulators end-to-end; the only external requirement
/// is that the emulator processes are already running.
@MainActor
final class LoginUITest: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        try UITestEmulator.resetAndSeed()
        addUIInterruptionMonitor(withDescription: "App Tracking Transparency") { alert in
            let denyButton = alert.buttons["Ask App Not to Track"]
            guard denyButton.exists else { return false }
            denyButton.tap()
            return true
        }

        // `--resetAuth` clears the simulator Firebase Auth Keychain on first
        // screen so the login flow runs from step 1 even if a previous AXe or
        // manual session left persisted Auth state behind.
        app = XCUIApplication()
        app.launchArguments.append("--useEmulators")
        app.launchArguments.append("--emulatorPortOffset=\(UITestEmulator.portOffset)")
        app.launchArguments.append("--resetAuth")
        app.launchArguments.append("--childBirthDate=2021/06/15")
        app.launch()
    }

    // MARK: - Full Onboarding (Login → Child Profile → Guide Selection)

    private func assertExists(_ element: XCUIElement, timeout: TimeInterval, message: String) {
        if !element.waitForExistence(timeout: timeout) {
            attachCurrentUIState(named: message)
            XCTFail(message)
        }
    }

    private func attachCurrentUIState(named name: String) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "\(name)-screenshot"
        screenshot.lifetime = .keepAlways
        add(screenshot)

        let debug = XCTAttachment(string: app.debugDescription)
        debug.name = "\(name)-accessibility-tree"
        debug.lifetime = .keepAlways
        add(debug)
    }

    func testCaptureFigmaScreens() throws {
        try performLogin()

        let noButton = app.buttons["invite-no-start-fresh"]
        if noButton.waitForExistence(timeout: 3) {
            noButton.tap()
        }

        capture("figma-child-count")

        let single = app.buttons["onboarding-child-count-single"]
        XCTAssertTrue(single.waitForExistence(timeout: 15), "Child count screen did not appear")
        single.tap()
        app.buttons["dual-next"].tap()
        capture("figma-child-profile")

        let name = app.textFields["onboarding-child-name"]
        XCTAssertTrue(name.waitForExistence(timeout: 10), "Child profile did not appear")
        name.tap()
        name.typeText("Aki")
        if app.buttons["onboarding-child-gender-boy"].exists {
            app.buttons["onboarding-child-gender-boy"].tap()
        }
        if app.buttons["onboarding-child-date-choose"].waitForExistence(timeout: 3) {
            app.buttons["onboarding-child-date-choose"].tap()
            if app.buttons["onboarding-child-date-done"].waitForExistence(timeout: 5) {
                app.buttons["onboarding-child-date-done"].tap()
            }
        }
        capture("figma-child-profile-filled")

        app.buttons["dual-next"].tap()
        XCTAssertTrue(
            app.buttons["onboarding-guide-next"].waitForExistence(timeout: 15),
            "Guide selection did not appear"
        )
        capture("figma-guide-selection")

        let guideToggle = app.buttons["onboarding-guide-toggle-us_ca_kindergarten_launch"]
        if guideToggle.waitForExistence(timeout: 5) {
            guideToggle.tap()
        } else if app.buttons["onboarding-guide-us_ca_kindergarten_launch"].waitForExistence(timeout: 5) {
            app.buttons["onboarding-guide-us_ca_kindergarten_launch"].tap()
            if app.buttons["onboarding-guide-preview-confirm"].waitForExistence(timeout: 5) {
                app.buttons["onboarding-guide-preview-confirm"].tap()
            }
        }
        capture("figma-guide-selection-selected")

        if app.buttons["onboarding-guide-next"].waitForExistence(timeout: 5) {
            app.buttons["onboarding-guide-next"].tap()
        }
        capture("figma-complete")

        let tutorialNext = app.buttons["tutorial-next"]
        let tutorialStart = app.buttons["tutorial-start"]
        for _ in 0..<8 {
            if tutorialStart.waitForExistence(timeout: 1) { break }
            if tutorialNext.exists { tutorialNext.tap() }
        }
        capture("figma-tutorial-last")

        if tutorialStart.waitForExistence(timeout: 3) { tutorialStart.tap() }
        let attContinue = app.buttons["att-continue"]
        if attContinue.waitForExistence(timeout: 3) {
            attContinue.tap()
            app.tap()
        }
        if app.buttons["tab-home"].waitForExistence(timeout: 15) {
            capture("figma-home")
        }
        if app.buttons["tab-guides"].exists {
            app.buttons["tab-guides"].tap()
            capture("figma-contents")
        }
        if app.buttons["tab-status"].exists {
            app.buttons["tab-status"].tap()
            capture("figma-status")
        }
        if app.buttons["tab-settings"].exists {
            app.buttons["tab-settings"].tap()
            capture("figma-setting")
        }
    }

    private func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }

    private func performLogin() throws {
        // Start screen → Next (splash takes longer on fresh install)
        let startNext = app.buttons["start-next-button"]
        XCTAssertTrue(startNext.waitForExistence(timeout: 15), "Start screen Next button not found")
        startNext.tap()

        // Type email
        let emailField = app.textFields["login-email-field"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 3), "Email field not found")
        emailField.tap()
        emailField.typeText("test@test.com")

        // Send sign-in link
        let sendBtn = app.buttons["login-send-link-button"]
        XCTAssertTrue(sendBtn.waitForExistence(timeout: 5), "Send sign-in link button not found")
        sendBtn.tap()

        // Sign in with password (may take time for emulator roundtrip)
        let pwButton = app.buttons["login-password-fallback-button"]
        XCTAssertTrue(pwButton.waitForExistence(timeout: 10), "Sign in with password not found")
        pwButton.tap()

        // Type password
        let pwField = app.secureTextFields["login-password-field"]
        XCTAssertTrue(pwField.waitForExistence(timeout: 5), "Password field not found")
        pwField.tap()
        pwField.typeText("test1234")

        // Dismiss keyboard, then Continue
        dismissKeyboard(context: "password")
        let continueBtn = app.buttons["login-password-continue-button"]
        XCTAssertTrue(continueBtn.waitForExistence(timeout: 3), "Password continue button not found")
        continueBtn.tap()
    }

    private func assertGuideTodosVisibleOnHome() {
        let todoRowPredicate = NSPredicate(format: "identifier BEGINSWITH %@", "todo-row-")
        let firstTodoRow = app.descendants(matching: .any).matching(todoRowPredicate).firstMatch
        for _ in 0..<4 {
            if firstTodoRow.waitForExistence(timeout: 3) {
                return
            }
            app.swipeUp()
        }

        attachCurrentUIState(named: "home-guide-todos-missing")
        let allLabels = app.staticTexts.allElementsBoundByIndex.map { $0.label }
        XCTFail("Guide selection completed, but no Home todo rows were visible. Labels: \(allLabels)")
    }

    private func verifyContentsGuidePreviewBoundary() throws {
        let guidesTab = app.buttons["tab-guides"]
        XCTAssertTrue(guidesTab.waitForExistence(timeout: 5), "Guides tab should be available")
        guidesTab.tap()

        let guideButton = app.buttons["contents-guide-card-us_ca_childcare_hunt"]
        if !guideButton.waitForExistence(timeout: 5) {
            app.swipeUp()
        }
        XCTAssertTrue(guideButton.waitForExistence(timeout: 5), "Contents guide card should be available")
        guideButton.tap()

        let previewConfirm = app.buttons["contents-guide-preview-confirm"]
        let previewCancel = app.buttons["contents-guide-preview-cancel"]
        XCTAssertTrue(previewConfirm.waitForExistence(timeout: 3), "Contents Guide tap should open Todo title preview first")
        XCTAssertTrue(
            previewCancel.waitForExistence(timeout: 3),
            "Contents preview should allow cancel before assignment"
        )
        XCTAssertFalse(
            app.buttons["contents-guide-assignment-save"].waitForExistence(timeout: 0.5),
            "Save should not be available before preview confirmation"
        )

        previewCancel.tap()
        XCTAssertFalse(previewConfirm.waitForExistence(timeout: 2), "Cancel should dismiss preview without entering assignment")

        XCTAssertTrue(guideButton.waitForExistence(timeout: 5), "Guide card should be visible after cancel")
        guideButton.tap()
        XCTAssertTrue(previewConfirm.waitForExistence(timeout: 3), "Contents preview should reopen on Guide tap")
        previewConfirm.tap()

        XCTAssertTrue(
            app.buttons["contents-guide-assignment-save"].waitForExistence(timeout: 3),
            "Confirm should enter the existing child/date/save assignment step"
        )
        XCTAssertTrue(
            app.buttons["contents-guide-assignment-close"].waitForExistence(timeout: 3),
            "Assignment step should keep the existing close action"
        )
    }

    private func dismissKeyboard(context: String) {
        guard app.keyboards.element.waitForExistence(timeout: 2) else {
            return
        }

        for identifier in ["return", "Return", "done", "Done", "next", "Next", "continue", "Continue"] {
            let button = app.keyboards.buttons[identifier]
            if button.exists, button.isHittable {
                button.tap()
                return
            }
        }

        let returnLabel = app.keyboards.buttons.matching(
            NSPredicate(format: "label CONTAINS[c] %@", "return")
        ).firstMatch
        if returnLabel.exists, returnLabel.isHittable {
            returnLabel.tap()
            return
        }

        let doneLabel = app.keyboards.buttons.matching(
            NSPredicate(
                format: "label CONTAINS[c] %@ OR label CONTAINS %@ OR label CONTAINS[c] %@",
                "done",
                "완료",
                "next"
            )
        ).firstMatch
        if doneLabel.exists, doneLabel.isHittable {
            doneLabel.tap()
            return
        }

        app.typeText("\n")
        if app.keyboards.element.waitForExistence(timeout: 1) {
            attachCurrentUIState(named: "keyboard-dismiss-\(context)")
            XCTFail("Could not dismiss keyboard during \(context)")
        }
    }
}

// MARK: - Firebase emulator fixture

