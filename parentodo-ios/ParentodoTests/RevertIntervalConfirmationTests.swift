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
        #expect(store.intervalStatusAfterRevert(of: dose) == .violated)
    }

    @Test("a revert that keeps the minimum interval needs no confirmation")
    func revertKeepingIntervalIsSatisfied() {
        let store = FamilyDataStore()
        let dose = doneDose(windowStart: "2026-05-15")
        store.todos = [previousDose(), dose]

        #expect(store.intervalStatusAfterRevert(of: dose) == .satisfied)
    }

    @Test("the revert dialog offers Cancel and Undo side by side")
    func revertDialogLayout() {
        #expect(HomeDialog.revertIntervalViolation.modal(dismiss: {}, confirm: {}).layout == .horizontal)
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
