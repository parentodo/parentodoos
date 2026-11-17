import XCTest

extension UserFlowUITests {
    /// The system tab bar with all four items inside it, so a check against the bar fails
    /// instead of passing on an empty query.
    func requireTabBar() -> XCUIElement {
        let bar = require(app.tabBars.firstMatch, id: "tab-bar")
        let items = tabBarItems()
        XCTAssertEqual(items.count, 4, "The tab bar must hold all four tab items, found \(items.map(\.identifier))")
        for item in items {
            XCTAssertTrue(
                bar.frame.contains(item.frame),
                "\(item.identifier) \(item.frame) must sit inside the tab bar \(bar.frame)"
            )
        }
        return bar
    }

    /// The system tab bar sits along the bottom, or along the side on iPhone Duo.
    func assertActionRowClearsTabBar(_ action: XCUIElement) {
        let bar = requireTabBar().frame
        let record = XCTAttachment(string: "action=\(action.frame) bar=\(bar)")
        record.name = "action-row-vs-tab-bar"
        record.lifetime = .keepAlways
        add(record)
        XCTAssertFalse(bar.intersects(action.frame), "The action row \(action.frame) must not slide under the tab bar \(bar)")
    }

    /// The system tab bar draws above a root dialog's scrim, so it must hide while the dialog
    /// is up, a tap where a tab was must not switch tabs, and the bar must return on cancel.
    func assertRootDialogHidesTabBar(openWith trigger: XCUIElement, cancelId: String) {
        let bar = requireTabBar()
        let guides = require(app.buttons["tab-guides"], id: "tab-guides").frame
        let guidesPoint = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: guides.midX, dy: guides.midY))

        trigger.tap()
        let cancel = require(app.buttons[cancelId], id: cancelId)
        let hidden = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "exists == false OR hittable == false"),
            object: bar
        )
        if XCTWaiter().wait(for: [hidden], timeout: 10) != .completed {
            attachCurrentUIState(named: "tab-bar-over-dialog")
            XCTFail("The tab bar must hide while a root dialog is up")
        }
        attachCurrentUIState(named: "root-dialog-up")

        guidesPoint.tap()
        XCTAssertTrue(cancel.isHittable, "A tap where the Guides tab was must leave the dialog up")

        cancel.tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 10), "Cancel must close the dialog")
        let shown = XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: bar)
        if XCTWaiter().wait(for: [shown], timeout: 10) != .completed {
            attachCurrentUIState(named: "tab-bar-missing-after-dialog")
            XCTFail("The tab bar must come back after the dialog closes")
        }
        _ = requireTabBar()
        assertOnlySelectedTab("tab-home")
    }
}
