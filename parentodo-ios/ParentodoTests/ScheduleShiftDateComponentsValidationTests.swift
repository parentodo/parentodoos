import XCTest
@testable import Parentodo

final class ScheduleShiftDateComponentsValidationTests: XCTestCase {
    func test_chainShiftRejectsNonGregorianDateComponentsBeforeMutation() {
        let target = makeTodo(windowStart: "2026-01-31", windowEnd: "2026-02-07")
        var offset = DateComponents(calendar: Calendar(identifier: .buddhist))
        offset.month = 2

        XCTAssertThrowsError(try ScheduleShiftService.shiftWithChain(
            target: target,
            allTodos: [target],
            offset: offset
        )) { error in
            XCTAssertEqual(
                error as? ScheduleShiftService.ShiftValidationError,
                .unsupportedDateComponents(fields: ["calendar"])
            )
        }
    }

    func test_chainShiftRejectsTimezoneBearingDateComponentsBeforeMutation() {
        let target = makeTodo(windowStart: "2026-01-31", windowEnd: "2026-02-07")
        var offset = DateComponents(calendar: Calendar(identifier: .gregorian), timeZone: TimeZone(secondsFromGMT: 0))
        offset.month = 2

        XCTAssertThrowsError(try ScheduleShiftService.shiftWithChain(
            target: target,
            allTodos: [target],
            offset: offset
        )) { error in
            XCTAssertEqual(
                error as? ScheduleShiftService.ShiftValidationError,
                .unsupportedDateComponents(fields: ["timeZone"])
            )
        }
    }

    func test_chainShiftAcceptsGregorianCalendarDateComponentsAndStripsMetadataBeforePersistence() throws {
        let target = makeTodo(windowStart: "2026-01-31", windowEnd: "2026-02-07")
        var offset = DateComponents(calendar: Calendar(identifier: .gregorian))
        offset.month = 2

        let result = try ScheduleShiftService.shiftWithChain(
            target: target,
            allTodos: [target],
            offset: offset
        )

        XCTAssertEqual(result.first?.windowStart, "2026-03-31")
        guard case .relativeOffset(let persistedOffset) = result.first?.shiftIntent else {
            return XCTFail("Expected relativeOffset shift intent")
        }
        XCTAssertEqual(persistedOffset.month, 2)
        XCTAssertNil(persistedOffset.calendar)
        XCTAssertNil(persistedOffset.timeZone)
    }

    func test_soloShiftRejectsCalendarDerivedDateComponentsBeforeMutation() {
        let target = makeTodo()

        XCTAssertThrowsError(try ScheduleShiftService.shiftSolo(
            target: target,
            allTodos: [target],
            offset: DateComponents(weekOfMonth: 1)
        )) { error in
            XCTAssertEqual(
                error as? ScheduleShiftService.ShiftValidationError,
                .unsupportedDateComponents(fields: ["weekOfMonth"])
            )
        }
    }

    func test_soloShiftRejectsTimeBearingWindowPayloadBeforeMutation() {
        let target = makeTodo(windowStart: "2026-04-10T09:30:00Z")

        XCTAssertThrowsError(try ScheduleShiftService.shiftSolo(
            target: target,
            allTodos: [target],
            offset: DateComponents(day: 1)
        )) { error in
            XCTAssertEqual(
                error as? ScheduleShiftService.ShiftValidationError,
                .invalidDatePayload(field: "windowStart", value: "2026-04-10T09:30:00Z")
            )
        }
    }

    private func makeTodo(
        windowStart: String = "2026-04-10",
        windowEnd: String = "2026-04-17"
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
            sortOrder: 1_000,
            windowStart: windowStart,
            windowEnd: windowEnd,
            precision: .week,
            dueAt: nil,
            memo: nil,
            status: .pending,
            completedAt: nil,
            taskType: nil,
            createdAt: nil
        )
    }
}
