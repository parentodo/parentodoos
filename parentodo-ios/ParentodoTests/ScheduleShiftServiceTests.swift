import XCTest
@testable import Parentodo

final class ScheduleShiftServiceTests: XCTestCase {

    // MARK: - Test Helpers

    private func makeTodo(
        id: String = "t1",
        guideId: String? = "g1",
        title: String = "Test",
        userDeltaDays: Int = 0,
        sortOrder: Int = 1,
        windowStart: String = "2026-04-10",
        windowEnd: String = "2026-04-17",
        status: TodoStatus = .open,
        dueAt: Date? = nil,
        createdAt: Date? = nil
    ) -> Todo {
        Todo(
            id: id,
            guideId: guideId,
            guideItemId: guideId != nil ? "gi_\(id)" : nil,
            title: title,
            assignedMemberId: "m1",
            scheduleRule: nil,
            userDeltaDays: userDeltaDays,
            sortOrder: sortOrder,
            windowStart: windowStart,
            windowEnd: windowEnd,
            precision: .week,
            dueAt: dueAt,
            memo: nil,
            status: status,
            completedAt: nil,
            taskType: nil,
            createdAt: createdAt
        )
    }

    // MARK: - shiftWithChain Tests

    func test_shiftWithChain_movesTargetAndSubsequentOpenTodos() {
        let t1 = makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-04-10", windowEnd: "2026-04-17")
        let t2 = makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-04-20", windowEnd: "2026-04-27")
        let t3 = makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-05-01", windowEnd: "2026-05-08")
        let allTodos = [t1, t2, t3]

        let result = ScheduleShiftService.shiftWithChain(target: t1, allTodos: allTodos, deltaDays: 7, today: "2026-04-01")

        XCTAssertEqual(result.count, 3)
        XCTAssertEqual(result[0].windowStart, "2026-04-17")
        XCTAssertEqual(result[0].windowEnd, "2026-04-24")
        XCTAssertEqual(result[0].userDeltaDays, 7)
        XCTAssertEqual(result[1].windowStart, "2026-04-27")
        XCTAssertEqual(result[2].windowStart, "2026-05-08")
    }

    func test_shiftWithChain_skipsCompletedTodos() {
        let t1 = makeTodo(id: "t1", sortOrder: 1, status: .open)
        let t2 = makeTodo(id: "t2", sortOrder: 2, status: .done)
        let t3 = makeTodo(id: "t3", sortOrder: 3, status: .open)
        let allTodos = [t1, t2, t3]

        let result = ScheduleShiftService.shiftWithChain(target: t1, allTodos: allTodos, deltaDays: 5, today: "2026-04-01")

        XCTAssertEqual(result.count, 2, "Done todo should be skipped")
        XCTAssertTrue(result.allSatisfy { $0.id != "t2" })
    }

