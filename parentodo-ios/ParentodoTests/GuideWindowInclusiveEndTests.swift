import Foundation
import Testing
@testable import Parentodo

@Suite("Guide window ends are inclusive")
struct GuideWindowInclusiveEndTests {
    private static let anchor = Date.fromISODateString("2027-03-01")!

    @Test("a component duration covers exactly that many days, last day included",
          arguments: [
              (DateComponents(day: 7), "2027-03-07"),
              (DateComponents(day: 14), "2027-03-14"),
              (DateComponents(month: 1), "2027-03-31"),
          ])
    func resolverEndsOnLastCoveredDay(duration: DateComponents, expectedEnd: String) {
        let rule = ScheduleRule(distance: DateComponents(), windowDuration: .components(duration))
        let window = ScheduleResolver.resolve(anchor: Self.anchor, rule: rule)
        #expect(window.windowStart == "2027-03-01")
        #expect(window.windowEnd == expectedEnd)
    }

    @Test("the shift replay baseline matches the resolver",
          arguments: [DateComponents(day: 7), DateComponents(day: 14), DateComponents(month: 1)])
    func replayMatchesResolver(duration: DateComponents) {
        let rule = ScheduleRule(distance: DateComponents(), windowDuration: .components(duration))
        let replay = ScheduleShiftReplay.baselineWindow(anchor: CivilDatePolicy.parse("2027-03-01")!, rule: rule)
        let resolved = ScheduleResolver.resolve(anchor: Self.anchor, rule: rule)
        #expect(replay.windowStart == resolved.windowStart)
        #expect(replay.windowEnd == resolved.windowEnd)
    }

    @Test("inclusive windows keep their period and month labels",
          arguments: [
              ("2027-03-14", Precision.period, "Mar 1, ~2 weeks"),
              ("2027-03-21", Precision.period, "Mar 1, ~3 weeks"),
              ("2027-03-05", Precision.period, "Mar 1, ~5 days"),
              ("2027-03-31", Precision.month, "March"),
          ])
    func formatterLabels(windowEnd: String, precision: Precision, label: String) {
        let text = WindowDisplayFormatter.format(
            windowStart: "2027-03-01", windowEnd: windowEnd, precision: precision,
            currentYear: 2027, locale: Locale(identifier: "en_US")
        )
        #expect(text == label)
    }

    @Test("a whole-month window shifted by a month still covers the whole month")
    func monthShiftKeepsMonthEnd() throws {
        let anchor = try #require(Date.fromISODateString("2027-02-01"))
        let rule = ScheduleRule(distance: DateComponents(), windowDuration: .components(DateComponents(month: 1)))
        let base = ScheduleResolver.resolve(anchor: anchor, rule: rule)
        let todo = Todo(
            id: "t1", guideId: "g", title: "t", scheduleRule: rule, sortOrder: 0,
            windowStart: base.windowStart, windowEnd: base.windowEnd, precision: base.precision, dueAt: nil,
            memo: nil, status: .pending, completedAt: nil, taskType: nil, createdAt: nil
        )
        let shifted = try #require(
            try ScheduleShiftService.shiftSolo(target: todo, allTodos: [todo], offset: DateComponents(month: 1)).first
        )
        #expect(shifted.windowStart == "2027-03-01")
        #expect(shifted.windowEnd == "2027-03-31")
        let resolved = ScheduleResolver.resolveWindow(todo: shifted, anchor: anchor)
        #expect(resolved.window.windowStart == "2027-03-01")
        #expect(resolved.window.windowEnd == "2027-03-31")
    }

    @Test("inclusive end shifts agree with the server, including the clamp to the shifted start")
    func inclusiveEndShiftParity() throws {
        let calendar = CivilDatePolicy.calendar
        let end = try #require(CivilDatePolicy.parse("2027-03-31"))
        let start = try #require(CivilDatePolicy.parse("2027-02-01"))
        let back = DateComponents(month: -1).applyingAsSingleTodoOffset(toWindowEnd: end, shiftedStart: start, calendar: calendar)
        #expect(back.map(CivilDatePolicy.format) == "2027-02-28")
        let singleDay = try #require(CivilDatePolicy.parse("2027-01-31"))
        let shiftedStart = try #require(CivilDatePolicy.parse("2027-02-28"))
        let clamped = DateComponents(month: 1).applyingAsSingleTodoOffset(toWindowEnd: singleDay, shiftedStart: shiftedStart, calendar: calendar)
        #expect(clamped.map(CivilDatePolicy.format) == "2027-02-28")
    }
}
