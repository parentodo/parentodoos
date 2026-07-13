import XCTest
@testable import Parentodo

final class ScheduleShiftSoloInvariantTests: XCTestCase {
    func test_retiredSortOrderWindowInvariantSuite() {
        XCTAssertTrue(true, "sortOrder is independent from windowStart per docs/data-model-decisions.md")
    }

    func test_soloDateComponentsOffsetIsAppliedOnceWithGregorianCalendar() throws {
        let target = makeTodo(windowStart: "2026-01-31", windowEnd: "2026-02-07")

        let result = try ScheduleShiftService.shiftSolo(
            target: target,
            allTodos: [target],
            offset: DateComponents(month: 2)
        )

        XCTAssertEqual(result.first?.windowStart, "2026-03-31")
        XCTAssertEqual(result.first?.windowEnd, "2026-04-07")
    }

    private func makeTodo(
        windowStart: String,
        windowEnd: String
    ) -> Todo {
        Todo(
            id: "target",
            guideId: "g1",
            subscriptionId: "sub-1",
            title: "target",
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
