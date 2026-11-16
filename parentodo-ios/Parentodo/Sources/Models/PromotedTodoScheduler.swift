import Foundation

enum PromotedTodoScheduler {
    static let categoryIdentifier = "promotedIndividualCategory"

    static func schedule(
        for todo: Todo,
        promotion: PromotionResult,
        calendar: Calendar = .current
    ) -> [NotificationDescriptor] {
        guard todo.status.isActive,
              let taskType = todo.taskType,
              [.preEventCountdown, .trueFuzzyWindow, .calendarMonthAnchor].contains(taskType),
              promotion.todoId == todo.id,
              promotion.trigger == PromotionTrigger.auto,
              promotion.fromTrack == .track2Briefing,
              promotion.toTrack == .track1Individual else { return [] }

        guard let fire = fireDate(
            for: todo, after: promotion.timestamp, calendar: calendar
        ) else {
            return []
        }
        return [NotificationDescriptor(
            identifier: "\(todo.id)_promoted_\(NotificationCivilDate.key(for: fire, timeZone: calendar.timeZone))",
            title: todo.title,
            body: String(
                localized: "notification.promoted.body",
                defaultValue: "Take a moment to review this todo.",
                table: "Todos",
                bundle: NotificationText.bundle
            ),
            triggerDate: fire,
            cadence: .once,
            priority: .high,
            categoryIdentifier: categoryIdentifier,
            userInfo: [
                "todoId": todo.id,
                "track": ReminderTrack.track1Individual.rawValue,
                "alertType": "promoted",
                "taskType": taskType.rawValue
            ]
        )]
    }

    private static func fireDate(
        for todo: Todo,
        after now: Date,
        calendar: Calendar
    ) -> Date? {
        guard let start = NotificationCivilDate.parse(todo.windowStart, timeZone: calendar.timeZone),
              let end = NotificationCivilDate.parse(todo.windowEnd, timeZone: calendar.timeZone),
              start <= end,
              let lastDay = calendar.date(byAdding: .day, value: 1, to: end),
              let firstFire = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: start),
              let lastFire = calendar.date(bySettingHour: 9, minute: 0, second: 0, of: lastDay),
              let nextFire = calendar.nextDate(
                  after: now,
                  matching: DateComponents(hour: 9, minute: 0, second: 0),
                  matchingPolicy: .nextTime
              ) else { return nil }
        let fire = max(firstFire, nextFire)
        return fire <= lastFire ? fire : nil
    }
}
