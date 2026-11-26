import XCTest
@testable import Parentodo

/// Pins client/server parity for the guide-shift replay contract.
final class ScheduleShiftReplayPinTests: XCTestCase {
    private let dayRule = ScheduleRule(distance: DateComponents(day: 0))

    func test_relativeShiftAfterPinnedRestoresPinnedOffset() throws {
        let date = try XCTUnwrap(CivilDatePolicy.parse("2026-03-01"))
        let target = makeTodo(windowStart: "2026-03-01", windowEnd: "2026-03-01")
        let anchorDates = [target.id: date]

        let pinned = try XCTUnwrap(try ScheduleShiftService.shiftSolo(
            target: target,
            allTodos: [target],
            offset: DateComponents(day: 10),
            intent: .pinned,
            anchorDates: anchorDates
        ).first)
        XCTAssertEqual(pinned.windowStart, "2026-03-11")

        let shifted = try XCTUnwrap(try ScheduleShiftService.shiftSolo(
            target: pinned,
            allTodos: [pinned],
            offset: DateComponents(day: 2),
            intent: .relative,
            anchorDates: anchorDates
        ).first)

        XCTAssertEqual(shifted.windowStart, "2026-03-13")
        XCTAssertEqual(shifted.shiftIntent, .relativeOffset(DateComponents(day: 12)))
    }

    func test_twoMonthShiftsReplayTheSummedOffset() throws {
        let date = try XCTUnwrap(CivilDatePolicy.parse("2026-01-31"))
        let target = makeTodo(windowStart: "2026-01-31", windowEnd: "2026-01-31")
        let anchorDates = [target.id: date]

        let first = try shiftChain(target, offset: DateComponents(month: 1), anchorDates: anchorDates)
        let second = try shiftChain(first, offset: DateComponents(month: 1), anchorDates: anchorDates)

        XCTAssertEqual(second.windowStart, "2026-03-31")
        XCTAssertEqual(second.shiftIntent, .relativeOffset(DateComponents(month: 2)))
    }

    // G36 (owner decision 2026-11-22; schedule-shift-rules.md, SR-023 end line): an anchored one-day Guide Todo moved by
    // {1 year, 1 month} from 2028-02-29 stays one day, 2029-03-29..03-29, the window the server's resolveWindow writes.
    func test_g36AnchoredOneDayTodoMovedByAYearAndAMonthStaysOneDay() throws {
        let anchor = try XCTUnwrap(CivilDatePolicy.parse("2028-02-29"))
        let target = makeTodo(
            windowStart: "2028-02-29",
            windowEnd: "2028-02-29",
            rule: ScheduleRule(distance: DateComponents(day: 0))
        )
        let offset = DateComponents(year: 1, month: 1)
        let solo = try XCTUnwrap(try ScheduleShiftService.shiftSolo(
            target: target,
            allTodos: [target],
            offset: offset,
            intent: .relative,
            anchorDates: [target.id: anchor],
            today: "2026-11-22"
        ).first)
        let chain = try shiftChain(target, offset: offset, anchorDates: [target.id: anchor])

        XCTAssertEqual([solo.windowStart, solo.windowEnd], ["2029-03-29", "2029-03-29"])
        XCTAssertEqual([chain.windowStart, chain.windowEnd], ["2029-03-29", "2029-03-29"])
    }

    func test_dayThenMonthShiftReplaysTheSummedComponentsOnce() throws {
        let date = try XCTUnwrap(CivilDatePolicy.parse("2026-01-30"))
        let target = makeTodo(windowStart: "2026-01-30", windowEnd: "2026-01-30")
        let anchorDates = [target.id: date]

        let first = try shiftChain(target, offset: DateComponents(day: 1), anchorDates: anchorDates)
        let second = try shiftChain(first, offset: DateComponents(month: 1), anchorDates: anchorDates)

        XCTAssertEqual(second.windowStart, "2026-03-01")
        XCTAssertEqual(second.shiftIntent, .relativeOffset(DateComponents(month: 1, day: 1)))
    }

    func test_monthShiftsCancelBackToTheAnchorWindow() throws {
        let date = try XCTUnwrap(CivilDatePolicy.parse("2026-01-31"))
        let target = makeTodo(windowStart: "2026-01-31", windowEnd: "2026-01-31")
        let anchorDates = [target.id: date]

        let first = try shiftChain(target, offset: DateComponents(month: 1), anchorDates: anchorDates)
        let second = try shiftChain(first, offset: DateComponents(month: -1), anchorDates: anchorDates)

        XCTAssertEqual(second.windowStart, "2026-01-31")
        XCTAssertEqual(second.shiftIntent, .relativeOffset(DateComponents()))
    }

    func test_monthShiftKeepsAMonthPortionWindowInsideItsPortion() throws {
        let date = try XCTUnwrap(CivilDatePolicy.parse("2026-02-01"))
        let rule = ScheduleRule(
            distance: DateComponents(day: 20),
            windowDuration: .portion(.late)
        )
        let base = ScheduleResolver.resolve(anchor: date, rule: rule)
        let target = makeTodo(
            windowStart: base.windowStart,
            windowEnd: base.windowEnd,
            rule: rule,
            precision: .monthPortion
        )
        let anchorDates = [target.id: date]

        XCTAssertEqual(target.windowStart, "2026-02-21")
        XCTAssertEqual(target.windowEnd, "2026-02-28")

        let shifted = try shiftChain(target, offset: DateComponents(month: 1), anchorDates: anchorDates)

        XCTAssertEqual(shifted.windowStart, "2026-03-21")
        XCTAssertEqual(shifted.windowEnd, "2026-03-31")
        XCTAssertEqual(shifted.shiftIntent, .relativeOffset(DateComponents(month: 1)))
    }

