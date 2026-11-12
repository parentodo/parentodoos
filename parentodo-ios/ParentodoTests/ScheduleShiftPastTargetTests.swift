import XCTest
@testable import Parentodo

final class ScheduleShiftPastTargetTests: XCTestCase {
    func test_chainShiftFromPastTargetKeepsTargetAndLaterSameSubscriptionRows() throws {
        let target = makeTodo(id: "target", windowStart: "2020-01-10", windowEnd: "2020-01-11", sortOrder: 2_000)
        let later = makeTodo(id: "later", windowStart: "2020-02-10", windowEnd: "2020-02-11", sortOrder: 3_000)
        let earlier = makeTodo(id: "earlier", windowStart: "2019-12-01", windowEnd: "2019-12-02", sortOrder: 1_000)
        let otherSubscription = makeTodo(
            id: "other-sub",
            windowStart: "2020-03-10",
            windowEnd: "2020-03-11",
            sortOrder: 4_000,
            subscriptionId: "sub-2"
        )
        let done = makeTodo(id: "done", windowStart: "2020-04-10", windowEnd: "2020-04-11", sortOrder: 5_000, status: .done)

        let result = try ScheduleShiftService.shiftWithChain(
            target: target,
            allTodos: [later, done, earlier, target, otherSubscription],
            offset: DateComponents(day: 7),
            today: "2026-11-12"
        )
        let byId = Dictionary(uniqueKeysWithValues: result.map { ($0.id, $0) })

        // Rescheduling is a whole-chain operation: a target whose window already ended
        // still anchors the shift, so it must not be silently dropped.
        XCTAssertEqual(Set(result.map(\.id)), Set(["target", "later"]))
        XCTAssertEqual(byId["target"]?.windowStart, "2020-01-17")
        XCTAssertEqual(byId["target"]?.windowEnd, "2020-01-18")
        XCTAssertEqual(byId["later"]?.windowStart, "2020-02-17")
        XCTAssertEqual(byId["later"]?.windowEnd, "2020-02-18")
    }

    private func makeTodo(
        id: String,
        windowStart: String,
        windowEnd: String,
        sortOrder: Int,
        status: TodoStatus = .pending,
        subscriptionId: String = "sub-1"
    ) -> Todo {
        Todo(
            id: id,
            guideId: "g1",
            subscriptionId: subscriptionId,
            title: id,
            subjectKindOverride: .member,
            subjectMemberIdOverride: "m1",
            anchorRef: AnchorRef(ownerMemberId: "m1", kind: .birthDate),
            anchorOffset: nil,
            scheduleRule: ScheduleRule(distance: DateComponents(day: sortOrder)),
            shiftIntent: .unchanged,
            sortOrder: sortOrder,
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
