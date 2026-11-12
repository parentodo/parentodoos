import XCTest
@testable import Parentodo

final class ScheduleShiftServiceTests: XCTestCase {

    private func makeTodo(
        id: String = "t1",
        guideId: String? = "g1",
        subscriptionId: String? = "sub-1",
        title: String = "Test",
        sortOrder: Int = 1_000,
        windowStart: String = "2026-04-10",
        windowEnd: String = "2026-04-17",
        status: TodoStatus = .pending,
        shiftIntent: ShiftIntent? = ShiftIntent.unchanged,
        createdAt: Date? = nil,
        hasScheduleRule: Bool = true,
        minIntervalFromPrevious: DateComponents? = nil
    ) -> Todo {
        Todo(
            id: id,
            guideId: guideId,
            subscriptionId: subscriptionId,
            title: title,
            subjectKindOverride: .member,
            subjectMemberIdOverride: "m1",
            anchorRef: guideId != nil ? AnchorRef(ownerMemberId: "m1", kind: .birthDate) : nil,
            anchorOffset: nil,
            scheduleRule: guideId != nil && hasScheduleRule
                ? ScheduleRule(
                    distance: DateComponents(day: sortOrder),
                    minIntervalFromPrevious: minIntervalFromPrevious
                )
                : nil,
            shiftIntent: shiftIntent,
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

    func test_shiftSolo_preservesSubscriptionSortOrderAndMovesOnlyTarget() throws {
        let target = makeTodo(id: "t1", sortOrder: 1_000, windowStart: "2026-04-10", windowEnd: "2026-04-17")
        let sibling = makeTodo(id: "t2", sortOrder: 2_000, windowStart: "2026-04-12", windowEnd: "2026-04-19")

        let result = try ScheduleShiftService.shiftSolo(
            target: target,
            allTodos: [target, sibling],
            offset: DateComponents(day: 10)
        )

        XCTAssertEqual(result.map(\.id), ["t1"])
        XCTAssertEqual(result[0].windowStart, "2026-04-20")
        XCTAssertEqual(result[0].windowEnd, "2026-04-27")
        XCTAssertEqual(result[0].sortOrder, 1_000)
        XCTAssertNil(result[0].dueAt)
        guard case .relativeOffset(let offset) = result[0].shiftIntent else {
            return XCTFail("Expected relativeOffset shift intent")
        }
        XCTAssertEqual(offset.day, 10)
    }

    func test_sequentialSoloRelativeShiftsAccumulateIntent() throws {
        let target = makeTodo(windowStart: "2026-04-10", windowEnd: "2026-04-17")

        let first = try ScheduleShiftService.shiftSolo(
            target: target,
            allTodos: [target],
            offset: DateComponents(day: 3)
        )

        let second = try ScheduleShiftService.shiftSolo(
            target: try XCTUnwrap(first.first),
            allTodos: [target],
            offset: DateComponents(day: 2)
        )

        XCTAssertEqual(second.first?.windowStart, "2026-04-15")
        XCTAssertEqual(second.first?.windowEnd, "2026-04-22")
        guard case .relativeOffset(let offset) = second.first?.shiftIntent else {
            return XCTFail("Expected relativeOffset shift intent")
        }
        XCTAssertEqual(offset.day, 5)
    }

    func test_shiftWithChain_usesChronologicalScopeWithinSubscriptionAndPreservesSortOrder() throws {
        let earlier = makeTodo(id: "earlier", sortOrder: 3_000, windowStart: "2026-04-01", windowEnd: "2026-04-02")
        let target = makeTodo(id: "target", sortOrder: 1_000, windowStart: "2026-04-10", windowEnd: "2026-04-11")
        let later = makeTodo(id: "later", sortOrder: 2_000, windowStart: "2026-04-20", windowEnd: "2026-04-21")
        let otherSubscription = makeTodo(
            id: "other-sub",
            subscriptionId: "sub-2",
            sortOrder: 4_000,
            windowStart: "2026-04-30",
            windowEnd: "2026-05-01"
        )
        let done = makeTodo(
            id: "done",
            sortOrder: 5_000,
            windowStart: "2026-05-01",
            windowEnd: "2026-05-02",
            status: .done
        )

        let result = try ScheduleShiftService.shiftWithChain(
            target: target,
            allTodos: [later, done, earlier, target, otherSubscription],
            offset: DateComponents(day: 7)
        )
        let byId = Dictionary(uniqueKeysWithValues: result.map { ($0.id, $0) })

        XCTAssertEqual(Set(result.map(\.id)), Set(["target", "later"]))
        XCTAssertEqual(byId["target"]?.windowStart, "2026-04-17")
        XCTAssertEqual(byId["later"]?.windowStart, "2026-04-27")
        XCTAssertEqual(byId["target"]?.sortOrder, 1_000)
        XCTAssertEqual(byId["later"]?.sortOrder, 2_000)
        XCTAssertNil(byId["target"]?.dueAt)
    }

    func test_pinnedChainShiftMovesPinnedWindowByDelta() throws {
        let target = makeTodo(
            shiftIntent: .pinned(
                start: "2026-04-10",
                end: "2026-04-12",
                precision: .period
            )
        )

        let result = try ScheduleShiftService.shiftWithChain(
            target: target,
            allTodos: [target],
            offset: DateComponents(day: 3)
        )

        guard case .pinned(let shiftedStart, let shiftedEnd, let precision) = result.first?.shiftIntent else {
            return XCTFail("Expected pinned shift intent")
        }
        XCTAssertEqual(shiftedStart, "2026-04-13")
        XCTAssertEqual(shiftedEnd, "2026-04-15")
        XCTAssertEqual(precision, Precision.period)
    }


    func test_shiftCustomTodoPinsManualTodoAndPreservesSortOrder() throws {
        let todo = makeTodo(guideId: nil, subscriptionId: nil, sortOrder: Int.max)

        let result = try ScheduleShiftService.shiftCustomTodo(target: todo, newStartDate: "2026-04-20")

        XCTAssertEqual(result.windowStart, "2026-04-20")
        XCTAssertEqual(result.sortOrder, Int.max)
        guard case .pinned = result.shiftIntent else {
            return XCTFail("Manual todo shifts should pin the selected window")
        }
    }

    func test_chainShiftAppliesTwoMonthDateComponentsOnceWithGregorianCalendar() throws {
        let target = makeTodo(windowStart: "2026-01-31", windowEnd: "2026-02-07")

        let result = try ScheduleShiftService.shiftWithChain(
            target: target,
            allTodos: [target],
            offset: DateComponents(month: 2)
        )

        XCTAssertEqual(result.first?.windowStart, "2026-03-31")
        XCTAssertEqual(result.first?.windowEnd, "2026-04-07")
        guard case .relativeOffset(let offset) = result.first?.shiftIntent else {
            return XCTFail("Expected relativeOffset shift intent")
        }
        XCTAssertEqual(offset.month, 2)
        XCTAssertNil(offset.day)
    }

    func test_chainShiftCombinesExistingRelativeOffsetByFieldBeforePersistence() throws {
        let target = makeTodo(
            windowStart: "2026-01-31",
            windowEnd: "2026-02-01",
            shiftIntent: .relativeOffset(DateComponents(month: 1, weekOfYear: 1))
        )

        let result = try ScheduleShiftService.shiftWithChain(
            target: target,
            allTodos: [target],
            offset: DateComponents(month: 1, day: 3)
        )

        XCTAssertEqual(result.first?.windowStart, "2026-03-03")
        XCTAssertEqual(result.first?.windowEnd, "2026-03-04")
        guard case .relativeOffset(let offset) = result.first?.shiftIntent else {
            return XCTFail("Expected relativeOffset shift intent")
        }
        XCTAssertEqual(offset.month, 2)
        XCTAssertEqual(offset.weekOfYear, 1)
        XCTAssertEqual(offset.day, 3)
    }

    func test_soloShiftUsesMixedDateComponentsOffset() throws {
        let target = makeTodo(windowStart: "2026-01-31", windowEnd: "2026-02-07")

        let result = try ScheduleShiftService.shiftSolo(
            target: target,
            allTodos: [target],
            offset: DateComponents(month: 1, day: 1, weekOfYear: 1)
        )

        XCTAssertEqual(result.first?.windowStart, "2026-03-08")
        XCTAssertEqual(result.first?.windowEnd, "2026-03-15")
        guard case .relativeOffset(let offset) = result.first?.shiftIntent else {
            return XCTFail("Expected relativeOffset shift intent")
        }
        XCTAssertEqual(offset.month, 1)
        XCTAssertEqual(offset.weekOfYear, 1)
        XCTAssertEqual(offset.day, 1)
    }

    func test_shiftRejectsUnsupportedDateComponents() {
        let target = makeTodo()

        XCTAssertThrowsError(try ScheduleShiftService.shiftWithChain(
            target: target,
            allTodos: [target],
            offset: DateComponents(hour: 1, minute: 30, second: 1, nanosecond: 1)
        )) { error in
            XCTAssertEqual(
                error as? ScheduleShiftService.ShiftValidationError,
                .unsupportedDateComponents(fields: ["hour", "minute", "second", "nanosecond"])
            )
        }
    }

    func test_chainShiftAllowsIntervalViolation() throws {
        let previous = makeTodo(
            id: "dose-1",
            sortOrder: 1_000,
            windowStart: "2026-05-01",
            windowEnd: "2026-05-01",
            status: .done
        )
        let target = makeTodo(
            id: "dose-2",
            sortOrder: 2_000,
            windowStart: "2026-06-01",
            windowEnd: "2026-06-01",
            minIntervalFromPrevious: DateComponents(weekOfYear: 4)
        )

        let result = try ScheduleShiftService.shiftWithChain(
            target: target,
            allTodos: [target, previous],
            offset: DateComponents(day: -14)
        )

        XCTAssertEqual(result.map(\.id), ["dose-2"])
        XCTAssertEqual(result.first?.windowStart, "2026-05-18")
    }

    func test_soloShiftRejectsStartAfterEndWindowBeforeMutation() {
        let target = makeTodo(windowStart: "2026-04-20", windowEnd: "2026-04-10")

        XCTAssertThrowsError(try ScheduleShiftService.shiftSolo(
            target: target,
            allTodos: [target],
            offset: DateComponents(day: 1)
        )) { error in
            XCTAssertEqual(
                error as? ScheduleShiftService.ShiftValidationError,
                .invalidWindowOrder(
                    todoId: "t1",
                    windowStart: "2026-04-21",
                    windowEnd: "2026-04-11"
                )
            )
        }
    }

    func test_chainShiftPreservesWindowRulesWhenShifted() throws {
        let previous = makeTodo(
            id: "dose-1",
            sortOrder: 1_000,
            windowStart: "2026-05-01",
            windowEnd: "2026-05-01"
        )
        let target = makeTodo(
            id: "dose-2",
            sortOrder: 2_000,
            windowStart: "2026-06-01",
            windowEnd: "2026-06-01",
            minIntervalFromPrevious: DateComponents(weekOfYear: 4)
        )

        let result = try ScheduleShiftService.shiftWithChain(
            target: target,
            allTodos: [target, previous],
            offset: DateComponents(day: -3)
        )

        XCTAssertEqual(result.map(\.id), ["dose-2"])
        XCTAssertEqual(result.first?.windowStart, "2026-05-29")
    }

    func test_soloShiftDoesNotDependOnIntervalCandidates() throws {
        let previousRule = makeTodo(
            id: "dose-1",
            sortOrder: 1_000,
            windowStart: "2026-05-01",
            windowEnd: "2026-05-01"
        )
        let customGuideTodo = makeTodo(
            id: "custom-consult",
            sortOrder: 1_500,
            windowStart: "2026-05-28",
            windowEnd: "2026-05-28",
            hasScheduleRule: false
        )
        let target = makeTodo(
            id: "dose-2",
            sortOrder: 2_000,
            windowStart: "2026-06-01",
            windowEnd: "2026-06-01",
            minIntervalFromPrevious: DateComponents(weekOfYear: 4)
        )

        let result = try ScheduleShiftService.shiftSolo(
            target: target,
            allTodos: [target, customGuideTodo, previousRule],
            offset: DateComponents(day: -3)
        )

        XCTAssertEqual(result.first?.windowStart, "2026-05-29")
    }

    func testChainOrderUsesSortOrderWithinTheSameWindow() {
        let first = makeTodo(
            id: "first", sortOrder: 1_000,
            windowStart: "2026-06-01", windowEnd: "2026-06-01",
            createdAt: Date(timeIntervalSince1970: 2_000)
        )
        let second = makeTodo(
            id: "second", sortOrder: 2_000,
            windowStart: "2026-06-01", windowEnd: "2026-06-01",
            createdAt: Date(timeIntervalSince1970: 1_000)
        )
        XCTAssertTrue(ScheduleShiftService.windowStartThenSortOrder(first, second))
        XCTAssertFalse(ScheduleShiftService.windowStartThenSortOrder(second, first))
    }

    func testChainOrderBreaksSortOrderTiesById() {
        let a = makeTodo(id: "a", sortOrder: 1_000, windowStart: "2026-06-01", windowEnd: "2026-06-01")
        let b = makeTodo(id: "b", sortOrder: 1_000, windowStart: "2026-06-01", windowEnd: "2026-06-01")
        XCTAssertTrue(ScheduleShiftService.windowStartThenSortOrder(a, b))
        XCTAssertFalse(ScheduleShiftService.windowStartThenSortOrder(b, a))
    }
}
