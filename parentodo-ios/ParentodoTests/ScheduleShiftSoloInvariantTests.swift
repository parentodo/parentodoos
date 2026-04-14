import XCTest
@testable import Parentodo

// MARK: - shiftSolo Single-Item Invariant Tests
//
// Verifies: sortOrder == windowStart ordering invariant holds after shiftSolo
// for single-item shifts across ALL status scopes.
//
// The core invariant: for any two open todos in the same guide,
// if A.windowStart < B.windowStart then A.sortOrder < B.sortOrder.
// sortOrder values must be contiguous 1…N with no gaps.

final class ScheduleShiftSoloInvariantTests: XCTestCase {

    // MARK: - Helpers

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

    /// Asserts the full sortOrder invariant:
    /// 1. verifySortOrderMatchesWindowStart passes
    /// 2. sortOrder values are contiguous 1…N (no gaps)
    /// 3. All results are status == .open
    private func assertInvariant(
        _ results: [Todo],
        expectedCount: Int? = nil,
        message: String = "",
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        // Only open todos in results
        XCTAssertTrue(results.allSatisfy { $0.status == .open },
                      "Only open todos should appear in results. \(message)", file: file, line: line)

        // Contiguous sortOrder 1…N
        let sortOrders = results.map(\.sortOrder).sorted()
        if !sortOrders.isEmpty {
            let expected = Array(1...sortOrders.count)
            XCTAssertEqual(sortOrders, expected,
                           "sortOrder must be contiguous 1…N. Got \(sortOrders). \(message)", file: file, line: line)
        }

        // sortOrder mirrors windowStart ordering
        XCTAssertTrue(ScheduleShiftService.verifySortOrderMatchesWindowStart(results),
                      "Invariant violation: sortOrder does not mirror windowStart. \(message)", file: file, line: line)

        // Optional count check
        if let expectedCount = expectedCount {
            XCTAssertEqual(results.count, expectedCount,
                           "Expected \(expectedCount) results, got \(results.count). \(message)", file: file, line: line)
        }
    }

    // MARK: - Scope: All Open (no done/deleted siblings)

    func test_soloShift_allOpen_forwardShift_invariantHolds() {
        let target = makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-04-10", windowEnd: "2026-04-17")
        let sib1 = makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-04-15", windowEnd: "2026-04-22")
        let sib2 = makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-04-20", windowEnd: "2026-04-27")

        // Shift target past both siblings
        let result = ScheduleShiftService.shiftSolo(
            target: target, allTodos: [target, sib1, sib2], newStartDate: "2026-04-25", today: "2026-04-01"
        )

        assertInvariant(result, expectedCount: 3, message: "Forward shift past all siblings")
        let targetResult = result.first(where: { $0.id == "t1" })!
        XCTAssertEqual(targetResult.sortOrder, 3, "Target moved to end should have highest sortOrder")
        XCTAssertEqual(targetResult.windowStart, "2026-04-25")
    }

    func test_soloShift_allOpen_backwardShift_invariantHolds() {
        let target = makeTodo(id: "t1", sortOrder: 3, windowStart: "2026-04-25", windowEnd: "2026-05-02")
        let sib1 = makeTodo(id: "t2", sortOrder: 1, windowStart: "2026-04-10", windowEnd: "2026-04-17")
        let sib2 = makeTodo(id: "t3", sortOrder: 2, windowStart: "2026-04-15", windowEnd: "2026-04-22")

        // Shift target before all siblings
        let result = ScheduleShiftService.shiftSolo(
            target: target, allTodos: [target, sib1, sib2], newStartDate: "2026-04-05", today: "2026-04-01"
        )

        assertInvariant(result, expectedCount: 3, message: "Backward shift before all siblings")
        let targetResult = result.first(where: { $0.id == "t1" })!
        XCTAssertEqual(targetResult.sortOrder, 1, "Target moved to start should have sortOrder 1")
    }

    func test_soloShift_allOpen_shiftToMiddle_invariantHolds() {
        let target = makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-04-05", windowEnd: "2026-04-12")
        let sib1 = makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-04-10", windowEnd: "2026-04-17")
        let sib2 = makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-04-20", windowEnd: "2026-04-27")

        // Shift target between siblings
        // After: sib1(04-10)=1, target(04-15)=2, sib2(04-20)=3
        // sib1 changes 2→1, target mutated+1→2, sib2 unchanged (stays 3) → not returned
        let result = ScheduleShiftService.shiftSolo(
            target: target, allTodos: [target, sib1, sib2], newStartDate: "2026-04-15", today: "2026-04-01"
        )

        assertInvariant(result, message: "Shift to middle position")
        let targetResult = result.first(where: { $0.id == "t1" })!
        XCTAssertEqual(targetResult.sortOrder, 2, "Target in middle should have sortOrder 2")
        // sib1 moved from sortOrder 2 to 1
        let sib1Result = result.first(where: { $0.id == "t2" })!
        XCTAssertEqual(sib1Result.sortOrder, 1, "sib1 should have sortOrder 1")
    }

    // MARK: - Scope: Done siblings excluded

