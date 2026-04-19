import Foundation

// MARK: - Briefing Display Config

/// Display configuration for briefing notification content (preview count, locale).
/// Distinct from BriefingConfig (window schedule config) in BriefingConfig.swift.
struct BriefingDisplayConfig: Sendable {
    /// Maximum number of todo items to preview in a push notification body.
    let maxPreviewItems: Int
    /// Locale for notification strings.
    let locale: Locale

    static let `default` = Self(maxPreviewItems: 3, locale: .current)
}

// MARK: - Briefing Content

/// Content for a single briefing notification slot.
struct BriefingContent: Sendable {
    let window: BriefingWindow
    let title: String
    let body: String
    /// Empty briefing — nil means suppressed (no pending todos).
    /// Congratulatory — if all todos in the window are done.
    enum Kind: Sendable { case regular, congratulatory }
    let kind: Kind
}

// MARK: - Briefing Scheduler

/// Schedules Track 2 (briefing) notifications.
/// Pure model — Foundation only.
enum BriefingScheduler {

    // MARK: Window Assignment

    /// Assign a briefing window to a todo based on its windowStart/windowEnd vs today.
    /// Returns nil if the todo does not fall in any of the three windows.
    static func assignBriefingWindow(todo: Todo, today: Date) -> BriefingWindow? {
        guard let startDate = Self.date(from: todo.windowStart),
              let endDate = Self.date(from: todo.windowEnd) else {
            return nil
        }

        let calendar = Calendar.current
        let todayStart = calendar.startOfDay(for: today)

        // .today: window contains today
        if startDate <= todayStart && todayStart <= endDate {
            return .today
        }

        // This week: Mon–Sun of the current week
        let (thisMonday, thisSunday) = Self.weekBounds(for: today, calendar: calendar)
        if rangesOverlap(start: startDate, end: endDate, windowStart: thisMonday, windowEnd: thisSunday) {
            return .thisWeek
        }

        // Next week: Mon–Sun of next week
        guard let nextMonday = calendar.date(byAdding: .day, value: 7, to: thisMonday),
              let nextSunday = calendar.date(byAdding: .day, value: 6, to: nextMonday) else {
            return nil
        }
        if rangesOverlap(start: startDate, end: endDate, windowStart: nextMonday, windowEnd: nextSunday) {
            return .nextWeek
        }

        // Within a month: overlaps with the 30-day horizon from today,
        // but not already caught by today/thisWeek/nextWeek above.
        guard let thirtyDaysOut = calendar.date(byAdding: .day, value: 30, to: todayStart) else {
            return nil
        }
        if rangesOverlap(start: startDate, end: endDate, windowStart: todayStart, windowEnd: thirtyDaysOut) {
            return .withinAMonth
        }

        return nil
    }

    // MARK: Progressive Exposure

    /// Returns exposure dates for a todo based on its window duration.
    /// ≤7 days → 1 exposure (start); ≤14 days → 2 (start + end); ≥21 days → 3 (start + middle + end).
    static func exposureDates(todo: Todo) -> [Date] {
        guard let startDate = Self.date(from: todo.windowStart),
              let endDate = Self.date(from: todo.windowEnd) else {
            return []
        }
        let duration = Calendar.current.dateComponents([.day], from: startDate, to: endDate).day ?? 0

        if duration <= 7 {
            return [startDate]
        } else if duration <= 14 {
            return [startDate, endDate]
        } else {
            // ≥21 days: start + middle + end
            let midOffset = duration / 2
            let middle = Calendar.current.date(byAdding: .day, value: midOffset, to: startDate) ?? startDate
            return [startDate, middle, endDate]
        }
    }

    /// Returns true if today is one of the exposure dates for this todo.
    static func shouldExpose(todo: Todo, today: Date) -> Bool {
        let calendar = Calendar.current
        let todayStart = calendar.startOfDay(for: today)
        return exposureDates(todo: todo).contains { calendar.startOfDay(for: $0) == todayStart }
    }

    // MARK: Notification Descriptors

    /// Produces repeating notification descriptors for the 3 fixed briefing slots.
    /// Returns nil for a slot if no pending todos exist in that window.
    /// Returns a congratulatory descriptor if all todos in a window are done.
    ///
    /// - Parameters:
    ///   - track2Todos: All Track 2 todos (caller must pre-filter by track).
    ///   - today: Current date for window assignment.
    ///   - briefingConfig: Per-window alarm schedule configuration.
    ///   - displayConfig: Briefing display configuration (preview count, locale).
    /// - Returns: Up to 3 descriptors (one per window), suppressing empty windows.
    static func descriptors(
        track2Todos: [Todo],
        today: Date,
        briefingConfig: BriefingConfig = .systemDefault,
        displayConfig: BriefingDisplayConfig = .default
    ) -> [NotificationDescriptor] {
        var result: [NotificationDescriptor] = []

        for window in BriefingWindow.allCases {
            let windowTodos = track2Todos
                .filter { assignBriefingWindow(todo: $0, today: today) == window }

            // Suppress empty windows
            guard !windowTodos.isEmpty else { continue }

            // Skip disabled windows
            let windowConfig = briefingConfig.windowConfig(for: window)
            guard windowConfig.enabled else { continue }

            // Progressive exposure: for long-window todos (≥21 days),
            // only include them on their exposure dates (start/middle/end).
            let exposed = windowTodos.filter { todo in
                let dates = exposureDates(todo: todo)
                // Short windows (< 3 exposure dates) always included
                guard dates.count >= 3 else { return true }
                return shouldExpose(todo: todo, today: today)
            }
            // Re-filter: if all todos in this window were suppressed, skip.
            guard !exposed.isEmpty else { continue }

            let pending = exposed.filter { $0.status == .open }
            let allDone = pending.isEmpty && !windowTodos.isEmpty

            let content = buildContent(
                window: window,
                todos: windowTodos,
                pending: pending,
                allDone: allDone,
                config: displayConfig
            )

            let triggerDate = triggerTime(for: window, today: today, windowConfig: windowConfig)
            let dateKey = "repeating"
            let alertType = "briefing_\(window.rawValue)"

            result.append(NotificationDescriptor(
                identifier: "briefing_\(window.rawValue)_\(dateKey)",
                title: content.title,
                body: content.body,
                triggerDate: triggerDate,
                repeats: true,
                priority: allDone ? .low : .medium,
                categoryIdentifier: "briefingCategory",
                userInfo: ["window": window.rawValue, "alertType": alertType]
            ))
        }

        return result
    }

