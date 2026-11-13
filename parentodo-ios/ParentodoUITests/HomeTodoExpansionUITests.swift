import Foundation
import XCTest

@MainActor
final class HomeTodoExpansionUITests: LoginUITestBase {

    func testExpandingTodoRowKeepsItInPlace() throws {
        try completeOnboardingToHome()
        assertGuideTodosVisibleOnHome()

        let row = try onlyEnabledRow()
        let bottomRow = bottomVisibleRow()
        let bottomRestingY = bottomRow.frame.minY
        let completeButton = actionButton("Complete")

        // Row sits mid-list with room for the panel: expanding must not move it at all.
        scroll(row, until: { $0 <= 200 }, direction: .up)
        let resting = row.frame
        tapRow(row)
        XCTAssertTrue(completeButton.waitForExistence(timeout: 10), "Expanded row should show the Complete action")
        let expanded = settledFrame(of: row)
        print("NO-MOVE resting=\(resting) expanded=\(expanded) tabBar=\(app.tabBars.firstMatch.frame)")
        capture("home-expanded-row-with-room")
        XCTAssertEqual(
            expanded.minY, resting.minY, accuracy: 2,
            "Expanding must not move the row. Resting: \(resting), expanded: \(expanded)"
        )
        assertActionRowAboveTabBar(completeButton)

        // Closing without an action must leave the row where it is.
        tapRow(row, at: 0.05)
        XCTAssertTrue(completeButton.waitForNonExistence(timeout: 10), "Tapping the expanded row again should close it")
        let collapsed = settledFrame(of: row)
        XCTAssertEqual(
            collapsed.minY, expanded.minY, accuracy: 2,
            "Closing the panel must not move the row. Expanded: \(expanded), collapsed: \(collapsed)"
        )

        // Bottom of the list: the panel lands flush with the floating tab bar, so the
        // action row must not float above it or slide under it.
        scroll(bottomRow, until: { $0 >= bottomRestingY - 1 }, direction: .down)
        XCTAssertGreaterThanOrEqual(bottomRow.frame.minY, 620, "The row should sit in the bottom band")
        tapRow(bottomRow)
        XCTAssertTrue(completeButton.waitForExistence(timeout: 10), "Expanded row should show the Complete action")
        _ = settledFrame(of: bottomRow)
        print("BAND row=\(bottomRow.frame)")
        capture("home-expanded-row-without-room")
        assertActionRowLandsOnTheTabBarBand(completeButton)
    }

    /// The lowest row still fully above the floating tab bar, so its tap lands on the row
    /// instead of the bar. Its resting position is the bottom band the assertion checks.
    private func bottomVisibleRow() -> XCUIElement {
        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 3), "The floating tab bar should be exposed on Home")
        let rows = todoRows
        var bottom = rows.firstMatch
        var lowestY = -CGFloat.greatestFiniteMagnitude
        for index in 0..<rows.count {
            let candidate = rows.element(boundBy: index)
            guard candidate.exists, candidate.frame.maxY <= tabBar.frame.minY,
                  candidate.frame.minY > lowestY else { continue }
            lowestY = candidate.frame.minY
            bottom = candidate
        }
        XCTAssertGreaterThanOrEqual(lowestY, 620, "The bottom row should sit in the bottom band")
        return bottom
    }

    private var todoRows: XCUIElementQuery {
        app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "todo-row-")
        )
    }

    private func onlyEnabledRow() throws -> XCUIElement {
        let rows = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "todo-row-")
        )
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 15), "Home should list at least one todo row")

        var frames: [CGRect] = []
        for index in 0..<rows.count {
            let candidate = rows.element(boundBy: index)
            guard candidate.exists else { continue }
            frames.append(candidate.frame)
            let enabled = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "isEnabled == true"),
                object: candidate
            )
            if XCTWaiter().wait(for: [enabled], timeout: 10) == .completed {
                return candidate
            }
        }

        attachCurrentUIState(named: "no-enabled-row")
        XCTFail("No settled todo row on Home. Frames: \(frames)")
        return rows.firstMatch
    }

    private enum ScrollDirection { case up, down }

    private func scroll(_ row: XCUIElement, until isPlaced: (CGFloat) -> Bool, direction: ScrollDirection) {
        for _ in 0..<8 {
            if isPlaced(row.frame.minY) { return }
            if direction == .up { app.swipeUp() } else { app.swipeDown() }
        }
        XCTAssertTrue(isPlaced(row.frame.minY), "Could not scroll the row into place, minY: \(row.frame.minY)")
    }

    private func tapRow(_ row: XCUIElement, at dy: CGFloat = 0.5) {
        row.coordinate(withNormalizedOffset: CGVector(dx: 0.32, dy: dy)).tap()
    }

    private func actionButton(_ label: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label == %@", label)).firstMatch
    }

    /// A minimal scroll must leave the action row just above the tab bar: not under it, and
    /// not floating above it with invented empty space.
    private func assertActionRowLandsOnTheTabBarBand(_ element: XCUIElement) {
        let tabBar = app.tabBars.firstMatch
        XCTAssertTrue(tabBar.waitForExistence(timeout: 3), "The floating tab bar should be exposed on Home")
        let clearance = tabBar.frame.minY - element.frame.maxY
        print(
            "BAND action=\(element.frame) tabBar=\(tabBar.frame) "
                + "scroll=\(app.scrollViews.firstMatch.frame) clearance=\(clearance)"
        )
        XCTAssertGreaterThanOrEqual(clearance, 0, "The action row must not slide under the tab bar")
        XCTAssertLessThanOrEqual(clearance, 32, "The action row must not float above the tab bar")
    }

    private func assertActionRowAboveTabBar(_ element: XCUIElement) {
        let tabItems = floatingTabBarItems()
        XCTAssertFalse(tabItems.isEmpty, "The floating tab bar should be reachable on Home")
        for item in tabItems {
            XCTAssertFalse(
                element.frame.intersects(item.frame),
                "The expanded action row must not overlap the floating tab bar"
            )
        }
    }

    private func settledFrame(of element: XCUIElement, timeout: TimeInterval = 6) -> CGRect {
        var previous = element.frame
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            Thread.sleep(forTimeInterval: 0.15)
            let current = element.frame
            if abs(current.minY - previous.minY) < 0.5, abs(current.maxY - previous.maxY) < 0.5 {
                return current
            }
            previous = current
        }
        return previous
    }
}
