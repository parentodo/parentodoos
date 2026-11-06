import Foundation
import XCTest

@MainActor
final class LoginFigmaCaptureUITests: LoginUITestBase {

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
            dismissTrackingPromptIfPresent()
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
}
