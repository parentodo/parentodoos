import XCTest

extension UserFlowUITests {

    func require(_ element: XCUIElement, id: String, timeout: TimeInterval = 60) -> XCUIElement {
        if element.waitForExistence(timeout: timeout) { return element }
        let attachment = XCTAttachment(string: app.debugDescription)
        attachment.name = "missing-\(id)"
        attachment.lifetime = .keepAlways
        add(attachment)
        XCTFail("\(id) is not addressable by accessibility identifier; the tree is attached")
        return element
    }

    /// VoiceOver reads a tab as selected from its trait, so only the current tab may carry it.
    func assertOnlySelectedTab(_ current: String) {
        for id in ["tab-home", "tab-guides", "tab-status", "tab-settings"] {
            let tab = require(app.buttons[id], id: id)
            XCTAssertEqual(tab.isSelected, id == current, "Only \(current) may read as selected, got \(id)")
        }
    }

    func homeRow(containingTitle title: String) -> XCUIElement {
        let row = app.descendants(matching: .any).matching(
            NSPredicate(format: "identifier BEGINSWITH %@ AND label CONTAINS %@", "todo-row-", title)
        ).firstMatch
        return scrolledIntoExistence(row, firstWait: 10, stepWait: 3)
    }

    /// Searches the Home list for a row: 6 swipes up, then 8 down, stopping once it exists.
    func scrolledIntoExistence(
        _ row: XCUIElement,
        firstWait: TimeInterval = 2,
        stepWait: TimeInterval = 2
    ) -> XCUIElement {
        if row.waitForExistence(timeout: firstWait) { return row }
        for _ in 0..<6 {
            app.swipeUp()
            if row.waitForExistence(timeout: stepWait) { return row }
        }
        for _ in 0..<8 {
            app.swipeDown()
            if row.waitForExistence(timeout: stepWait) { return row }
        }
        return row
    }

    func todoIdentifier(of row: XCUIElement) -> String {
        let prefix = "todo-row-"
        XCTAssertTrue(
            row.identifier.hasPrefix(prefix),
            "A Home row must carry the \(prefix) identifier, got: \(row.identifier)"
        )
        return String(row.identifier.dropFirst(prefix.count))
    }

    func dateText(of todoId: String) -> XCUIElement {
        require(app.descendants(matching: .any)["todo-date-\(todoId)"], id: "todo-date-\(todoId)")
    }

    /// Guide Todos carry `<guideId>__<memberId>__<itemId>` ids, so only a guide row
    /// matches a double underscore; a custom Todo id is a bare document id.
    func firstGuideGeneratedRow() -> XCUIElement {
        let row = app.descendants(matching: .any).matching(
            NSPredicate(
                format: "identifier BEGINSWITH %@ AND identifier CONTAINS %@",
                "todo-row-", "__"
            )
        ).firstMatch
        return scrolledIntoExistence(row)
    }

    func homeRow(withRowIdentifier identifier: String) -> XCUIElement {
        scrolledIntoExistence(app.descendants(matching: .any)[identifier])
    }

    func bringIntoView(_ element: XCUIElement, scrollingFrom anchor: XCUIElement) {
        XCTAssertTrue(element.waitForExistence(timeout: 60), "\(element.identifier) must exist")
        for _ in 0..<6 {
            if element.isHittable { break }
            anchor.swipeUp()
            let settled = XCTNSPredicateExpectation(
                predicate: NSPredicate(format: "isHittable == true"),
                object: element
            )
            _ = XCTWaiter().wait(for: [settled], timeout: 1) // bound-ok: pacing wait after a swipe; the result is not used
        }
        XCTAssertTrue(element.isHittable, "\(element.identifier) must be hittable")
    }

