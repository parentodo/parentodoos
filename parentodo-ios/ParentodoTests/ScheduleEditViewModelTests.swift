import Testing
import Foundation
@testable import Parentodo

@Suite("ScheduleEditViewModel")
struct ScheduleEditViewModelTests {
    // MARK: - Helpers

    @MainActor
    private func makeVM(
        guideId: String? = "guide-1",
        windowStart: String = "2026-06-01",
        windowEnd: String = "2026-06-07"
    ) -> ScheduleEditViewModel {
        let todo = makeTodo(guideId: guideId, windowStart: windowStart, windowEnd: windowEnd)
        let store = FamilyDataStore()
        store.todos = [todo]
        return ScheduleEditViewModel(todo: todo, store: store)
    }

    private func makeTodo(
        guideId: String? = "guide-1",
        subscriptionId: String? = "sub-1",
        id: String = "todo-1",
        windowStart: String = "2026-06-01",
        windowEnd: String = "2026-06-07",
        sortOrder: Int = 1,
        minIntervalFromPrevious: DateComponents? = nil,
        taskType: TaskType? = nil
    ) -> Todo {
        Todo(
            id: id,
            guideId: guideId,
            subscriptionId: guideId == nil ? nil : subscriptionId,
            title: "예방접종",
            scheduleRule: guideId == nil ? nil : ScheduleRule(
                distance: DateComponents(day: sortOrder),
                minIntervalFromPrevious: minIntervalFromPrevious
            ),
            sortOrder: sortOrder,
            windowStart: windowStart,
            windowEnd: windowEnd,
            precision: .week,
            dueAt: nil,
            memo: nil,
            status: .pending,
            completedAt: nil,
            taskType: taskType,
            createdAt: nil
        )
    }

    private func localizedDirection(forward: Bool) -> String {
        AppStrings.common(forward ? "schedule.shift.direction.forward" : "schedule.shift.direction.backward",
            defaultValue: forward ? "later" : "earlier"
        )
    }

    private func localizedPeriod(days absDays: Int) -> String {
        if absDays == 0 { return "" }
        if absDays < 7 {
            let key = absDays == 1 ? "schedule.period.day" : "schedule.period.days"
            let fallback = absDays == 1 ? "%d day" : "%d days"
            return String(format: AppStrings.common(key, defaultValue: fallback), absDays)
        }

        let weeks = absDays / 7
        let remainDays = absDays % 7
        let weekKey = weeks == 1 ? "schedule.period.week" : "schedule.period.weeks"
        let weekFallback = weeks == 1 ? "%d week" : "%d weeks"
        let weekText = String(format: AppStrings.common(weekKey, defaultValue: weekFallback), weeks)

        guard remainDays > 0 else { return weekText }

        let dayKey = remainDays == 1 ? "schedule.period.day" : "schedule.period.days"
        let dayFallback = remainDays == 1 ? "%d day" : "%d days"
        let dayText = String(format: AppStrings.common(dayKey, defaultValue: dayFallback), remainDays)
        return "\(weekText) \(dayText)"
    }

    private func localizedShiftConfirmText(title: String, period: String, direction: String) -> String {
        String(
            format: AppStrings.guides("schedule.shift.confirm",
                defaultValue: "\"%@\" will move %@ %@.\nMove following todos too?"
            ),
            title,
            period,
            direction
        )
    }

    // MARK: - Initial State

    // MARK: - isGuideTodo

    // MARK: - Stepper Adjustments

    // MARK: - resetShift

    // MARK: - Date Formatting

    // MARK: - deltaDescription

    @Test("deltaDescription for days")
    @MainActor func deltaDescriptionDays() {
        let vm = makeVM()
        vm.adjustDays(3)
        #expect(vm.deltaDescription.contains(localizedPeriod(days: 3)))
        #expect(vm.deltaDescription.contains(localizedDirection(forward: true)))
    }

