import Foundation

/// The 6 task types that determine which reminder track a todo is assigned to.
/// Stored immutably on both GuideItem (bundle JSON) and Todo (Firestore document).
enum TaskType: String, Codable, Sendable, CaseIterable {
    case hardLegalDeadline = "hard_legal_deadline"
    case dailyRecurringHabit = "daily_recurring_habit"
    case trueFuzzyWindow = "true_fuzzy_window"
    case preEventCountdown = "pre_event_countdown"
    case annualCalendarEvent = "annual_calendar_event"
    case calendarMonthAnchor = "calendar_month_anchor"
}

/// The two reminder tracks in the 2-track system.
enum ReminderTrack: String, Codable, Sendable {
    /// Individual push notifications for time-critical tasks.
    /// Assigned to: hard_legal_deadline, daily_recurring_habit, unknown/nil, custom todos.
    case track1Individual = "track1_individual"

    /// Batched briefing digests grouping multiple todos into one notification.
    /// Assigned to: true_fuzzy_window, pre_event_countdown, annual_calendar_event, calendar_month_anchor.
    case track2Briefing = "track2_briefing"
}

/// The three briefing window units for Track 2.
enum BriefingWindow: String, Codable, Sendable, CaseIterable {
    case today
    case thisWeek = "this_week"
    case nextWeek = "next_week"
    case withinAMonth = "within_a_month"
}
