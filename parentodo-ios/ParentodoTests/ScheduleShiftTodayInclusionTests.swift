import XCTest
@testable import Parentodo

/// Tests verifying that today's events (dayDiff == 0, windowStart == today)
/// are included in shift targets for both solo and chain paths.
/// The >= filter on windowStart ensures the boundary is inclusive.
final class ScheduleShiftTodayInclusionTests: XCTestCase {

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

    // MARK: - shiftWithChain: today inclusion

    func test_shiftWithChain_includesTodayEvent_asTarget() {
        // today = "2026-04-10", target windowStart = "2026-04-10" (dayDiff == 0)
        let today = "2026-04-10"
        let t1 = makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-04-10", windowEnd: "2026-04-17")
        let t2 = makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-04-20", windowEnd: "2026-04-27")
        let allTodos = [t1, t2]

        let result = ScheduleShiftService.shiftWithChain(
            target: t1, allTodos: allTodos, deltaDays: 3, today: today
        )

        // t1 (windowStart == today) must be included as a shift target
        let t1Result = result.first(where: { $0.id == "t1" })
        XCTAssertNotNil(t1Result, "Event with windowStart == today must be included in chain shift")
        XCTAssertEqual(t1Result?.windowStart, "2026-04-13")
    }

    func test_shiftWithChain_includesMultipleTodayEvents() {
        // Multiple events at today's date — all must be shifted
        let today = "2026-04-15"
        let t1 = makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-04-15", windowEnd: "2026-04-22")
        let t2 = makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-04-15", windowEnd: "2026-04-22")
        let t3 = makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-04-25", windowEnd: "2026-05-02")
        let allTodos = [t1, t2, t3]

        let result = ScheduleShiftService.shiftWithChain(
            target: t1, allTodos: allTodos, deltaDays: 5, today: today
        )

        XCTAssertNotNil(result.first(where: { $0.id == "t1" }),
                        "Target with windowStart == today must be shifted")
        XCTAssertNotNil(result.first(where: { $0.id == "t2" }),
                        "Subsequent event with windowStart == today must be shifted")
        XCTAssertNotNil(result.first(where: { $0.id == "t3" }),
                        "Future event must also be shifted")
    }

    func test_shiftWithChain_targetTodayShiftsTodayAndFuture_leavesEarlierUnchanged() {
        // The chain membership is `windowStart >= target.windowStart` — items
        // strictly before the target do not move. But guide-wide re-sort still
        // returns every open member so sortOrder stays contiguous.
        let today = "2026-04-13"
        let yesterday = makeTodo(id: "past", sortOrder: 1, windowStart: "2026-04-12", windowEnd: "2026-04-19")
        let todayTodo = makeTodo(id: "today", sortOrder: 2, windowStart: "2026-04-13", windowEnd: "2026-04-20")
        let future = makeTodo(id: "future", sortOrder: 3, windowStart: "2026-04-20", windowEnd: "2026-04-27")
        let allTodos = [yesterday, todayTodo, future]

        let result = ScheduleShiftService.shiftWithChain(
            target: todayTodo, allTodos: allTodos, deltaDays: 7, today: today
        )

        // yesterday (windowStart < target.windowStart) does not shift — but it
        // still appears in results with its unchanged windowStart so guide-wide
        // sortOrder invariant holds across the full open set.
        let pastResult = result.first(where: { $0.id == "past" })
        XCTAssertNotNil(pastResult, "Item before target is present in re-sort output")
        XCTAssertEqual(pastResult?.windowStart, "2026-04-12",
                       "Item before target must not shift")
        // today and future both shift by +7
        XCTAssertEqual(result.first(where: { $0.id == "today" })?.windowStart, "2026-04-20")
        XCTAssertEqual(result.first(where: { $0.id == "future" })?.windowStart, "2026-04-27")
    }

    // MARK: - shiftSolo: today inclusion

    func test_shiftSolo_todayEventAsTarget() {
        // The target itself has windowStart == today — it must be shiftable
        let today = "2026-04-10"
        let target = makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-04-10", windowEnd: "2026-04-17")
        let other = makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-04-20", windowEnd: "2026-04-27")
        let allTodos = [target, other]

        let result = ScheduleShiftService.shiftSolo(
            target: target, allTodos: allTodos, newStartDate: "2026-04-25", today: today
        )

        let shifted = result.first(where: { $0.id == "t1" })
        XCTAssertNotNil(shifted, "Today's event used as target must be shifted")
        XCTAssertEqual(shifted?.windowStart, "2026-04-25")
    }

