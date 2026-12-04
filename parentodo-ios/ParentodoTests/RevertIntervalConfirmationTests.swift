import Foundation
import Testing
@testable import Parentodo

/// SR-097 (Q-12): a done → pending revert that leaves the Todo closer to its
/// predecessor than its minimum interval needs confirmation first. A revert that
/// keeps the interval goes through without one.
@Suite("Revert interval confirmation") @MainActor
struct RevertIntervalConfirmationTests {
    @Test("a revert that puts the Todo inside its minimum interval is reported as violated")
    func revertIntoViolationIsViolated() {
        let store = FamilyDataStore()
        let dose = doneDose(windowStart: "2026-05-05")
        store.todos = [previousDose(), dose]

        #expect(store.intervalStatus(for: dose) == .satisfied)
        let violation = store.intervalViolationAfterRevert(of: dose)
        #expect(violation?.previous.id == "dose-1")
        #expect(violation?.minimumInterval == DateComponents(day: 10))
    }

    @Test("a revert that keeps the minimum interval needs no confirmation")
    func revertKeepingIntervalIsSatisfied() {
        let store = FamilyDataStore()
        let dose = doneDose(windowStart: "2026-05-15")
        store.todos = [previousDose(), dose]

        #expect(store.intervalViolationAfterRevert(of: dose) == nil)
        #expect(store.revertIntervalPrompt(for: dose) == nil)
    }

    @Test("the revert dialog offers Cancel and Undo side by side")
    func revertDialogLayout() {
        let prompt = RevertIntervalPrompt(todoId: "dose-2", todoTitle: "B", previousTitle: "A", interval: "10 days")
        #expect(HomeDialog.revertIntervalViolation(prompt).modal(dismiss: {}, confirm: {}).layout == .horizontal)
    }

    @Test("the revert dialog names the previous Todo, the reverted Todo, the interval and the badge")
    func revertDialogNamesBothTodosAndInterval() throws {
        let store = FamilyDataStore(calendar: { Self.englishCalendar })
        let dose = doneDose(windowStart: "2026-05-05")
        store.todos = [previousDose(), dose]

        let prompt = try #require(store.revertIntervalPrompt(for: dose))

        #expect(prompt.todoId == "dose-2")
        #expect(prompt.previousTitle == "dose-1")
        #expect(prompt.todoTitle == "dose-2")
        #expect(prompt.interval == "10 days")
        #expect(prompt.message.contains("“dose-1”"))
        #expect(prompt.message.contains("“dose-2”"))
        #expect(prompt.message.contains("10 days"))
        #expect(prompt.message.contains(AppStrings.common("todo.interval.violated", defaultValue: "Interval conflict")))
    }

    @Test("a minimum interval reads in weeks, days and months")
    func minimumIntervalText() {
        let calendar = Self.englishCalendar
        #expect(MinimumIntervalText.format(DateComponents(weekOfYear: 2), calendar: calendar) == "2 weeks")
        #expect(MinimumIntervalText.format(DateComponents(day: 1), calendar: calendar) == "1 day")
        #expect(MinimumIntervalText.format(DateComponents(month: 6), calendar: calendar) == "6 months")
    }

    private static var englishCalendar: Calendar {
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = Locale(identifier: "en_US")
        return calendar
    }

    // MARK: - Fixtures

    /// Pending, starts 2026-05-01.
    private func previousDose() -> Todo {
        intervalTodo("dose-1", sortOrder: 1_000, windowStart: "2026-05-01", minInterval: nil)
    }

    /// Needs 10 days after dose-1. Done on 2026-05-20, so while done it keeps the interval.
    private func doneDose(windowStart: String) -> Todo {
        var todo = intervalTodo(
            "dose-2", sortOrder: 2_000, windowStart: windowStart, minInterval: DateComponents(day: 10)
        )
        todo.status = .done
        todo.completedAt = Date(timeIntervalSince1970: 1_779_235_200)
        todo.completedBy = "parent-1"
        todo.occurredOn = "2026-05-20"
        return todo
    }

    private func intervalTodo(_ id: String, sortOrder: Int, windowStart: String, minInterval: DateComponents?) -> Todo {
        Todo(
            id: id,
            guideId: "guide-1",
            subscriptionId: "subscription-1",
            title: id,
            scheduleRule: ScheduleRule(
                distance: DateComponents(day: sortOrder),
                minIntervalFromPrevious: minInterval
            ),
            sortOrder: sortOrder,
            windowStart: windowStart,
            windowEnd: windowStart,
            precision: .day,
            dueAt: nil,
            memo: nil,
            status: .pending,
            completedAt: nil,
            taskType: nil,
            createdAt: nil
        )
    }
}