    // MARK: - Private Helpers

    private static func buildContent(
        window: BriefingWindow,
        todos: [Todo],
        pending: [Todo],
        allDone: Bool,
        config: BriefingDisplayConfig
    ) -> BriefingContent {
        if allDone {
            let title: String
            switch window {
            case .today: title = "Today's tasks — all done!"
            case .thisWeek: title = "This week's tasks — all done!"
            case .nextWeek: title = "Next week's tasks — looking great!"
            case .withinAMonth: title = "This month's tasks — all done!"
            }
            return BriefingContent(window: window, title: title, body: "Great job keeping up.", kind: .congratulatory)
        }

        let windowLabel: String
        switch window {
        case .today: windowLabel = "Today"
        case .thisWeek: windowLabel = "This week"
        case .nextWeek: windowLabel = "Next week"
        case .withinAMonth: windowLabel = "Coming up"
        }

        let title = "\(windowLabel): \(pending.count) task\(pending.count == 1 ? "" : "s") pending"
        let preview = pending.prefix(config.maxPreviewItems).map { "• \($0.title)" }.joined(separator: "\n")
        let suffix = pending.count > config.maxPreviewItems ? "\n+\(pending.count - config.maxPreviewItems) more" : ""

        return BriefingContent(window: window, title: title, body: preview + suffix, kind: .regular)
    }

    /// Canonical trigger time for each briefing window, respecting user-configured hour/minute.
    private static func triggerTime(
        for window: BriefingWindow,
        today: Date,
        windowConfig: BriefingWindowConfig
    ) -> Date {
        let calendar = Calendar.current
        var components = calendar.dateComponents([.year, .month, .day], from: today)
        switch window {
        case .today:
            components.hour = windowConfig.hour
            components.minute = windowConfig.minute
            components.second = 0
        case .thisWeek:
            let weekday = windowConfig.weekday ?? 2 // default Monday
            let (monday, _) = Self.weekBounds(for: today, calendar: calendar)
            // Offset from Monday (weekday 2 = 0 offset, 3 = 1, etc.)
            let offset = max(0, weekday - 2)
            let targetDay = calendar.date(byAdding: .day, value: offset, to: monday) ?? monday
            let mc = calendar.dateComponents([.year, .month, .day], from: targetDay)
            components = mc
            components.hour = windowConfig.hour
            components.minute = windowConfig.minute
            components.second = 0
        case .nextWeek:
            let weekday = windowConfig.weekday ?? 6 // default Friday
            let (thisMonday, _) = Self.weekBounds(for: today, calendar: calendar)
            // Offset from Monday of next week
            guard let nextMonday = calendar.date(byAdding: .day, value: 7, to: thisMonday) else {
                return today
            }
            let offset = max(0, weekday - 2)
            let targetDay = calendar.date(byAdding: .day, value: offset, to: nextMonday) ?? nextMonday
            let fc = calendar.dateComponents([.year, .month, .day], from: targetDay)
            components = fc
            components.hour = windowConfig.hour
            components.minute = windowConfig.minute
            components.second = 0
        case .withinAMonth:
            // Weekly repeating on configured weekday (default Sunday)
            let weekday = windowConfig.weekday ?? 1 // default Sunday
            let (thisMonday, _) = Self.weekBounds(for: today, calendar: calendar)
            let offset = (weekday == 1) ? 6 : max(0, weekday - 2)
            let targetDay = calendar.date(byAdding: .day, value: offset, to: thisMonday) ?? today
            let sc = calendar.dateComponents([.year, .month, .day], from: targetDay)
            components = sc
            components.hour = windowConfig.hour
            components.minute = windowConfig.minute
            components.second = 0
        }
        return calendar.date(from: components) ?? today
    }

    private static func weekBounds(for date: Date, calendar: Calendar) -> (monday: Date, sunday: Date) {
        // Find Monday of the week containing `date`
        var comps = calendar.dateComponents([.yearForWeekOfYear, .weekOfYear], from: date)
        comps.weekday = 2 // Monday
        let monday = calendar.date(from: comps) ?? date
        let sunday = calendar.date(byAdding: .day, value: 6, to: monday) ?? date
        return (monday, sunday)
    }

    private static func rangesOverlap(start: Date, end: Date, windowStart: Date, windowEnd: Date) -> Bool {
        start <= windowEnd && end >= windowStart
    }

    private static func date(from string: String) -> Date? {
        let formatter = DateFormatter()
        formatter.dateFormat = "yyyy-MM-dd"
        formatter.timeZone = TimeZone.current
        return formatter.date(from: string)
    }
}
