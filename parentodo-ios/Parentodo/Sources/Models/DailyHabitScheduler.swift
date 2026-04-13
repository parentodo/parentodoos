import Foundation

// MARK: - Daily Habit Scheduler (Track 1)

/// Schedules push notifications for todos with taskType == .dailyRecurringHabit.
///
/// Hybrid scheduling strategy:
///   1. One repeating descriptor per habit — fires daily at user's preferred time (default 09:00).
///      When 3+ habits are active, the initial alerts are batched into a single notification.
///   2. Follow-up descriptors (+3 hours after initial, and 19:30) — generated only when
///      the habit has not yet been completed for the day (caller checks completion state).
///
/// Tone: warm, non-judgmental, encouraging.
enum DailyHabitScheduler {

    // MARK: - Configuration

    static let defaultAlertHour = 9          // 09:00
    static let defaultAlertMinute = 0
    static let followUpOffsetHours = 3       // initial + 3h
    static let eveningFollowUpHour = 19      // 19:30
    static let eveningFollowUpMinute = 30
    static let batchThreshold = 3            // batch when >= this many active habits

    // MARK: - Descriptor Kinds

    enum DescriptorKind: String, Sendable {
        case initial    // daily repeating alert
        case followUp3h // +3 hours
        case evening    // 19:30
        case batched    // combined initial for 3+ habits
    }

    // MARK: - Public API

    /// Generate a repeating daily descriptor for a single habit.
    ///
    /// - Parameters:
    ///   - todo: A todo with taskType == .dailyRecurringHabit.
    ///   - preferredHour: Hour component of user's preferred alert time (0–23, default 9).
    ///   - preferredMinute: Minute component (0–59, default 0).
    ///   - now: Current date for building the first trigger date.
    ///   - calendar: Calendar for date arithmetic.
    /// - Returns: A single repeating descriptor, or nil if taskType is wrong.
    static func initialDescriptor(
        for todo: Todo,
        preferredHour: Int = defaultAlertHour,
        preferredMinute: Int = defaultAlertMinute,
        now: Date,
        calendar: Calendar = .current
    ) -> NotificationDescriptor? {
        guard todo.taskType == .dailyRecurringHabit else { return nil }

        let triggerDate = nextOccurrence(
            hour: preferredHour,
            minute: preferredMinute,
            after: now,
            calendar: calendar
        )

        return NotificationDescriptor(
            identifier: "\(todo.id)_initial_daily",
            title: "Time for your daily habit",
            body: "Just a gentle reminder: \"\(todo.title)\" is waiting for you today. Small steps add up.",
            triggerDate: triggerDate,
            repeats: true,
            priority: .medium,
            categoryIdentifier: "dailyHabitCategory",
            userInfo: [
                "todoId": todo.id,
                "alertType": DescriptorKind.initial.rawValue,
                "taskType": TaskType.dailyRecurringHabit.rawValue
            ]
        )
    }