    func test_soloShift_doneSiblings_excluded_invariantHolds() {
        let target = makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-04-10", windowEnd: "2026-04-17")
        let done1 = makeTodo(id: "d1", sortOrder: 2, windowStart: "2026-04-12", windowEnd: "2026-04-19", status: .done)
        let done2 = makeTodo(id: "d2", sortOrder: 3, windowStart: "2026-04-14", windowEnd: "2026-04-21", status: .done)

        let result = ScheduleShiftService.shiftSolo(
            target: target, allTodos: [target, done1, done2], newStartDate: "2026-04-20", today: "2026-04-01"
        )

        assertInvariant(result, expectedCount: 1, message: "Only done siblings → single open result")
        XCTAssertTrue(result.allSatisfy { $0.id != "d1" && $0.id != "d2" }, "Done siblings must not appear")
        XCTAssertEqual(result[0].sortOrder, 1, "Sole open todo must have sortOrder 1")
    }

    func test_soloShift_oneDoneOneOpen_invariantHolds() {
        let target = makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-04-10", windowEnd: "2026-04-17")
        let openSib = makeTodo(id: "t2", sortOrder: 3, windowStart: "2026-04-20", windowEnd: "2026-04-27")
        let doneSib = makeTodo(id: "d1", sortOrder: 2, windowStart: "2026-04-15", windowEnd: "2026-04-22", status: .done)

        // Move target past openSib; doneSib should be excluded
        let result = ScheduleShiftService.shiftSolo(
            target: target, allTodos: [target, openSib, doneSib], newStartDate: "2026-04-25", today: "2026-04-01"
        )

        assertInvariant(result, expectedCount: 2, message: "Done sibling excluded, two open remain")
        XCTAssertTrue(result.allSatisfy { $0.id != "d1" }, "Done sibling excluded from results")
    }

    // MARK: - Scope: Deleted siblings excluded

    func test_soloShift_deletedSiblings_excluded_invariantHolds() {
        let target = makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-04-10", windowEnd: "2026-04-17")
        let del1 = makeTodo(id: "x1", sortOrder: 2, windowStart: "2026-04-12", windowEnd: "2026-04-19", status: .deleted)
        let del2 = makeTodo(id: "x2", sortOrder: 3, windowStart: "2026-04-14", windowEnd: "2026-04-21", status: .deleted)

        let result = ScheduleShiftService.shiftSolo(
            target: target, allTodos: [target, del1, del2], newStartDate: "2026-04-20", today: "2026-04-01"
        )

        assertInvariant(result, expectedCount: 1, message: "Only deleted siblings → single open result")
        XCTAssertTrue(result.allSatisfy { $0.id != "x1" && $0.id != "x2" }, "Deleted siblings must not appear")
        XCTAssertEqual(result[0].sortOrder, 1, "Sole open todo must have sortOrder 1")
    }

    func test_soloShift_oneDeletedOneOpen_invariantHolds() {
        let target = makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-04-10", windowEnd: "2026-04-17")
        let openSib = makeTodo(id: "t2", sortOrder: 3, windowStart: "2026-04-20", windowEnd: "2026-04-27")
        let delSib = makeTodo(id: "x1", sortOrder: 2, windowStart: "2026-04-15", windowEnd: "2026-04-22", status: .deleted)

        let result = ScheduleShiftService.shiftSolo(
            target: target, allTodos: [target, openSib, delSib], newStartDate: "2026-04-25", today: "2026-04-01"
        )

        assertInvariant(result, expectedCount: 2, message: "Deleted sibling excluded, two open remain")
        XCTAssertTrue(result.allSatisfy { $0.id != "x1" }, "Deleted sibling excluded from results")
    }

    // MARK: - Scope: Mixed done + deleted siblings

    func test_soloShift_doneAndDeletedSiblings_allExcluded_invariantHolds() {
        let target = makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-04-10", windowEnd: "2026-04-17")
        let doneSib = makeTodo(id: "d1", sortOrder: 2, windowStart: "2026-04-12", windowEnd: "2026-04-19", status: .done)
        let delSib = makeTodo(id: "x1", sortOrder: 3, windowStart: "2026-04-14", windowEnd: "2026-04-21", status: .deleted)

        let result = ScheduleShiftService.shiftSolo(
            target: target, allTodos: [target, doneSib, delSib], newStartDate: "2026-04-20", today: "2026-04-01"
        )

        assertInvariant(result, expectedCount: 1, message: "Done+deleted siblings excluded, sole open result")
        XCTAssertTrue(result.allSatisfy { $0.id == "t1" }, "Only the open target remains")
    }