    func test_chainTiesUseCodepointIDOrder() throws {
        let target = makeTodo(id: "B", windowStart: "2026-04-10", windowEnd: "2026-04-10")
        let sibling = makeTodo(id: "a", windowStart: "2026-04-10", windowEnd: "2026-04-10")

        let shifted = try ScheduleShiftService.shiftWithChain(
            target: target,
            allTodos: [target, sibling],
            offset: DateComponents(day: 1)
        )

        XCTAssertEqual(shifted.map(\.id), ["B", "a"])
    }

    func test_chainScopeExcludesTodosForAnotherSubject() throws {
        let target = makeTodo(
            id: "target",
            windowStart: "2026-04-10",
            windowEnd: "2026-04-10",
            subjectMemberId: "m1"
        )
        let otherMember = makeTodo(
            id: "other-member",
            windowStart: "2026-04-10",
            windowEnd: "2026-04-10",
            subjectMemberId: "m2"
        )

        let shifted = try ScheduleShiftService.shiftWithChain(
            target: target,
            allTodos: [target, otherMember],
            offset: DateComponents(day: 1)
        )

        XCTAssertEqual(shifted.map(\.id), ["target"])
    }

    func test_soloMonthShiftsCancelWhenIntentIsNone() throws {
        let date = try XCTUnwrap(CivilDatePolicy.parse("2026-01-31"))
        let target = makeTodo(windowStart: "2026-01-31", windowEnd: "2026-01-31")
        let anchorDates = [target.id: date]

        let first = try XCTUnwrap(try ScheduleShiftService.shiftSolo(
            target: target,
            allTodos: [target],
            offset: DateComponents(month: 1),
            intent: .relative,
            anchorDates: anchorDates
        ).first)
        XCTAssertEqual(first.windowStart, "2026-02-28")

        let second = try XCTUnwrap(try ScheduleShiftService.shiftSolo(
            target: first,
            allTodos: [first],
            offset: DateComponents(month: -1),
            intent: .relative,
            anchorDates: anchorDates
        ).first)

        XCTAssertEqual(second.windowStart, "2026-01-31")
        XCTAssertEqual(second.shiftIntent, .relativeOffset(DateComponents()))
    }

    func test_targetRuleBaselineMatchesTheServer() throws {
        let anchor = try XCTUnwrap(CivilDatePolicy.parse("2016-06-15"))
        let rule = ScheduleRule(
            distance: DateComponents(year: 8),
            target: DateComponents(day: 10),
            windowDuration: .components(DateComponents(day: 14))
        )
        let target = makeTodo(
            windowStart: "2024-06-10",
            windowEnd: "2024-06-23",
            rule: rule,
            precision: .week
        )

        let shifted = try shiftChain(
            target,
            offset: DateComponents(month: 1),
            anchorDates: [target.id: anchor]
        )

        XCTAssertEqual(shifted.windowStart, "2024-07-10")
        XCTAssertEqual(shifted.windowEnd, "2024-07-23")
    }

    func test_baselineReadsTheAnchorInUTC() throws {
        let anchor = try XCTUnwrap(ISO8601DateFormatter().date(from: "2026-03-01T00:30:00Z"))
        let rule = ScheduleRule(distance: DateComponents(day: 0))
        let target = makeTodo(windowStart: "2026-03-01", windowEnd: "2026-03-01")

        let baseline = ScheduleShiftReplay.baselineWindow(anchor: anchor, rule: rule)
        let shifted = try shiftChain(
            target,
            offset: DateComponents(month: 1),
            anchorDates: [target.id: anchor]
        )

        XCTAssertEqual(baseline.windowStart, "2026-03-01")
        XCTAssertEqual(shifted.windowStart, "2026-04-01")
    }

    private func shiftChain(
        _ todo: Todo,
        offset: DateComponents,
        anchorDates: [String: Date]
    ) throws -> Todo {
        try XCTUnwrap(try ScheduleShiftService.shiftWithChain(
            target: todo,
            allTodos: [todo],
            offset: offset,
            anchorDates: anchorDates
        ).first)
    }

    private func makeTodo(
        id: String = "target",
        windowStart: String,
        windowEnd: String,
        subjectMemberId: String = "m1",
        rule: ScheduleRule? = nil,
        precision: Precision = .day
    ) -> Todo {
        Todo(
            id: id,
            guideId: "g1",
            subscriptionId: "sub-1",
            title: id,
            subjectKindOverride: .member,
            subjectMemberIdOverride: subjectMemberId,
            anchorRef: AnchorRef(ownerMemberId: subjectMemberId, kind: .birthDate),
            anchorOffset: nil,
            scheduleRule: rule ?? dayRule,
            shiftIntent: .unchanged,
            sortOrder: 1,
            windowStart: windowStart,
            windowEnd: windowEnd,
            precision: precision,
            dueAt: nil,
            memo: nil,
            status: .pending,
            completedAt: nil,
            taskType: nil,
            createdAt: nil
        )
    }
}
