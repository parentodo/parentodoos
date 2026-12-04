import XCTest

/// One flow (App Review 5.1.1(v)): a sole parent deletes the account in Settings, lands on the login
/// screen with the deletion notice, has nothing left on the server, and cannot sign in again.
final class AccountDeletionUITests: LoginUITestBase {
    func testSoleParentDeletesAccountAndCannotSignInAgain() throws {
        try completeOnboardingToHome()
        let familyId = try XCTUnwrap(try documentIds("family").first, "onboarding must have created a family")
        XCTAssertFalse(
            try documentIds("family/\(familyId)/members").isEmpty,
            "onboarding must have created the family's Members"
        )
        XCTAssertTrue(try documentIds("family/\(familyId)/todos").isEmpty, "v1 onboarding creates no Todos")

        openDeleteAccountScreen()
        let confirm = app.buttons["account-deletion-confirm"]
        assertExists(confirm, timeout: 60, message: "The confirm screen must show its destructive button")
        capture("account-deletion-confirm")
        confirm.tap()

        let noticeDismiss = app.buttons["root-account-deletion-notice-ok"]
        signInAgainIfAsked(before: noticeDismiss)
        assertExists(noticeDismiss, timeout: 180, message: "Deleting must end at the deletion notice")
        capture("account-deletion-notice")
        noticeDismiss.tap()
        assertExists(
            app.textFields["login-email-field"], timeout: 150,
            message: "After the notice the app must be on the login screen"
        )

        // An Auth-only check would pass with every document still there, so read the database the app uses.
        XCTAssertEqual(try documentIds("family"), [], "the sole parent's family document must be gone")
        XCTAssertEqual(try documentIds("family/\(familyId)/todos"), [], "its Todos must be gone")
        XCTAssertEqual(try documentIds("family/\(familyId)/members"), [], "its Members must be gone")
        XCTAssertEqual(try documentIds("users"), [], "the user document must be gone")
        XCTAssertEqual(try documentIds("accountDeletions").count, 1, "the fence must stand for this uid")

        signInFromLoginScreen()
        assertExists(noticeDismiss, timeout: 120, message: "Signing in again must be refused with the deletion notice")
        capture("account-deletion-sign-in-refused")
        XCTAssertFalse(app.buttons["tab-home"].exists, "the deleted account must not reach Home")
        XCTAssertFalse(app.buttons["invite-no-start-fresh"].exists, "the deleted account must not reach onboarding")
    }

    private func openDeleteAccountScreen() {
        let settingsTab = app.buttons["tab-settings"]
        assertExists(settingsTab, timeout: 60, message: "The Settings tab must exist")
        settingsTab.tap()
        let deleteAccount = app.buttons["setting-delete-account"]
        for _ in 0..<8 where !(deleteAccount.exists && deleteAccount.isHittable) {
            app.swipeUp()
        }
        assertExists(deleteAccount, timeout: 60, message: "Settings must offer Delete Account")
        deleteAccount.tap()
    }

    /// The server asks for a new sign-in when this one is older than five minutes, which a slow
    /// simulator can exceed during onboarding. The password answers it, as a person would.
    private func signInAgainIfAsked(before notice: XCUIElement) {
        let password = app.secureTextFields["account-deletion-password"]
        let settled = XCTNSPredicateExpectation(
            predicate: NSPredicate { _, _ in notice.exists || password.exists },
            object: nil
        )
        _ = XCTWaiter().wait(for: [settled], timeout: 180)
        guard password.exists, !notice.exists else { return }
        password.tap()
        password.typeText("test1234")
        dismissKeyboard(context: "account deletion password")
        app.buttons["account-deletion-password-continue"].tap()
    }

    private func documentIds(_ path: String) throws -> [String] {
        try UITestEmulator.listDocuments(path).compactMap { document in
            (document["name"] as? String)?.components(separatedBy: "/").last
        }
    }
}
