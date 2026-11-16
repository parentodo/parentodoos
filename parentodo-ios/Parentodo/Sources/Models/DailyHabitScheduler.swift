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
            title: Self.initialTitle,
            body: Self.initialBody(habitTitle: todo.title),
            triggerDate: triggerDate,
            cadence: .daily,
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
        let identifier = "batch_daily_habits"
        return NotificationDescriptor(
            identifier: identifier,
            title: Self.batchedTitle(count: count),
            body: Self.batchedBody(count: count),
            triggerDate: triggerDate,
            cadence: .daily,
            priority: .medium,
            categoryIdentifier: "dailyHabitBatchCategory",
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

// MARK: - Notification Text

extension DailyHabitScheduler {
    static var initialTitle: String {
        String(
            localized: "notification.daily_habit.initial.title",
            defaultValue: "Time for your daily habit",
            table: "Todos",
            bundle: NotificationText.bundle
        )
    }

    static func initialBody(habitTitle: String) -> String {
        String(
            localized: "notification.daily_habit.initial.body",
            defaultValue: "Just a gentle reminder: \"\(habitTitle)\" is waiting for you today. Small steps add up.",
            table: "Todos",
            bundle: NotificationText.bundle
        )
    }

    static func batchedTitle(count: Int) -> String {
        String(
            localized: "notification.daily_habit.batch.title",
            defaultValue: "Your \(count) daily habits are ready",
            table: "Todos",
            bundle: NotificationText.bundle
        )
    }

    static func batchedBody(count: Int) -> String {
        String(
            localized: "notification.daily_habit.batch.body",
            defaultValue: "You've got \(count) habits lined up for today. When you're ready, each one is a small win.",
            table: "Todos",
            bundle: NotificationText.bundle
        )
    }

    static var threeHourFollowUpBody: String {
        String(
            localized: "notification.daily_habit.follow_up_3h.body",
            defaultValue: "No pressure — you still have time. Even a few minutes counts for building this habit.",
            table: "Todos",
            bundle: NotificationText.bundle
        )
    }

    static var eveningFollowUpBody: String {
        String(
            localized: "notification.daily_habit.evening.body",
            defaultValue: """
                The day's winding down. If you haven't done it yet, \
                there's still a little time — you've got this.
                """,
            table: "Todos",
            bundle: NotificationText.bundle
        )
    }
}
