import XCTest

/// UI test: log in + onboard a child + select guide.
/// After this test, Firebase Auth session + family data persist in Keychain/Firestore,
/// so subsequent `simctl launch` enables AXe automation for verification.
///
/// Prerequisites:
///   - Firebase emulator running
///   - Auth user created: curl -X POST 'http://127.0.0.1:9099/.../accounts:signUp?key=fake' ...
@MainActor
final class LoginUITest: XCTestCase {

    private var app: XCUIApplication!

    override func setUpWithError() throws {
        continueAfterFailure = false
        app = XCUIApplication()
        app.launchArguments.append("--useEmulators")
        app.launchArguments.append("--childBirthDate=2013/06/15")
        app.launch()
    }

    // MARK: - Login Only

    func testLoginWithEmailPassword() throws {
        try performLogin()

        let loginGone = app.staticTexts["Please sign in"].waitForNonExistence(timeout: 15)
        if !loginGone {
            let screenshot = app.screenshot()
            let attachment = XCTAttachment(screenshot: screenshot)
            attachment.name = "login-failure"
            attachment.lifetime = .keepAlways
            add(attachment)
            let allLabels = app.staticTexts.allElementsBoundByIndex.map { $0.label }
            XCTFail("Login failed. Labels: \(allLabels)")
        }
    }

    // MARK: - Full Onboarding (Login → Child Profile → Guide Selection)

    func testFullOnboarding() throws {
        // === Step 1: Login ===
        try performLogin()

        // === Step 2: Invite Prompt → "No, start fresh" ===
        let noButton = app.buttons["invite-no-start-fresh"]
        if noButton.waitForExistence(timeout: 10) {
            noButton.tap()
        }

        // === Step 3: Child Count → "1 Child" already selected → Next ===
        let nextBtn = app.buttons["dual-next"]
        XCTAssertTrue(nextBtn.waitForExistence(timeout: 5), "Next button should appear on child count")
        nextBtn.tap()

        // === Step 4: Child Profile ===
        // Name field
        let nameField = app.textFields["onboarding-child-name"]
        if nameField.waitForExistence(timeout: 5) {
            nameField.tap()
            nameField.typeText("Alex")
            // Dismiss keyboard
            app.keyboards.buttons["return"].tap()
        }

        // Birthday: pre-filled by --childBirthDate=2013/06/15 (no interaction needed)

        // Gender: tap Boy
        let boyButton = app.buttons["onboarding-child-gender-boy"]
        if boyButton.waitForExistence(timeout: 3) {
            boyButton.tap()
        }

        // Tap Next
        let profileNext = app.buttons["dual-next"]
        XCTAssertTrue(profileNext.waitForExistence(timeout: 3))
        profileNext.tap()

        // === Step 5: Guide Selection → select us_ca_grade_8 ===
        let guideButton = app.buttons["onboarding-guide-us_ca_grade_8"]
        if guideButton.waitForExistence(timeout: 5) {
            guideButton.tap()
        } else {
            // Try scrolling down if not visible
            app.swipeUp()
            if guideButton.waitForExistence(timeout: 3) {
                guideButton.tap()
            }
        }

        // Tap Next to complete guide selection
        let guideNext = app.buttons["onboarding-guide-next"]
        XCTAssertTrue(guideNext.waitForExistence(timeout: 3))
        guideNext.tap()

        // === Step 6: Tutorial (if shown) → skip through ===
        // Tutorial has a "Skip" or swipe-through pattern
        for _ in 0..<5 {
            if app.buttons["Next"].exists {
                app.buttons["Next"].tap()
            } else if app.buttons["Start"].exists {
                app.buttons["Start"].tap()
                break
            } else if app.buttons["Get Started"].exists {
                app.buttons["Get Started"].tap()
                break
            } else {
                // Swipe left to advance tutorial pages
                app.swipeLeft()
            }
            Thread.sleep(forTimeInterval: 0.5)
        }

        // === Step 7: Should be on Main screen now ===
        // Wait for the home tab content to appear
        let mainAppeared = app.staticTexts["All Todos"].waitForExistence(timeout: 10)
            || app.staticTexts["Today"].waitForExistence(timeout: 5)

        if !mainAppeared {
            let screenshot = app.screenshot()
            let attachment = XCTAttachment(screenshot: screenshot)
            attachment.name = "onboarding-end-state"
            attachment.lifetime = .keepAlways
            add(attachment)
            let allLabels = app.staticTexts.allElementsBoundByIndex.map { $0.label }
            XCTFail("Did not reach main screen after onboarding. Labels: \(allLabels)")
        }
    }

    // MARK: - Helpers

    private func performLogin() throws {
        // Start screen → Next (splash takes longer on fresh install)
        let startNext = app.buttons["Next"]
        XCTAssertTrue(startNext.waitForExistence(timeout: 15), "Start screen Next button not found")
        startNext.tap()

        // Type email
        let emailField = app.textFields.firstMatch
        XCTAssertTrue(emailField.waitForExistence(timeout: 3))
        emailField.tap()
        emailField.typeText("test@test.com")

        // Send sign-in link
        let sendBtn = app.buttons["Send sign-in link"]
        XCTAssertTrue(sendBtn.waitForExistence(timeout: 5), "Send sign-in link button not found")
        sendBtn.tap()

        // Sign in with password (may take time for emulator roundtrip)
        let pwButton = app.buttons["Sign in with password"]
        XCTAssertTrue(pwButton.waitForExistence(timeout: 10), "Sign in with password not found")
        pwButton.tap()

        // Type password
        let pwField = app.secureTextFields.firstMatch
        XCTAssertTrue(pwField.waitForExistence(timeout: 5), "Password field not found")
        pwField.tap()
        Thread.sleep(forTimeInterval: 0.3)
        pwField.typeText("test1234")

        // Dismiss keyboard, then Continue
        app.keyboards.buttons["return"].tap()
        let continueBtn = app.buttons["Continue"]
        XCTAssertTrue(continueBtn.waitForExistence(timeout: 3))
        continueBtn.tap()
    }
}

// MARK: - XCUIElement convenience

extension XCUIElement {
    func waitForNonExistence(timeout: TimeInterval) -> Bool {
        let predicate = NSPredicate(format: "exists == false")
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: self)
        let result = XCTWaiter.wait(for: [expectation], timeout: timeout)
        return result == .completed
    }
}
