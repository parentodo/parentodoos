import XCTest
@testable import Parentodo

final class ScheduleIntervalValidatorTests: XCTestCase {

    func test_pendingRescheduleBeforeMinimumIntervalIsRejected() {
        let previous = makeRuleTodo(
            id: "dose-1",
            sortOrder: 1_000,
            windowStart: "2026-05-01",
            status: .done
        )
        let target = makeRuleTodo(
            id: "dose-2",
            sortOrder: 2_000,
            windowStart: "2026-06-01",
            minIntervalFromPrevious: DateComponents(weekOfYear: 4)
        )
        var shifted = target
        shifted.windowStart = "2026-05-18"
        shifted.windowEnd = "2026-05-18"

        XCTAssertThrowsError(try ScheduleIntervalValidator.validate(
            changedTodos: [shifted],
            against: [target, previous]
        )) { error in
            guard case .minIntervalViolation(let violation) =
                    error as? ScheduleIntervalValidator.ValidationError else {
                return XCTFail("Expected minIntervalViolation, got \(error)")
            }
            XCTAssertEqual(violation.todoId, "dose-2")
            XCTAssertEqual(violation.previousTodoId, "dose-1")
            XCTAssertEqual(violation.actualStartDate, "2026-05-18")
            XCTAssertEqual(violation.suggestedMinimumStartDate, "2026-05-29")
            XCTAssertEqual(violation.requiredInterval.weekOfYear, 4)
        }
    }

    func test_pendingRescheduleAtMinimumIntervalIsAccepted() throws {
        let previous = makeRuleTodo(
            id: "dose-1",
            sortOrder: 1_000,
            windowStart: "2026-05-01"
        )
        let target = makeRuleTodo(
            id: "dose-2",
            sortOrder: 2_000,
            windowStart: "2026-06-01",
            minIntervalFromPrevious: DateComponents(weekOfYear: 4)
        )
        var shifted = target
        shifted.windowStart = "2026-05-29"
        shifted.windowEnd = "2026-05-29"

        XCTAssertNoThrow(try ScheduleIntervalValidator.validate(
            changedTodos: [shifted],
            against: [target, previous]
        ))
    }

    func test_previousRuleUsesSameSubscriptionAndSortOrder() {
        let previousDifferentSubscription = makeRuleTodo(
            id: "other-dose",
            subscriptionId: "sub-2",
            sortOrder: 1_500,
            windowStart: "2026-05-25"
        )
        let previousSameSubscription = makeRuleTodo(
            id: "dose-1",
            sortOrder: 1_000,
            windowStart: "2026-05-01"
        )
        let target = makeRuleTodo(
            id: "dose-2",
            sortOrder: 2_000,
            windowStart: "2026-06-01",
            minIntervalFromPrevious: DateComponents(weekOfYear: 4)
        )
        var shifted = target
        shifted.windowStart = "2026-05-18"
        shifted.windowEnd = "2026-05-18"

        XCTAssertThrowsError(try ScheduleIntervalValidator.validate(
            changedTodos: [shifted],
            against: [target, previousDifferentSubscription, previousSameSubscription]
        )) { error in
            guard case .minIntervalViolation(let violation) =
                    error as? ScheduleIntervalValidator.ValidationError else {
                return XCTFail("Expected minIntervalViolation, got \(error)")
            }
            XCTAssertEqual(violation.previousTodoId, "dose-1")
            XCTAssertEqual(violation.suggestedMinimumStartDate, "2026-05-29")
        }
    }

    func test_customTodoBetweenRuleTodosIsNotPreviousCandidate() throws {
        let previousRule = makeRuleTodo(
            id: "dose-1",
            sortOrder: 1_000,
            windowStart: "2026-05-01"
        )
        let customTodo = makeRuleTodo(
            id: "custom-checkup",
            sortOrder: 1_500,
            windowStart: "2026-05-28",
            hasScheduleRule: false
        )
        let target = makeRuleTodo(
            id: "dose-2",
            sortOrder: 2_000,
            windowStart: "2026-06-01",
            minIntervalFromPrevious: DateComponents(weekOfYear: 4)
        )
        var shifted = target
        shifted.windowStart = "2026-05-29"
        shifted.windowEnd = "2026-05-29"

        XCTAssertNoThrow(try ScheduleIntervalValidator.validate(
            changedTodos: [shifted],
            against: [target, customTodo, previousRule]
        ))
    }

    func test_nonPendingChangedTodoDoesNotRevalidateMinimumInterval() throws {
        let previous = makeRuleTodo(
            id: "dose-1",
            sortOrder: 1_000,
            windowStart: "2026-05-01"
        )
        var target = makeRuleTodo(
            id: "dose-2",
            sortOrder: 2_000,
            windowStart: "2026-06-01",
            status: .done,
            minIntervalFromPrevious: DateComponents(weekOfYear: 4)
        )
        target.windowStart = "2026-05-18"
        target.windowEnd = "2026-05-18"

        XCTAssertNoThrow(try ScheduleIntervalValidator.validate(
            changedTodos: [target],
            against: [previous]
        ))
    }

    func test_changedPreviousTodoIsOverlaidBeforeValidatingTarget() {
        let previous = makeRuleTodo(
            id: "dose-1",
            sortOrder: 1_000,
            windowStart: "2026-05-01"
        )
        let target = makeRuleTodo(
            id: "dose-2",
            sortOrder: 2_000,
            windowStart: "2026-06-01",
            minIntervalFromPrevious: DateComponents(day: 10)
        )
        var shiftedPrevious = previous
        shiftedPrevious.windowStart = "2026-05-20"
        shiftedPrevious.windowEnd = "2026-05-20"
        var shiftedTarget = target
        shiftedTarget.windowStart = "2026-05-25"
        shiftedTarget.windowEnd = "2026-05-25"

        XCTAssertThrowsError(try ScheduleIntervalValidator.validate(
            changedTodos: [shiftedPrevious, shiftedTarget],
            against: [previous, target]
        )) { error in
            guard case .minIntervalViolation(let violation) =
                    error as? ScheduleIntervalValidator.ValidationError else {
                return XCTFail("Expected minIntervalViolation, got \(error)")
            }
            XCTAssertEqual(violation.previousTodoId, "dose-1")
            XCTAssertEqual(violation.actualStartDate, "2026-05-25")
            XCTAssertEqual(violation.suggestedMinimumStartDate, "2026-05-30")
            XCTAssertEqual(violation.requiredInterval.day, 10)
        }
    }

    private func makeRuleTodo(
        id: String,
        subscriptionId: String = "sub-1",
        sortOrder: Int,
        windowStart: String,
        status: TodoStatus = .pending,
        minIntervalFromPrevious: DateComponents? = nil,
        hasScheduleRule: Bool = true
    ) -> Todo {
        Todo(
            id: id,
            guideId: "guide-1",
            subscriptionId: subscriptionId,
            title: "Dose",
            subjectKindOverride: .member,
            subjectMemberIdOverride: "member-1",
            anchorRef: AnchorRef(ownerMemberId: "member-1", kind: .birthDate),
            anchorOffset: nil,
            scheduleRule: hasScheduleRule
                ? ScheduleRule(
                    distance: DateComponents(day: sortOrder),
                    minIntervalFromPrevious: minIntervalFromPrevious
                )
                : nil,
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