    func test_soloShift_mixedStatus_multipleOpen_invariantHolds() {
        let target = makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-04-05", windowEnd: "2026-04-12")
        let open1 = makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-04-10", windowEnd: "2026-04-17")
        let done1 = makeTodo(id: "d1", sortOrder: 3, windowStart: "2026-04-12", windowEnd: "2026-04-19", status: .done)
        let open2 = makeTodo(id: "t3", sortOrder: 4, windowStart: "2026-04-15", windowEnd: "2026-04-22")
        let del1 = makeTodo(id: "x1", sortOrder: 5, windowStart: "2026-04-18", windowEnd: "2026-04-25", status: .deleted)
        let done2 = makeTodo(id: "d2", sortOrder: 6, windowStart: "2026-04-20", windowEnd: "2026-04-27", status: .done)
        let allTodos = [target, open1, done1, open2, del1, done2]

        // Shift target between open1 and open2
        let result = ScheduleShiftService.shiftSolo(
            target: target, allTodos: allTodos, newStartDate: "2026-04-13", today: "2026-04-01"
        )

        assertInvariant(result, message: "Mixed done+deleted scattered among open siblings")
        // Only open todos should be in results
        let resultIds = Set(result.map(\.id))
        XCTAssertFalse(resultIds.contains("d1"), "Done sibling d1 excluded")
        XCTAssertFalse(resultIds.contains("x1"), "Deleted sibling x1 excluded")
        XCTAssertFalse(resultIds.contains("d2"), "Done sibling d2 excluded")
    }

    // MARK: - Scope: Target with non-open status (edge cases)

    func test_soloShift_doneTarget_noMutation() {
        // A done target should not be shifted (it's filtered out by status == .open in reassignSortOrder)
        let doneTarget = makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-04-10", windowEnd: "2026-04-17", status: .done)
        let openSib = makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-04-15", windowEnd: "2026-04-22")

        let result = ScheduleShiftService.shiftSolo(
            target: doneTarget, allTodos: [doneTarget, openSib], newStartDate: "2026-04-25", today: "2026-04-01"
        )

        // Done target must not appear in results; open sibling may or may not need sortOrder update
        XCTAssertTrue(result.allSatisfy { $0.id != "t1" || $0.status == .open },
                      "Done target must not appear in open-only results")
        // If any results, they must satisfy invariant
        if !result.isEmpty {
            assertInvariant(result, message: "Remaining open todos after done target shift attempt")
        }
    }

    func test_soloShift_deletedTarget_noMutation() {
        // A deleted target should not produce shifted output
        let delTarget = makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-04-10", windowEnd: "2026-04-17", status: .deleted)
        let openSib = makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-04-15", windowEnd: "2026-04-22")

        let result = ScheduleShiftService.shiftSolo(
            target: delTarget, allTodos: [delTarget, openSib], newStartDate: "2026-04-25", today: "2026-04-01"
        )

        // Deleted target must not appear in results
        XCTAssertTrue(result.allSatisfy { $0.id != "t1" || $0.status == .open },
                      "Deleted target must not appear in open-only results")
        if !result.isEmpty {
            assertInvariant(result, message: "Remaining open todos after deleted target shift attempt")
        }
    }

    // MARK: - Scope: Whole-guide membership (status-only filter)

    func test_soloShift_pastOpenSiblings_includedInReSort_invariantHolds() {
        // Whole-chain semantics: past open siblings participate in re-sort so
        // sortOrder remains contiguous across the full guide. Date does not
        // narrow membership — only status does.
        let today = "2026-04-10"
        let target = makeTodo(id: "t1", sortOrder: 3, windowStart: "2026-04-15", windowEnd: "2026-04-22")
        let pastSib = makeTodo(id: "t2", sortOrder: 1, windowStart: "2026-04-05", windowEnd: "2026-04-12")
        let futureSib = makeTodo(id: "t3", sortOrder: 2, windowStart: "2026-04-12", windowEnd: "2026-04-19")

        let result = ScheduleShiftService.shiftSolo(
            target: target, allTodos: [target, pastSib, futureSib], newStartDate: "2026-04-20", today: today
        )

        let resultIds = Set(result.map(\.id))
        XCTAssertTrue(resultIds.contains("t2"), "Past open sibling must participate in solo re-sort")
        // sortOrder by windowStart: pastSib(04-05)=1, futureSib(04-12)=2, target(04-20)=3
        XCTAssertEqual(result.first(where: { $0.id == "t2" })?.sortOrder, 1)
        XCTAssertEqual(result.first(where: { $0.id == "t3" })?.sortOrder, 2)
        XCTAssertEqual(result.first(where: { $0.id == "t1" })?.sortOrder, 3)
        assertInvariant(result, message: "Past open sibling included in whole-guide re-sort")
    }

    func test_soloShift_todayBoundary_siblingIncluded_invariantHolds() {
        let today = "2026-04-10"
        let target = makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-04-10", windowEnd: "2026-04-17")
        // Sibling with windowStart == today should be included
        let todaySib = makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-04-10", windowEnd: "2026-04-17",
                                createdAt: Date(timeIntervalSince1970: 2_000_000))
        let futureSib = makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-04-15", windowEnd: "2026-04-22")

        let result = ScheduleShiftService.shiftSolo(
            target: target, allTodos: [target, todaySib, futureSib],
            newStartDate: "2026-04-20", today: today
        )

