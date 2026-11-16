import XCTest
@testable import Parentodo

final class ScheduleShiftPinnedChainEndTests: XCTestCase {
    func test_chainMonthShiftOfPinnedFebruaryCoversAllOfMarch() throws {
        try assertPinnedChainShift(
            pinned: ("2027-02-01", "2027-02-28"),
            offset: DateComponents(month: 1),
            expected: ("2027-03-01", "2027-03-31")
        )
    }

    func test_chainDayShiftOfPinnedWeekMovesBothEnds() throws {
        try assertPinnedChainShift(
            pinned: ("2027-01-10", "2027-01-16"),
            offset: DateComponents(day: 3),
            expected: ("2027-01-13", "2027-01-19")
        )
    }

    func test_chainMonthShiftOfPinnedSingleDayClampsToShiftedStart() throws {
        try assertPinnedChainShift(
            pinned: ("2027-01-31", "2027-01-31"),
            offset: DateComponents(month: 1),
            expected: ("2027-02-28", "2027-02-28")
        )
    }

    func test_chainMonthShiftOfPinnedDayBeforeMonthEndClampsToShiftedStart() throws {
        try assertPinnedChainShift(
            pinned: ("2027-01-30", "2027-01-30"),
            offset: DateComponents(month: 1),
            expected: ("2027-02-28", "2027-02-28")
        )
    }

    func test_chainMonthShiftOfPinnedFebruaryResolvesToStoredWindow() throws {
        let shifted = try shiftPinnedFollower(
            pinned: ("2027-02-01", "2027-02-28"),
            offset: DateComponents(month: 1)
        )
        let anchor = try XCTUnwrap(CivilDatePolicy.parse("2027-01-01"))

        let resolved = ScheduleResolver.resolveWindow(todo: shifted, anchor: anchor).window

        XCTAssertEqual(resolved.windowStart, shifted.windowStart)
        XCTAssertEqual(resolved.windowEnd, shifted.windowEnd)
    }

    private func assertPinnedChainShift(
        pinned: (start: String, end: String),
        offset: DateComponents,
        expected: (start: String, end: String),
        line: UInt = #line
    ) throws {
        let shifted = try shiftPinnedFollower(pinned: pinned, offset: offset)

        XCTAssertEqual(shifted.windowStart, expected.start, line: line)
        XCTAssertEqual(shifted.windowEnd, expected.end, line: line)
        XCTAssertEqual(
            shifted.shiftIntent,
            .pinned(start: expected.start, end: expected.end, precision: .day),
            line: line
        )
    }

    private func shiftPinnedFollower(
        pinned: (start: String, end: String),
        offset: DateComponents
    ) throws -> Todo {
        let target = makeTodo(id: "t1", window: ("2027-01-01", "2027-01-01"), sortOrder: 0, intent: .unchanged)
        let follower = makeTodo(
            id: "t2",
            window: pinned,
            sortOrder: 1,
            intent: .pinned(start: pinned.start, end: pinned.end, precision: .day)
        )
        let result = try ScheduleShiftService.shiftWithChain(
            target: target,
            allTodos: [target, follower],
            offset: offset
        )
        return try XCTUnwrap(result.first { $0.id == "t2" })
    }

    private func makeTodo(
        id: String,
        window: (start: String, end: String),
        sortOrder: Int,
        intent: ShiftIntent
    ) -> Todo {
        Todo(
            id: id,
            guideId: "g1",
            subscriptionId: "sub-1",
            title: id,
            subjectKindOverride: .member,
            subjectMemberIdOverride: "m1",
            anchorRef: AnchorRef(ownerMemberId: "m1", kind: .birthDate),
            scheduleRule: ScheduleRule(distance: DateComponents(day: 1)),
            shiftIntent: intent,
            sortOrder: sortOrder,
            windowStart: window.start,
            windowEnd: window.end,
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
