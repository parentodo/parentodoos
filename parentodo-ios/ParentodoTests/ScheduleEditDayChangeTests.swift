import Foundation
import Observation
import Testing
@testable import Parentodo

@Suite("ScheduleEditViewModel — an open sheet follows the device day")
@MainActor
struct ScheduleEditDayChangeTests {
    private final class Clock: @unchecked Sendable {
        var day = "2026-06-01"
        var now: Date { Date.fromISODateString(day) ?? Date(timeIntervalSince1970: 0) }
    }

    private final class Flag: @unchecked Sendable {
        var raised = false
    }

    @Test("past midnight, the day step back that landed on today is disabled and the arrow redraws")
    func dayChangeDisablesEarlierArrow() {
        let clock = Clock()
        let todo = makeScheduleEditTodo(windowStart: "2026-05-27", windowEnd: "2026-06-02")
        let store = FamilyDataStore()
        store.todos = [todo]
        let vm = ScheduleEditViewModel(todo: todo, store: store, now: { clock.now })
        #expect(vm.canStep(.day, by: -1))

        let redraw = Flag()
        withObservationTracking {
            _ = vm.canStep(.day, by: -1)
        } onChange: {
            redraw.raised = true
        }
        clock.day = "2026-06-02"
        vm.civilDayMayHaveChanged()

        #expect(redraw.raised, "a view reading the arrow must be invalidated")
        #expect(!vm.canStep(.day, by: -1), "one day back would now end yesterday")
    }

    @Test("the sheet listens to the notifications the store regroups Home on")
    func notificationsMatchHome() {
        #expect(Set(FamilyDataStore.timeEnvironmentChanges) == [
            .NSSystemTimeZoneDidChange, .NSCalendarDayChanged, .NSSystemClockDidChange
        ])
    }
}