    /// Generate a batched initial descriptor for 3 or more active habits.
    ///
    /// Replaces individual initial descriptors when multiple habits are active.
    /// - Parameters:
    ///   - todos: All active daily-habit todos (must be >= batchThreshold).
    ///   - preferredHour: Preferred alert hour.
    ///   - preferredMinute: Preferred alert minute.
    ///   - now: Current date.
    ///   - calendar: Calendar for date arithmetic.
    /// - Returns: A single batched repeating descriptor, or nil if fewer than threshold.
    static func batchedInitialDescriptor(
        for todos: [Todo],
        preferredHour: Int = defaultAlertHour,
        preferredMinute: Int = defaultAlertMinute,
        now: Date,
        calendar: Calendar = .current
    ) -> NotificationDescriptor? {
        let habits = todos.filter { $0.taskType == .dailyRecurringHabit }
        guard habits.count >= batchThreshold else { return nil }

        let triggerDate = nextOccurrence(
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
            body: "You've got \(count) habits lined up for today. When you're ready, each one is a small win.",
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
    ///
    /// Returns up to two descriptors:
    ///   - +3 hours after the initial alert
    ///   - 19:30 evening reminder (only if initial + 3h < 19:30)
    ///
    /// - Parameters:
    ///   - todo: The uncompleted daily-habit todo.
    ///   - initialHour: Hour the initial alert fires (so +3h can be computed).
    ///   - initialMinute: Minute the initial alert fires.
    ///   - forDate: The calendar date these follow-ups apply to.
    ///   - now: Current date (used to skip past triggers).
    ///   - calendar: Calendar for date arithmetic.
    /// - Returns: Array of 0–2 follow-up descriptors.
    static func followUpDescriptors(
        for todo: Todo,
        initialHour: Int = defaultAlertHour,
        initialMinute: Int = defaultAlertMinute,
        forDate: Date,
        now: Date,
        calendar: Calendar = .current
    ) -> [NotificationDescriptor] {
        guard todo.taskType == .dailyRecurringHabit else { return [] }

        let dateFormatter = DateFormatter()
        dateFormatter.dateFormat = "yyyyMMdd"
        dateFormatter.timeZone = calendar.timeZone
        let dateKey = dateFormatter.string(from: forDate)

        var descriptors: [NotificationDescriptor] = []

        // +3h follow-up
        if let followUpTime = calendar.date(
            bySettingHour: initialHour + followUpOffsetHours,
            minute: initialMinute,
            second: 0,
            of: forDate
        ), followUpTime > now {
            descriptors.append(NotificationDescriptor(
                identifier: "\(todo.id)_followup3h_\(dateKey)",
                title: "Still time today: \(todo.title)",
                body: "No pressure — you still have time. Even a few minutes counts for building this habit.",
                triggerDate: followUpTime,
                repeats: false,
                priority: .medium,
                categoryIdentifier: "dailyHabitCategory",
                userInfo: [
                    "todoId": todo.id,
                    "alertType": DescriptorKind.followUp3h.rawValue,
                    "taskType": TaskType.dailyRecurringHabit.rawValue
                ]
            ))
        }

        // 19:30 evening reminder — only if initial+3h < 19:30
        let initialPlusThreeHour = initialHour + followUpOffsetHours
        let hasRoomForEvening = initialPlusThreeHour < eveningFollowUpHour ||
            (initialPlusThreeHour == eveningFollowUpHour && initialMinute < eveningFollowUpMinute)

        if hasRoomForEvening,
           let eveningTime = calendar.date(
               bySettingHour: eveningFollowUpHour,
               minute: eveningFollowUpMinute,
               second: 0,
               of: forDate
           ), eveningTime > now {
            descriptors.append(NotificationDescriptor(
                identifier: "\(todo.id)_evening_\(dateKey)",
                title: "Evening check-in: \(todo.title)",
                body: "The day's winding down. If you haven't done it yet, there's still a little time — you've got this.",
                triggerDate: eveningTime,
                repeats: false,
                priority: .medium,
                categoryIdentifier: "dailyHabitCategory",
                userInfo: [
                    "todoId": todo.id,
                    "alertType": DescriptorKind.evening.rawValue,
                    "taskType": TaskType.dailyRecurringHabit.rawValue
                ]
            ))
        }

        return descriptors
    }

    /// Compute initial descriptors for a set of todos, applying batching when appropriate.
    ///
    /// - If fewer than `batchThreshold` habits: returns individual initial descriptors.
    /// - If `batchThreshold` or more habits: returns a single batched descriptor.
    static func initialDescriptors(
        for todos: [Todo],
        preferredHour: Int = defaultAlertHour,
        preferredMinute: Int = defaultAlertMinute,
        now: Date,
        calendar: Calendar = .current
    ) -> [NotificationDescriptor] {
        let habits = todos.filter { $0.taskType == .dailyRecurringHabit }
        guard !habits.isEmpty else { return [] }

        if habits.count >= batchThreshold {
            return batchedInitialDescriptor(
                for: habits,
                preferredHour: preferredHour,
                preferredMinute: preferredMinute,
                now: now,
                calendar: calendar
            ).map { [$0] } ?? []
        } else {
            return habits.compactMap {
                initialDescriptor(
                    for: $0,
                    preferredHour: preferredHour,
                    preferredMinute: preferredMinute,
                    now: now,
                    calendar: calendar
                )
            }
        }
    }

    // MARK: - Helpers

    private static func nextOccurrence(
        hour: Int,
        minute: Int,
        after now: Date,
        calendar: Calendar
    ) -> Date {
        // Try today at the given time; if already past, use tomorrow
        if let todaySlot = calendar.date(bySettingHour: hour, minute: minute, second: 0, of: now),
           todaySlot > now {
            return todaySlot
        }
        // Fall back to tomorrow
        let tomorrow = calendar.date(byAdding: .day, value: 1, to: now) ?? now
        return calendar.date(bySettingHour: hour, minute: minute, second: 0, of: tomorrow) ?? tomorrow
    }
}