        // todaySib (windowStart == today) should be included
        let resultIds = Set(result.map(\.id))
        XCTAssertTrue(resultIds.contains("t2"), "Sibling with windowStart == today must be included")
        assertInvariant(result, message: "Today-boundary sibling included in sort")
    }

    func test_soloShift_pastDoneAndOpenMix_onlyOpenInResult_invariantHolds() {
        // Status filter is the only membership filter — done/deleted excluded
        // regardless of date, but open items at any date participate.
        let today = "2026-04-10"
        let target = makeTodo(id: "t1", sortOrder: 4, windowStart: "2026-04-15", windowEnd: "2026-04-22")
        let pastOpen = makeTodo(id: "t2", sortOrder: 1, windowStart: "2026-04-05", windowEnd: "2026-04-12")
        let pastDone = makeTodo(id: "d1", sortOrder: 2, windowStart: "2026-04-03", windowEnd: "2026-04-10", status: .done)
        let futureOpen = makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-04-12", windowEnd: "2026-04-19")
        let futureDel = makeTodo(id: "x1", sortOrder: 5, windowStart: "2026-04-18", windowEnd: "2026-04-25", status: .deleted)
        let allTodos = [target, pastOpen, pastDone, futureOpen, futureDel]

        let result = ScheduleShiftService.shiftSolo(
            target: target, allTodos: allTodos, newStartDate: "2026-04-20", today: today
        )

        let resultIds = Set(result.map(\.id))
        XCTAssertTrue(resultIds.contains("t2"), "Past open sibling included")
        XCTAssertTrue(resultIds.contains("t3"), "Future open sibling included")
        XCTAssertFalse(resultIds.contains("d1"), "Done sibling excluded by status filter")
        XCTAssertFalse(resultIds.contains("x1"), "Deleted sibling excluded by status filter")
        assertInvariant(result, message: "All open todos (any date) participate; done/deleted excluded")
    }

    // MARK: - Scope: Stale sortOrder with status filtering

    func test_soloShift_staleSortOrder_withDoneSiblings_invariantRestored() {
        // Stale: sortOrders don't match windowStart order (simulates pre-fix data)
        // openSib already has sortOrder=1 which is correct after done excluded → not returned
        // Use sortOrder=3 for openSib to ensure it also needs correction
        let target = makeTodo(id: "t1", sortOrder: 5, windowStart: "2026-04-10", windowEnd: "2026-04-17")
        let openSib = makeTodo(id: "t2", sortOrder: 3, windowStart: "2026-04-20", windowEnd: "2026-04-27")
        let doneSib = makeTodo(id: "d1", sortOrder: 2, windowStart: "2026-04-15", windowEnd: "2026-04-22", status: .done)

        let result = ScheduleShiftService.shiftSolo(
            target: target, allTodos: [target, openSib, doneSib], newStartDate: "2026-04-25", today: "2026-04-01"
        )

        assertInvariant(result, expectedCount: 2, message: "Stale sortOrder corrected with done sibling excluded")
        // openSib (04-20) → 1, target (04-25) → 2
        XCTAssertEqual(result.first(where: { $0.id == "t2" })?.sortOrder, 1)
        XCTAssertEqual(result.first(where: { $0.id == "t1" })?.sortOrder, 2)
    }

    func test_soloShift_staleSortOrder_withDeletedSiblings_invariantRestored() {
        let target = makeTodo(id: "t1", sortOrder: 10, windowStart: "2026-04-10", windowEnd: "2026-04-17")
        let openSib = makeTodo(id: "t2", sortOrder: 7, windowStart: "2026-04-20", windowEnd: "2026-04-27")
        let delSib = makeTodo(id: "x1", sortOrder: 2, windowStart: "2026-04-15", windowEnd: "2026-04-22", status: .deleted)

        let result = ScheduleShiftService.shiftSolo(
            target: target, allTodos: [target, openSib, delSib], newStartDate: "2026-04-25", today: "2026-04-01"
        )

        assertInvariant(result, expectedCount: 2, message: "Stale sortOrder corrected with deleted sibling excluded")
        XCTAssertEqual(result.first(where: { $0.id == "t2" })?.sortOrder, 1)
        XCTAssertEqual(result.first(where: { $0.id == "t1" })?.sortOrder, 2)
    }

    func test_soloShift_staleSortOrder_mixedStatusAndPast_invariantRestored() {
        // Stale sortOrder + mixed status + past + open items. All open items
        // (regardless of date) participate; done/deleted are excluded.
        let today = "2026-04-10"
        let target = makeTodo(id: "t1", sortOrder: 99, windowStart: "2026-04-15", windowEnd: "2026-04-22")
        let pastOpen = makeTodo(id: "t2", sortOrder: 50, windowStart: "2026-04-05", windowEnd: "2026-04-12")
        let futureOpen = makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-04-20", windowEnd: "2026-04-27")
        let futureDone = makeTodo(id: "d1", sortOrder: 1, windowStart: "2026-04-18", windowEnd: "2026-04-25", status: .done)
        let futureDel = makeTodo(id: "x1", sortOrder: 77, windowStart: "2026-04-22", windowEnd: "2026-04-29", status: .deleted)
        let allTodos = [target, pastOpen, futureOpen, futureDone, futureDel]

        let result = ScheduleShiftService.shiftSolo(
            target: target, allTodos: allTodos, newStartDate: "2026-04-25", today: today
        )

        assertInvariant(result, message: "Stale sortOrder restored across all open items; done/deleted excluded")
        let resultIds = Set(result.map(\.id))
        XCTAssertTrue(resultIds.contains("t2"), "Past open included")
        XCTAssertTrue(resultIds.contains("t3"), "Future open included")
        XCTAssertFalse(resultIds.contains("d1"), "Done excluded by status filter")
        XCTAssertFalse(resultIds.contains("x1"), "Deleted excluded by status filter")
        // sortOrder 1…3 by windowStart: pastOpen(04-05), target(04-25), futureOpen(04-20→2)
        // After move: pastOpen(04-05)=1, futureOpen(04-20)=2, target(04-25)=3
        XCTAssertEqual(result.first(where: { $0.id == "t2" })?.sortOrder, 1)
        XCTAssertEqual(result.first(where: { $0.id == "t3" })?.sortOrder, 2)
        XCTAssertEqual(result.first(where: { $0.id == "t1" })?.sortOrder, 3)
    }

    // MARK: - Scope: Tie-break with status filtering

    func test_soloShift_sameWindowStart_tieBreakByCreatedAt_withDoneSiblings_invariantHolds() {
        let early = Date(timeIntervalSince1970: 1_000_000)
        let late = Date(timeIntervalSince1970: 2_000_000)

        let target = makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-04-10", windowEnd: "2026-04-17", createdAt: late)
        let openSib = makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-04-20", windowEnd: "2026-04-27", createdAt: early)
        let doneSib = makeTodo(id: "d1", sortOrder: 3, windowStart: "2026-04-20", windowEnd: "2026-04-27",
                               status: .done, createdAt: Date(timeIntervalSince1970: 500_000))

        // Move target to same date as openSib — tie-break by createdAt
        let result = ScheduleShiftService.shiftSolo(
            target: target, allTodos: [target, openSib, doneSib], newStartDate: "2026-04-20", today: "2026-04-01"
        )

        assertInvariant(result, expectedCount: 2, message: "Tie-break with done sibling excluded")
        // openSib (early createdAt) → 1, target (late createdAt) → 2
        XCTAssertEqual(result.first(where: { $0.id == "t2" })?.sortOrder, 1,
                       "Earlier createdAt gets lower sortOrder on tie")
        XCTAssertEqual(result.first(where: { $0.id == "t1" })?.sortOrder, 2,
                       "Later createdAt gets higher sortOrder on tie")
    }

    // MARK: - Scope: Single item (no siblings at all)

    func test_soloShift_singleItem_noSiblings_forwardShift_invariantHolds() {
        let target = makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-04-10", windowEnd: "2026-04-17")

        let result = ScheduleShiftService.shiftSolo(
            target: target, allTodos: [target], newStartDate: "2026-04-20", today: "2026-04-01"
        )

        assertInvariant(result, expectedCount: 1, message: "Single item forward shift")
        XCTAssertEqual(result[0].sortOrder, 1)
        XCTAssertEqual(result[0].windowStart, "2026-04-20")
    }

    func test_soloShift_singleItem_noSiblings_backwardShift_invariantHolds() {
        let target = makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-04-20", windowEnd: "2026-04-27")

        let result = ScheduleShiftService.shiftSolo(
            target: target, allTodos: [target], newStartDate: "2026-04-10", today: "2026-04-01"
        )

        assertInvariant(result, expectedCount: 1, message: "Single item backward shift")
        XCTAssertEqual(result[0].sortOrder, 1)
        XCTAssertEqual(result[0].windowStart, "2026-04-10")
    }

    func test_soloShift_singleItem_staleSortOrder_corrected() {
        // sortOrder = 42 is stale for a single-item guide
        let target = makeTodo(id: "t1", sortOrder: 42, windowStart: "2026-04-10", windowEnd: "2026-04-17")

        let result = ScheduleShiftService.shiftSolo(
            target: target, allTodos: [target], newStartDate: "2026-04-20", today: "2026-04-01"
        )

        assertInvariant(result, expectedCount: 1, message: "Stale sortOrder for single item corrected to 1")
        XCTAssertEqual(result[0].sortOrder, 1, "Must be corrected to 1")
    }

    // MARK: - Scope: Large mixed-status set

    func test_soloShift_largeMixedStatusSet_invariantHolds() {
        // 3 open, 2 done, 2 deleted — shift one open to new position
        let o1 = makeTodo(id: "o1", sortOrder: 1, windowStart: "2026-04-05", windowEnd: "2026-04-12")
        let d1 = makeTodo(id: "d1", sortOrder: 2, windowStart: "2026-04-07", windowEnd: "2026-04-14", status: .done)
        let o2 = makeTodo(id: "o2", sortOrder: 3, windowStart: "2026-04-10", windowEnd: "2026-04-17")
        let x1 = makeTodo(id: "x1", sortOrder: 4, windowStart: "2026-04-12", windowEnd: "2026-04-19", status: .deleted)
        let d2 = makeTodo(id: "d2", sortOrder: 5, windowStart: "2026-04-15", windowEnd: "2026-04-22", status: .done)
        let o3 = makeTodo(id: "o3", sortOrder: 6, windowStart: "2026-04-18", windowEnd: "2026-04-25")
        let x2 = makeTodo(id: "x2", sortOrder: 7, windowStart: "2026-04-20", windowEnd: "2026-04-27", status: .deleted)
        let allTodos = [o1, d1, o2, x1, d2, o3, x2]

        // Shift o1 past o3
        let result = ScheduleShiftService.shiftSolo(
            target: o1, allTodos: allTodos, newStartDate: "2026-04-22", today: "2026-04-01"
        )

        assertInvariant(result, expectedCount: 3, message: "Large set: 3 open, 2 done, 2 deleted")
        let resultIds = Set(result.map(\.id))
        XCTAssertTrue(resultIds.contains("o1"))
        XCTAssertTrue(resultIds.contains("o2"))
        XCTAssertTrue(resultIds.contains("o3"))
        // o2(04-10)→1, o3(04-18)→2, o1(04-22)→3
        XCTAssertEqual(result.first(where: { $0.id == "o2" })?.sortOrder, 1)
        XCTAssertEqual(result.first(where: { $0.id == "o3" })?.sortOrder, 2)
        XCTAssertEqual(result.first(where: { $0.id == "o1" })?.sortOrder, 3)
    }

    // MARK: - Scope: Cross-guide isolation

    func test_soloShift_crossGuide_otherGuideUntouched_invariantHolds() {
        // Guide g1 has target + sibling; guide g2 has its own todos
        let target = makeTodo(id: "t1", guideId: "g1", sortOrder: 1, windowStart: "2026-04-10", windowEnd: "2026-04-17")
        let g1Sib = makeTodo(id: "t2", guideId: "g1", sortOrder: 2, windowStart: "2026-04-15", windowEnd: "2026-04-22")
        let g2a = makeTodo(id: "g2a", guideId: "g2", sortOrder: 1, windowStart: "2026-04-12", windowEnd: "2026-04-19")
        let g2b = makeTodo(id: "g2b", guideId: "g2", sortOrder: 2, windowStart: "2026-04-20", windowEnd: "2026-04-27")
        let allTodos = [target, g1Sib, g2a, g2b]

        let result = ScheduleShiftService.shiftSolo(
            target: target, allTodos: allTodos, newStartDate: "2026-04-20", today: "2026-04-01"
        )

        // Only g1 members should appear in results
        let resultIds = Set(result.map(\.id))
        XCTAssertFalse(resultIds.contains("g2a"), "Guide g2 member must not be in results")
        XCTAssertFalse(resultIds.contains("g2b"), "Guide g2 member must not be in results")
        assertInvariant(result, message: "Cross-guide isolation: only target guide affected")
    }

    func test_soloShift_crossGuide_mixedStatusOtherGuide_invariantHolds() {
        // Guide g1 shift should not be affected by done/deleted in guide g2
        let target = makeTodo(id: "t1", guideId: "g1", sortOrder: 1, windowStart: "2026-04-10", windowEnd: "2026-04-17")
        let g1Sib = makeTodo(id: "t2", guideId: "g1", sortOrder: 2, windowStart: "2026-04-20", windowEnd: "2026-04-27")
        let g2Done = makeTodo(id: "g2d", guideId: "g2", sortOrder: 1, windowStart: "2026-04-15", windowEnd: "2026-04-22", status: .done)
        let g2Del = makeTodo(id: "g2x", guideId: "g2", sortOrder: 2, windowStart: "2026-04-18", windowEnd: "2026-04-25", status: .deleted)
        let allTodos = [target, g1Sib, g2Done, g2Del]

        let result = ScheduleShiftService.shiftSolo(
            target: target, allTodos: allTodos, newStartDate: "2026-04-25", today: "2026-04-01"
        )

        let resultIds = Set(result.map(\.id))
        XCTAssertFalse(resultIds.contains("g2d"), "Other guide's done todo excluded")
        XCTAssertFalse(resultIds.contains("g2x"), "Other guide's deleted todo excluded")
        assertInvariant(result, expectedCount: 2, message: "Cross-guide with mixed-status other guide")
    }

    // MARK: - Scope: Sequential solo shifts (shift-then-shift)

    func test_soloShift_sequentialShifts_invariantHoldsAfterEach() {
        let t1 = makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-04-10", windowEnd: "2026-04-17")
        let t2 = makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-04-15", windowEnd: "2026-04-22")
        let t3 = makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-04-20", windowEnd: "2026-04-27")
        let allTodos = [t1, t2, t3]
        let today = "2026-04-01"

        // First shift: move t1 to end
        let result1 = ScheduleShiftService.shiftSolo(
            target: t1, allTodos: allTodos, newStartDate: "2026-04-25", today: today
        )
        assertInvariant(result1, expectedCount: 3, message: "First sequential shift")

        // Build updated allTodos from result1
        var updatedTodos = allTodos
        for r in result1 {
            if let idx = updatedTodos.firstIndex(where: { $0.id == r.id }) {
                updatedTodos[idx] = r
            }
        }

        // Second shift: move t2 to end (past t1's new position)
        let target2 = updatedTodos.first(where: { $0.id == "t2" })!
        let result2 = ScheduleShiftService.shiftSolo(
            target: target2, allTodos: updatedTodos, newStartDate: "2026-04-30", today: today
        )
        assertInvariant(result2, expectedCount: 3, message: "Second sequential shift")
        // t3(04-20)→1, t1(04-25)→2, t2(04-30)→3
        XCTAssertEqual(result2.first(where: { $0.id == "t3" })?.sortOrder, 1)
        XCTAssertEqual(result2.first(where: { $0.id == "t1" })?.sortOrder, 2)
        XCTAssertEqual(result2.first(where: { $0.id == "t2" })?.sortOrder, 3)
    }

    func test_soloShift_sequentialShifts_withDoneSiblings_invariantHoldsAfterEach() {
        let t1 = makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-04-10", windowEnd: "2026-04-17")
        let t2 = makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-04-15", windowEnd: "2026-04-22")
        let d1 = makeTodo(id: "d1", sortOrder: 3, windowStart: "2026-04-18", windowEnd: "2026-04-25", status: .done)
        let t3 = makeTodo(id: "t3", sortOrder: 4, windowStart: "2026-04-20", windowEnd: "2026-04-27")
        let allTodos = [t1, t2, d1, t3]
        let today = "2026-04-01"

        // First shift: move t1 past t3
        let result1 = ScheduleShiftService.shiftSolo(
            target: t1, allTodos: allTodos, newStartDate: "2026-04-25", today: today
        )
        assertInvariant(result1, message: "First shift with done sibling")
        XCTAssertTrue(result1.allSatisfy { $0.id != "d1" }, "Done excluded from first shift")

        // Build updated allTodos
        var updatedTodos = allTodos
        for r in result1 {
            if let idx = updatedTodos.firstIndex(where: { $0.id == r.id }) {
                updatedTodos[idx] = r
            }
        }

        // Second shift: move t2 past t1
        let target2 = updatedTodos.first(where: { $0.id == "t2" })!
        let result2 = ScheduleShiftService.shiftSolo(
            target: target2, allTodos: updatedTodos, newStartDate: "2026-04-28", today: today
        )
        assertInvariant(result2, message: "Second shift with done sibling")
        XCTAssertTrue(result2.allSatisfy { $0.id != "d1" }, "Done excluded from second shift")
    }

    // MARK: - Scope: Shift to past date (whole-chain semantics)

    func test_soloShift_shiftToPastDate_targetIncludedAndReSortedToFirst() {
        let today = "2026-04-15"
        let target = makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-04-15", windowEnd: "2026-04-22")
        let sib = makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-04-20", windowEnd: "2026-04-27")

        // Shift target to before today. Status filter is the only membership
        // filter — date is irrelevant. Target is included with new windowStart
        // and re-sorted to position 1.
        let result = ScheduleShiftService.shiftSolo(
            target: target, allTodos: [target, sib], newStartDate: "2026-04-10", today: today
        )

        XCTAssertEqual(result.count, 2)
        let targetResult = result.first(where: { $0.id == "t1" })
        XCTAssertEqual(targetResult?.windowStart, "2026-04-10")
        XCTAssertEqual(targetResult?.sortOrder, 1)
        XCTAssertEqual(result.first(where: { $0.id == "t2" })?.sortOrder, 2)
        assertInvariant(result, message: "Past-shifted target stays in result with re-sorted position")
    }

    // MARK: - Scope: Sole open target with both done AND deleted siblings

    func test_soloShift_soleOpenWithBothDoneAndDeleted_invariantHolds() {
        let target = makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-04-10", windowEnd: "2026-04-17")
        let d1 = makeTodo(id: "d1", sortOrder: 2, windowStart: "2026-04-08", windowEnd: "2026-04-15", status: .done)
        let d2 = makeTodo(id: "d2", sortOrder: 3, windowStart: "2026-04-12", windowEnd: "2026-04-19", status: .done)
        let x1 = makeTodo(id: "x1", sortOrder: 4, windowStart: "2026-04-14", windowEnd: "2026-04-21", status: .deleted)
        let x2 = makeTodo(id: "x2", sortOrder: 5, windowStart: "2026-04-16", windowEnd: "2026-04-23", status: .deleted)
        let allTodos = [target, d1, d2, x1, x2]

        let result = ScheduleShiftService.shiftSolo(
            target: target, allTodos: allTodos, newStartDate: "2026-04-20", today: "2026-04-01"
        )

        assertInvariant(result, expectedCount: 1, message: "Sole open target among done+deleted siblings")
        XCTAssertEqual(result[0].id, "t1")
        XCTAssertEqual(result[0].sortOrder, 1, "Sole open item always gets sortOrder 1")
        XCTAssertEqual(result[0].windowStart, "2026-04-20")
    }

    // MARK: - Scope: Multiple same-windowStart ties with mixed statuses

    func test_soloShift_multipleTiesWithMixedStatus_invariantHolds() {
        let early = Date(timeIntervalSince1970: 1_000_000)
        let mid = Date(timeIntervalSince1970: 1_500_000)
        let late = Date(timeIntervalSince1970: 2_000_000)

        // Three items at same windowStart, one done — should be excluded from tie-break
        let target = makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-04-10", windowEnd: "2026-04-17", createdAt: late)
        let openSib = makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-04-20", windowEnd: "2026-04-27", createdAt: early)
        let doneSib = makeTodo(id: "d1", sortOrder: 3, windowStart: "2026-04-20", windowEnd: "2026-04-27",
                                status: .done, createdAt: mid)
        let openSib2 = makeTodo(id: "t3", sortOrder: 4, windowStart: "2026-04-20", windowEnd: "2026-04-27", createdAt: late)

        // Move target to same date as siblings — tie-break by createdAt among open only
        let result = ScheduleShiftService.shiftSolo(
            target: target, allTodos: [target, openSib, doneSib, openSib2], newStartDate: "2026-04-20", today: "2026-04-01"
        )

        assertInvariant(result, expectedCount: 3, message: "Multiple ties with done sibling excluded from tie-break")
        XCTAssertTrue(result.allSatisfy { $0.id != "d1" }, "Done sibling excluded from tie-break results")
        // openSib (early) → 1, openSib2 (late but < target's late? actually same) → depends on stable sort
        // target has late createdAt, openSib has early, openSib2 has late
        // Order: openSib(early)=1, then target vs openSib2 both late — stable sort preserves input order
        XCTAssertEqual(result.first(where: { $0.id == "t2" })?.sortOrder, 1,
                       "Earliest createdAt gets lowest sortOrder on tie")
    }

    // MARK: - Scope: windowEnd span preservation across status scopes

    func test_soloShift_windowSpanPreserved_withMixedStatusSiblings() {
        // Verify windowEnd = newStartDate + (originalEnd - originalStart)
        let target = makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-04-10", windowEnd: "2026-04-17") // 7-day span
        let doneSib = makeTodo(id: "d1", sortOrder: 2, windowStart: "2026-04-15", windowEnd: "2026-04-22", status: .done)
        let openSib = makeTodo(id: "t2", sortOrder: 3, windowStart: "2026-04-20", windowEnd: "2026-04-27")

        let result = ScheduleShiftService.shiftSolo(
            target: target, allTodos: [target, doneSib, openSib], newStartDate: "2026-04-25", today: "2026-04-01"
        )

        assertInvariant(result, message: "Window span preserved with mixed-status siblings")
        let targetResult = result.first(where: { $0.id == "t1" })!
        XCTAssertEqual(targetResult.windowStart, "2026-04-25")
        XCTAssertEqual(targetResult.windowEnd, "2026-05-02", "7-day span preserved: 04-25 + 7 = 05-02")
    }

    // MARK: - Scope: userDeltaDays accumulation across status scopes

    func test_soloShift_userDeltaDaysAccumulated_withMixedStatusSiblings() {
        // Target has existing userDeltaDays; shift should accumulate
        let target = makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-04-10", windowEnd: "2026-04-17")
        let delSib = makeTodo(id: "x1", sortOrder: 2, windowStart: "2026-04-15", windowEnd: "2026-04-22", status: .deleted)
        let openSib = makeTodo(id: "t2", sortOrder: 3, windowStart: "2026-04-20", windowEnd: "2026-04-27")

        // Shift forward by 5 days
        let result = ScheduleShiftService.shiftSolo(
            target: target, allTodos: [target, delSib, openSib], newStartDate: "2026-04-15", today: "2026-04-01"
        )

        assertInvariant(result, message: "userDeltaDays accumulation with deleted sibling")
        let targetResult = result.first(where: { $0.id == "t1" })!
        XCTAssertEqual(targetResult.userDeltaDays, 5, "Delta of 5 days accumulated from 0")
    }

    // MARK: - Scope: Zero-delta shift returns empty

    func test_soloShift_zeroDelta_returnsEmpty() {
        let target = makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-04-10", windowEnd: "2026-04-17")
        let sib = makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-04-15", windowEnd: "2026-04-22")

        let result = ScheduleShiftService.shiftSolo(
            target: target, allTodos: [target, sib], newStartDate: "2026-04-10", today: "2026-04-01"
        )

        XCTAssertTrue(result.isEmpty, "Zero-delta shift should return empty array")
    }

    // MARK: - Scope: Nil guideId target returns empty

    func test_soloShift_nilGuideId_returnsEmpty() {
        let customTarget = makeTodo(id: "t1", guideId: nil, sortOrder: 1, windowStart: "2026-04-10", windowEnd: "2026-04-17")
        let sib = makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-04-15", windowEnd: "2026-04-22")

        let result = ScheduleShiftService.shiftSolo(
            target: customTarget, allTodos: [customTarget, sib], newStartDate: "2026-04-20", today: "2026-04-01"
        )

        XCTAssertTrue(result.isEmpty, "Nil guideId target should return empty (use shiftCustomTodo instead)")
    }
}
