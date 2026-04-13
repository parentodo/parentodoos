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
        dueAt: Date? = nil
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
            taskType: nil
        )
    }

    // MARK: - shiftWithChain Tests

    func test_shiftWithChain_movesTargetAndSubsequentOpenTodos() {
        let t1 = makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-04-10", windowEnd: "2026-04-17")
        let t2 = makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-04-20", windowEnd: "2026-04-27")
        let t3 = makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-05-01", windowEnd: "2026-05-08")
        let allTodos = [t1, t2, t3]

        let result = ScheduleShiftService.shiftWithChain(target: t1, allTodos: allTodos, deltaDays: 7)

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

        let result = ScheduleShiftService.shiftWithChain(target: t1, allTodos: allTodos, deltaDays: 5)

        XCTAssertEqual(result.count, 2, "Done todo should be skipped")
        XCTAssertTrue(result.allSatisfy { $0.id != "t2" })
    }

    func test_shiftWithChain_onlyAffectsSameGuideId() {
        let t1 = makeTodo(id: "t1", guideId: "g1", sortOrder: 1)
        let t2 = makeTodo(id: "t2", guideId: "g2", sortOrder: 2)
        let allTodos = [t1, t2]

        let result = ScheduleShiftService.shiftWithChain(target: t1, allTodos: allTodos, deltaDays: 3)

        XCTAssertEqual(result.count, 1)
        XCTAssertEqual(result[0].id, "t1")
    }

    func test_shiftWithChain_onlyMovesSubsequentSortOrder() {
        let t1 = makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-04-01", windowEnd: "2026-04-08")
        let t2 = makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-04-10", windowEnd: "2026-04-17")
        let t3 = makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-04-20", windowEnd: "2026-04-27")
        let allTodos = [t1, t2, t3]

        // Shift from t2 (sortOrder 2), so t1 should NOT be affected
        let result = ScheduleShiftService.shiftWithChain(target: t2, allTodos: allTodos, deltaDays: 7)

        XCTAssertEqual(result.count, 2)
        XCTAssertTrue(result.allSatisfy { $0.id != "t1" })
        XCTAssertEqual(result.first(where: { $0.id == "t2" })?.windowStart, "2026-04-17")
        XCTAssertEqual(result.first(where: { $0.id == "t3" })?.windowStart, "2026-04-27")
    }

    func test_shiftWithChain_updatesDueAt() {
        let dueDate = Date.fromISODateString("2026-04-10")!
        let t1 = makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-04-10", windowEnd: "2026-04-10", dueAt: dueDate)
        let allTodos = [t1]

        let result = ScheduleShiftService.shiftWithChain(target: t1, allTodos: allTodos, deltaDays: 3)

        XCTAssertNotNil(result[0].dueAt)
        let expected = Calendar.current.date(byAdding: .day, value: 3, to: dueDate)!
        let resultDay = Calendar.current.component(.day, from: result[0].dueAt!)
        let expectedDay = Calendar.current.component(.day, from: expected)
        XCTAssertEqual(resultDay, expectedDay)
    }

    func test_shiftWithChain_returnsEmptyForCustomTodo() {
        let custom = makeTodo(id: "t1", guideId: nil, sortOrder: 1)
        let result = ScheduleShiftService.shiftWithChain(target: custom, allTodos: [custom], deltaDays: 5)
        XCTAssertTrue(result.isEmpty)
    }

    // MARK: - shiftSolo Tests

    func test_shiftSolo_movesOnlyTarget() {
        let t1 = makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-04-10", windowEnd: "2026-04-17")
        let t2 = makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-04-20", windowEnd: "2026-04-27")
        let allTodos = [t1, t2]

        let result = ScheduleShiftService.shiftSolo(target: t1, allTodos: allTodos, newStartDate: "2026-05-01")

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

        let result = ScheduleShiftService.shiftSolo(target: t1, allTodos: allTodos, newStartDate: "2026-05-01")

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
        let result = ScheduleShiftService.shiftSolo(target: a, allTodos: allTodos, newStartDate: "2026-04-14")

        // Expected order: B(04-08)=1, C(04-12)=2, A(04-14)=3
        let aResult = result.first(where: { $0.id == "a" })
        XCTAssertEqual(aResult?.sortOrder, 3)

        let bResult = result.first(where: { $0.id == "b" })
        XCTAssertEqual(bResult?.sortOrder, 1)

        let cResult = result.first(where: { $0.id == "c" })
        XCTAssertEqual(cResult?.sortOrder, 2)
    }

    func test_shiftSolo_recalculatesUserDeltaDays() {
        let t1 = makeTodo(id: "t1", userDeltaDays: 0, sortOrder: 1, windowStart: "2026-04-10", windowEnd: "2026-04-17")
        let allTodos = [t1]

        let result = ScheduleShiftService.shiftSolo(target: t1, allTodos: allTodos, newStartDate: "2026-04-17")

        let shifted = result.first(where: { $0.id == "t1" })
        XCTAssertEqual(shifted?.userDeltaDays, 7) // 7 days forward
    }

    func test_shiftSolo_returnsEmptyForZeroDelta() {
        let t1 = makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-04-10", windowEnd: "2026-04-17")
        let result = ScheduleShiftService.shiftSolo(target: t1, allTodos: [t1], newStartDate: "2026-04-10")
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

}
