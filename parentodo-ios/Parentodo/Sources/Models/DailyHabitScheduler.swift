import Foundation

/// Schedules push notifications for todos with taskType == .dailyRecurringHabit.
enum DailyHabitScheduler {
    // MARK: - Configuration

    static let defaultAlertHour = 9
    static let defaultAlertMinute = 0
    static let followUpOffsetHours = 3
    static let eveningFollowUpHour = 19
    static let eveningFollowUpMinute = 30
    static let batchThreshold = 3

    static let threeHourFollowUpBody =
        "No pressure — you still have time. Even a few minutes counts for building this habit."
    static let eveningFollowUpBody =
        "The day's winding down. If you haven't done it yet, there's still a little time — " +
            "you've got this."

    // MARK: - Descriptor Kinds

    enum DescriptorKind: String, Sendable {
        case initial
        case followUp3h
        case evening
        case batched
    }

    // MARK: - Public API

    /// Generate a repeating daily descriptor for a single habit.
    static func initialDescriptor(
        for todo: Todo,
        preferredHour: Int = defaultAlertHour,
        preferredMinute: Int = defaultAlertMinute,
        now: Date,
        calendar: Calendar = .current
    ) -> NotificationDescriptor? {
        guard todo.taskType == .dailyRecurringHabit else {
            return nil
        }

        let triggerDate = Self.nextOccurrence(
            hour: preferredHour,
            minute: preferredMinute,
            after: now,
            calendar: calendar
        )
        return NotificationDescriptor(
            identifier: "\(todo.id)_initial_daily",
            title: "Time for your daily habit",
            body: "Just a gentle reminder: \"\(todo.title)\" is waiting for you today. " +
                "Small steps add up.",
            triggerDate: triggerDate,
            repeats: true,
            priority: .medium,
            categoryIdentifier: "dailyHabitCategory",
            userInfo: Self.habitUserInfo(
                todoId: todo.id,
                kind: .initial
            )
        )
    }

    /// Generate a batched initial descriptor for 3 or more active habits.
    static func batchedInitialDescriptor(
        for todos: [Todo],
        preferredHour: Int = defaultAlertHour,
        preferredMinute: Int = defaultAlertMinute,
        now: Date,
        calendar: Calendar = .current
    ) -> NotificationDescriptor? {
        let habits = todos.filter { $0.taskType == .dailyRecurringHabit }
        guard habits.count >= Self.batchThreshold else {
            return nil
        }

        let triggerDate = Self.nextOccurrence(
            hour: preferredHour,
            minute: preferredMinute,
            after: now,
            calendar: calendar
        )
        let count = habits.count
        let ids = habits.map(\.id).sorted().joined(separator: ",")
        let identifier = "batch_daily_habits_\(ids.hashValue)"
        return NotificationDescriptor(
            identifier: identifier,
            title: "Your \(count) daily habits are ready",
            body: "You've got \(count) habits lined up for today. " +
                "When you're ready, each one is a small win.",
            triggerDate: triggerDate,
            repeats: true,
            priority: .medium,
            categoryIdentifier: "dailyHabitCategory",
            userInfo: [
                "alertType": DescriptorKind.batched.rawValue,
                "taskType": TaskType.dailyRecurringHabit.rawValue,
                "habitCount": "\(count)"
            ]
        )
    }

    /// Generate follow-up descriptors for a specific day when the habit is not yet completed.
    static func followUpDescriptors(
        for todo: Todo,
        initialHour: Int = defaultAlertHour,
        initialMinute: Int = defaultAlertMinute,
        forDate: Date,
        now: Date,
        calendar: Calendar = .current
    ) -> [NotificationDescriptor] {
        guard todo.taskType == .dailyRecurringHabit else {
            return []
        }

        let request = DailyHabitFollowUpRequest(
            todo: todo,
            initialHour: initialHour,
            initialMinute: initialMinute,
            date: forDate,
            now: now,
            calendar: calendar
        )
        let context = DailyHabitFollowUpContext(
            request: request,
            dateKey: Self.dateKey(for: forDate, calendar: calendar)
        )
        return [
            Self.threeHourFollowUpDescriptor(for: context),
            Self.eveningFollowUpDescriptor(for: context)
        ].compactMap(\.self)
    }

    /// Compute initial descriptors for a set of todos, applying batching when appropriate.
    static func initialDescriptors(
        for todos: [Todo],
        preferredHour: Int = defaultAlertHour,
        preferredMinute: Int = defaultAlertMinute,
        now: Date,
        calendar: Calendar = .current
    ) -> [NotificationDescriptor] {
        let habits = todos.filter { $0.taskType == .dailyRecurringHabit }
        guard !habits.isEmpty else {
            return []
        }

        if habits.count >= Self.batchThreshold {
            return Self.batchedInitialDescriptor(
                for: habits,
                preferredHour: preferredHour,
                preferredMinute: preferredMinute,
                now: now,
                calendar: calendar
            ).map { [$0] } ?? []
        }

        return habits.compactMap {
            Self.initialDescriptor(
                for: $0,
                preferredHour: preferredHour,
                preferredMinute: preferredMinute,
                now: now,
                calendar: calendar
            )
        }
    }
}
