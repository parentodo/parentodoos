import Foundation
import Testing
@testable import Parentodo

@Suite("Todo capture spec mapping")
struct TodoCaptureSpecMappingTests {
    private var calendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar
    }

    private func date(_ year: Int, _ month: Int, _ day: Int) -> Date {
        calendar.date(from: DateComponents(year: year, month: month, day: day, hour: 12)) ?? Date()
    }

    @Test("a relative month spec keeps the portion")
    func relativeMonthKeepsPortion() {
        let plan = TodoCaptureSpecMapping.plan(
            from: TodoCaptureSpec(title: "병원 예약", scope: .relativeMonth(offset: 1, portion: .early)),
            today: date(2026, 11, 8),
            calendar: calendar
        )

        #expect(plan?.title == "병원 예약")
        guard case let .month(year, month, portion)? = plan?.scope else {
            Issue.record("expected a month scope")
            return
        }
        #expect(year == 2026)
        #expect(month == 12)
        #expect(portion == .early)
    }

    @Test("a last month offset moves back one month")
    func lastMonthOffsetMovesBack() {
        let plan = TodoCaptureSpecMapping.plan(
            from: TodoCaptureSpec(title: "청소", scope: .relativeMonth(offset: -1, portion: .late)),
            today: date(2026, 11, 8),
            calendar: calendar
        )

        guard case let .month(year, month, portion)? = plan?.scope else {
            Issue.record("expected a month scope")
            return
        }
        #expect(year == 2026)
        #expect(month == 10)
        #expect(portion == .late)
    }

    @Test("a named month without a year uses the current year when it has not passed")
    func namedMonthUsesCurrentYearWhenNotPast() {
        let plan = TodoCaptureSpecMapping.plan(
            from: TodoCaptureSpec(title: "예방접종", scope: .namedMonth(year: nil, month: 12, portion: .all)),
            today: date(2026, 11, 8),
            calendar: calendar
        )

        guard case let .month(year, month, _)? = plan?.scope else {
            Issue.record("expected a month scope")
            return
        }
        #expect(year == 2026)
        #expect(month == 12)
    }

    @Test("a named month without a year is rejected when it has already passed")
    func namedMonthPastWithoutYearIsRejected() {
        let plan = TodoCaptureSpecMapping.plan(
            from: TodoCaptureSpec(title: "김장", scope: .namedMonth(year: nil, month: 10, portion: .early)),
            today: date(2026, 11, 8),
            calendar: calendar
        )

        #expect(plan == nil)
    }

    @Test("a named month keeps an explicit year")
    func namedMonthKeepsExplicitYear() {
        let plan = TodoCaptureSpecMapping.plan(
            from: TodoCaptureSpec(title: "회의", scope: .namedMonth(year: 2027, month: 1, portion: .mid)),
            today: date(2026, 11, 8),
            calendar: calendar
        )

        guard case let .month(year, month, portion)? = plan?.scope else {
            Issue.record("expected a month scope")
            return
        }
        #expect(year == 2027)
        #expect(month == 1)
        #expect(portion == .mid)
    }

    @Test("a week spec keeps its kind")
    func weekSpecKeepsKind() {
        let plan = TodoCaptureSpecMapping.plan(
            from: TodoCaptureSpec(title: "장보기", scope: .week(kind: .nextWeek)),
            today: date(2026, 11, 8),
            calendar: calendar
        )

        guard case let .week(kind)? = plan?.scope else {
            Issue.record("expected a week scope")
            return
        }
        #expect(kind == .nextWeek)
    }

    @Test("an empty title or a missing scope is rejected")
    func emptyTitleOrMissingScopeIsRejected() {
        let today = date(2026, 11, 8)

        #expect(TodoCaptureSpecMapping.plan(
            from: TodoCaptureSpec(title: "   ", scope: .week(kind: .thisWeek)),
            today: today,
            calendar: calendar
        ) == nil)
        #expect(TodoCaptureSpecMapping.plan(
            from: TodoCaptureSpec(title: "장보기", scope: nil),
            today: today,
            calendar: calendar
        ) == nil)
    }

    @Test("model strings map onto the supported shapes only")
    func modelStringsMapOntoSupportedShapes() {
        #expect(TodoCaptureSpec.scope(from: .init(
            kind: "relativeMonth", monthOffset: 1, month: 0, year: 0, portion: "mid"
        ), weekOffset: 0) == .relativeMonth(offset: 1, portion: .mid))
        #expect(TodoCaptureSpec.scope(from: .init(
            kind: "namedMonth", monthOffset: 0, month: 13, year: 0, portion: "all"
        ), weekOffset: 0) == nil)
        #expect(TodoCaptureSpec.scope(from: .init(
            kind: "none", monthOffset: 0, month: 0, year: 0, portion: "all"
        ), weekOffset: 0) == nil)
        #expect(TodoCaptureSpec.scope(from: .init(
            kind: "week", monthOffset: 0, month: 0, year: 0, portion: "all"
        ), weekOffset: 1) == .week(kind: .nextWeek))
    }

    @Test("a week capture resolves its window from the supplied today")
    func weekCaptureUsesSuppliedToday() {
        var mondayFirst = calendar
        mondayFirst.firstWeekday = 2
        let today = date(2030, 1, 9)
        let thisWeek = FuzzyTodoCapturePlan.request(
            for: FuzzyTodoCapturePlan(title: "Pack school bag", scope: .week(kind: .thisWeek)),
            today: today, calendar: mondayFirst
        )
        let nextWeek = FuzzyTodoCapturePlan.request(
            for: FuzzyTodoCapturePlan(title: "Pack school bag", scope: .week(kind: .nextWeek)),
            today: today, calendar: mondayFirst
        )
        #expect(thisWeek.today == "2030-01-09")
        #expect(thisWeek.windowStart == "2030-01-07")
        #expect(thisWeek.windowEnd == "2030-01-13")
        #expect(nextWeek.windowStart == "2030-01-14")
        #expect(nextWeek.windowEnd == "2030-01-20")
    }
}
