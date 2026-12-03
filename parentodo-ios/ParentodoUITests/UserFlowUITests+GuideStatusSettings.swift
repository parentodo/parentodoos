import XCTest

enum StatusPeriodChip: String, CaseIterable {
    case allTime = "All Time"
    case thisYear = "This Year"
    case thisMonth = "This Month"
    case thisWeek = "This Week"

    var identifier: String {
        "status-period-" + rawValue.lowercased().replacingOccurrences(of: " ", with: "-")
    }
}

struct StatusDue {
    let completed: Int
    let total: Int
    let percent: Int
    let memberRows: Int
}

extension UserFlowUITests {
    /// The two seeded legacy Guide Todos are the whole family: one done, one pending.
    func assertStatusAfterCompletion() {
        require(app.buttons["tab-status"], id: "tab-status").tap()
        assertOnlySelectedTab("tab-status")
        let two = StatusDue(completed: 1, total: 2, percent: 50, memberRows: 1)
        assertStatus(period: .thisMonth, due: two)
        assertStatus(period: .thisWeek, due: two)
        assertStatus(period: .thisYear, due: two)
        assertStatus(period: .allTime, due: two)
        capture("flow-status-completed")
        capture("width-status")
    }

    func assertStatus(period: StatusPeriodChip, due: StatusDue) {
        selectStatusPeriod(period)

        let completed = require(
            app.descendants(matching: .any)["status-completed-value"],
            id: "status-completed-value"
        )
        XCTAssertEqual(
            completed.label,
            "\(due.completed)/\(due.total)",
            "\(period.rawValue) completed count must match the fixture"
        )

        let archived = require(
            app.staticTexts["status-archived-value"],
            id: "status-archived-value"
        )
        XCTAssertEqual(
            archived.label,
            "0",
            "\(period.rawValue) archived count must match the fixture"
        )

        let percentage = require(
            app.descendants(matching: .any)["status-percentage"],
            id: "status-percentage"
        )
        XCTAssertEqual(
            percentage.value as? String,
            "\(due.percent) percent",
            "\(period.rawValue) accessible percent must equal the displayed percent"
        )

        assertMemberRowCount(due.memberRows, period: period)
    }

    func selectStatusPeriod(_ period: StatusPeriodChip) {
        let chip = require(app.buttons[period.identifier], id: period.identifier)
        for _ in 0..<4 {
            if chip.isHittable { break }
            app.swipeDown()
        }
        XCTAssertTrue(chip.isHittable, "\(period.identifier) must be reachable")
        chip.tap()
    }

    func assertMemberRowCount(_ expected: Int, period: StatusPeriodChip) {
        let rows = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@", "status-member-value-")
        )
        for _ in 0..<3 {
            if rows.count >= expected { break }
            app.swipeUp()
        }
        XCTAssertEqual(
            rows.count,
            expected,
            "\(period.rawValue) Member rows must match the groups present in the statistics"
        )
    }

    func waitUntilEnabled(_ element: XCUIElement, timeout: TimeInterval = 60) {
        let ready = expectation(
            for: NSPredicate(format: "isEnabled == true"),
            evaluatedWith: element
        )
        wait(for: [ready], timeout: timeout)
    }
}
