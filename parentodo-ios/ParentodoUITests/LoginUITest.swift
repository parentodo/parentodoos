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
            app.tap()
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

        try verifyContentsGuidePreviewBoundary()
    }

    // MARK: - Helpers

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

private enum UITestEmulator {
    private static let projectId = "parentodo-4e4c6"
    static let portOffset = Int(ProcessInfo.processInfo.environment["PARENTODO_EMULATOR_PORT_OFFSET"] ?? "") ?? 0
    private static var authBaseURL: String { "http://127.0.0.1:\(9099 + portOffset)" }
    private static var firestoreBaseURL: String { "http://127.0.0.1:\(8080 + portOffset)" }
    private static let email = "test@test.com"
    private static let password = "test1234"

    static func resetAndSeed() throws {
        try request(
            method: "DELETE",
            urlString: "\(authBaseURL)/emulator/v1/projects/\(projectId)/accounts"
        )
        try request(
            method: "DELETE",
            urlString: "\(firestoreBaseURL)/emulator/v1/projects/\(projectId)/databases/(default)/documents"
        )
        try request(
            method: "POST",
            urlString: "\(authBaseURL)/identitytoolkit.googleapis.com/v1/accounts:signUp?key=fake-api-key",
            jsonBody: [
                "email": email,
                "password": password,
                "returnSecureToken": true
            ]
        )
        try request(
            method: "PATCH",
            urlString: "\(firestoreBaseURL)/v1/projects/\(projectId)/databases/(default)/documents/guides/us_ca_kindergarten_launch",
            jsonBody: [
                "fields": [
                    "active_version": ["integerValue": "1"],
                    "active_hash": ["stringValue": "ui-kindergarten-v1"],
                    "generation_complete": ["booleanValue": true],
                    "items": [
                        "arrayValue": [
                            "values": [
                                [
                                    "mapValue": [
                                        "fields": [
                                            "id": ["stringValue": "ui-kindergarten-start"],
                                            "title": ["stringValue": "Prepare kindergarten enrollment"],
                                            "task_type": ["stringValue": "pre_event_countdown"],
                                            "schedule_rule": [
                                                "mapValue": [
                                                    "fields": [
                                                        "calendar": ["stringValue": "gregorian"],
                                                        "distance": [
                                                            "mapValue": [
                                                                "fields": [
                                                                    "year": ["integerValue": "7"]
                                                                ]
                                                            ]
                                                        ],
                                                        "windowDuration": [
                                                            "mapValue": [
                                                                "fields": [
                                                                    "day": ["integerValue": "7"]
                                                                ]
                                                            ]
                                                        ]
                                                    ]
                                                ]
                                            ]
                                        ]
                                    ]
                                ]
                            ]
                        ]
                    ]
                ]
            ]
        )
    }

    private static func request(
        method: String,
        urlString: String,
        jsonBody: [String: Any]? = nil
    ) throws {
        guard let url = URL(string: urlString) else {
            throw FixtureError.invalidURL(urlString)
        }

        var request = URLRequest(url: url)
        request.httpMethod = method
        if let jsonBody {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try JSONSerialization.data(withJSONObject: jsonBody)
        }

        let semaphore = DispatchSemaphore(value: 0)
        final class Box: @unchecked Sendable {
            var statusCode: Int?
            var body: String?
            var error: Error?
        }
        let box = Box()

        URLSession.shared.dataTask(with: request) { data, response, error in
            box.error = error
            box.statusCode = (response as? HTTPURLResponse)?.statusCode
            if let data, !data.isEmpty {
                box.body = String(data: data, encoding: .utf8)
            }
            semaphore.signal()
        }.resume()

        guard semaphore.wait(timeout: .now() + 10) == .success else {
            throw FixtureError.timeout(method: method, url: urlString)
        }
        if let error = box.error {
            throw error
        }
        guard let statusCode = box.statusCode, (200..<300).contains(statusCode) else {
            throw FixtureError.httpFailure(
                method: method,
                url: urlString,
                statusCode: box.statusCode ?? -1,
                body: box.body ?? ""
            )
        }
    }

    enum FixtureError: LocalizedError {
        case invalidURL(String)
        case timeout(method: String, url: String)
        case httpFailure(method: String, url: String, statusCode: Int, body: String)

        var errorDescription: String? {
            switch self {
            case .invalidURL(let url):
                "Invalid emulator fixture URL: \(url)"
            case .timeout(let method, let url):
                "Timed out calling emulator fixture endpoint: \(method) \(url)"
            case .httpFailure(let method, let url, let statusCode, let body):
                "Emulator fixture endpoint failed: \(method) \(url) status=\(statusCode) body=\(body)"
            }
        }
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
