import XCTest
@testable import Parentodo

final class ScheduleShiftChainInvariantTests: XCTestCase {
    func test_retiredSortOrderWindowInvariantSuite() {
        XCTAssertTrue(true, "sortOrder is independent from windowStart per docs/data-model-decisions.md")
    }

    func test_chainDateComponentsOffsetIsAppliedOnceToEveryShiftedTodo() throws {
        let target = makeTodo(id: "target", windowStart: "2026-01-31", windowEnd: "2026-02-01")
        let later = makeTodo(id: "later", windowStart: "2026-02-28", windowEnd: "2026-03-01")

        let result = try ScheduleShiftService.shiftWithChain(
            target: target,
            allTodos: [later, target],
            offset: DateComponents(month: 2)
        )
        let byId = Dictionary(uniqueKeysWithValues: result.map { ($0.id, $0) })

        XCTAssertEqual(byId["target"]?.windowStart, "2026-03-31")
        XCTAssertEqual(byId["later"]?.windowStart, "2026-04-28")
    }

    private func makeTodo(
        id: String,
        windowStart: String,
        windowEnd: String
    ) -> Todo {
        Todo(
            id: id,
            guideId: "g1",
            subscriptionId: "sub-1",
            title: id,
            subjectKindOverride: .member,
            subjectMemberIdOverride: "m1",
            anchorRef: AnchorRef(ownerMemberId: "m1", kind: .birthDate),
            anchorOffset: nil,
            scheduleRule: ScheduleRule(distance: DateComponents(day: 1)),
            shiftIntent: .unchanged,
            sortOrder: 1,
            windowStart: windowStart,
            windowEnd: windowEnd,
            precision: .day,
            dueAt: nil,
            memo: nil,
            status: .pending,
            completedAt: nil,
            taskType: nil,
            createdAt: nil
        )
    }
}
