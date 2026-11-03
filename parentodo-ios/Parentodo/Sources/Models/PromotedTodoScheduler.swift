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

        let formatter = DateFormatter()
        formatter.locale = Locale(identifier: "en_US_POSIX")
        formatter.calendar = Calendar(identifier: .gregorian)
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.isLenient = false
        guard let fire = fireDate(
            for: todo, after: promotion.timestamp, calendar: calendar, formatter: formatter
        ) else {
            return []
        }
        return [NotificationDescriptor(
            identifier: "\(todo.id)_promoted_\(formatter.string(from: fire))",
            title: todo.title,
            body: "Take a moment to review this todo.",
            triggerDate: fire,
            repeats: false,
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
        calendar: Calendar,
        formatter: DateFormatter
    ) -> Date? {
        guard let start = formatter.date(from: todo.windowStart),
              formatter.string(from: start) == todo.windowStart,
              let end = formatter.date(from: todo.windowEnd),
              formatter.string(from: end) == todo.windowEnd,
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