    func test_shiftSolo_todayEventParticipatesInReSort() {
        // An event with windowStart == today must participate in guide-wide re-sort
        let today = "2026-04-12"
        let a = makeTodo(id: "a", sortOrder: 1, windowStart: "2026-04-12", windowEnd: "2026-04-19")
        let b = makeTodo(id: "b", sortOrder: 2, windowStart: "2026-04-20", windowEnd: "2026-04-27")
        let allTodos = [a, b]

        // Move b earlier so re-sort involves a (windowStart == today)
        let result = ScheduleShiftService.shiftSolo(
            target: b, allTodos: allTodos, newStartDate: "2026-04-11", today: today
        )

        // a (windowStart == today) must still be in the re-sort results
        // After move: b(04-11)=1, a(04-12)=2
        let aResult = result.first(where: { $0.id == "a" })
        let bResult = result.first(where: { $0.id == "b" })
        XCTAssertNotNil(aResult, "Event with windowStart == today must participate in solo re-sort")
        XCTAssertEqual(bResult?.sortOrder, 1)
        XCTAssertEqual(aResult?.sortOrder, 2)
    }

    func test_shiftSolo_reSortIncludesPastItems() {
        // Whole-chain semantics: reassignSortOrder considers ALL open items in
        // the guide regardless of date. Past items participate so sortOrder
        // stays contiguous across the full guide after a shift.
        let today = "2026-04-13"
        let yesterday = makeTodo(id: "past", sortOrder: 1, windowStart: "2026-04-12", windowEnd: "2026-04-19")
        let todayTodo = makeTodo(id: "today", sortOrder: 2, windowStart: "2026-04-13", windowEnd: "2026-04-20")
        let future = makeTodo(id: "future", sortOrder: 3, windowStart: "2026-04-25", windowEnd: "2026-05-02")
        let allTodos = [yesterday, todayTodo, future]

        // Move future earlier
        let result = ScheduleShiftService.shiftSolo(
            target: future, allTodos: allTodos, newStartDate: "2026-04-14", today: today
        )

        // All three open items appear with contiguous sortOrder 1…3 by windowStart:
        // past(04-12)=1, today(04-13)=2, future(04-14)=3
        let pastResult = result.first(where: { $0.id == "past" })
        let todayResult = result.first(where: { $0.id == "today" })
        let futureResult = result.first(where: { $0.id == "future" })
        XCTAssertNotNil(pastResult, "Past open item must participate in solo re-sort")
        XCTAssertNotNil(todayResult, "Today's item must participate in solo re-sort")
        XCTAssertNotNil(futureResult, "Target must appear in re-sort results")
        XCTAssertEqual(pastResult?.sortOrder, 1)
        XCTAssertEqual(todayResult?.sortOrder, 2)
        XCTAssertEqual(futureResult?.sortOrder, 3)
    }

    // MARK: - Symmetry: both paths treat today identically

    func test_todayEventIncludedSymmetrically_soloAndChain() {
        // Same today-event must be included in both solo and chain shift targets
        let today = "2026-04-10"
        let target = makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-04-10", windowEnd: "2026-04-17")
        let subsequent = makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-04-15", windowEnd: "2026-04-22")
        let allTodos = [target, subsequent]

        // Chain: target (windowStart == today) is shift target
        let chainResult = ScheduleShiftService.shiftWithChain(
            target: target, allTodos: allTodos, deltaDays: 3, today: today
        )
        XCTAssertNotNil(chainResult.first(where: { $0.id == "t1" }),
                        "Chain: today's event must be included")

        // Solo: target (windowStart == today) is shift target
        let soloResult = ScheduleShiftService.shiftSolo(
            target: target, allTodos: allTodos, newStartDate: "2026-04-13", today: today
        )
        XCTAssertNotNil(soloResult.first(where: { $0.id == "t1" }),
                        "Solo: today's event must be included")

        // Both paths shift the target to the same new windowStart
        XCTAssertEqual(chainResult.first(where: { $0.id == "t1" })?.windowStart, "2026-04-13")
        XCTAssertEqual(soloResult.first(where: { $0.id == "t1" })?.windowStart, "2026-04-13")
    }
}
