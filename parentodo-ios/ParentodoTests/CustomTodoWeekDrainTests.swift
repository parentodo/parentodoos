import Foundation
import Testing
@testable import Parentodo

@Suite("Custom Todo week drain across local midnight")
struct CustomTodoWeekDrainTests {
    private static func payload(_ kind: TodoDateSelection.Kind, today: String) -> TodoCustomTodoCreatePayload {
        TodoCustomTodoCreatePayload(
            title: "Pack school bag", memberIds: [], subjectKind: .family, guideId: nil,
            windowStart: "2026-11-15", windowEnd: "2026-11-21", precision: .week, dueAt: nil,
            actorMemberId: "parent-1", selection: TodoDateSelection(kind: kind),
            today: today, firstWeekday: 1
        )
    }

    private static func localInstant(day: Int, hour: Int, minute: Int) -> Date? {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .current
        return calendar.date(from: DateComponents(year: 2026, month: 11, day: day, hour: hour, minute: minute))
    }

    @Test("a week selection drained just after local midnight is sent with the day it was picked",
          arguments: [TodoDateSelection.Kind.thisWeek, .nextWeek])
    func weekDrainAfterMidnightKeepsPickedDay(kind: TodoDateSelection.Kind) throws {
        let drainedAt = try #require(Self.localInstant(day: 16, hour: 0, minute: 1))
        let sent = try #require(TodoRepository.stabilizedCustomTodoPayload(
            Self.payload(kind, today: "2026-11-15"), now: drainedAt
        ))
        #expect(sent.today == "2026-11-15")
        #expect(sent.selection?.kind == kind)
    }

    // SR-073 (Q-08): the name predates the decision. A late week drain is no longer rejected on
    // the device: it is sent as the picked week, pinned, and the server refuses it only once that
    // week has ended.
    @Test("a week selection drained two local days later is still rejected")
    func weekDrainTwoDaysLateIsRejected() throws {
        let drainedAt = try #require(Self.localInstant(day: 17, hour: 0, minute: 1))
        let sent = try #require(TodoRepository.stabilizedCustomTodoPayload(
            Self.payload(.thisWeek, today: "2026-11-15"), now: drainedAt
        ))
        #expect(sent.selection == nil)
        #expect(sent.windowStart == "2026-11-15")
        #expect(sent.windowEnd == "2026-11-21")
        #expect(sent.precision == .week)
        #expect(sent.today == "2026-11-17")
    }
}
