import XCTest
@testable import Parentodo

/// iOS and the server must agree on a chain move whose target is done or is a Custom Todo
/// (`functions/src/chain-shift.js` commitChainShift). Expected windows come from the Node
/// planner `planChainShiftCommit` run on the same rows.
final class ScheduleShiftChainTargetStatusTests: XCTestCase {
    func test_chainShiftFromDoneTargetIsRefusedAndMovesNoSuccessor() {
        let target = makeGuideTodo(id: "target", windowStart: "2026-07-10", sortOrder: 1, status: .done)
        let successor = makeGuideTodo(id: "successor", windowStart: "2026-08-10", sortOrder: 2)

        XCTAssertThrowsError(try ScheduleShiftService.shiftWithChain(
            target: target,
            allTodos: [target, successor],
            offset: DateComponents(day: 7),
            today: "2026-06-01"
        )) { error in
            XCTAssertEqual((error as? LocalizedError)?.errorDescription, ErrorText.shiftTargetNotPending)
        }
    }

    func test_chainShiftFromSkippedTargetIsRefused() {
        let target = makeGuideTodo(id: "target", windowStart: "2026-07-10", sortOrder: 1, status: .skipped)
        let successor = makeGuideTodo(id: "successor", windowStart: "2026-08-10", sortOrder: 2)

        XCTAssertThrowsError(try ScheduleShiftService.shiftWithChain(
            target: target,
            allTodos: [target, successor],
            offset: DateComponents(day: 7),
            today: "2026-06-01"
        )) { error in
            XCTAssertEqual((error as? LocalizedError)?.errorDescription, ErrorText.shiftTargetNotPending)
        }
    }

    func test_chainShiftOfCustomTodoMovesOnlyThatTodoAsPinned() throws {
        let target = makeCustomTodo(id: "custom", windowStart: "2027-01-31", windowEnd: "2027-02-02")
        let otherCustom = makeCustomTodo(id: "other-custom", windowStart: "2027-02-10", windowEnd: "2027-02-10")
        let guideTodo = makeGuideTodo(id: "guide", windowStart: "2027-02-05", sortOrder: 1)

        let result = try ScheduleShiftService.shiftWithChain(
            target: target,
            allTodos: [target, otherCustom, guideTodo],
            offset: DateComponents(month: 1),
            today: "2026-06-01"
        )

        XCTAssertEqual(result.map(\.id), ["custom"])
        XCTAssertEqual(result.first?.windowStart, "2027-02-28")
        XCTAssertEqual(result.first?.windowEnd, "2027-03-02")
        XCTAssertEqual(result.first?.shiftIntent, .pinned(start: "2027-02-28", end: "2027-03-02", precision: .day))
        XCTAssertEqual(result.first?.sortOrder, target.sortOrder)
    }

    func test_chainShiftOfDoneCustomTodoIsRefused() {
        let target = makeCustomTodo(id: "custom", windowStart: "2026-07-10", windowEnd: "2026-07-12", status: .done)

        XCTAssertThrowsError(try ScheduleShiftService.shiftWithChain(
            target: target,
            allTodos: [target],
            offset: DateComponents(day: 3),
            today: "2026-06-01"
        )) { error in
            XCTAssertEqual((error as? LocalizedError)?.errorDescription, ErrorText.shiftTargetNotPending)
        }
    }

    private func makeGuideTodo(id: String, windowStart: String, sortOrder: Int, status: TodoStatus = .pending) -> Todo {
        Todo(
            id: id,
            guideId: "g1",
            subscriptionId: "sub-1",
            title: id,
            subjectKindOverride: .member,
            subjectMemberIdOverride: "m1",
            anchorRef: AnchorRef(ownerMemberId: "m1", kind: .birthDate),
            anchorOffset: nil,
            scheduleRule: ScheduleRule(distance: DateComponents(day: sortOrder)),
            shiftIntent: .unchanged,
            sortOrder: sortOrder,
            windowStart: windowStart,
            windowEnd: windowStart,
            precision: .day,
            dueAt: nil,
            memo: nil,
            status: status,
            completedAt: nil,
            taskType: nil,
            createdAt: nil
        )
    }

    private func makeCustomTodo(
        id: String,
        windowStart: String,
        windowEnd: String,
        status: TodoStatus = .pending
    ) -> Todo {
        Todo(
            id: id,
            guideId: nil,
            subscriptionId: nil,
            title: id,
            shiftIntent: .pinned(start: windowStart, end: windowEnd, precision: .day),
            sortOrder: 7,
            windowStart: windowStart,
            windowEnd: windowEnd,
            precision: .day,
            dueAt: nil,
            memo: nil,
            status: status,
            completedAt: nil,
            taskType: nil,
            createdAt: nil
        )
    }
}