    func test_shiftWithChain_onlyAffectsSameGuideId() {
        let t1 = makeTodo(id: "t1", guideId: "g1", sortOrder: 1)
        let t2 = makeTodo(id: "t2", guideId: "g2", sortOrder: 2)
        let allTodos = [t1, t2]

        let result = ScheduleShiftService.shiftWithChain(target: t1, allTodos: allTodos, deltaDays: 3, today: "2026-04-01")

        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].id, "t1")
    }

    func test_shiftWithChain_onlyMovesSubsequentSortOrder() {
        let t1 = makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-04-01", windowEnd: "2026-04-08")
        let t2 = makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-04-10", windowEnd: "2026-04-17")
        let t3 = makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-04-20", windowEnd: "2026-04-27")
        let allTodos = [t1, t2, t3]

        // Shift from t2 (sortOrder 2), so t1 (earlier windowStart) should NOT have its windowStart moved.
        // Note: the new contract returns the entire open set with re-assigned sortOrder.
        // t1 remains in the result set but its windowStart is unchanged.
        let result = ScheduleShiftService.shiftWithChain(target: t2, allTodos: allTodos, deltaDays: 7, today: "2026-04-01")

        XCTAssertEqual(result.count, 3, "Full open set returned")
        XCTAssertEqual(result.first(where: { $0.id == "t1" })?.windowStart, "2026-04-01",
                       "t1 (earlier than target) is NOT shifted")
        XCTAssertEqual(result.first(where: { $0.id == "t2" })?.windowStart, "2026-04-17")
        XCTAssertEqual(result.first(where: { $0.id == "t3" })?.windowStart, "2026-04-27")
    }

    func test_shiftWithChain_updatesDueAt() {
        let dueDate = Date.fromISODateString("2026-04-10")!
        let t1 = makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-04-10", windowEnd: "2026-04-10", dueAt: dueDate)
        let allTodos = [t1]

        let result = ScheduleShiftService.shiftWithChain(target: t1, allTodos: allTodos, deltaDays: 3, today: "2026-04-01")

        XCTAssertNotNil(result[0].dueAt)
        let expected = Calendar.current.date(byAdding: .day, value: 3, to: dueDate)!
        let resultDay = Calendar.current.component(.day, from: result[0].dueAt!)
        let expectedDay = Calendar.current.component(.day, from: expected)
        XCTAssertEqual(resultDay, expectedDay)
    }

    func test_shiftWithChain_returnsEmptyForCustomTodo() {
        let custom = makeTodo(id: "t1", guideId: nil, sortOrder: 1)
        let result = ScheduleShiftService.shiftWithChain(target: custom, allTodos: [custom], deltaDays: 5, today: "2026-04-01")
        XCTAssertTrue(result.isEmpty)
    }

    // MARK: - shiftSolo Tests

    func test_shiftSolo_movesOnlyTarget() {
        let t1 = makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-04-10", windowEnd: "2026-04-17")
        let t2 = makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-04-20", windowEnd: "2026-04-27")
        let allTodos = [t1, t2]

        let result = ScheduleShiftService.shiftSolo(target: t1, allTodos: allTodos, newStartDate: "2026-05-01", today: "2026-04-01")

        let shifted = result.first(where: { $0.id == "t1" })
        XCTAssertNotNil(shifted)
        XCTAssertEqual(shifted?.windowStart, "2026-05-01")

        // t2's windowStart should NOT change
        let t2Result = result.first(where: { $0.id == "t2" })
        if let t2r = t2Result {
            XCTAssertEqual(t2r.windowStart, "2026-04-20")
        }
    }

    func test_shiftSolo_preservesWindowDuration() {
        // 7-day window: 04-10 to 04-17
        let t1 = makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-04-10", windowEnd: "2026-04-17")
        let allTodos = [t1]

        let result = ScheduleShiftService.shiftSolo(target: t1, allTodos: allTodos, newStartDate: "2026-05-01", today: "2026-04-01")

        let shifted = result.first(where: { $0.id == "t1" })
        XCTAssertEqual(shifted?.windowStart, "2026-05-01")
        XCTAssertEqual(shifted?.windowEnd, "2026-05-08") // 7 days preserved
    }

    func test_shiftSolo_resortsSetBySortOrder() {
        // A=sortOrder1 (04-05), B=sortOrder2 (04-08), C=sortOrder3 (04-12)
        let a = makeTodo(id: "a", sortOrder: 1, windowStart: "2026-04-05", windowEnd: "2026-04-10")
        let b = makeTodo(id: "b", sortOrder: 2, windowStart: "2026-04-08", windowEnd: "2026-04-15")
        let c = makeTodo(id: "c", sortOrder: 3, windowStart: "2026-04-12", windowEnd: "2026-04-20")
        let allTodos = [a, b, c]

        // Move A to 04-14 (after C)
        let result = ScheduleShiftService.shiftSolo(target: a, allTodos: allTodos, newStartDate: "2026-04-14", today: "2026-04-01")

        // Expected order: B(04-08)=1, C(04-12)=2, A(04-14)=3
        let aResult = result.first(where: { $0.id == "a" })
        XCTAssertEqual(aResult?.sortOrder, 3)

        let bResult = result.first(where: { $0.id == "b" })
        XCTAssertEqual(bResult?.sortOrder, 1)

        let cResult = result.first(where: { $0.id == "c" })
        XCTAssertEqual(cResult?.sortOrder, 2)
    }

    func test_shiftSolo_excludesDoneAndDeletedFromSort() {
        // A(open), B(done), C(open) — B should be excluded from sort/results
        let a = makeTodo(id: "a", sortOrder: 1, windowStart: "2026-04-05", windowEnd: "2026-04-10")
        let b = makeTodo(id: "b", sortOrder: 2, windowStart: "2026-04-08", windowEnd: "2026-04-15", status: .done)
        let c = makeTodo(id: "c", sortOrder: 3, windowStart: "2026-04-12", windowEnd: "2026-04-20")
        let d = makeTodo(id: "d", sortOrder: 4, windowStart: "2026-04-15", windowEnd: "2026-04-22", status: .deleted)
        let allTodos = [a, b, c, d]

        // Move A to 04-14 (after C among open events)
        let result = ScheduleShiftService.shiftSolo(target: a, allTodos: allTodos, newStartDate: "2026-04-14", today: "2026-04-01")

        // Done (b) and deleted (d) must not appear in results
        XCTAssertTrue(result.allSatisfy { $0.id != "b" }, "Done todo must be excluded")
        XCTAssertTrue(result.allSatisfy { $0.id != "d" }, "Deleted todo must be excluded")

        // Expected open order: C(04-12)=1, A(04-14)=2
        let aResult = result.first(where: { $0.id == "a" })
        XCTAssertEqual(aResult?.sortOrder, 2)

        let cResult = result.first(where: { $0.id == "c" })
        XCTAssertEqual(cResult?.sortOrder, 1)
    }

    func test_shiftSolo_recalculatesUserDeltaDays() {
        let t1 = makeTodo(id: "t1", userDeltaDays: 0, sortOrder: 1, windowStart: "2026-04-10", windowEnd: "2026-04-17")
        let allTodos = [t1]

        let result = ScheduleShiftService.shiftSolo(target: t1, allTodos: allTodos, newStartDate: "2026-04-17", today: "2026-04-01")

        let shifted = result.first(where: { $0.id == "t1" })
        XCTAssertEqual(shifted?.userDeltaDays, 7) // 7 days forward
    }

    func test_shiftSolo_returnsEmptyForZeroDelta() {
        let t1 = makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-04-10", windowEnd: "2026-04-17")
        let result = ScheduleShiftService.shiftSolo(target: t1, allTodos: [t1], newStartDate: "2026-04-10", today: "2026-04-01")
        XCTAssertTrue(result.isEmpty)
    }

    // MARK: - shiftCustomTodo Tests

    func test_shiftCustomTodo_changesDateDirectly() {
        let custom = makeTodo(id: "c1", guideId: nil, sortOrder: 1, windowStart: "2026-04-10", windowEnd: "2026-04-17")

        let result = ScheduleShiftService.shiftCustomTodo(target: custom, newStartDate: "2026-04-20")

        XCTAssertEqual(result.windowStart, "2026-04-20")
        XCTAssertEqual(result.windowEnd, "2026-04-27") // 7-day window preserved
        XCTAssertEqual(result.userDeltaDays, 10) // 10 days forward
    }

    func test_shiftCustomTodo_returnsUnchangedForZeroDelta() {
        let custom = makeTodo(id: "c1", guideId: nil, sortOrder: 1, windowStart: "2026-04-10", windowEnd: "2026-04-17")
        let result = ScheduleShiftService.shiftCustomTodo(target: custom, newStartDate: "2026-04-10")
        XCTAssertEqual(result.windowStart, "2026-04-10")
    }

    // MARK: - Helper Function Tests

    func test_daysBetween_calculatesCorrectly() {
        XCTAssertEqual(ScheduleShiftService.daysBetween("2026-04-01", "2026-04-08"), 7)
        XCTAssertEqual(ScheduleShiftService.daysBetween("2026-04-08", "2026-04-01"), -7)
        XCTAssertEqual(ScheduleShiftService.daysBetween("2026-04-10", "2026-04-10"), 0)
    }

    func test_addDays_calculatesCorrectly() {
        XCTAssertEqual(ScheduleShiftService.addDays(7, to: "2026-04-01"), "2026-04-08")
        XCTAssertEqual(ScheduleShiftService.addDays(-3, to: "2026-04-10"), "2026-04-07")
        XCTAssertEqual(ScheduleShiftService.addDays(0, to: "2026-04-10"), "2026-04-10")
    }

    // MARK: - Tie-Break Tests (identical windowStart → createdAt ascending)

    func test_windowStartThenCreatedAt_tieBreaksByCreatedAtAscending() {
        let early = Date(timeIntervalSince1970: 1_000_000)
        let late  = Date(timeIntervalSince1970: 2_000_000)

        let a = makeTodo(id: "a", createdAt: late)
        let b = makeTodo(id: "b", createdAt: early)

        // Same windowStart — b (earlier createdAt) should come first
        XCTAssertTrue(ScheduleShiftService.windowStartThenCreatedAt(b, a))
        XCTAssertFalse(ScheduleShiftService.windowStartThenCreatedAt(a, b))
    }

    func test_windowStartThenCreatedAt_nilCreatedAtSortsLast() {
        let someDate = Date(timeIntervalSince1970: 1_000_000)

        let withDate = makeTodo(id: "a", createdAt: someDate)
        let withoutDate = makeTodo(id: "b", createdAt: nil)

        // Same windowStart — todo with createdAt sorts before nil
        XCTAssertTrue(ScheduleShiftService.windowStartThenCreatedAt(withDate, withoutDate))
        XCTAssertFalse(ScheduleShiftService.windowStartThenCreatedAt(withoutDate, withDate))
    }

    func test_windowStartThenCreatedAt_bothNilCreatedAtFallsBackToId() {
        let a = makeTodo(id: "a", createdAt: nil)
        let b = makeTodo(id: "b", createdAt: nil)

        // Both createdAt nil → total order via id ascending.
        // Deterministic sort is required so post-shift ordering doesn't
        // depend on the caller's input ordering.
        XCTAssertTrue(ScheduleShiftService.windowStartThenCreatedAt(a, b))   // "a" < "b"
        XCTAssertFalse(ScheduleShiftService.windowStartThenCreatedAt(b, a))  // "b" not < "a"
    }

    func test_windowStartThenCreatedAt_differentWindowStartIgnoresCreatedAt() {
        let early = Date(timeIntervalSince1970: 1_000_000)
        let late  = Date(timeIntervalSince1970: 2_000_000)

        let a = makeTodo(id: "a", windowStart: "2026-04-10", createdAt: late)
        let b = makeTodo(id: "b", windowStart: "2026-04-20", createdAt: early)

        // Different windowStart — a sorts first regardless of createdAt
        XCTAssertTrue(ScheduleShiftService.windowStartThenCreatedAt(a, b))
        XCTAssertFalse(ScheduleShiftService.windowStartThenCreatedAt(b, a))
    }

    // MARK: - Whole-chain semantics: past items participate

    /// Reschedule is a whole-chain operation. The chain starts at the target
    /// and includes everything at or after target.windowStart, regardless of
    /// whether the target is in the past — `today` does not narrow membership.
    func test_shiftWithChain_pastTargetShiftsItselfAndAllAtOrAfter() {
        let t1 = makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-04-05", windowEnd: "2026-04-12")
        let t2 = makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-04-13", windowEnd: "2026-04-20")
        let t3 = makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-04-20", windowEnd: "2026-04-27")
        let allTodos = [t1, t2, t3]

        let result = ScheduleShiftService.shiftWithChain(
            target: t1, allTodos: allTodos, deltaDays: 7, today: "2026-04-13"
        )

        // All three open members are in the result (re-sort returns full set).
        XCTAssertEqual(result.count, 3)
        // Every chain member shifts +7 days — including the past target.
        XCTAssertEqual(result.first(where: { $0.id == "t1" })?.windowStart, "2026-04-12")
        XCTAssertEqual(result.first(where: { $0.id == "t2" })?.windowStart, "2026-04-20")
        XCTAssertEqual(result.first(where: { $0.id == "t3" })?.windowStart, "2026-04-27")
    }

    func test_shiftWithChain_includesTodayEvents() {
        // t1 has windowStart == today — included as the target
        let t1 = makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-04-13", windowEnd: "2026-04-20")
        let t2 = makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-04-20", windowEnd: "2026-04-27")
        let allTodos = [t1, t2]

        let result = ScheduleShiftService.shiftWithChain(
            target: t1, allTodos: allTodos, deltaDays: 7, today: "2026-04-13"
        )

        XCTAssertEqual(result.count, 2)
        XCTAssertNotNil(result.first(where: { $0.id == "t1" }), "Today's event must be included")
    }

    /// Solo re-sort considers all open guide members. Past items participate so
    /// sortOrder remains contiguous 1…N across the whole guide.
    func test_shiftSolo_pastSiblingsParticipateInReSort() {
        let a = makeTodo(id: "a", sortOrder: 1, windowStart: "2026-04-05", windowEnd: "2026-04-12")
        let b = makeTodo(id: "b", sortOrder: 2, windowStart: "2026-04-13", windowEnd: "2026-04-20")
        let c = makeTodo(id: "c", sortOrder: 3, windowStart: "2026-04-20", windowEnd: "2026-04-27")
        let allTodos = [a, b, c]

        // Move B past C — windowStart order becomes a(04-05), c(04-20), b(04-25)
        let result = ScheduleShiftService.shiftSolo(
            target: b, allTodos: allTodos, newStartDate: "2026-04-25", today: "2026-04-13"
        )

        XCTAssertEqual(result.count, 3, "Past sibling stays in re-sort output")
        XCTAssertEqual(result.first(where: { $0.id == "a" })?.sortOrder, 1)
        XCTAssertEqual(result.first(where: { $0.id == "c" })?.sortOrder, 2)
        XCTAssertEqual(result.first(where: { $0.id == "b" })?.sortOrder, 3)
    }

    func test_shiftSolo_includesTodayEventsInReSort() {
        let a = makeTodo(id: "a", sortOrder: 1, windowStart: "2026-04-13", windowEnd: "2026-04-20")
        let b = makeTodo(id: "b", sortOrder: 2, windowStart: "2026-04-20", windowEnd: "2026-04-27")
        let allTodos = [a, b]

        let result = ScheduleShiftService.shiftSolo(
            target: a, allTodos: allTodos, newStartDate: "2026-04-25", today: "2026-04-13"
        )

        XCTAssertNotNil(result.first(where: { $0.id == "a" }), "Today's event must be included in solo re-sort")
    }

    /// All-past chain: target itself is past, so are all siblings — every one
    /// of them satisfies `windowStart >= target.windowStart` and shifts.
    func test_shiftWithChain_allPastEvents_allShift() {
        let t1 = makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-04-01", windowEnd: "2026-04-08")
        let t2 = makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-04-05", windowEnd: "2026-04-12")
        let allTodos = [t1, t2]

        let result = ScheduleShiftService.shiftWithChain(
            target: t1, allTodos: allTodos, deltaDays: 7, today: "2026-04-13"
        )

        XCTAssertEqual(result.count, 2, "Both past members appear in result")
        XCTAssertEqual(result.first(where: { $0.id == "t1" })?.windowStart, "2026-04-08")
        XCTAssertEqual(result.first(where: { $0.id == "t2" })?.windowStart, "2026-04-12")
    }

    /// Mixed past + future, target is the earliest past item — chain includes
    /// everyone, all shift.
    func test_shiftWithChain_mixedPastAndFuture_allShiftWhenTargetIsEarliest() {
        let past1 = makeTodo(id: "past1", sortOrder: 1, windowStart: "2026-04-01", windowEnd: "2026-04-08")
        let past2 = makeTodo(id: "past2", sortOrder: 2, windowStart: "2026-04-10", windowEnd: "2026-04-17")
        let future1 = makeTodo(id: "future1", sortOrder: 3, windowStart: "2026-04-15", windowEnd: "2026-04-22")
        let future2 = makeTodo(id: "future2", sortOrder: 4, windowStart: "2026-04-20", windowEnd: "2026-04-27")
        let allTodos = [past1, past2, future1, future2]

        let result = ScheduleShiftService.shiftWithChain(
            target: past1, allTodos: allTodos, deltaDays: 7, today: "2026-04-13"
        )

        let resultIds = Set(result.map { $0.id })
        XCTAssertTrue(resultIds.contains("past1"))
        XCTAssertTrue(resultIds.contains("past2"))
        XCTAssertTrue(resultIds.contains("future1"))
        XCTAssertTrue(resultIds.contains("future2"))
        // Each shifts by +7 days.
        XCTAssertEqual(result.first(where: { $0.id == "past1" })?.windowStart, "2026-04-08")
        XCTAssertEqual(result.first(where: { $0.id == "past2" })?.windowStart, "2026-04-17")
        XCTAssertEqual(result.first(where: { $0.id == "future1" })?.windowStart, "2026-04-22")
        XCTAssertEqual(result.first(where: { $0.id == "future2" })?.windowStart, "2026-04-27")
    }

    // MARK: - Tie-Break Tests (identical windowStart → createdAt ascending)

    func test_shiftSolo_tieBreaksBySortOrderUsingCreatedAt() {
        // Two todos with identical windowStart after solo shift
        let early = Date(timeIntervalSince1970: 1_000_000)
        let late  = Date(timeIntervalSince1970: 2_000_000)

        // A at 04-10, B at 04-15 — move A to 04-15 (same as B)
        let a = makeTodo(id: "a", sortOrder: 1, windowStart: "2026-04-10", windowEnd: "2026-04-17", createdAt: late)
        let b = makeTodo(id: "b", sortOrder: 2, windowStart: "2026-04-15", windowEnd: "2026-04-22", createdAt: early)
        let allTodos = [a, b]

        let result = ScheduleShiftService.shiftSolo(target: a, allTodos: allTodos, newStartDate: "2026-04-15", today: "2026-04-01")

        // Both at 04-15; b (earlier createdAt) → sortOrder 1, a (later createdAt) → sortOrder 2
        let aResult = result.first(where: { $0.id == "a" })
        let bResult = result.first(where: { $0.id == "b" })
        XCTAssertEqual(bResult?.sortOrder, 1, "Earlier createdAt should get lower sortOrder")
        XCTAssertEqual(aResult?.sortOrder, 2, "Later createdAt should get higher sortOrder")
    }

    // MARK: - verifySortOrderMatchesWindowStart Tests

    func test_verifySortOrder_returnsTrueForCorrectlyOrdered() {
        let a = makeTodo(id: "a", sortOrder: 1, windowStart: "2026-04-05")
        let b = makeTodo(id: "b", sortOrder: 2, windowStart: "2026-04-10")
        let c = makeTodo(id: "c", sortOrder: 3, windowStart: "2026-04-15")

        XCTAssertTrue(ScheduleShiftService.verifySortOrderMatchesWindowStart([a, b, c]))
    }

    func test_verifySortOrder_returnsFalseWhenMismatch() {
        let a = makeTodo(id: "a", sortOrder: 1, windowStart: "2026-04-15")
        let b = makeTodo(id: "b", sortOrder: 2, windowStart: "2026-04-05")

        XCTAssertFalse(ScheduleShiftService.verifySortOrderMatchesWindowStart([a, b]))
    }

    func test_verifySortOrder_returnsTrueForEmptyAndSingle() {
        XCTAssertTrue(ScheduleShiftService.verifySortOrderMatchesWindowStart([]))

        let a = makeTodo(id: "a", sortOrder: 1, windowStart: "2026-04-10")
        XCTAssertTrue(ScheduleShiftService.verifySortOrderMatchesWindowStart([a]))
    }

    func test_verifySortOrder_ignoresNonOpenAndCustomTodos() {
        let done1 = makeTodo(id: "a", sortOrder: 2, windowStart: "2026-04-05", status: .done)
        let done2 = makeTodo(id: "b", sortOrder: 1, windowStart: "2026-04-15", status: .done)
        XCTAssertTrue(ScheduleShiftService.verifySortOrderMatchesWindowStart([done1, done2]))

        let custom1 = makeTodo(id: "c", guideId: nil, sortOrder: 2, windowStart: "2026-04-05")
        let custom2 = makeTodo(id: "d", guideId: nil, sortOrder: 1, windowStart: "2026-04-15")
        XCTAssertTrue(ScheduleShiftService.verifySortOrderMatchesWindowStart([custom1, custom2]))
    }

    func test_verifySortOrder_checksPerGuide() {
        let a = makeTodo(id: "a", guideId: "g1", sortOrder: 1, windowStart: "2026-04-05")
        let b = makeTodo(id: "b", guideId: "g1", sortOrder: 2, windowStart: "2026-04-10")
        let c = makeTodo(id: "c", guideId: "g2", sortOrder: 2, windowStart: "2026-04-05")
        let d = makeTodo(id: "d", guideId: "g2", sortOrder: 1, windowStart: "2026-04-15")

        XCTAssertFalse(ScheduleShiftService.verifySortOrderMatchesWindowStart([a, b, c, d]),
                       "g2 has sortOrder/windowStart mismatch")
    }

    func test_verifySortOrder_respectsTieBreakByCreatedAt() {
        let early = Date(timeIntervalSince1970: 1_000_000)
        let late  = Date(timeIntervalSince1970: 2_000_000)

        let ok1 = makeTodo(id: "a", sortOrder: 1, windowStart: "2026-04-10", createdAt: early)
        let ok2 = makeTodo(id: "b", sortOrder: 2, windowStart: "2026-04-10", createdAt: late)
        XCTAssertTrue(ScheduleShiftService.verifySortOrderMatchesWindowStart([ok1, ok2]))

        let bad1 = makeTodo(id: "c", sortOrder: 2, windowStart: "2026-04-10", createdAt: early)
        let bad2 = makeTodo(id: "d", sortOrder: 1, windowStart: "2026-04-10", createdAt: late)
        XCTAssertFalse(ScheduleShiftService.verifySortOrderMatchesWindowStart([bad1, bad2]))
    }

    // MARK: - Post-Condition Invariant After Shift Operations

    func test_shiftSolo_postCondition_sortOrderMatchesWindowStart() {
        let a = makeTodo(id: "a", sortOrder: 1, windowStart: "2026-04-05", windowEnd: "2026-04-10")
        let b = makeTodo(id: "b", sortOrder: 2, windowStart: "2026-04-08", windowEnd: "2026-04-15")
        let c = makeTodo(id: "c", sortOrder: 3, windowStart: "2026-04-12", windowEnd: "2026-04-20")

        let result = ScheduleShiftService.shiftSolo(
            target: a, allTodos: [a, b, c], newStartDate: "2026-04-14", today: "2026-04-01"
        )

        XCTAssertTrue(ScheduleShiftService.verifySortOrderMatchesWindowStart(result),
                       "sortOrder must mirror windowStart ordering after shiftSolo")
    }

    func test_shiftWithChain_postCondition_sortOrderMatchesWindowStart() {
        let a = makeTodo(id: "a", sortOrder: 1, windowStart: "2026-04-05", windowEnd: "2026-04-10")
        let b = makeTodo(id: "b", sortOrder: 2, windowStart: "2026-04-08", windowEnd: "2026-04-15")
        let c = makeTodo(id: "c", sortOrder: 3, windowStart: "2026-04-12", windowEnd: "2026-04-20")

        let result = ScheduleShiftService.shiftWithChain(
            target: a, allTodos: [a, b, c], deltaDays: 14, today: "2026-04-01"
        )

        XCTAssertTrue(ScheduleShiftService.verifySortOrderMatchesWindowStart(result),
                       "sortOrder must mirror windowStart ordering after shiftWithChain")
    }

    func test_shiftSolo_postCondition_invariantHoldsAfterMultipleShifts() {
        let a = makeTodo(id: "a", sortOrder: 1, windowStart: "2026-04-05", windowEnd: "2026-04-10")
        let b = makeTodo(id: "b", sortOrder: 2, windowStart: "2026-04-10", windowEnd: "2026-04-15")
        let c = makeTodo(id: "c", sortOrder: 3, windowStart: "2026-04-15", windowEnd: "2026-04-20")
        var allTodos = [a, b, c]

        // First shift: move A after C
        let result1 = ScheduleShiftService.shiftSolo(
            target: a, allTodos: allTodos, newStartDate: "2026-04-18", today: "2026-04-01"
        )
        for changed in result1 {
            if let idx = allTodos.firstIndex(where: { $0.id == changed.id }) {
                allTodos[idx] = changed
            }
        }
        XCTAssertTrue(ScheduleShiftService.verifySortOrderMatchesWindowStart(allTodos),
                       "Invariant must hold after first solo shift")

        // Second shift: move B after A (now at 04-18)
        let bCurrent = allTodos.first(where: { $0.id == "b" })!
        let result2 = ScheduleShiftService.shiftSolo(
            target: bCurrent, allTodos: allTodos, newStartDate: "2026-04-22", today: "2026-04-01"
        )
        for changed in result2 {
            if let idx = allTodos.firstIndex(where: { $0.id == changed.id }) {
                allTodos[idx] = changed
            }
        }
        XCTAssertTrue(ScheduleShiftService.verifySortOrderMatchesWindowStart(allTodos),
                       "Invariant must hold after second solo shift")
    }

    func test_shiftWithChain_postCondition_invariantHoldsWithGaps() {
        let a = makeTodo(id: "a", sortOrder: 1, windowStart: "2026-04-05", windowEnd: "2026-04-10")
        let b = makeTodo(id: "b", sortOrder: 2, windowStart: "2026-04-10", windowEnd: "2026-04-15", status: .done)
        let c = makeTodo(id: "c", sortOrder: 3, windowStart: "2026-04-15", windowEnd: "2026-04-20")
        let d = makeTodo(id: "d", sortOrder: 4, windowStart: "2026-04-20", windowEnd: "2026-04-25")

        let result = ScheduleShiftService.shiftWithChain(
            target: a, allTodos: [a, b, c, d], deltaDays: 7, today: "2026-04-01"
        )

        XCTAssertTrue(ScheduleShiftService.verifySortOrderMatchesWindowStart(result),
                       "sortOrder must mirror windowStart even when done events create gaps")
    }

    // MARK: - shiftSolo Single-Item Invariant: sortOrder == windowStart Ordering Across Status Scopes

    /// Single open todo shifted forward — sortOrder must equal 1 and mirror windowStart.
    func test_shiftSolo_singleOpen_invariantHoldsAfterForwardShift() {
        let t = makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-04-10", windowEnd: "2026-04-17")
        let result = ScheduleShiftService.shiftSolo(
            target: t, allTodos: [t], newStartDate: "2026-04-20", today: "2026-04-01"
        )
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].sortOrder, 1, "Single open todo must have sortOrder 1")
        XCTAssertEqual(result[0].windowStart, "2026-04-20")
        XCTAssertTrue(ScheduleShiftService.verifySortOrderMatchesWindowStart(result),
                       "Invariant: sortOrder mirrors windowStart for single open item")
    }

    /// Single open todo shifted backward — sortOrder must equal 1 and mirror windowStart.
    func test_shiftSolo_singleOpen_invariantHoldsAfterBackwardShift() {
        let t = makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-04-20", windowEnd: "2026-04-27")
        let result = ScheduleShiftService.shiftSolo(
            target: t, allTodos: [t], newStartDate: "2026-04-10", today: "2026-04-01"
        )
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].sortOrder, 1, "Single open todo shifted backward must have sortOrder 1")
        XCTAssertEqual(result[0].windowStart, "2026-04-10")
        XCTAssertTrue(ScheduleShiftService.verifySortOrderMatchesWindowStart(result),
                       "Invariant: sortOrder mirrors windowStart after backward shift")
    }

    /// Shift target with a done sibling — done sibling excluded; open target gets sortOrder 1.
    func test_shiftSolo_singleOpen_withDoneSibling_invariantHolds() {
        let target = makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-04-10", windowEnd: "2026-04-17")
        let doneSibling = makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-04-15", windowEnd: "2026-04-22", status: .done)
        let allTodos = [target, doneSibling]

        let result = ScheduleShiftService.shiftSolo(
            target: target, allTodos: allTodos, newStartDate: "2026-04-25", today: "2026-04-01"
        )

        // Done sibling must be excluded from results
        XCTAssertTrue(result.allSatisfy { $0.status == .open }, "Only open todos in results")
        XCTAssertTrue(result.allSatisfy { $0.id != "t2" }, "Done sibling must be excluded")
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].sortOrder, 1, "Sole open todo must get sortOrder 1")
        XCTAssertTrue(ScheduleShiftService.verifySortOrderMatchesWindowStart(result),
                       "Invariant holds when done sibling is excluded")
    }

    /// Shift target with a deleted sibling — deleted sibling excluded; open target gets sortOrder 1.
    func test_shiftSolo_singleOpen_withDeletedSibling_invariantHolds() {
        let target = makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-04-10", windowEnd: "2026-04-17")
        let deletedSibling = makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-04-15", windowEnd: "2026-04-22", status: .deleted)
        let allTodos = [target, deletedSibling]

        let result = ScheduleShiftService.shiftSolo(
            target: target, allTodos: allTodos, newStartDate: "2026-04-25", today: "2026-04-01"
        )

        XCTAssertTrue(result.allSatisfy { $0.id != "t2" }, "Deleted sibling must be excluded")
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].sortOrder, 1, "Sole open todo must get sortOrder 1")
        XCTAssertTrue(ScheduleShiftService.verifySortOrderMatchesWindowStart(result),
                       "Invariant holds when deleted sibling is excluded")
    }

    /// Shift target with both done and deleted siblings — only open target participates.
    func test_shiftSolo_singleOpen_withDoneAndDeletedSiblings_invariantHolds() {
        let target = makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-04-10", windowEnd: "2026-04-17")
        let doneSib = makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-04-12", windowEnd: "2026-04-19", status: .done)
        let delSib = makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-04-14", windowEnd: "2026-04-21", status: .deleted)
        let allTodos = [target, doneSib, delSib]

        let result = ScheduleShiftService.shiftSolo(
            target: target, allTodos: allTodos, newStartDate: "2026-04-20", today: "2026-04-01"
        )

        XCTAssertTrue(result.allSatisfy { $0.status == .open }, "Only open todos in results")
        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].sortOrder, 1)
        XCTAssertEqual(result[0].windowStart, "2026-04-20")
        XCTAssertTrue(ScheduleShiftService.verifySortOrderMatchesWindowStart(result),
                       "Invariant holds when all non-open siblings are excluded")
    }

    /// Shift open target past another open sibling — sortOrder must reorder to match windowStart.
    func test_shiftSolo_singleItem_pastOpenSibling_sortOrderReorders() {
        let target = makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-04-10", windowEnd: "2026-04-17")
        let sibling = makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-04-20", windowEnd: "2026-04-27")
        let allTodos = [target, sibling]

        // Move target past sibling
        let result = ScheduleShiftService.shiftSolo(
            target: target, allTodos: allTodos, newStartDate: "2026-04-25", today: "2026-04-01"
        )

        // sibling (04-20) → sortOrder 1, target (04-25) → sortOrder 2
        let targetResult = result.first(where: { $0.id == "t1" })
        let siblingResult = result.first(where: { $0.id == "t2" })
        XCTAssertEqual(siblingResult?.sortOrder, 1, "Sibling with earlier windowStart gets sortOrder 1")
        XCTAssertEqual(targetResult?.sortOrder, 2, "Shifted target with later windowStart gets sortOrder 2")
        XCTAssertTrue(ScheduleShiftService.verifySortOrderMatchesWindowStart(result),
                       "Invariant: sortOrder mirrors windowStart after reorder")
    }

    /// Shift open target before another open sibling — sortOrder must reorder to match windowStart.
    func test_shiftSolo_singleItem_beforeOpenSibling_sortOrderReorders() {
        let target = makeTodo(id: "t1", sortOrder: 2, windowStart: "2026-04-20", windowEnd: "2026-04-27")
        let sibling = makeTodo(id: "t2", sortOrder: 1, windowStart: "2026-04-10", windowEnd: "2026-04-17")
        let allTodos = [target, sibling]

        // Move target before sibling
        let result = ScheduleShiftService.shiftSolo(
            target: target, allTodos: allTodos, newStartDate: "2026-04-05", today: "2026-04-01"
        )

        // target (04-05) → sortOrder 1, sibling (04-10) → sortOrder 2
        let targetResult = result.first(where: { $0.id == "t1" })
        let siblingResult = result.first(where: { $0.id == "t2" })
        XCTAssertEqual(targetResult?.sortOrder, 1, "Shifted target with earlier windowStart gets sortOrder 1")
        XCTAssertEqual(siblingResult?.sortOrder, 2, "Sibling with later windowStart gets sortOrder 2")
        XCTAssertTrue(ScheduleShiftService.verifySortOrderMatchesWindowStart(result),
                       "Invariant: sortOrder mirrors windowStart after backward reorder")
    }

    /// Shift target with open sibling + done sibling — done excluded, open pair re-sorted correctly.
    func test_shiftSolo_singleItem_mixedStatusSiblings_invariantHolds() {
        let target = makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-04-10", windowEnd: "2026-04-17")
        let openSib = makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-04-15", windowEnd: "2026-04-22")
        let doneSib = makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-04-12", windowEnd: "2026-04-19", status: .done)
        let delSib = makeTodo(id: "t4", sortOrder: 4, windowStart: "2026-04-18", windowEnd: "2026-04-25", status: .deleted)
        let allTodos = [target, openSib, doneSib, delSib]

        // Move target past openSib
        let result = ScheduleShiftService.shiftSolo(
            target: target, allTodos: allTodos, newStartDate: "2026-04-20", today: "2026-04-01"
        )

        // Only open todos in results
        XCTAssertTrue(result.allSatisfy { $0.status == .open }, "Only open todos in results")
        XCTAssertTrue(result.allSatisfy { $0.id != "t3" && $0.id != "t4" }, "Done and deleted excluded")

        // openSib (04-15) → sortOrder 1, target (04-20) → sortOrder 2
        let targetResult = result.first(where: { $0.id == "t1" })
        let openSibResult = result.first(where: { $0.id == "t2" })
        XCTAssertEqual(openSibResult?.sortOrder, 1)
        XCTAssertEqual(targetResult?.sortOrder, 2)
        XCTAssertTrue(ScheduleShiftService.verifySortOrderMatchesWindowStart(result),
                       "Invariant holds with mixed status siblings")
    }

    /// Shift single open target where initial sortOrder is stale/mismatched — post-condition fixes it.
    func test_shiftSolo_singleItem_staleSortOrder_invariantRestoredAfterShift() {
        // Intentionally give a stale sortOrder (5) that doesn't match position
        let target = makeTodo(id: "t1", sortOrder: 5, windowStart: "2026-04-10", windowEnd: "2026-04-17")
        let result = ScheduleShiftService.shiftSolo(
            target: target, allTodos: [target], newStartDate: "2026-04-20", today: "2026-04-01"
        )

        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].sortOrder, 1, "Stale sortOrder must be corrected to 1 for single item")
        XCTAssertTrue(ScheduleShiftService.verifySortOrderMatchesWindowStart(result),
                       "Invariant restored even from stale initial sortOrder")
    }

    /// Shift single open target with stale sortOrder among siblings — re-sort corrects ordering.
    func test_shiftSolo_singleItem_staleSortOrderAmongSiblings_invariantRestored() {
        // sortOrders are stale/reversed: t1 has sortOrder 3 (should be 1), t2 has sortOrder 1 (should be 2)
        let target = makeTodo(id: "t1", sortOrder: 3, windowStart: "2026-04-10", windowEnd: "2026-04-17")
        let sib = makeTodo(id: "t2", sortOrder: 1, windowStart: "2026-04-20", windowEnd: "2026-04-27")
        let allTodos = [target, sib]

        // Move target to 04-25 (after sib)
        let result = ScheduleShiftService.shiftSolo(
            target: target, allTodos: allTodos, newStartDate: "2026-04-25", today: "2026-04-01"
        )

        // target is mutated and must appear; sib may or may not appear depending on sortOrder change
        let targetResult = result.first(where: { $0.id == "t1" })
        XCTAssertNotNil(targetResult, "Shifted target must appear in results")
        XCTAssertEqual(targetResult?.sortOrder, 2, "Target at later windowStart gets sortOrder 2")
        XCTAssertEqual(targetResult?.windowStart, "2026-04-25")

        // Verify full invariant on all results
        XCTAssertTrue(ScheduleShiftService.verifySortOrderMatchesWindowStart(result),
                       "Invariant restored from stale sortOrders after shift")
    }

    /// Shift open target to same date as open sibling — tie-break by createdAt, invariant holds.
    func test_shiftSolo_singleItem_sameWindowStartTieBreak_invariantHolds() {
        let early = Date(timeIntervalSince1970: 1_000_000)
        let late = Date(timeIntervalSince1970: 2_000_000)

        let target = makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-04-10", windowEnd: "2026-04-17", createdAt: late)
        let sib = makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-04-20", windowEnd: "2026-04-27", createdAt: early)
        let allTodos = [target, sib]

        // Move target to same date as sib
        let result = ScheduleShiftService.shiftSolo(
            target: target, allTodos: allTodos, newStartDate: "2026-04-20", today: "2026-04-01"
        )

        // Same windowStart → tie-break: sib (earlier createdAt) = 1, target (later createdAt) = 2
        let targetResult = result.first(where: { $0.id == "t1" })
        let sibResult = result.first(where: { $0.id == "t2" })
        XCTAssertEqual(sibResult?.sortOrder, 1, "Earlier createdAt gets lower sortOrder on tie")
        XCTAssertEqual(targetResult?.sortOrder, 2, "Later createdAt gets higher sortOrder on tie")
        XCTAssertTrue(ScheduleShiftService.verifySortOrderMatchesWindowStart(result),
                       "Invariant holds with windowStart tie-break by createdAt")
    }

}
