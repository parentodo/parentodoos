import XCTest
@testable import Parentodo

final class ScheduleShiftTodayInclusionTests: XCTestCase {
    func test_chainShiftResultIsIndependentOfTodayArgument() throws {
        let target = makeTodo(id: "target", windowStart: "2020-01-10", windowEnd: "2020-01-11", sortOrder: 1_000)
        let later = makeTodo(id: "later", windowStart: "2020-02-10", windowEnd: "2020-02-11", sortOrder: 2_000)
        let allTodos = [target, later]

        let pastToday = try ScheduleShiftService.shiftWithChain(
            target: target,
            allTodos: allTodos,
            offset: DateComponents(day: 7),
            today: "2020-01-01"
        )
        let futureToday = try ScheduleShiftService.shiftWithChain(
            target: target,
            allTodos: allTodos,
            offset: DateComponents(day: 7),
            today: "2099-12-31"
        )

        XCTAssertEqual(pastToday.map(\.id), futureToday.map(\.id))
        XCTAssertEqual(pastToday.map(\.windowStart), futureToday.map(\.windowStart))
        XCTAssertEqual(pastToday.map(\.windowEnd), futureToday.map(\.windowEnd))
        XCTAssertEqual(pastToday.map(\.shiftIntent), futureToday.map(\.shiftIntent))
    }

    private func makeTodo(
        id: String,
        windowStart: String,
        windowEnd: String,
        sortOrder: Int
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
            scheduleRule: ScheduleRule(distance: DateComponents(day: sortOrder)),
            shiftIntent: .unchanged,
            sortOrder: sortOrder,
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
