import XCTest

extension UserFlowUITests {
    static let tabIds = ["tab-home", "tab-guides", "tab-status", "tab-settings"]

    /// The region the system tab bar covers. All four tab buttons must be present and hittable,
    /// so the check cannot pass on an empty query. iPhone exposes the bar as a TabBar whose frame
    /// also covers the home indicator strip below the items; iPhone Duo puts its side bar in a
    /// full-screen Toolbar, so there the four buttons bound the bar.
    func tabBarRegion() -> CGRect {
        let items = Self.tabIds.map { id in
            let item = require(app.buttons[id], id: id)
            XCTAssertTrue(item.isHittable, "\(id) must be hittable while no dialog is up")
            return item.frame
        }
        let itemsRegion = items.dropFirst().reduce(items[0]) { $0.union($1) }
        let bar = app.tabBars.firstMatch
        return bar.exists && bar.frame.contains(itemsRegion) ? bar.frame : itemsRegion
    }

    func assertActionRowClearsTabBar(_ action: XCUIElement) {
        let bar = tabBarRegion()
        let record = XCTAttachment(string: "action=\(action.frame) bar=\(bar)")
        record.name = "action-row-vs-tab-bar"
        record.lifetime = .keepAlways
        add(record)
        XCTAssertFalse(bar.intersects(action.frame), "The action row \(action.frame) must not slide under the tab bar \(bar)")
    }

    /// The system tab bar draws above a root dialog's scrim, so it must hide while the dialog
    /// is up, a tap where a tab was must not switch tabs, and the bar must return on cancel.
    func assertRootDialogHidesTabBar(openWith trigger: XCUIElement, cancelId: String) {
        _ = tabBarRegion()
        let guides = app.buttons["tab-guides"].frame
        let guidesPoint = app.coordinate(withNormalizedOffset: .zero)
            .withOffset(CGVector(dx: guides.midX, dy: guides.midY))

        trigger.tap()
        let cancel = require(app.buttons[cancelId], id: cancelId)
        let hidden = Self.tabIds.map {
            XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "exists == false OR hittable == false"),
                object: app.buttons[$0]
            )
        }
        if XCTWaiter().wait(for: hidden, timeout: 60) != .completed {
            attachCurrentUIState(named: "tab-bar-over-dialog")
            XCTFail("The tab bar must hide while a root dialog is up")
        }
        attachCurrentUIState(named: "root-dialog-up")

        guidesPoint.tap()
        XCTAssertTrue(cancel.isHittable, "A tap where the Guides tab was must leave the dialog up")

        cancel.tap()
        XCTAssertTrue(cancel.waitForNonExistence(timeout: 60), "Cancel must close the dialog")
        let shown = Self.tabIds.map {
            XCTNSPredicateExpectation(predicate: NSPredicate(format: "hittable == true"), object: app.buttons[$0])
        }
        if XCTWaiter().wait(for: shown, timeout: 60) != .completed {
            attachCurrentUIState(named: "tab-bar-missing-after-dialog")
            XCTFail("The tab bar must come back after the dialog closes")
        }
        assertOnlySelectedTab("tab-home")
    }
}
