import Foundation
import XCTest

@MainActor
class LoginUITestBase: XCTestCase {


    var app: XCUIApplication!

    override func setUpWithError() throws {
        // Every XCTest predicate wait (waitForExistence, waitForNonExistence, expectation(for:))
        // first checks one polling interval after it starts, 1 s by default, so a wait on an
        // element that is already there still costs a second. This XCTestCore default sets the
        // interval for the runner process; registering it keeps it out of the persistent domain.
        UserDefaults.standard.register(defaults: ["XCTNSPredicateExpectationPollingIntervalDefault": 0.1])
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
        // GuideLoader filters the bundled Guide catalog by Locale.current.region,
        // so the US Guide this flow selects only exists when the host is US.
        app.launchArguments.append(contentsOf: ["-AppleLocale", "en_US"])
        app.launch()
    }

    // MARK: - Full Onboarding (Login → Child Profile → Guide Selection)

    func assertExists(_ element: XCUIElement, timeout: TimeInterval, message: String) {
        if !element.waitForExistence(timeout: timeout) {
            attachCurrentUIState(named: message)
            XCTFail(message)
        }
    }

    /// On a fresh permission state the app holds onboarding until the springboard-hosted
    /// tracking prompt is answered, and a wait does not trigger interruption monitors, so
    /// this waits for Home or the prompt, whichever comes first. Labels are localized, so
    /// the English deny title is only the first choice and the first button the fallback.
    func dismissTrackingPromptIfPresent() {
        let alert = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.firstMatch
        let home = app.buttons["tab-home"]
        let settled = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in home.exists || alert.exists },
            object: nil
        )
        _ = XCTWaiter().wait(for: [settled], timeout: 10)
        guard alert.exists else { return }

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
    /// The floating tab bar is exposed as its item buttons, not as a `TabBar` element.
    func floatingTabBarItems() -> [XCUIElement] {
        ["tab-guides", "tab-status", "tab-settings"].flatMap {
            app.buttons.matching(identifier: $0).allElementsBoundByIndex
        }
    }

    func completeOnboardingToHome() throws {
        try performLogin()

        let noButton = app.buttons["invite-no-start-fresh"]
        assertExists(noButton, timeout: 10, message: "Invite prompt start-fresh button should appear")
        noButton.tap()

        let childCount = app.buttons["onboarding-child-count-single"]
        assertExists(childCount, timeout: 5, message: "Child count option should appear")
        childCount.tap()

        let nextBtn = app.buttons["dual-next"]
        assertExists(nextBtn, timeout: 5, message: "Next button should appear on child count")
        nextBtn.tap()

        let nameField = app.textFields["onboarding-child-name"]
        assertExists(nameField, timeout: 5, message: "Child name field should appear")
        nameField.tap()
        nameField.typeText("Alex")
        dismissKeyboard(context: "child profile name")

        let dateDone = app.buttons["onboarding-child-date-done"]
        if dateDone.waitForExistence(timeout: 3) {
            dateDone.tap()
        }

        let boyButton = app.buttons["onboarding-child-gender-boy"]
        assertExists(boyButton, timeout: 3, message: "Child gender Boy control should appear")
        boyButton.tap()

        let profileNext = app.buttons["dual-next"]
        XCTAssertTrue(profileNext.waitForExistence(timeout: 3))
        profileNext.tap()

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

        let guideNext = app.buttons["onboarding-guide-next"]
        XCTAssertTrue(guideNext.waitForExistence(timeout: 3))
        guideNext.tap()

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

        let mainAppeared = app.buttons["tab-home"].waitForExistence(timeout: 10)
        if !mainAppeared {
            let allLabels = app.staticTexts.allElementsBoundByIndex.map(\.label)
            attachCurrentUIState(named: "onboarding-end-state")
            XCTFail("Did not reach main screen after onboarding. Labels: \(allLabels)")
        }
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
        XCTAssertTrue(
            previewConfirm.waitForNonExistence(timeout: 5),
            "Cancel should dismiss preview without entering assignment"
        )
        XCTAssertFalse(
            app.buttons["contents-guide-assignment-save"].exists,
            "Cancel must not enter the assignment step"
        )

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
