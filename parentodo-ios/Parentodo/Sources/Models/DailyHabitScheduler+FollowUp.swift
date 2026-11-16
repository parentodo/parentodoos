import Foundation

// MARK: - Daily Habit Follow-Up Context

struct DailyHabitFollowUpRequest {
    let todo: Todo
    let initialHour: Int
    let initialMinute: Int
    let date: Date
    let now: Date
    let calendar: Calendar
}

struct DailyHabitFollowUpContext {
    let request: DailyHabitFollowUpRequest
    let dateKey: String
}

extension DailyHabitScheduler {
    static func threeHourFollowUpDescriptor(
        for context: DailyHabitFollowUpContext
    ) -> NotificationDescriptor? {
        let request = context.request
        guard let triggerDate = request.calendar.date(
            bySettingHour: request.initialHour + Self.followUpOffsetHours,
            minute: request.initialMinute,
            second: 0,
            of: request.date
        ),
        triggerDate > request.now else {
            return nil
        }

        return NotificationDescriptor(
            identifier: "\(request.todo.id)_followup3h_\(context.dateKey)",
            title: String(
                localized: "notification.daily_habit.follow_up_3h.title",
                defaultValue: "Still time today: \(request.todo.title)",
                table: "Todos",
                bundle: NotificationText.bundle
            ),
            body: Self.threeHourFollowUpBody,
            triggerDate: triggerDate,
            cadence: .once,
            priority: .medium,
            categoryIdentifier: "dailyHabitCategory",
            userInfo: Self.habitUserInfo(
                todoId: request.todo.id,
                kind: .followUp3h
            )
        )
    }

    static func eveningFollowUpDescriptor(
        for context: DailyHabitFollowUpContext
    ) -> NotificationDescriptor? {
        let request = context.request
        guard Self.hasRoomForEvening(
            initialHour: request.initialHour,
            initialMinute: request.initialMinute
        ),
        let triggerDate = request.calendar.date(
            bySettingHour: Self.eveningFollowUpHour,
            minute: Self.eveningFollowUpMinute,
            second: 0,
            of: request.date
        ),
        triggerDate > request.now else {
            return nil
        }

        return NotificationDescriptor(
            identifier: "\(request.todo.id)_evening_\(context.dateKey)",
            title: String(
                localized: "notification.daily_habit.evening.title",
                defaultValue: "Evening check-in: \(request.todo.title)",
                table: "Todos",
                bundle: NotificationText.bundle
            ),
            body: Self.eveningFollowUpBody,
            triggerDate: triggerDate,
            cadence: .once,
            priority: .medium,
            categoryIdentifier: "dailyHabitCategory",
            userInfo: Self.habitUserInfo(
                todoId: request.todo.id,
                kind: .evening
            )
        )
    }

    static func dateKey(for date: Date, calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyyMMdd"
        formatter.timeZone = calendar.timeZone
        return formatter.string(from: date)
    }

    static func hasRoomForEvening(
        initialHour: Int,
        initialMinute: Int
    ) -> Bool {
        let threeHourFollowUpHour = initialHour + Self.followUpOffsetHours
        return threeHourFollowUpHour < Self.eveningFollowUpHour ||
            (threeHourFollowUpHour == Self.eveningFollowUpHour &&
                initialMinute < Self.eveningFollowUpMinute)
    }

    static func habitUserInfo(
        todoId: String,
        kind: DescriptorKind
    ) -> [String: String] {
        [
            "todoId": todoId,
            "alertType": kind.rawValue,
            "taskType": TaskType.dailyRecurringHabit.rawValue
        ]
    }

    static func nextOccurrence(
        hour: Int,
        minute: Int,
        after now: Date,
        calendar: Calendar
    ) -> Date {
        if let todaySlot = calendar.date(
            bySettingHour: hour,
            minute: minute,
            second: 0,
            of: now
        ),
        todaySlot > now {
            return todaySlot
        }

        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) ?? now
        return calendar.date(
            bySettingHour: hour,
            minute: minute,
            second: 0,
            of: tomorrow
        ) ?? tomorrow
    }
}