    func assertWeekText(of todoId: String, weekStartingAt start: Date, stage: String) {
        let element = dateText(of: todoId)
        let pattern = weekLabelPattern(for: start)
        let settles = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label MATCHES %@", pattern),
            object: element
        )
        guard XCTWaiter.wait(for: [settles], timeout: 150) != .completed else { return }
        attachCurrentUIState(named: "date-\(stage)")
        XCTFail("The \(stage) date text '\(element.label)' must show \(start); pattern: \(pattern)")
    }

    func assertDateTextChanged(of todoId: String, from original: String, stage: String) {
        let element = dateText(of: todoId)
        let changed = XCTNSPredicateExpectation(
            predicate: NSPredicate(format: "label != %@", original),
            object: element
        )
        guard XCTWaiter.wait(for: [changed], timeout: 150) != .completed else { return }
        attachCurrentUIState(named: "date-\(stage)")
        XCTFail("The \(stage) date text '\(element.label)' must differ from '\(original)'")
    }

    /// Mirrors `WindowDisplayFormatter.formatWeek`: the ordinal of the week inside the month
    /// plus the month, in whichever language the app renders.
    func weekLabelPattern(for start: Date) -> String {
        let calendar = uiCalendar()
        let components = calendar.dateComponents([.year, .month, .day], from: start)
        let day = components.day ?? 1
        let week = (day - 1) / 7 + 1
        let month = components.month ?? 1
        let year = components.year ?? 0
        let isCurrentYear = year == calendar.component(.year, from: Date())

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US")
        let monthAlternatives = [
            formatter.shortMonthSymbols[month - 1].lowercased(),
            formatter.monthSymbols[month - 1].lowercased()
        ].joined(separator: "|")
        let monthPattern = "(\(monthAlternatives)|(?<![0-9])\(month)(?![0-9]))"

        var pattern = "(?i)^(?=.*(?<![0-9])\(week)(?![0-9]))(?=.*\(monthPattern)).*$"
        if !isCurrentYear {
            pattern = "(?i)^(?=.*(?<![0-9])\(week)(?![0-9]))(?=.*\(monthPattern))"
                + "(?=.*(?<![0-9])\(year)(?![0-9])).*$"
        }
        return pattern
    }

    /// Mirrors `DateSelection.resolveWeek(offset: 1)` under the locale the app launches with.
    func nextWeekStart() -> Date {
        let calendar = uiCalendar()
        let week = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: Date())
        guard let weekStart = calendar.date(from: week),
              let start = calendar.date(byAdding: .weekOfYear, value: 1, to: weekStart) else {
            return Date()
        }
        return start
    }

    /// Mirrors `ScheduleEditViewModel.stepperShiftOffset` applied through
    /// `applyingAsSingleTodoOffset`: +1 month, +1 week and +1 day in one offset.
    func shiftedWeekStart(from start: Date) -> Date {
        uiCalendar().date(
            byAdding: DateComponents(month: 1, day: 1, weekOfYear: 1),
            to: start
        ) ?? start
    }

    func uiCalendar() -> Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US")
        return calendar
    }

    func firstEnabledRow() throws -> XCUIElement {
        let rows = app.descendants(matching: .any)
            .matching(NSPredicate(format: "identifier BEGINSWITH %@", "todo-row-"))
        XCTAssertTrue(rows.firstMatch.waitForExistence(timeout: 150), "A Home todo row is required")
        let enabled = expectation(
            for: NSPredicate(format: "isEnabled == true"),
            evaluatedWith: rows.firstMatch
        )
        wait(for: [enabled], timeout: 150)
        return rows.firstMatch
    }

    func settledFrame(of element: XCUIElement) -> CGRect {
        var last = element.frame
        for _ in 0..<20 {
            Thread.sleep(forTimeInterval: 0.15)
            let current = element.frame
            if current == last { return current }
            last = current
        }
        return last
    }

    /// On iPhone Duo the tab bar is a column beside the page. The row's date pill must end the
    /// spec margin (17) plus the card inset (10) before the bar capsule, which starts about 2.5pt
    /// before the tab item frame, so the content reaches the bar instead of the wider status column.
    func assertRowReachesSideBar(_ row: XCUIElement) {
        let tab = require(app.buttons["tab-home"], id: "tab-home").frame
        let window = app.windows.firstMatch.frame
        guard tab.minX > window.midX else { return }
        let pill = dateText(of: todoIdentifier(of: row)).frame
        let gap = tab.minX - pill.maxX
        let record = XCTAttachment(string: "window=\(window) tab-home=\(tab) row=\(row.frame) pill=\(pill) gap=\(gap)")
        record.name = "width-gap"
        record.lifetime = .keepAlways
        add(record)
        XCTAssertEqual(gap, 29.5, accuracy: 2, "Date pill ends \(gap)pt before the side tab bar item")
    }
}
