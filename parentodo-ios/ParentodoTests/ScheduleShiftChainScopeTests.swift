import XCTest
@testable import Parentodo

final class ScheduleShiftChainScopeTests: XCTestCase {
    func test_chainShiftUsesSortOrderTieBreakWithinSameWindow() throws {
        let earlierSameWindow = makeTodo(
            id: "earlier-same-window",
            windowStart: "2026-04-10",
            windowEnd: "2026-04-10",
            sortOrder: 1,
            createdAt: Date(timeIntervalSince1970: 900)
        )
        let target = makeTodo(
            id: "target",
            windowStart: "2026-04-10",
            windowEnd: "2026-04-10",
            sortOrder: 2,
            createdAt: Date(timeIntervalSince1970: 500)
        )
        let laterSameWindow = makeTodo(
            id: "later-same-window",
            windowStart: "2026-04-10",
            windowEnd: "2026-04-10",
            sortOrder: 3,
            createdAt: Date(timeIntervalSince1970: 100)
        )
        let laterDate = makeTodo(
            id: "later-date",
            windowStart: "2026-04-12",
            windowEnd: "2026-04-12",
            sortOrder: 1,
            createdAt: Date(timeIntervalSince1970: 50)
        )

        let result = try ScheduleShiftService.shiftWithChain(
            target: target,
            allTodos: [laterSameWindow, laterDate, earlierSameWindow, target],
            offset: DateComponents(day: 2)
        )
        let byId = Dictionary(uniqueKeysWithValues: result.map { ($0.id, $0) })

        XCTAssertEqual(result.map(\.id), ["target", "later-same-window", "later-date"])
        XCTAssertNil(byId["earlier-same-window"])
        XCTAssertEqual(byId["target"]?.windowStart, "2026-04-12")
        XCTAssertEqual(byId["later-same-window"]?.windowStart, "2026-04-12")
        XCTAssertEqual(byId["later-date"]?.windowStart, "2026-04-14")
    }

    func test_chainShiftFallsBackToIDWhenSortOrdersAndWindowMatch() throws {
        let datedSameWindow = makeTodo(
            id: "dated-same-window",
            windowStart: "2026-04-10",
            windowEnd: "2026-04-10",
            sortOrder: 1,
            createdAt: Date(timeIntervalSince1970: 900)
        )
        let target = makeTodo(
            id: "target",
            windowStart: "2026-04-10",
            windowEnd: "2026-04-10",
            sortOrder: 1,
            createdAt: Date(timeIntervalSince1970: 100)
        )
        let laterDate = makeTodo(
            id: "later-date",
            windowStart: "2026-04-11",
            windowEnd: "2026-04-11",
            sortOrder: 1,
            createdAt: Date(timeIntervalSince1970: 50)
        )

        let result = try ScheduleShiftService.shiftWithChain(
            target: target,
            allTodos: [target, laterDate, datedSameWindow],
            offset: DateComponents(day: 1)
        )
        let byId = Dictionary(uniqueKeysWithValues: result.map { ($0.id, $0) })

        XCTAssertEqual(result.map(\.id), ["target", "later-date"])
        XCTAssertNil(byId["dated-same-window"])
        XCTAssertEqual(byId["target"]?.windowStart, "2026-04-11")
        XCTAssertEqual(byId["later-date"]?.windowStart, "2026-04-12")
    }

    private func makeTodo(
        id: String,
        windowStart: String,
        windowEnd: String,
        sortOrder: Int,
        createdAt: Date?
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
            sortOrder: sortOrder,
            windowStart: windowStart,
            windowEnd: windowEnd,
            precision: .day,
            dueAt: nil,
            memo: nil,
            status: .pending,
            completedAt: nil,
            taskType: nil,
            createdAt: createdAt
        )
    }
}
