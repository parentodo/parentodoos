import Foundation
import XCTest

@MainActor
class LoginUITestBase: XCTestCase {


    var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        try UITestEmulator.resetAndSeed()
        addUIInterruptionMonitor(withDescription: "App Tracking Transparency") { alert in
            let denyButton = alert.buttons["Ask App Not to Track"].firstMatch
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

    func assertExists(_ element: XCUIElement, timeout: TimeInterval, message: String) {
        if !element.waitForExistence(timeout: timeout) {
            attachCurrentUIState(named: message)
            XCTFail(message)
        }
    }

    /// The first-run tracking prompt is a system alert, so a tap on `app` cannot
    /// dismiss it. Labels are localized, so the English deny title is only the
    /// first choice and the alert's first button is the fallback.
    func dismissTrackingPromptIfPresent() {
        let springboard = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        let appAlert = app.alerts.firstMatch
        let appears = appAlert.waitForExistence(timeout: 3)
            || springboard.alerts.firstMatch.waitForExistence(timeout: 1)
        guard appears else { return }

        let alert = appAlert.exists ? appAlert : springboard.alerts.firstMatch
        let deny = alert.buttons["Ask App Not to Track"].firstMatch
        if deny.exists {
            deny.tap()
            return
        }
        let firstButton = alert.buttons.element(boundBy: 0)
        if firstButton.exists {
            firstButton.tap()
        }
    }

    func attachCurrentUIState(named name: String) {
        let screenshot = XCTAttachment(screenshot: app.screenshot())
        screenshot.name = "\(name)-screenshot"
        screenshot.lifetime = .keepAlways
        add(screenshot)

        let debug = XCTAttachment(string: app.debugDescription)
        debug.name = "\(name)-accessibility-tree"
        debug.lifetime = .keepAlways
        add(debug)
    }
    func capture(_ name: String) {
        let shot = XCTAttachment(screenshot: app.screenshot())
        shot.name = name
        shot.lifetime = .keepAlways
        add(shot)
    }
    func performLogin() throws {
        // Start screen → Next (splash takes longer on fresh install)
        let startNext = app.buttons["start-next-button"]
        XCTAssertTrue(startNext.waitForExistence(timeout: 15), "Start screen Next button not found")
        startNext.tap()

        // Type email
        let emailField = app.textFields["login-email-field"]
        XCTAssertTrue(emailField.waitForExistence(timeout: 3), "Email field not found")
        emailField.tap()
        emailField.typeText("test@test.com")

        // Send sign-in link. The button stays disabled until the typed email reaches the
        // view model, and a tap on a disabled element is dropped - which is what made the
        // login pass fail on iOS 27.3, where the state update lands later.
        let sendBtn = app.buttons["login-send-link-button"]
        XCTAssertTrue(sendBtn.waitForExistence(timeout: 5), "Send sign-in link button not found")
        let enabled = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "isEnabled == true"),
            object: sendBtn
        )
        XCTAssertEqual(XCTWaiter().wait(for: [enabled], timeout: 10), .completed, "Send button never enabled")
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
    func assertGuideTodosVisibleOnHome() {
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
    func verifyContentsGuidePreviewBoundary() throws {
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
    func dismissKeyboard(context: String) {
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
