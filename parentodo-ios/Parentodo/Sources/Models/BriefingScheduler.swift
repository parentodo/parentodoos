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
        let calendar = Calendar.current
        guard let todoRange = Self.todoDateRange(for: todo) else {
            return nil
        }

        let todayStart = calendar.startOfDay(for: today)
        let (thisMonday, thisSunday) = Self.weekBounds(
            for: today,
            calendar: calendar
        )
        let context = BriefingWindowContext(
            todoRange: todoRange,
            todayStart: todayStart,
            thisWeekRange: BriefingDateRange(
                start: thisMonday,
                end: thisSunday
            ),
            calendar: calendar
        )
        return Self.matchingBriefingWindow(for: context)
    }

    // MARK: Progressive Exposure

    /// Returns exposure dates for a todo based on its window duration.
    /// ≤7 days → 1 exposure (start); ≤14 days → 2 (start + end); ≥21 days → 3 (start + middle + end).
    static func exposureDates(todo: Todo) -> [Date] {
        guard let startDate = Self.date(from: todo.windowStart),
              let endDate = Self.date(from: todo.windowEnd) else {
            return []
        }

        let calendar = Calendar.current
        let duration = calendar.dateComponents(
            [.day],
            from: startDate,
            to: endDate
        ).day ?? 0

        if duration <= 7 {
            return [startDate]
        }
        if duration <= 14 {
            return [startDate, endDate]
        }

        let middle = calendar.date(
            byAdding: .day,
            value: duration / 2,
            to: startDate
        ) ?? startDate
        return [startDate, middle, endDate]
    }

    /// Returns true if today is one of the exposure dates for this todo.
    static func shouldExpose(todo: Todo, today: Date) -> Bool {
        let calendar = Calendar.current
        let todayStart = calendar.startOfDay(for: today)
        return Self.exposureDates(todo: todo).contains {
            calendar.startOfDay(for: $0) == todayStart
        }
    }

    // MARK: Notification Descriptors

    /// Produces repeating notification descriptors for the 3 fixed briefing slots.
    /// Returns nil for a slot if no pending todos exist in that window.
    /// Returns a congratulatory descriptor if all todos in a window are done.
    static func descriptors(
        track2Todos: [Todo],
        today: Date,
        briefingConfig: BriefingConfig = .systemDefault,
        displayConfig: BriefingDisplayConfig = .default
    ) -> [NotificationDescriptor] {
        let request = BriefingDescriptorRequest(
            track2Todos: track2Todos,
            today: today,
            briefingConfig: briefingConfig,
            displayConfig: displayConfig
        )
        return BriefingWindow.allCases.compactMap {
            Self.descriptor(for: $0, request: request)
        }
    }
}
