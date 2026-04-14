import XCTest
@testable import Parentodo

final class ScheduleShiftInvariantDiagnosticTests: XCTestCase {

    // MARK: - Test Helpers

    private func makeTodo(
        id: String = "t1",
        guideId: String? = "g1",
        sortOrder: Int = 1,
        windowStart: String = "2026-04-10",
        windowEnd: String = "2026-04-17",
        status: TodoStatus = .open,
        createdAt: Date? = nil
    ) -> Todo {
        Todo(
            id: id,
            guideId: guideId,
            guideItemId: guideId != nil ? "gi_\(id)" : nil,
            title: "Test \(id)",
            assignedMemberId: "m1",
            scheduleRule: nil,
            userDeltaDays: 0,
            sortOrder: sortOrder,
            windowStart: windowStart,
            windowEnd: windowEnd,
            precision: .week,
            dueAt: nil,
            memo: nil,
            status: status,
            completedAt: nil,
            taskType: nil,
            createdAt: createdAt
        )
    }

    // MARK: - diagnoseInvariantViolations Tests

    func test_diagnose_returnsEmptyWhenInvariantHolds() {
        // sortOrder matches windowStart ordering
        let todos = [
            makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-04-10"),
            makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-04-20"),
            makeTodo(id: "t3", sortOrder: 3, windowStart: "2026-05-01"),
        ]
        let violations = ScheduleShiftService.diagnoseInvariantViolations(todos)
        XCTAssertTrue(violations.isEmpty, "No violations expected when ordering is correct")
    }

    func test_diagnose_detectsViolationWhenSortOrderReversed() {
        // sortOrder is reversed relative to windowStart
        let todos = [
            makeTodo(id: "t1", sortOrder: 3, windowStart: "2026-04-10"),
            makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-04-20"),
            makeTodo(id: "t3", sortOrder: 1, windowStart: "2026-05-01"),
        ]
        let violations = ScheduleShiftService.diagnoseInvariantViolations(todos)
        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations[0].guideId, "g1")
        XCTAssertEqual(violations[0].expectedIdOrder, ["t1", "t2", "t3"])
        XCTAssertEqual(violations[0].actualIdOrder, ["t3", "t2", "t1"])
    }

    func test_diagnose_ignoresDoneAndDeletedTodos() {
        // Violation only among open todos; done/deleted are excluded
        let todos = [
            makeTodo(id: "t1", sortOrder: 1, windowStart: "2026-04-10", status: .open),
            makeTodo(id: "t2", sortOrder: 2, windowStart: "2026-04-20", status: .done),
            makeTodo(id: "t3", sortOrder: 2, windowStart: "2026-05-01", status: .open),
        ]
        let violations = ScheduleShiftService.diagnoseInvariantViolations(todos)
        XCTAssertTrue(violations.isEmpty, "Done todos should be excluded from invariant check")
    }

    func test_diagnose_ignoresCustomTodosWithoutGuideId() {
        let todos = [
            makeTodo(id: "t1", guideId: nil, sortOrder: 3, windowStart: "2026-04-10"),
            makeTodo(id: "t2", guideId: nil, sortOrder: 1, windowStart: "2026-04-20"),
        ]
        let violations = ScheduleShiftService.diagnoseInvariantViolations(todos)
        XCTAssertTrue(violations.isEmpty, "Custom todos (no guideId) are not checked")
    }

    func test_diagnose_reportsSeparateViolationsPerGuide() {
        let todos = [
            // Guide g1: correct
            makeTodo(id: "t1", guideId: "g1", sortOrder: 1, windowStart: "2026-04-10"),
            makeTodo(id: "t2", guideId: "g1", sortOrder: 2, windowStart: "2026-04-20"),
            // Guide g2: violated
            makeTodo(id: "t3", guideId: "g2", sortOrder: 2, windowStart: "2026-04-10"),
            makeTodo(id: "t4", guideId: "g2", sortOrder: 1, windowStart: "2026-04-20"),
        ]
        let violations = ScheduleShiftService.diagnoseInvariantViolations(todos)
        XCTAssertEqual(violations.count, 1)
        XCTAssertEqual(violations[0].guideId, "g2")
    }

    func test_diagnose_singleTodoInGuideNeverViolates() {
        let todos = [
            makeTodo(id: "t1", sortOrder: 99, windowStart: "2026-04-10"),
        ]
        let violations = ScheduleShiftService.diagnoseInvariantViolations(todos)
        XCTAssertTrue(violations.isEmpty, "Single todo in guide cannot violate pair invariant")
    }

    func test_diagnose_tieBreakByCreatedAt() {
        let early = Date(timeIntervalSince1970: 1000)
        let late = Date(timeIntervalSince1970: 2000)
        // Same windowStart, sortOrder reversed vs createdAt
        let todos = [
            makeTodo(id: "t1", sortOrder: 2, windowStart: "2026-04-10", createdAt: early),
            makeTodo(id: "t2", sortOrder: 1, windowStart: "2026-04-10", createdAt: late),
        ]
        let violations = ScheduleShiftService.diagnoseInvariantViolations(todos)
        XCTAssertEqual(violations.count, 1, "Tie-break by createdAt should detect violation")
        XCTAssertEqual(violations[0].expectedIdOrder, ["t1", "t2"])
        XCTAssertEqual(violations[0].actualIdOrder, ["t2", "t1"])
    }
}