    @Test("deltaDescription for negative days")
    @MainActor func deltaDescriptionNegativeDays() {
        let vm = makeVM()
        vm.adjustDays(-2)
        #expect(vm.deltaDescription.contains(localizedPeriod(days: 2)))
        #expect(vm.deltaDescription.contains(localizedDirection(forward: false)))
    }

    @Test("deltaDescription for 1 day uses localized singular day")
    @MainActor func deltaDescriptionOneDay() {
        let vm = makeVM()
        vm.adjustDays(1)
        #expect(vm.deltaDescription.contains(localizedPeriod(days: 1)))
    }

    @Test("deltaDescription for weeks")
    @MainActor func deltaDescriptionWeeks() {
        let vm = makeVM()
        vm.adjustWeeks(2)
        #expect(vm.deltaDescription.contains(localizedPeriod(days: 14)))
    }

    @Test("deltaDescription for weeks + days")
    @MainActor func deltaDescriptionWeeksAndDays() {
        let vm = makeVM()
        vm.adjustWeeks(1)
        vm.adjustDays(3)
        #expect(vm.deltaDescription.contains(localizedPeriod(days: 10)))
    }

    @Test("deltaDescription empty when no changes")
    @MainActor func deltaDescriptionEmpty() {
        let vm = makeVM()
        #expect(vm.deltaDescription == "")
    }

    // MARK: - shiftPeriodText / shiftDirectionText

    // MARK: - openDatePicker

    // MARK: - confirmDateSelection

    // MARK: - shiftConfirmText

    @Test("shiftConfirmText includes todo title and direction")
    @MainActor func shiftConfirmText() {
        let vm = makeVM()
        vm.adjustDays(7)
        let text = vm.shiftConfirmText
        #expect(text.contains("예방접종"))
        #expect(text.contains(localizedDirection(forward: true)))
        #expect(text == localizedShiftConfirmText(
            title: "예방접종",
            period: localizedPeriod(days: 7),
            direction: localizedDirection(forward: true)
        ))
    }

    // MARK: - Localized Confirmation Template

    @Test("shiftConfirmText uses localized confirmation template")
    @MainActor func localizedConfirmTemplate() {
        let vm = makeVM()
        vm.adjustDays(1)
        #expect(vm.shiftConfirmText == localizedShiftConfirmText(
            title: "예방접종",
            period: localizedPeriod(days: 1),
            direction: localizedDirection(forward: true)
        ))
    }

    // MARK: - Live Snapshot Regression (Critical #2 — stale Todo double-shift)

    @MainActor
    private func seedActor(in store: FamilyDataStore) {
        store.familyId = "fam-1"
        store.currentUserId = "user-1"
        store.members = [
            FamilyMemberInfo(
                id: "parent-1",
                name: "Parent",
                role: "parent",
                gender: "female",
                isBorn: true,
                birthDate: nil,
                userId: "user-1"
            )
        ]
    }

    @MainActor
    private func waitForRepositoryCompletion(
        _ operation: String,
        timeout: Int,
        condition: @escaping @MainActor () -> Bool
    ) async throws {
        let clock = ContinuousClock()
        let deadline = clock.now.advanced(by: .seconds(timeout))
        while clock.now < deadline {
            do {
                try Task.checkCancellation()
            } catch {
                throw ScheduleEditTestWaitFailure.cancelled(operation)
            }
            if condition() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        throw ScheduleEditTestWaitFailure.timeout(operation)
    }

    private func makeDate(
        year: Int,
        month: Int,
        day: Int,
        hour: Int,
        minute: Int = 0
    ) throws -> Date {
        var components = DateComponents()
        components.year = year
        components.month = month
        components.day = day
        components.hour = hour
        components.minute = minute
        guard let date = ScheduleResolver.gregorianCalendar.date(from: components) else {
            throw ScheduleEditTestWaitFailure.invalidDate("\(year)-\(month)-\(day)")
        }
        return date
    }

}
