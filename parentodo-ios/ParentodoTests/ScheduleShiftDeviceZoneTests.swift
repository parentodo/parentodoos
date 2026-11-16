import XCTest
@testable import Parentodo

final class ScheduleShiftDeviceZoneTests: XCTestCase {
    private let zones = ["Pacific/Kiritimati", "Pacific/Tongatapu", "America/Los_Angeles", "Asia/Seoul"]

    func test_pinnedMonthShiftLandsOnTheSameCivilDayInEveryDeviceZone() throws {
        for identifier in zones {
            let shifted = try withDeviceZone(identifier) {
                try XCTUnwrap(try ScheduleShiftService.shiftSolo(
                    target: guideTodo(windowStart: "2027-01-30", windowEnd: "2027-01-30"),
                    allTodos: [],
                    offset: DateComponents(month: 1),
                    intent: .pinned
                ).first)
            }
            XCTAssertEqual([shifted.windowStart, shifted.windowEnd], ["2027-02-28", "2027-02-28"], identifier)
        }
    }

    func test_relativeChainShiftWithoutAnAnchorLandsOnTheSameCivilDayInEveryDeviceZone() throws {
        for identifier in zones {
            let target = guideTodo(windowStart: "2027-03-30", windowEnd: "2027-04-05")
            let shifted = try withDeviceZone(identifier) {
                try XCTUnwrap(try ScheduleShiftService.shiftWithChain(
                    target: target,
                    allTodos: [target],
                    offset: DateComponents(month: -1)
                ).first)
            }
            XCTAssertEqual([shifted.windowStart, shifted.windowEnd], ["2027-02-28", "2027-03-05"], identifier)
        }
    }

    private func withDeviceZone<T>(_ identifier: String, _ body: () throws -> T) throws -> T {
        let original = NSTimeZone.default
        NSTimeZone.default = try XCTUnwrap(TimeZone(identifier: identifier))
        defer { NSTimeZone.default = original }
        return try body()
    }

    private func guideTodo(windowStart: String, windowEnd: String) -> Todo {
        Todo(
            id: "t1",
            guideId: "g1",
            subscriptionId: "g1__child-1",
            title: "t1",
            subjectKindOverride: .member,
            subjectMemberIdOverride: "child-1",
            anchorRef: nil,
            anchorOffset: nil,
            scheduleRule: nil,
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
