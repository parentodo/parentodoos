import Foundation
import XCTest

@MainActor
final class LoginOnboardingUITests: LoginUITestBase {

    // MARK: - Full Onboarding (Login → Child Profile → Guide Selection)

    func testFullOnboarding() throws {
        try completeOnboardingToHome()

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

        let tabItems = floatingTabBarItems()
        XCTAssertFalse(tabItems.isEmpty, "The floating tab bar should be reachable on Home")
        for item in tabItems {
            XCTAssertFalse(
                completeButton.frame.intersects(item.frame),
                "The expanded action row must not overlap the floating tab bar"
            )
        }

        try verifyContentsGuidePreviewBoundary()
    }

    // MARK: - Helpers
}
