import Testing
import Foundation
@testable import Parentodo

enum ScheduleEditTestWaitFailure: Error, CustomStringConvertible {
    case timeout(String)
    case cancelled(String)
    case invalidDate(String)

    var description: String {
        switch self {
        case .timeout(let operation):
            return "Timed out waiting for \(operation) to complete."
        case .cancelled(let operation):
            return "Cancelled while waiting for \(operation) to complete."
        case .invalidDate(let date):
            return "Could not construct date fixture \(date)."
        }
    }
}

    // MARK: - Helpers

    @MainActor
func makeVM(
        guideId: String? = "guide-1",
        windowStart: String = "2026-06-01",
        windowEnd: String = "2026-06-07",
        today: String = "2026-06-01"
    ) -> ScheduleEditViewModel {
        let todo = makeScheduleEditTodo(guideId: guideId, windowStart: windowStart, windowEnd: windowEnd)
        let store = FamilyDataStore()
        store.todos = [todo]
        return ScheduleEditViewModel(todo: todo, store: store, now: fixedNow(today))
    }

/// Pins the schedule date policy to a civil date so fixtures never age out.
func fixedNow(_ isoDate: String = "2026-06-01") -> () -> Date {
        let date = Date.fromISODateString(isoDate) ?? Date(timeIntervalSince1970: 0)
        return { date }
    }

func makeScheduleEditTodo(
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

func localizedDirection(forward: Bool) -> String {
        AppStrings.common(forward ? "schedule.shift.direction.forward" : "schedule.shift.direction.backward",
            defaultValue: forward ? "later" : "earlier"
        )
    }

func localizedPeriod(days absDays: Int) -> String {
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

func localizedShiftConfirmText(title: String, period: String, direction: String) -> String {
        String(
            format: AppStrings.guides("schedule.shift.confirm",
                defaultValue: "\"%@\" will move %@ %@.\nMove following todos too?"
            ),
            title,
            period,
            direction
        )
    }

    @MainActor
func seedActor(in store: FamilyDataStore) {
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
func waitForRepositoryCompletion(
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

func makeDate(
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
