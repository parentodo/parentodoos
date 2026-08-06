import XCTest
@testable import Parentodo

final class ScheduleIntervalValidatorTests: XCTestCase {
    func test_returnsSatisfiedWhenIntervalDoesNotApply() {
        let custom = makeTodo(
            id: "custom",
            guideId: nil,
            subscriptionId: nil,
            sortOrder: 1_000,
            windowStart: "2026-05-01",
            status: .pending,
            scheduleRule: nil
        )

        XCTAssertEqual(ScheduleIntervalEvaluator.status(for: custom, in: [custom]), .satisfied)
    }
    func test_returnsUnknownWithoutPredecessor() {
        let todo = makeRuleTodo(
            id: "dose-1",
            sortOrder: 1_000,
            windowStart: "2026-05-01",
            minimumIntervalFromPrevious: DateComponents(day: 28)
        )

        XCTAssertEqual(
            ScheduleIntervalEvaluator.status(for: todo, in: [todo]),
            .unknown
        )
    }
    func test_returnsUnknownWhenEffectiveDateIsMissing() {
        let previous = makeRuleTodo(
            id: "dose-1",
            sortOrder: 1_000,
            windowStart: "2026-05-01",
            status: .done
        )
        let todo = makeRuleTodo(
            id: "dose-2",
            sortOrder: 2_000,
            windowStart: "2026-05-20",
            minimumIntervalFromPrevious: DateComponents(day: 10)
        )

        XCTAssertEqual(
            ScheduleIntervalEvaluator.status(for: todo, in: [previous, todo]) { _ in "not-a-date" },
            .unknown
        )
    }

    func test_returnsViolatedUsingDoneOccurrenceDate() {
        let previous = makeRuleTodo(
            id: "dose-1",
            sortOrder: 1_000,
            windowStart: "2026-05-01",
            status: .done
        )
        let todo = makeRuleTodo(
            id: "dose-2",
            sortOrder: 2_000,
            windowStart: "2026-05-25",
            minimumIntervalFromPrevious: DateComponents(day: 10)
        )

        XCTAssertEqual(
            ScheduleIntervalEvaluator.status(for: todo, in: [previous, todo]) { candidate in
                candidate.id == previous.id ? "2026-05-20" : nil
            },
            .violated
        )
    }

    func test_returnsSatisfiedAtMinimumInterval() {
        let previous = makeRuleTodo(id: "dose-1", sortOrder: 1_000, windowStart: "2026-05-01")
        let todo = makeRuleTodo(
            id: "dose-2",
            sortOrder: 2_000,
            windowStart: "2026-05-11",
            minimumIntervalFromPrevious: DateComponents(day: 10)
        )

        XCTAssertEqual(ScheduleIntervalEvaluator.status(for: todo, in: [previous, todo]), .satisfied)
    }

    func test_usesIDToOrderEqualSortOrders() {
        let predecessor = makeRuleTodo(id: "a", sortOrder: 1_000, windowStart: "2026-05-10")
        let todo = makeRuleTodo(
            id: "b",
            sortOrder: 1_000,
            windowStart: "2026-05-15",
            minimumIntervalFromPrevious: DateComponents(day: 10)
        )

        XCTAssertEqual(ScheduleIntervalEvaluator.status(for: todo, in: [todo, predecessor]), .violated)
    }

    func test_excludesCustomSkippedAndArchivedTodos() {
        let predecessor = makeRuleTodo(id: "dose-1", sortOrder: 1_000, windowStart: "2026-05-01")
        let custom = makeTodo(
            id: "custom",
            guideId: nil,
            subscriptionId: nil,
            sortOrder: 2_000,
            windowStart: "2026-05-20",
            status: .pending,
            scheduleRule: nil
        )
        let skipped = makeRuleTodo(
            id: "skipped",
            sortOrder: 3_000,
            windowStart: "2026-05-20",
            status: .skipped
        )
        let archived = makeRuleTodo(
            id: "archived",
            sortOrder: 4_000,
            windowStart: "2026-05-20",
            status: .archived
        )
        let otherSubscription = makeTodo(
            id: "other-subscription",
            guideId: "guide-1",
            subscriptionId: "sub-2",
            sortOrder: 4_500,
            windowStart: "2026-05-20",
            status: .pending,
            scheduleRule: ScheduleRule(distance: DateComponents(day: 4_500))
        )
        let todo = makeRuleTodo(
            id: "dose-2",
            sortOrder: 5_000,
            windowStart: "2026-05-15",
            minimumIntervalFromPrevious: DateComponents(day: 10)
        )

        XCTAssertEqual(
            ScheduleIntervalEvaluator.status(
                for: todo,
                in: [predecessor, custom, skipped, archived, otherSubscription, todo]
            ),
            .satisfied
        )
    }

    func test_shiftDoesNotRejectIntervalViolation() {
        let previous = makeRuleTodo(id: "dose-1", sortOrder: 1_000, windowStart: "2026-05-01")
        let todo = makeRuleTodo(
            id: "dose-2",
            sortOrder: 2_000,
            windowStart: "2026-06-01",
            minimumIntervalFromPrevious: DateComponents(day: 28)
        )

        XCTAssertNoThrow(
            try ScheduleShiftService.shiftSolo(
                target: todo,
                allTodos: [previous, todo],
                offset: DateComponents(day: -20)
            )
        )
    }

    private func makeRuleTodo(
        id: String,
        sortOrder: Int,
        windowStart: String,
        status: TodoStatus = .pending,
        minimumIntervalFromPrevious: DateComponents? = nil
    ) -> Todo {
        makeTodo(
            id: id,
            guideId: "guide-1",
            subscriptionId: "sub-1",
            sortOrder: sortOrder,
            windowStart: windowStart,
            status: status,
            scheduleRule: ScheduleRule(
                distance: DateComponents(day: sortOrder),
                minIntervalFromPrevious: minimumIntervalFromPrevious
            )
        )
    }

    private func makeTodo(
        id: String,
        guideId: String?,
        subscriptionId: String?,
        sortOrder: Int,
        windowStart: String,
        status: TodoStatus,
        scheduleRule: ScheduleRule?
    ) -> Todo {
        Todo(
            id: id,
            guideId: guideId,
            subscriptionId: subscriptionId,
            title: "Dose",
            subjectKindOverride: .member,
            subjectMemberIdOverride: "member-1",
            anchorRef: AnchorRef(ownerMemberId: "member-1", kind: .birthDate),
            anchorOffset: nil,
            scheduleRule: scheduleRule,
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
}
